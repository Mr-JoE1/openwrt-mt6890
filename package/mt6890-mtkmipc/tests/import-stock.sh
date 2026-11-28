#!/bin/sh
# Host test (v3.2.0 A1/A2): ../scripts/import-stock.sh --phase vendor ships
# the stock daemons the MIPC data path needs (mtk_netagent, atci_service,
# thermal_core), libstdc++ (real file + stock SONAME symlink) and the stock
# /etc payload (default_apn.json, /etc/thermal/*.conf). Runs the real
# import script against a synthetic stock rootfs in a scratch dir; nothing
# in package/vendor/ or build/ is touched. Host-only (import-stock.sh is a
# bash build-host script, not shipped).
#
# Standalone: sh package/mt6890-mtkmipc/tests/import-stock.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
IMPORT="${IMPORT_STOCK:-$TOP/../scripts/import-stock.sh}"

[ -f "$IMPORT" ] || { echo "missing $IMPORT"; exit 2; }
command -v bash >/dev/null 2>&1 || { echo "missing host bash"; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-import.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }

# synthetic stock rootfs (layout as in build/stock-root)
R="$T/rootfs" V="$T/vendor" PINS="$T/pins.sha256"
mkdir -p "$R/usr/bin" "$R/usr/lib" "$R/etc/init.d" "$R/etc/thermal" \
	"$R/etc/conf" "$R/usr/share/doc"
for b in mipc_wan_cli ccci_mdinit mtk_netagent atci_service thermal_core; do
	printf '#!/bin/sh\necho %s\n' "$b" > "$R/usr/bin/$b"; chmod 755 "$R/usr/bin/$b"
done
printf 'stock init\n' > "$R/etc/init.d/mtk_netagent"
printf 'ELF-ish libstdc++ payload\n' > "$R/usr/lib/libstdc++.so.6.0.24"
chmod 755 "$R/usr/lib/libstdc++.so.6.0.24"
ln -s libstdc++.so.6.0.24 "$R/usr/lib/libstdc++.so.6"
printf 'import gdb\n' > "$R/usr/lib/libstdc++.so.6.0.24-gdb.py"
printf '{"apn":[]}\n' > "$R/etc/default_apn.json"; chmod 755 "$R/etc/default_apn.json"
printf 'decoy\n' > "$R/usr/share/doc/default_apn.json"
for c in thermal.conf disable_thermal.conf disable_thermal_temp.conf disable_throttling.conf; do
	printf '%s\n' "$c" > "$R/etc/thermal/$c"
done
printf 'hidden\n' > "$R/etc/thermal/.current_tp"
for p in vendor-modem-stack vendor-mtwifi-fw vendor-compat-libs; do
	mkdir -p "$V/$p"; : > "$V/$p/Makefile"
done

imp() { bash "$IMPORT" -p vendor -s "$R" -V "$V" -m "$PINS" "$@" > "$T/out" 2>&1; }

F="$V/vendor-modem-stack/files"

# --- I1. first import (pins written) ---
imp; rc=$?
check "import: rc 0" [ "$rc" -eq 0 ]
[ "$rc" -eq 0 ] || sed 's/^/  | /' "$T/out"
for b in mtk_netagent atci_service thermal_core; do
	check "A1: usr/bin/$b shipped (stock rc.d)" [ -x "$F/usr/bin/$b" ]
done
check "A1: libstdc++.so.6.0.24 real file shipped" \
	eval "[ -f '$F/usr/lib/libstdc++.so.6.0.24' ] && [ ! -L '$F/usr/lib/libstdc++.so.6.0.24' ]"
check "A1: libstdc++.so.6 is a symlink" [ -L "$F/usr/lib/libstdc++.so.6" ]
check "A1: libstdc++.so.6 -> libstdc++.so.6.0.24 (stock target)" \
	[ "$(readlink "$F/usr/lib/libstdc++.so.6" 2>/dev/null)" = "libstdc++.so.6.0.24" ]
check "A1: libstdc++ real file byte-identical" \
	cmp -s "$R/usr/lib/libstdc++.so.6.0.24" "$F/usr/lib/libstdc++.so.6.0.24"
check "A1: libstdc++ gdb pretty-printer not shipped" [ ! -e "$F/usr/lib/libstdc++.so.6.0.24-gdb.py" ]
check "A1: symlink pinned as link:<target>" \
	has "$PINS" "link:libstdc++.so.6.0.24 777 vendor-modem-stack usr/lib/libstdc++.so.6 usr/lib/libstdc++.so.6"
check "A1: stock init.d never imported" [ ! -e "$F/etc/init.d" ]
check "A1: SHA256SUMS lists real lib" has "$F/SHA256SUMS" "usr/lib/libstdc++.so.6.0.24"

# --- I1b. stock /etc payload (v3.2.0 A2) ---
check "A2: etc/default_apn.json shipped" cmp -s "$R/etc/default_apn.json" "$F/etc/default_apn.json"
check "A2: default_apn.json mode kept (stock 755)" [ "$(stat -c %a "$F/etc/default_apn.json" 2>/dev/null)" = 755 ]
check "A2: decoy default_apn.json outside etc/ not imported" \
	[ "$(grep -c 'default_apn.json' "$PINS")" -eq 1 ]
for c in thermal.conf disable_thermal.conf disable_thermal_temp.conf disable_throttling.conf; do
	check "A2: etc/thermal/$c shipped" cmp -s "$R/etc/thermal/$c" "$F/etc/thermal/$c"
done
check "A2: thermal runtime state (.current_tp) not shipped" [ ! -e "$F/etc/thermal/.current_tp" ]
check "A2: etc/conf untouched by etc kind" [ ! -e "$F/etc/conf/default_apn.json" ]

# --- I2. re-run against pins: verified, idempotent ---
imp; rc=$?
check "re-run: rc 0 (pins match)" [ "$rc" -eq 0 ]
check "re-run: reports pins match" has "$T/out" "match pins"
check "re-run: symlink still a symlink" [ -L "$F/usr/lib/libstdc++.so.6" ]

# --- I3. retargeted symlink = changed source -> refused ---
ln -sf libstdc++.so.6.0.24-gdb.py "$R/usr/lib/libstdc++.so.6"
imp; rc=$?
check "retarget: refused (rc != 0)" [ "$rc" -ne 0 ]
ln -sf libstdc++.so.6.0.24 "$R/usr/lib/libstdc++.so.6"

# --- I4. dangling / absolute symlinks refused ---
ln -s /usr/lib/libstdc++.so.6.0.24 "$R/usr/lib/libstdc++.so.6.abs"
imp --repin; rc=$?
check "absolute symlink: refused (rc != 0)" [ "$rc" -ne 0 ]
check "absolute symlink: reason logged" has "$T/out" "REFUSED"
rm -f "$R/usr/lib/libstdc++.so.6.abs"
imp --repin; rc=$?
check "repin after cleanup: rc 0" [ "$rc" -eq 0 ]

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
