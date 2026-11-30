#!/bin/sh
# Regression test (v3.2.3 R1): scripts/publish-feed.py --exclude + filtered,
# regenerated, signed index. Runs --dry-run only (no token, no network).
#
# Fake feed dir: 3 real (minimal) ipk tarballs a / vendor-x / b built with
# tar+gzip, plus a stale Packages/Packages.gz/Packages.sig/Packages.manifest
# that list all three. The REAL scripts/ipkg-make-index.sh builds the new index.
# Stubs: `usign` on PATH (writes <file>.sig for -S -m <file>), a throwaway
# OPENWRT_TOP with a dummy key-build, MKHASH (sha256sum wrapper).
#
# Standalone: sh scripts/tests/publish-feed.sh   (not part of the mtkmipc run.sh)

HERE="$(cd "$(dirname "$0")" && pwd)"
TOP_REAL="$(cd "$HERE/../.." && pwd)"
PUB="$TOP_REAL/scripts/publish-feed.py"
T="$(mktemp -d "${TMPDIR:-/tmp}/publish-feed-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { # desc, command...
	d="$1"; shift
	if "$@"; then ok "$d"; else bad "$d"; fi
}
has() { grep -q -- "$2" "$1"; }
hasnt() { ! grep -q -- "$2" "$1"; }

mkipk() { # name
	w="$T/w.$1"
	mkdir -p "$w/c" "$w/d"
	printf 'Package: %s\nVersion: 1\nDepends: libc\nArchitecture: aarch64_cortex-a55\nInstalled-Size: 1\nMaintainer: test <t@example.org>\nSection: base\nDescription: fake %s\n' "$1" "$1" > "$w/c/control"
	(cd "$w/c" && tar -czf "$w/control.tar.gz" ./control)
	echo hi > "$w/d/f"
	(cd "$w/d" && tar -czf "$w/data.tar.gz" ./f)
	echo 2.0 > "$w/debian-binary"
	(cd "$w" && tar -czf "$T/feed/$1_1_aarch64_cortex-a55.ipk" ./debian-binary ./control.tar.gz ./data.tar.gz)
}

mkdir -p "$T/feed" "$T/bin" "$T/top"
for p in a vendor-x b; do mkipk "$p"; done
for p in a vendor-x b; do
	printf 'Package: %s\nVersion: 1\nFilename: %s_1_aarch64_cortex-a55.ipk\nSize: 1\nSHA256sum: 00\nDescription: stale\n\n' "$p" "$p"
done > "$T/feed/Packages.manifest"
cp "$T/feed/Packages.manifest" "$T/feed/Packages"
gzip -9nc "$T/feed/Packages" > "$T/feed/Packages.gz"
echo stalesig > "$T/feed/Packages.sig"

echo dummy-key > "$T/top/key-build"
cat > "$T/bin/usign" <<'EOF'
#!/bin/sh
# fake usign: usign -S -m <file> -s <key>  ->  <file>.sig
[ "$1" = "-S" ] || exit 1
f=""; k=""
while [ $# -gt 0 ]; do
	case "$1" in -m) f="$2"; shift;; -s) k="$2"; shift;; esac
	shift
done
[ -f "$f" ] && [ -f "$k" ] || exit 1
echo "fake-sig $(wc -c < "$f")" > "$f.sig"
EOF
cat > "$T/bin/mkhash" <<'EOF'
#!/bin/sh
exec sha256sum "$2" | cut -d' ' -f1
EOF
chmod +x "$T/bin/usign" "$T/bin/mkhash"

unset GITHUB_TOKEN
run() { # outfile, extra env and args via "$@"
	out="$1"; shift
	env -u GITHUB_TOKEN PATH="$T/bin:$PATH" OPENWRT_TOP="$T/top" MKHASH="$T/bin/mkhash" \
		python3 "$PUB" --tag vTEST --dir "$T/feed" "$@" > "$out" 2> "$out.err"
}

# --- 1. default exclude, dry-run ------------------------------------------
run "$T/o1" --dry-run; rc=$?
check "dry-run exits 0" test "$rc" -eq 0
check "excluded = vendor-x ipk" has "$T/o1" '^excluded vendor-x_1_aarch64_cortex-a55.ipk$'
check "kept 2 ipks" has "$T/o1" '^kept 2 ipks, excluded 1 files$'
check "a and b would be uploaded" sh -c "grep -q '^would upload a_1_' '$T/o1' && grep -q '^would upload b_1_' '$T/o1'"
check "vendor-x never in an upload line" hasnt "$T/o1" '^would upload vendor-x'
check "plan lists the 4 index files" sh -c "for n in Packages Packages.gz Packages.sig Packages.manifest; do grep -q \"^would upload \$n \" '$T/o1' || exit 1; done"
FD="$(sed -n 's/^filtered feed: //p' "$T/o1")"
check "temp feed dir reported and exists" test -n "$FD" -a -d "$FD"
if [ -d "$FD" ]; then
	check "regenerated Packages has 2 Package: stanzas" test "$(grep -c '^Package:' "$FD/Packages")" -eq 2
	check "regenerated Packages has no vendor-x" hasnt "$FD/Packages" 'vendor-x'
	check "regenerated Packages has Filename + SHA256sum" sh -c "grep -q '^Filename: a_1_' '$FD/Packages' && grep -q '^SHA256sum: [0-9a-f]\{64\}' '$FD/Packages'"
	check "Maintainer dropped from Packages" hasnt "$FD/Packages" '^Maintainer'
	check "Packages.sig created by usign" has "$FD/Packages.sig" '^fake-sig'
	check "Packages.gz matches Packages" sh -c "[ \"\$(gzip -dc '$FD/Packages.gz' | cksum)\" = \"\$(cksum < '$FD/Packages')\" ]"
	check "Packages.gz deterministic (mtime 0)" sh -c "[ \"\$(od -An -tx1 -j4 -N4 '$FD/Packages.gz' | tr -d ' ')\" = 00000000 ]"
	check "Packages.manifest has no vendor-x" hasnt "$FD/Packages.manifest" 'vendor-x'
	check "Packages.manifest keeps a and b only" test "$(grep -c '^Package:' "$FD/Packages.manifest")" -eq 2
	check "excluded ipk not copied" test ! -e "$FD/vendor-x_1_aarch64_cortex-a55.ipk"
	check "source dir untouched (stale Packages still lists vendor-x)" has "$T/feed/Packages" 'vendor-x'
	rm -rf "$FD"
fi
check "no token needed, no network error" test ! -s "$T/o1.err"

# --- 2. nothing excluded: no regeneration ---------------------------------
run "$T/o2" --dry-run --exclude 'nomatch-*'; rc=$?
check "no-match exclude: dry-run exits 0" test "$rc" -eq 0
check "no-match exclude: all 3 ipks kept" has "$T/o2" '^kept 3 ipks, excluded 0 files$'
check "no-match exclude: no temp feed" hasnt "$T/o2" '^filtered feed:'

# --- 3. repeatable --exclude, glob on basename -----------------------------
run "$T/o3" --dry-run --exclude 'vendor-*' --exclude 'b_*'; rc=$?
check "two excludes: kept 1 ipk" has "$T/o3" '^kept 1 ipks, excluded 2 files$'
rm -rf "$(sed -n 's/^filtered feed: //p' "$T/o3")"

# --- 4. usign missing -> loud failure -------------------------------------
mkdir -p "$T/top2"
cp "$T/top/key-build" "$T/top2/"
# PATH without usign: python3 + coreutils are found through the original PATH dirs
# that do not contain usign (the staging usign is only looked up under OPENWRT_TOP).
NOUS="$T/nous"; mkdir -p "$NOUS"
for c in python3 bash sh tar gzip sed find sort stat sha256sum cut env mktemp dirname rm; do
	p="$(command -v "$c" 2>/dev/null)" && ln -sf "$p" "$NOUS/$c"
done
env -u GITHUB_TOKEN PATH="$NOUS" OPENWRT_TOP="$T/top2" MKHASH="$T/bin/mkhash" \
	"$NOUS/python3" "$PUB" --tag vTEST --dir "$T/feed" --dry-run > "$T/o4" 2> "$T/o4.err"
rc=$?
check "missing usign: exit 2" test "$rc" -eq 2
check "missing usign: error names usign" has "$T/o4.err" 'usign not found'
check "missing usign: nothing planned" test ! -s "$T/o4"

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
