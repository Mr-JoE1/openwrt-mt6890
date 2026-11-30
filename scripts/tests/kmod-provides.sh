#!/bin/sh
# Regression test (v3.2.3 K1): scripts/kmod-provides.py + the generated
# target/linux/mt6890/kmod-provides.txt + the vendor-kernel Makefile wiring.
# Host only, no make, no network.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PY="python3 $ROOT/scripts/kmod-provides.py"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

mkdir "$T/mods"; : > "$T/mods/have.ko"
cat > "$T/config.txt" <<'EOC'
# Linux/arm64 4.19.205 Kernel Configuration
CONFIG_BUILTIN_A=y
CONFIG_MOD_OK=m
CONFIG_MOD_MISSING=m
CONFIG_FLAGGED=m
EOC
cat > "$T/t.mk" <<'EOC'
define KernelPackage/builtin
  KCONFIG:=CONFIG_BUILTIN_A
  FILES:=$(LINUX_DIR)/foo/builtin.ko
endef
define KernelPackage/modok
  KCONFIG:=CONFIG_MOD_OK
  FILES:=$(LINUX_DIR)/foo/have.ko
endef
define KernelPackage/modmissing
  KCONFIG:=CONFIG_MOD_MISSING
  FILES:=$(LINUX_DIR)/foo/gone.ko
endef
define KernelPackage/nosym
  KCONFIG:=CONFIG_NOT_THERE
  FILES:=$(LINUX_DIR)/foo/have.ko
endef
define KernelPackage/flag
  KCONFIG:= \
	CONFIG_FLAGGED=y
  FILES:=$(LINUX_DIR)/foo/have.ko
endef
EOC
$PY "$T/config.txt" "$T/mods" "$T/t.mk" -o "$T/out.txt" 2>/dev/null
got=$(grep -v '^#' "$T/out.txt" | tr '\n' ' ')
[ "$got" = "kmod-builtin kmod-modok " ] && ok "fixture emits exactly builtin + modok" \
    || bad "fixture emitted: '$got'"
grep -q '^# input config.txt sha256 ' "$T/out.txt" && grep -q '^# input modules dir: 1 .ko' "$T/out.txt" \
    && ok "header has sha256 + .ko count" || bad "header"
for n in modmissing nosym flag; do
    r=$($PY "$T/config.txt" "$T/mods" "$T/t.mk" --explain kmod-$n)
    echo "$r" | grep -q "NOT emitted" && echo "$r" | grep -q "^  - " \
        && ok "explain kmod-$n gives a reason" || bad "explain kmod-$n: $r"
done
$PY "$T/config.txt" "$T/mods" "$T/t.mk" --explain kmod-modmissing | grep -q "gone.ko" \
    && ok "explain names the missing .ko" || bad "explain missing .ko"

# real generated file
F="$ROOT/target/linux/mt6890/kmod-provides.txt"
for n in kmod-tun kmod-ipsec kmod-ipsec4 kmod-ifb; do
    grep -qx "$n" "$F" && ok "real list has $n" || bad "real list lacks $n"
done
for n in kmod-sched-cake kmod-wireguard kmod-nft-core kmod-ipt-tproxy; do
    grep -qx "$n" "$F" && bad "real list must NOT have $n" || ok "real list lacks $n"
done

# Makefile wiring
MK="$ROOT/package/vendor/vendor-kernel-4.19.205/Makefile"
grep -q 'kmod-provides.txt' "$MK" && ok "Makefile reads kmod-provides.txt" || bad "Makefile not wired"
grep -q 'PROVIDES:=kernel \$(strip \$(VENDOR_KMOD_GENERATED) \$(VENDOR_KMOD_MANUAL))' "$MK" \
    && ok "PROVIDES is kernel + strip(generated manual)" || bad "PROVIDES line"
grep -q 'VENDOR_KMOD_BUILTIN\|VENDOR_KMOD_SHIPPED' "$MK" && bad "old lists still referenced" || ok "old lists gone"
# no literal kmod-tun outside the MANUAL block
awk '/^VENDOR_KMOD_MANUAL:=/{m=1} m&&/^$/{m=0} !m&&/^[^#]*kmod-tun/{print}' "$MK" | grep -q . \
    && bad "literal kmod-tun outside VENDOR_KMOD_MANUAL" || ok "no literal kmod-tun outside MANUAL"
# every MANUAL name is absent from the generated list (no overlap) and has a comment
for n in $(sed -n '/^VENDOR_KMOD_MANUAL:=/,/^$/p' "$MK" | grep -o 'kmod-[a-z0-9-]*'); do
    grep -qx "$n" "$F" && bad "MANUAL name $n is also generated"
    grep -q "^#  $n " "$MK" || bad "MANUAL name $n has no reason comment"
done
[ $fail = 0 ] && echo "ALL OK" || { echo "FAILED"; exit 1; }
