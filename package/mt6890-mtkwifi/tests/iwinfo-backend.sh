#!/bin/sh
# Host test (pure text checks, no compiler) for the libiwinfo mt_wifi backend
# patch (package/network/utils/iwinfo/patches/200-mtwifi-backend.patch).
# Extracts the pinned libiwinfo tarball, applies 100-multi_radio then
# 200-mtwifi-backend and inspects the result.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
IW="$TOP/package/network/utils/iwinfo"
TARBALL="$TOP/dl/libiwinfo-2024.10.20~b94f066e.tar.zst"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad() { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

if [ ! -f "$TARBALL" ]; then
	echo "SKIP: $TARBALL absent (iwinfo backend patch not tested)"
	echo "RESULT: 0 passed, 0 failed"
	exit 0
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/iwinfo-backend.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

tar -C "$T" --zstd -xf "$TARBALL" || { bad "extract tarball"; echo "RESULT: $PASS passed, $FAIL failed"; exit 1; }
SRC="$(ls -d "$T"/libiwinfo-*/ 2>/dev/null | head -n1)"
[ -d "$SRC" ] || { bad "tarball has a libiwinfo-* directory"; echo "RESULT: $PASS passed, $FAIL failed"; exit 1; }
SRC="${SRC%/}"

P1="$IW/patches/100-multi_radio.patch"
P2="$IW/patches/200-mtwifi-backend.patch"
check "patch files exist" [ -f "$P1" ] && [ -f "$P2" ]

for p in "$P1" "$P2"; do
	n="$(basename "$p")"
	check "$n: dry-run applies" sh -c "cd '$SRC' && patch -p1 --dry-run < '$p' > '$T/dry.log' 2>&1"
	check "$n: real apply" sh -c "cd '$SRC' && patch -p1 < '$p' > '$T/apply.log' 2>&1"
	check "$n: no fuzz-failed hunks" sh -c "! grep -q 'FAILED\|malformed' '$T/apply.log'"
done
check "zero reject files" sh -c "[ -z \"\$(find '$SRC' -name '*.rej')\" ]"

C="$SRC/iwinfo_mtwifi.c"
check "iwinfo_mtwifi.c exists" [ -f "$C" ]
check "table size 0x5698" grep -q '^#define MTWIFI_TABLE_SIZE[[:space:]]*0x5698$' "$C"
check "entry size 40" grep -q '^#define MTWIFI_ENTRY_SIZE[[:space:]]*40$' "$C"
check "x28 table size 0x7938 not defined" sh -c "! grep -q '^#define.*0x7938' '$C'"
check "mac-table ioctl SIOCIWFIRSTPRIV + 0x1F" grep -q 'SIOCIWFIRSTPRIV + 0x1F' "$C"
check "GPL-2.0 line present" grep -q 'Licensed under GPL-2.0 like the rest of iwinfo' "$C"
check "Origin line present" grep -qF 'Origin: zlt-x28-openwrt (mralinp, commit 6a0e08a), adapted for D-Link DWR-2000M A3 (Mr-JoE1/openwrt-mt6890)' "$C"
check "hardware_name MT7915D" grep -qF '"MediaTek MT7915D (mt_wifi)"' "$C"

# backend order: mtwifi_ops must come before wext_ops in backends[]
L="$SRC/iwinfo_lib.c"
mt="$(awk '/^static const struct iwinfo_ops \*backends\[\]/{f=1} f&&/&mtwifi_ops/{print NR; exit}' "$L")"
wx="$(awk '/^static const struct iwinfo_ops \*backends\[\]/{f=1} f&&/&wext_ops/{print NR; exit}' "$L")"
check "backends[]: mtwifi_ops listed" [ -n "$mt" ]
check "backends[]: wext_ops listed" [ -n "$wx" ]
check "backends[]: mtwifi_ops before wext_ops" sh -c "[ -n '$mt' ] && [ -n '$wx' ] && [ '$mt' -lt '$wx' ]"
check "iwinfo.h declares mtwifi_ops" grep -q 'extern const struct iwinfo_ops mtwifi_ops;' "$SRC/include/iwinfo.h"

# every member wext_ops sets is also set by mtwifi_ops
members() { # <file> <ops-name>
	awk -v n="$2" '$0 ~ "^const struct iwinfo_ops " n " = \\{" {f=1; next} f&&/^};/{exit} f' "$1" |
		sed -n 's/^[[:space:]]*\.\([a-z_0-9]*\)[[:space:]]*=.*/\1/p' | sort
}
members "$SRC/iwinfo_wext.c" wext_ops > "$T/wext.m"
members "$C" mtwifi_ops > "$T/mtwifi.m"
check "wext_ops member list non-empty" [ -s "$T/wext.m" ]
check "mtwifi_ops member list non-empty" [ -s "$T/mtwifi.m" ]
comm -23 "$T/wext.m" "$T/mtwifi.m" > "$T/missing.m"
check "mtwifi_ops sets every member wext_ops sets" [ ! -s "$T/missing.m" ]
[ -s "$T/missing.m" ] && sed 's/^/  missing: /' "$T/missing.m"

# Makefile builds the object
check "Makefile adds iwinfo_mtwifi.o to lib objects" grep -q 'IWINFO_LIB_OBJ += iwinfo_mtwifi\.o' "$SRC/Makefile"
check "Makefile defines USE_MTWIFI" grep -q -- '-DUSE_MTWIFI' "$SRC/Makefile"

check "package Makefile builds BACKENDS with mtwifi" grep -q 'BACKENDS="nl80211 mtwifi"' "$IW/Makefile"

# ---- v3.2.2 #13b: channel/region tables shipped from the stock profile tables
D="$PKG/files/usr/share/mt6890-wifi"
check "no x28-wifi string left in iwinfo_mtwifi.c" sh -c "! grep -q 'x28-wifi' '$C'"
check "C reads mt6890-wifi/channels2" grep -q 'mt6890-wifi/channels2' "$C"
grep -o '"/usr/share/mt6890-wifi/[a-z0-9]*"' "$C" | tr -d '"' | sort -u > "$T/fopens"
check "C fopen()s at least channels5, channels2, regions" [ "$(wc -l < "$T/fopens")" -ge 3 ]
while read -r path; do
	f="$(basename "$path")"
	check "$f: shipped under files/usr/share/mt6890-wifi" [ -s "$D/$f" ]
	check "$f: installed by package Makefile" grep -q "INSTALL_DATA) ./files/usr/share/mt6890-wifi/$f \$(1)/usr/share/mt6890-wifi/" "$PKG/Makefile"
done < "$T/fopens"
r18="$(grep '^18 ' "$D/channels5")"
check "channels5 row 18 has 100 and 140" sh -c "echo ' $r18 ' | grep -q ' 100 ' && echo ' $r18 ' | grep -q ' 140 '"
check "channels5 row 18 has no 149" sh -c "! echo ' $r18 ' | grep -q ' 149 '"
check "channels5 row 18 has 16 channels" [ "$(echo "$r18" | wc -w)" -eq 17 ]
check "channels2 row 1 ends with 13" sh -c "grep '^1 ' '$D/channels2' | grep -q ' 13\$'"
check "regions: exactly one AE row" [ "$(grep -c '^AE ' "$D/regions")" -eq 1 ]
check "regions: AE row is 'AE 1 18'" grep -qx 'AE 1 18' "$D/regions"
check "C marks DFS channels restricted" grep -q 'e->restricted = ' "$C"

# cross-compile the patched backend with the target toolchain (warning-free)
TCDIR="$TOP/staging_dir/toolchain-aarch64_cortex-a55_gcc-13.3.0_musl"
GCC="$TCDIR/bin/aarch64-openwrt-linux-musl-gcc"
STG="$(ls -d "$TOP"/staging_dir/target-aarch64_cortex-a55_musl 2>/dev/null | head -n1)"
if [ -x "$GCC" ] && [ -d "$STG" ]; then
	(cd "$SRC" && STAGING_DIR="$STG" "$GCC" -Wall -std=gnu99 -D_GNU_SOURCE -DUSE_MTWIFI -I include -I "$STG/usr/include" \
		-c iwinfo_mtwifi.c -o "$T/iwinfo_mtwifi.o") > "$T/cc.log" 2>&1
	rc=$?
	check "cross-compile iwinfo_mtwifi.c: rc 0" [ "$rc" -eq 0 ]
	check "cross-compile iwinfo_mtwifi.c: zero warnings" sh -c "! grep -q 'warning:' '$T/cc.log'"
	[ "$rc" -eq 0 ] || sed 's/^/  cc: /' "$T/cc.log"
else
	echo "SKIP: aarch64 toolchain absent (cross-compile check not run)"
fi

echo "---"
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
