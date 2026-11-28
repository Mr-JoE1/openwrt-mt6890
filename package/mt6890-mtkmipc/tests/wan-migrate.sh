#!/bin/sh
# Host test (v3.2.0 C2): files/etc/uci-defaults/95-mt6890-wan-proto against
# network configs carried over by sysupgrade. v3.1.1's apn-wan-setup.sh left
# network.wan as proto 'none' + device ccmniN + dns list; v3.2.0 needs it back
# on proto mtkmipc (the proto owns the bearer, ifname and DNS). Also checks
# board.d/02_network declares wan proto mtkmipc + auto_conf 1.
#
# No host uci exists, so a uci stub keeps the config as flat `uci show`
# lines in $UCI_STATE (get/set/delete/commit/show; -q accepted).
# POSIX sh; no root, no network.
#
# Standalone: sh package/mt6890-mtkmipc/tests/wan-migrate.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
UD="$PKG/files/etc/uci-defaults/95-mt6890-wan-proto"
BOARD="$TOP/target/linux/mt6890/base-files/etc/board.d/02_network"
SH="${PROTO_SHELL:-sh}"

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-wanmig.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM
mkdir -p "$T/bin"
cat > "$T/bin/uci" <<'EOT'
#!/bin/sh
# flat-file uci stub: lines "<key>=<value>" (value as uci show prints it)
st="$UCI_STATE"
[ "${1:-}" = -q ] && shift
echo "$*" >> "$UCI_LOG"
op="$1"; shift
case "$op" in
get)
	v="$(grep -F "$1=" "$st" | while IFS= read -r l; do
		[ "${l%%=*}" = "$1" ] && { printf '%s\n' "${l#*=}"; break; }; done)"
	[ -n "$v" ] || exit 1
	printf '%s\n' "$v" | sed "s/^'//; s/'\$//; s/' '/ /g" ;;
set)
	k="${1%%=*}"; v="${1#*=}"
	grep -vF "$k=" "$st" > "$st.n"; grep -F "$k=" "$st" | while IFS= read -r l; do
		[ "${l%%=*}" = "$k" ] || printf '%s\n' "$l"; done >> "$st.n"
	case "$k" in *.*.*) v="'$v'" ;; esac
	printf '%s=%s\n' "$k" "$v" >> "$st.n"; mv "$st.n" "$st" ;;
delete)
	grep -vF "$1=" "$st" > "$st.n"; grep -F "$1=" "$st" | while IFS= read -r l; do
		[ "${l%%=*}" = "$1" ] || printf '%s\n' "$l"; done >> "$st.n"
	mv "$st.n" "$st" ;;
commit) echo "commit $*" >> "$UCI_COMMITS" ;;
show) grep "^$1" "$st" ;;
*) exit 1 ;;
esac
exit 0
EOT
cat > "$T/bin/logger" <<'EOT'
#!/bin/sh
echo "$*" >> "$MOCK_LOGGER_LOG"
exit 0
EOT
chmod +x "$T/bin/uci" "$T/bin/logger"
export UCI_STATE="$T/state" UCI_LOG="$T/uci.log" UCI_COMMITS="$T/commits"
export MOCK_LOGGER_LOG="$T/logger.log"

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }

# v3.1.1-shaped config: what apn-wan-setup.sh uci_wan() wrote on the device
V311="network.loopback=interface
network.loopback.device='lo'
network.loopback.proto='static'
network.lan=interface
network.lan.proto='static'
network.lan.ipaddr='192.168.1.1'
network.wan=interface
network.wan.proto='none'
network.wan.device='ccmni1'
network.wan.dns='192.0.2.53' '198.51.100.53'"

fixture() { # fixture <flat config>
	printf '%s\n' "$1" > "$UCI_STATE"
	: > "$UCI_LOG"; : > "$UCI_COMMITS"; : > "$MOCK_LOGGER_LOG"
}
run_ud() {
	( PATH="$T/bin:$PATH" $SH "$UD" ) > "$T/out" 2>&1
	rc=$?
}
val() { PATH="$T/bin:$PATH" uci -q get "$1"; }

check "ud: script exists" [ -f "$UD" ]
check "ud: parses" $SH -n "$UD"
check "board.d: wan proto mtkmipc" has "$BOARD" 'ucidef_set_interface "wan" protocol "mtkmipc"'
check "board.d: wan auto_conf 1" eval "grep -q 'ucidef_set_interface \"wan\" protocol \"mtkmipc\".*auto_conf \"1\"' '$BOARD'"
check "Makefile: installs 95-mt6890-wan-proto" \
	has "$PKG/Makefile" './files/etc/uci-defaults/95-mt6890-wan-proto $(1)/etc/uci-defaults/'

# --- M1. v3.1.1 proto none + ccmni1 -> mtkmipc ---
fixture "$V311"
run_ud
check "v3.1.1: rc 0" [ "$rc" -eq 0 ]
check "v3.1.1: proto back to mtkmipc" [ "$(val network.wan.proto)" = mtkmipc ]
check "v3.1.1: device removed" [ -z "$(val network.wan.device)" ]
check "v3.1.1: dns removed (proto supplies DNS)" [ -z "$(val network.wan.dns)" ]
check "v3.1.1: auto_conf 1 (unset before)" [ "$(val network.wan.auto_conf)" = 1 ]
check "v3.1.1: committed network" has "$UCI_COMMITS" "commit network"
check "v3.1.1: lan untouched" [ "$(val network.lan.ipaddr)" = 192.168.1.1 ]
check "v3.1.1: logged migration" has "$MOCK_LOGGER_LOG" "ccmni1"
# idempotent: second run changes nothing
cp "$UCI_STATE" "$T/after1"; : > "$UCI_COMMITS"
run_ud
check "v3.1.1 rerun: rc 0" [ "$rc" -eq 0 ]
check "v3.1.1 rerun: config unchanged" cmp -s "$UCI_STATE" "$T/after1"
check "v3.1.1 rerun: no commit" [ ! -s "$UCI_COMMITS" ]

# --- M2. user auto_conf=0 kept on migration ---
fixture "$V311
network.wan.auto_conf='0'"
run_ud
check "auto_conf 0: proto mtkmipc" [ "$(val network.wan.proto)" = mtkmipc ]
check "auto_conf 0: kept 0" [ "$(val network.wan.auto_conf)" = 0 ]

# --- M3. proto none on a non-ccmni device (user's own wan): untouched ---
fixture "network.wan=interface
network.wan.proto='none'
network.wan.device='eth1'
network.wan.dns='1.1.1.1'"
cp "$UCI_STATE" "$T/before"
run_ud
check "eth1 none: rc 0" [ "$rc" -eq 0 ]
check "eth1 none: config unchanged" cmp -s "$UCI_STATE" "$T/before"
check "eth1 none: no commit" [ ! -s "$UCI_COMMITS" ]

# --- M4. other protos on wan (dhcp, ql_mipc, configured mtkmipc): untouched ---
for p in dhcp ql_mipc mtkmipc; do
	fixture "network.wan=interface
network.wan.proto='$p'
network.wan.device='ccmni1'
network.wan.apn='du'
network.wan.auto_conf='1'"
	cp "$UCI_STATE" "$T/before"
	run_ud
	check "proto $p: rc 0" [ "$rc" -eq 0 ]
	check "proto $p: config unchanged" cmp -s "$UCI_STATE" "$T/before"
done

# --- M5. fresh image: no network.wan -> created proto mtkmipc, auto_conf 1 ---
fixture "network.lan=interface
network.lan.proto='static'"
run_ud
check "no wan: rc 0" [ "$rc" -eq 0 ]
check "no wan: interface created" [ "$(val network.wan)" = interface ]
check "no wan: proto mtkmipc" [ "$(val network.wan.proto)" = mtkmipc ]
check "no wan: auto_conf 1" [ "$(val network.wan.auto_conf)" = 1 ]
check "no wan: no device" [ -z "$(val network.wan.device)" ]
check "no wan: committed" has "$UCI_COMMITS" "commit network"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
