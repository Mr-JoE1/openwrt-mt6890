#!/bin/sh
# Regression test (v3.2.2 H2): the mt6890-wifi init script no longer brings
# Wi-Fi up (netifd owns it; the v3.1.1 bare-up retry loop raced the netifd
# handler on the single MT7915D card). start_service is a logging no-op,
# stop_service runs `/sbin/wifi down`. POSIX sh; no root, no network.
#
# Stub: logger (records). stop_service calls the absolute /sbin/wifi, so it
# is checked textually, not executed.
#
# Standalone: sh package/mt6890-mtkwifi/tests/wifi-boot.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
INIT="$TOP/target/linux/mt6890/base-files/etc/init.d/mt6890-wifi"
SH="${DRV_SHELL:-sh}"

[ -f "$INIT" ] || { echo "missing $INIT"; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-wifiboot.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM
mkdir -p "$T/bin"

cat > "$T/bin/logger" <<'EOF'
#!/bin/sh
echo "$*" >> "$MOCK_LOGGER_LOG"
exit 0
EOF
chmod +x "$T/bin/logger"
export MOCK_LOGGER_LOG="$T/logger.log"
: > "$MOCK_LOGGER_LOG"

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

# --- static content ---
check "wifi boot: sh -n clean" $SH -n "$INIT"
check "wifi boot: no 'wifi up' anywhere in the file" eval "! grep -q 'wifi up' '$INIT'"
check "wifi boot: no bare-up retry loop (no while/sleep)" eval "! grep -v '^[[:space:]]*#' '$INIT' | grep -qE 'while|sleep'"
check "wifi boot: no procd one-shot left" eval "! grep -v '^[[:space:]]*#' '$INIT' | grep -qE 'procd_|USE_PROCD|WIFI_UP_SH'"
check "wifi boot: stock network init cited (lines 33/46)" eval "grep -q 'lines 33/46' '$INIT'"
check "wifi boot: stop_service runs /sbin/wifi down" eval "grep -qF '/sbin/wifi down' '$INIT'"

# --- start_service: no-op that logs ---
PATH="$T/bin:$PATH" $SH -c ". '$INIT'; start_service" > "$T/out" 2> "$T/err"
rc=$?
check "start_service: rc 0" [ "$rc" -eq 0 ]
check "start_service: logged 'netifd owns Wi-Fi bring-up (v3.2.2)'" grep -qF "netifd owns Wi-Fi bring-up (v3.2.2)" "$MOCK_LOGGER_LOG"
check "start_service: one log line only" [ "$(grep -c . "$MOCK_LOGGER_LOG")" -eq 1 ]
check "start_service: no output/stderr" eval "[ ! -s '$T/out' ] && [ ! -s '$T/err' ]"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
