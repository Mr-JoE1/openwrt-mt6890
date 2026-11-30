#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Generate the list of kmod-* names the vendor kernel already satisfies.

usage: kmod-provides.py CONFIG_TXT MODULES_DIR MK [MK...] [-o OUT]
                        [--explain kmod-foo]

Evidence only: a name is emitted when the device kernel config (/proc/config.gz
decompressed) and the shipped .ko set prove that the OpenWrt kmod package
would add nothing. Rule (per `define KernelPackage/<name>` block):

  1. the block has at least one KCONFIG symbol;
  2. every KCONFIG symbol is in config.txt with the required state
     (symbols that exist only for other CPU architectures, e.g.
     CONFIG_CRYPTO_SHA1_OCTEON, are ignored when absent):
       CONFIG_X=y  -> must be y            CONFIG_X=n -> must be unset/n
       CONFIG_X=m  -> y or m               CONFIG_X=<value> -> exact value
       CONFIG_X    -> y or m
  3. every FILES .ko is either built in or present in MODULES_DIR:
       - lists produced by include/netfilter.mk (nf_add) are mapped per
         symbol: a file needs a .ko only when its symbol is =m;
       - other FILES lists (resolved from `X-m =` variables of the same
         file) count as built in when ANY plain KCONFIG symbol (no =y/=n/=val
         suffix; those are guards) is =y - an approximation - else every
         basename must exist in MODULES_DIR.
  A block with a FILES/KCONFIG line that cannot be resolved (unknown
  $(function), conditionals, ...) is listed as `# unresolved:` and never
  emitted. aarch64 variant blocks (KernelPackage/<n>/aarch64) are merged.
"""
import argparse
import hashlib
import os
import re
import sys

ARCH = "aarch64"


# ---------------------------------------------------------------- helpers
def split_args(s):
    """Split on top-level commas ($(..) / (..) nesting respected)."""
    out, depth, cur = [], 0, []
    for ch in s:
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        if ch == "," and depth == 0:
            out.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    out.append("".join(cur))
    return out


def find_close(s, start):
    """s[start] == '(' ; return index of matching ')' or -1."""
    depth = 0
    for i in range(start, len(s)):
        if s[i] == "(":
            depth += 1
        elif s[i] == ")":
            depth -= 1
            if depth == 0:
                return i
    return -1


def logical_lines(text):
    """Join backslash continuations; keep comments out."""
    out, cur = [], ""
    for raw in text.split("\n"):
        line = raw.rstrip("\r")
        if line.endswith("\\"):
            cur += line[:-1] + " "
            continue
        cur += line
        out.append(cur)
        cur = ""
    if cur:
        out.append(cur)
    return out


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


# ----------------------------------------------------------------- config
def load_config(path):
    cfg, kver = {}, None
    rx = re.compile(r"^(CONFIG_[A-Za-z0-9_]+)=(.*)$")
    with open(path) as f:
        for line in f:
            line = line.strip()
            m = rx.match(line)
            if m:
                cfg[m.group(1)] = m.group(2).strip('"')
                continue
            m = re.match(r"^# Linux/\S+ (\d+)\.(\d+)", line)
            if m:
                kver = (int(m.group(1)), int(m.group(2)))
    return cfg, kver or (4, 19)


# Symbols that only exist for other CPU architectures: OpenWrt lists them in
# the arch-independent KCONFIG of a kmod (e.g. CRYPTO_SHA1_OCTEON) and the
# build system tolerates their absence. They never exist in an arm64 config,
# so they are ignored (and the .ko they would add is not required).
FOREIGN_ARCH = re.compile(
    r"_(ARM|ARM_NEON|ARM_CE|X86|X86_64|X86_64_3WAY|SSSE3|SSE2|AVX|AVX2|AESNI.*|"
    r"OCTEON|PPC|PPC_SPE|MIPS|S390|PCLMUL.*|NEON_BS)$")


def foreign_arch(sym):
    return bool(FOREIGN_ARCH.search(sym))


def cfg_state(cfg, sym):
    return cfg.get(sym, "n")


def sym_check(cfg, token):
    """-> (symbol, required text, ok, got)."""
    if "=" in token:
        sym, want = token.split("=", 1)
    else:
        sym, want = token, None
    got = cfg_state(cfg, sym)
    if want is None or want == "m":
        ok = got in ("y", "m")
        req = "y or m"
    elif want == "y":
        ok = got == "y"
        req = "y"
    elif want == "n":
        ok = got == "n"
        req = "n/unset"
    else:
        ok = got == want
        req = want
    return sym, req, ok, got


# --------------------------------------------------- include/netfilter.mk
class NF:
    """Interpretation of the nf_add macro (kernel side, NF_KMOD=1)."""

    def __init__(self, path, kver):
        self.entries = {}   # VAR -> [(sym, [files])]
        self.kconfig = {}   # VAR -> [sym]
        if not path or not os.path.exists(path):
            return
        pfx = {"P_V4": "ipv4/netfilter/", "P_V6": "ipv6/netfilter/",
               "P_XT": "netfilter/", "P_EBT": "bridge/netfilter/"}
        with open(path) as f:
            lines = logical_lines(f.read())
        for line in lines:
            line = line.strip()
            if not line.startswith("$(eval "):
                continue
            body = line[len("$(eval "):-1].strip()
            if body.startswith("$(if $(NF_KMOD),"):
                inner = body[len("$(if "):-1]
                a = split_args(inner)
                if len(a) < 2 or not a[1].strip():
                    continue          # userland-only
                body = a[1].strip()
            if not body.startswith("$(call nf_add,"):
                continue
            args = split_args(body[len("$(call nf_add,"):-1])
            if len(args) < 3:
                continue
            var, sym, files = args[0].strip(), args[1].strip(), args[2]
            cond = args[3].split() if len(args) > 3 and args[3].strip() else None
            if cond:
                op, ver = cond[0], tuple(int(x) for x in cond[1].split("."))
                if op == "lt" and not kver < ver:
                    continue
                if op == "ge" and not kver >= ver:
                    continue
            m = re.match(r"\s*\$\(if \$\(NF_KMOD\),(.*)\)\s*$", files)
            if m:
                files = split_args(m.group(1))[0]
            for k, v in pfx.items():
                files = files.replace("$(%s)" % k, v)
            self.entries.setdefault(var, []).append((sym, files.split()))
            lst = self.kconfig.setdefault(var, [])
            if sym in lst:
                lst.remove(sym)
            lst.append(sym)

    def files_m(self, var, cfg):
        out = []
        for sym, files in self.entries.get(var, []):
            if cfg_state(cfg, sym) == "m":
                out += files
        return out


# ------------------------------------------------------------ mk parsing
class Unresolved(Exception):
    pass


def parse_mk(path):
    """-> (vars, blocks) ; blocks: list of dict(name, attrs, cond, file)."""
    with open(path) as f:
        text = f.read()
    vrs, blocks = {}, []
    cur = None
    cond_depth = 0
    for line in logical_lines(text):
        s = line.strip()
        m = re.match(r"^define\s+KernelPackage/(\S+)\s*$", s)
        if m and cur is None:
            cur = {"name": m.group(1), "attrs": [], "cond_in": False,
                   "cond_out": cond_depth > 0, "file": os.path.basename(path)}
            continue
        if cur is not None:
            if s == "endef":
                blocks.append(cur)
                cur = None
                continue
            if re.match(r"^(ifeq|ifneq|ifdef|ifndef|else|endif)\b", s):
                cur["cond_in"] = True
                continue
            m = re.match(r"^(KCONFIG|FILES)\s*(:=|\+=|=)\s*(.*)$", s)
            if m:
                cur["attrs"].append((m.group(1), m.group(2), m.group(3)))
            continue
        if re.match(r"^(ifeq|ifneq|ifdef|ifndef)\b", s):
            cond_depth += 1
            continue
        if s == "endif" and cond_depth:
            cond_depth -= 1
            continue
        m = re.match(r"^([A-Za-z0-9_.-]+)\s*(:=|\+=|=|\?=)\s*(.*)$", s)
        if m and not s.startswith("define"):
            n, op, v = m.groups()
            if op == "+=" and n in vrs:
                vrs[n] += " " + v
            else:
                vrs[n] = v
    return vrs, blocks


def expand(s, vrs, nf, cfg, flags, depth=0):
    """Minimal make expansion: $(VAR), $(KCONFIG_x), $(X-m), foreach."""
    if depth > 12:
        raise Unresolved("expansion too deep")
    out, i = [], 0
    while i < len(s):
        if s.startswith("$(", i):
            j = find_close(s, i + 1)
            if j < 0:
                raise Unresolved("unbalanced $(")
            inner = s[i + 2:j]
            if inner.startswith("foreach "):
                a = split_args(inner[len("foreach "):])
                if len(a) < 3:
                    raise Unresolved("bad foreach")
                var = a[0].strip()
                body = ",".join(a[2:])
                items = expand(a[1], vrs, nf, cfg, flags, depth + 1).split()
                res = []
                for it in items:
                    res.append(expand(body.replace("$(%s)" % var, it),
                                      vrs, nf, cfg, flags, depth + 1))
                out.append(" ".join(res))
            elif re.match(r"^[A-Z0-9_]+-m$", inner) and inner[:-2] in nf.entries:
                flags["nf"] = True
                out.append(" ".join(nf.files_m(inner[:-2], cfg)))
            elif inner.startswith("KCONFIG_") and inner[8:] in nf.kconfig:
                out.append(" ".join(nf.kconfig[inner[8:]]))
            elif inner in vrs:
                out.append(expand(vrs[inner], vrs, nf, cfg, flags, depth + 1))
            else:
                out.append("$(%s)" % inner)
            i = j + 1
        else:
            out.append(s[i])
            i += 1
    return "".join(out)


def build_packages(mks, nf, cfg):
    """-> dict name -> pkg {kconfig, files, nf, unresolved(reason|None), mk}"""
    gvars, all_blocks = {}, []
    per_file = []
    for p in mks:
        v, b = parse_mk(p)
        per_file.append((v, b))
        gvars.update(v)
    for v, b in per_file:
        merged = dict(gvars)
        merged.update(v)
        for blk in b:
            blk["vars"] = merged
            all_blocks.append(blk)

    pkgs = {}
    variants = []
    for blk in all_blocks:
        n = blk["name"]
        if "/" in n:
            base, suffix = n.split("/", 1)
            if suffix == ARCH:
                variants.append(blk)
            continue
        pkgs[n] = blk
    for blk in variants:
        base = blk["name"].split("/", 1)[0]
        if base in pkgs:
            pkgs[base] = dict(pkgs[base])
            pkgs[base]["attrs"] = pkgs[base]["attrs"] + blk["attrs"]

    res = {}
    for n, blk in pkgs.items():
        pk = {"name": n, "mk": blk["file"], "kconfig": [], "files": [],
              "nf": False, "unresolved": None}
        res[n] = pk
        if blk["cond_in"] or blk["cond_out"]:
            pk["unresolved"] = "defined under a make conditional"
            continue
        try:
            for key, op, val in blk["attrs"]:
                flags = {}
                ex = expand(val, blk["vars"], nf, cfg, flags).split()
                if key == "KCONFIG":
                    toks = []
                    for t in ex:
                        if "$" in t or not t.startswith("CONFIG_"):
                            raise Unresolved("KCONFIG token %r" % t)
                        toks.append(t)
                    pk["kconfig"] = toks if op != "+=" else pk["kconfig"] + toks
                else:
                    fl = []
                    for t in ex:
                        base = t.rsplit("/", 1)[-1]
                        if "$" in base or not base.endswith(".ko"):
                            raise Unresolved("FILES token %r" % t)
                        fl.append(base)
                    if op == "+=":
                        pk["files"] += fl
                        pk["nf"] = pk["nf"] or flags.get("nf", False)
                    else:
                        pk["files"] = fl
                        pk["nf"] = flags.get("nf", False)
        except Unresolved as e:
            pk["unresolved"] = str(e)
    return res


# ---------------------------------------------------------------- verdict
def judge(pk, cfg, mods):
    """-> (emit bool, [reasons])."""
    if pk["unresolved"]:
        return False, ["unresolved: " + pk["unresolved"]]
    if not pk["kconfig"]:
        return False, ["no KCONFIG symbol (cannot be proven from config.txt)"]
    reasons, bad = [], False
    states = []
    for tok in pk["kconfig"]:
        sym, req, ok, got = sym_check(cfg, tok)
        if sym not in cfg and foreign_arch(sym) and "=" not in tok:
            reasons.append("%s ignored: other-architecture symbol, absent: ok" % sym)
            continue
        if "=" not in tok:
            states.append(got)    # plain symbols only: =y/=n flags are guards
        if ok:
            reasons.append("%s needs %s, device has %s: ok" % (sym, req, got))
        else:
            bad = True
            reasons.append("%s needs %s, device has %s: FAIL%s" % (
                sym, req, got, " (not in config.txt)" if sym not in cfg else ""))
    if bad:
        return False, reasons
    files = sorted(set(pk["files"]))
    if not files:
        reasons.append("no .ko files to ship")
    elif pk["nf"]:
        miss = [f for f in files if f not in mods]
        reasons.append("netfilter list: %d .ko needed (symbol =m), %d missing%s" % (
            len(files), len(miss), (": " + " ".join(miss)) if miss else ""))
        if miss:
            return False, reasons
    elif "y" in states:
        # approximation (task K1): any plain symbol =y -> FILES treated as
        # built in. Can over-claim when one symbol is y and another m.
        reasons.append("approx: a plain symbol is =y, so %d FILES treated as built in" % len(files))
    else:
        miss = [f for f in files if f not in mods]
        reasons.append("%d FILES need a shipped .ko, %d missing%s" % (
            len(files), len(miss), (": " + " ".join(miss)) if miss else ""))
        if miss:
            return False, reasons
    return True, reasons


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("config")
    ap.add_argument("moddir")
    ap.add_argument("mk", nargs="+")
    ap.add_argument("-o", "--output")
    ap.add_argument("--explain", metavar="KMOD")
    ap.add_argument("--nf-include", help="include/netfilter.mk (auto-detected)")
    a = ap.parse_args()

    cfg, kver = load_config(a.config)
    mods = set(f for f in os.listdir(a.moddir) if f.endswith(".ko"))
    nfpath = a.nf_include
    if not nfpath:
        for mk in a.mk:
            c = os.path.normpath(os.path.join(os.path.dirname(mk),
                                              "../../../../include/netfilter.mk"))
            if os.path.exists(c):
                nfpath = c
                break
    nf = NF(nfpath, kver)
    pkgs = build_packages(a.mk, nf, cfg)

    verdict = {}
    for n, pk in pkgs.items():
        verdict["kmod-" + n] = (pk, ) + judge(pk, cfg, mods)

    if a.explain:
        k = a.explain if a.explain.startswith("kmod-") else "kmod-" + a.explain
        if k not in verdict:
            print("%s: NOT emitted - no `define KernelPackage/%s` in the given .mk files" % (k, k[5:]))
            return 0
        pk, ok, reasons = verdict[k]
        print("%s: %s (%s)" % (k, "EMITTED" if ok else "NOT emitted", pk["mk"]))
        for r in reasons:
            print("  - " + r)
        return 0

    emit = sorted(k for k, v in verdict.items() if v[1])
    unres = sorted((k, v[0]["unresolved"]) for k, v in verdict.items()
                   if v[0]["unresolved"])
    lines = [
        "# kmod names the vendor kernel 4.19.205 already satisfies.",
        "# GENERATED by scripts/kmod-provides.py - do not edit; re-run to refresh.",
        "# input config.txt sha256 %s" % sha256(a.config),
        "# input modules dir: %d .ko" % len(mods),
        "# rule: >=1 KCONFIG symbol; every symbol present in config.txt with the",
        "#   required state (=y must be y, =n unset, else y or m); every FILES .ko",
        "#   built in (netfilter lists: symbol =y; other lists: any plain symbol =y)",
        "#   or present in the modules dir. Unresolvable blocks are never emitted.",
        "# emitted: %d of %d KernelPackage blocks" % (len(emit), len(verdict)),
    ]
    for k, why in unres:
        lines.append("# unresolved: %s (%s)" % (k, why))
    lines += emit
    text = "\n".join(lines) + "\n"
    if a.output:
        with open(a.output, "w") as f:
            f.write(text)
    else:
        sys.stdout.write(text)
    print("kmod-provides: %d emitted, %d unresolved, %d total" % (
        len(emit), len(unres), len(verdict)), file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
