#!/bin/sh
# Host tests (v3.2.0 stage B): proto mtkmipc.sh follows the stock
# ql_mipc.sh proto_ql_mipc_setup dial sequence (stock lines 255-570).
# Driven through tests/mock-mipc_wan_cli; ubus/ip/uci are stubbed through
# the proto's MTKMIPC_UBUS / MTKMIPC_IP / PATH knobs. POSIX sh; no root.
#
# Standalone: OPENWRT_TOP=$PWD sh package/mt6890-mtkmipc/tests/proto-dial.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
PROTO="$PKG/files/lib/netifd/proto/mtkmipc.sh"

if [ -z "${PROTO_SHELL:-}" ]; then
	if command -v busybox >/dev/null 2>&1; then PROTO_SHELL="busybox ash"
	else PROTO_SHELL=bash; fi
fi

JSHN_SH="$TOP/staging_dir/host/share/libubox/jshn.sh"
NETIFD_SRC="$(ls -d "$TOP"/staging_dir/target-*/root-*/lib/netifd 2>/dev/null | head -n1)"
[ -f "$JSHN_SH" ] && [ -x "$TOP/staging_dir/host/bin/jshn" ] || { echo "missing host jshn"; exit 2; }
[ -f "$NETIFD_SRC/netifd-proto.sh" ] || { echo "missing netifd-proto.sh in staging"; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/mtkmipc-dial.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

mkdir -p "$T/root/lib/netifd/proto" "$T/bin" "$T/state"
sed "s|/usr/share/libubox/jshn.sh|$JSHN_SH|" "$NETIFD_SRC/netifd-proto.sh" \
	> "$T/root/lib/netifd/netifd-proto.sh"
cp "$NETIFD_SRC/utils.sh" "$T/root/lib/netifd/utils.sh"
cp "$PROTO" "$T/root/lib/netifd/proto/mtkmipc.sh"
cp "$HERE/mock-mipc_wan_cli" "$T/bin/mipc_wan_cli"
# ubus stub: netifd notify payloads -> MOCK_UBUS_LOG
cat > "$T/bin/ubus" <<'EOF'
#!/bin/sh
# `call service list`: procd service table (mtk_netagent present unless
# MOCK_UBUS_NETAGENT=0); anything else: record the last arg (notify payload)
if [ "$*" = "call service list" ]; then
	echo "service list" >> "${MOCK_UBUS_CALLS:-/dev/null}"
	[ "${MOCK_UBUS_NETAGENT:-1}" = 0 ] && { echo '{ "network": { } }'; exit 0; }
	echo '{ "mtk_netagent": { "instances": { "mtk_netagent": { "running": true } } } }'
	exit 0
fi
for a in "$@"; do last="$a"; done
echo "$last" >> "$MOCK_UBUS_LOG"
EOF
cat > "$T/bin/logger" <<'EOF'
#!/bin/sh
echo "$*" >> "${MOCK_LOGGER_LOG:-/dev/null}"
exit 0
EOF
chmod +x "$T/bin/mipc_wan_cli" "$T/bin/ubus" "$T/bin/logger"
# ip stub: `ip link show <if> up` prints a link line unless MOCK_IP_LINK=down
cat > "$T/bin/ip" <<'EOF'
#!/bin/sh
echo "$*" >> "${MOCK_IP_LOG:-/dev/null}"
if [ "$1 $2" = "link show" ]; then
	[ "${MOCK_IP_LINK:-up}" = down ] && exit 0
	echo "9: $3: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1500 qdisc fq_codel state UNKNOWN"
fi
exit 0
EOF
chmod +x "$T/bin/ip"
# uci stub: record every call (proto writes firewall mtu_fix)
cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
echo "$*" >> "${MOCK_PROTO_UCI_LOG:-/dev/null}"
exit 0
EOF
chmod +x "$T/bin/uci"

export PATH="$T/bin:$TOP/staging_dir/host/bin:$PATH"
export NETIFD_MAIN_DIR="$T/root/lib/netifd"
export MTKMIPC_LOCK="$T/mtkmipc.lock" MTKMIPC_STATEDIR="$T/state"
export MTKMIPC_IMEI_CACHE="$T/imei"
export MOCK_MIPC_LOG="$T/argv.log" MOCK_UBUS_LOG="$T/ubus.log"
export MOCK_LOGGER_LOG="$T/logger.log" MOCK_UBUS_CALLS="$T/ubus-calls.log"
export MOCK_IP_LOG="$T/ip.log" MOCK_PROTO_UCI_LOG="$T/uci.log"
export MTKMIPC_RETRY_SLEEP=0 MTKMIPC_MD_EXC_SLEEP=0
export MTKMIPC_CCCI_BOOT="$T/ccci_boot"
# pin the mock (run.sh exports its own MOCK_* before calling us)
export MOCK_MIPC_ACT=ok MOCK_MIPC_CID=3 MOCK_MIPC_SIM= MOCK_MIPC_PROV= \
	MOCK_MIPC_RADIO= MOCK_MIPC_HANG= MOCK_MIPC_ACT_DELAY=

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
before() { # before <file> <a> <b>: first line with a precedes first with b
	la="$(grep -nF -- "$2" "$1" | head -n 1 | cut -d: -f1)"
	lb="$(grep -nF -- "$3" "$1" | head -n 1 | cut -d: -f1)"
	[ -n "$la" ] && [ -n "$lb" ] && [ "$la" -lt "$lb" ]
}
reset() {
	: > "$MOCK_MIPC_LOG"; : > "$MOCK_UBUS_LOG"; : > "$MOCK_LOGGER_LOG"
	rm -f "$T"/state/*.state "$MTKMIPC_CCCI_BOOT" "$MTKMIPC_IMEI_CACHE"
	export MOCK_MIPC_IMEI= MOCK_UBUS_NETAGENT=
	: > "$MOCK_UBUS_CALLS"; : > "$MOCK_IP_LOG"; : > "$MOCK_PROTO_UCI_LOG"
	export MOCK_IP_LINK= MOCK_MIPC_ACT=ok MOCK_MIPC_ACT_FAILS=
	export MOCK_MIPC_ACT_DELAY= MTKMIPC_DIAL_TIMEOUT= MTKMIPC_CLI_TIMEOUT=
}
proto() { # proto <cmd> <iface> <json>: bounded run; sets rc
	( cd "$T/root/lib/netifd/proto" && \
	  timeout 60 $PROTO_SHELL ./mtkmipc.sh mtkmipc "$1" "$2" "$3" "" ) \
		> "$T/out" 2> "$T/err"
	rc=$?
}
CFG='{"apn":"du","auto_conf":0,"sim":1}'

echo "PROTO_SHELL=$PROTO_SHELL"

# --- B1. modem exception gate (stock ql_mipc.sh:273-290) ---
reset
echo "xxxx5" > "$MTKMIPC_CCCI_BOOT"
MTKMIPC_MD_EXC_TRIES=3 proto setup wan "$CFG"
check "B1 md exception: rc != 0" [ "$rc" -ne 0 ]
check "B1 md exception: MODEM_EXCEPTION notified" has "$MOCK_UBUS_LOG" "MODEM_EXCEPTION"
check "B1 md exception: restart blocked (action 4)" has "$MOCK_UBUS_LOG" '"action": 4'
check "B1 md exception: no modem call at all" [ ! -s "$MOCK_MIPC_LOG" ]
check "B1 md exception: retries logged (tries-1 sleeps)" \
	[ "$(grep -c 'modem exception, retry' "$MOCK_LOGGER_LOG")" -eq 2 ]
check "B1 md exception: no ifname line" hasnt "$T/out" "ifname"
reset
echo "xxxx4" > "$MTKMIPC_CCCI_BOOT"
proto setup wan "$CFG"
check "B1 md ready (xxxx4): rc 0" [ "$rc" -eq 0 ]
check "B1 md ready (xxxx4): no MODEM_EXCEPTION" hasnt "$MOCK_UBUS_LOG" "MODEM_EXCEPTION"
check "B1 md ready (xxxx4): dialed" has "$MOCK_MIPC_LOG" "--data_call_act"
proto teardown wan '{}'
reset
proto setup wan "$CFG"
check "B1 ccci boot file absent: rc 0 (skip)" [ "$rc" -eq 0 ]
check "B1 ccci boot file absent: dialed" has "$MOCK_MIPC_LOG" "--data_call_act"
proto teardown wan '{}'
# exception clears during the wait: second read is 4 -> proceeds
reset
echo "xxxx5" > "$MTKMIPC_CCCI_BOOT"
cat > "$T/bin/sleep" <<EOF
#!/bin/sh
echo "xxxx4" > "$MTKMIPC_CCCI_BOOT"
EOF
chmod +x "$T/bin/sleep"
proto setup wan "$CFG"
rm -f "$T/bin/sleep"
check "B1 md exception clears after one retry: rc 0" [ "$rc" -eq 0 ]
check "B1 md exception clears after one retry: one retry logged" \
	[ "$(grep -c 'modem exception, retry' "$MOCK_LOGGER_LOG")" -eq 1 ]
proto teardown wan '{}'

# --- B2. IMEI gate (stock ql_mipc.sh:364-372) ---
reset
proto setup wan "$CFG"
check "B2 imei from MD: rc 0" [ "$rc" -eq 0 ]
check "B2 imei from MD: --get_imei called" has "$MOCK_MIPC_LOG" "--get_imei"
check "B2 imei from MD: after --check_ia" before "$MOCK_MIPC_LOG" "--check_ia" "--get_imei"
check "B2 imei from MD: cached" [ "$(cat "$MTKMIPC_IMEI_CACHE" 2>/dev/null)" = 356789012345678 ]
proto teardown wan '{}'
: > "$MOCK_MIPC_LOG"
echo 351111111111111 > "$MTKMIPC_IMEI_CACHE"
proto setup wan "$CFG"
check "B2 imei cached: rc 0" [ "$rc" -eq 0 ]
check "B2 imei cached: no --get_imei" hasnt "$MOCK_MIPC_LOG" "--get_imei"
proto teardown wan '{}'
for v in none "x:No IMEI:-1"; do
	reset
	export MOCK_MIPC_IMEI="$v"
	proto setup wan "$CFG"
	check "B2 no imei ($v): rc != 0" [ "$rc" -ne 0 ]
	check "B2 no imei ($v): NO_IMEI notified" has "$MOCK_UBUS_LOG" "NO_IMEI"
	check "B2 no imei ($v): restart blocked" has "$MOCK_UBUS_LOG" '"action": 4'
	check "B2 no imei ($v): no data call" hasnt "$MOCK_MIPC_LOG" "--data_call_act"
	check "B2 no imei ($v): nothing cached" [ ! -s "$MTKMIPC_IMEI_CACHE" ]
done
reset

# --- B3. mtk_netagent gate (stock ql_mipc.sh:374-379) ---
# via the default ubus on PATH: service present -> dials
reset
proto setup wan "$CFG"
check "B3 netagent up: rc 0" [ "$rc" -eq 0 ]
check "B3 netagent up: service list queried" has "$MOCK_UBUS_CALLS" "service list"
check "B3 netagent up: dialed" has "$MOCK_MIPC_LOG" "--data_call_act"
proto teardown wan '{}'
reset
export MOCK_UBUS_NETAGENT=0
proto setup wan "$CFG"
check "B3 netagent missing: rc != 0" [ "$rc" -ne 0 ]
check "B3 netagent missing: logged wait" has "$MOCK_LOGGER_LOG" "waiting for mtk_netagent"
check "B3 netagent missing: NOT blocked (netifd retries)" hasnt "$MOCK_UBUS_LOG" '"action": 4'
check "B3 netagent missing: no error notified" hasnt "$MOCK_UBUS_LOG" '"action": 3'
check "B3 netagent missing: no data call" hasnt "$MOCK_MIPC_LOG" "--data_call_act"
check "B3 netagent missing: no SIM query yet (gate before SIM loop)" hasnt "$MOCK_MIPC_LOG" "--show_sim_status"
check "B3 netagent missing: after IMEI gate" has "$MOCK_MIPC_LOG" "--get_imei"
# MTKMIPC_UBUS knob: a dedicated stub replaces ubus for the gate only
reset
printf '#!/bin/sh\necho "$*" >> "%s"\necho "{ \\"mtk_netagent\\": {} }"\n' "$T/ubus-knob.log" > "$T/ubus-knob"
chmod +x "$T/ubus-knob"
: > "$T/ubus-knob.log"
export MOCK_UBUS_NETAGENT=0
MTKMIPC_UBUS="$T/ubus-knob" proto setup wan "$CFG"
check "B3 MTKMIPC_UBUS knob: rc 0" [ "$rc" -eq 0 ]
check "B3 MTKMIPC_UBUS knob: stub asked 'call service list'" has "$T/ubus-knob.log" "call service list"
proto teardown wan '{}'
reset

# --- B4. retry parity (stock ql_mipc.sh:434-456) + link check (478-485) ---
reset
export MOCK_MIPC_ACT=fail
proto setup wan '{"apn":"du","auto_conf":0,"retry":2}'
check "B4 fail: rc != 0" [ "$rc" -ne 0 ]
check "B4 fail: 2 dial attempts" [ "$(grep -cF -- '--data_call_act' "$MOCK_MIPC_LOG")" -eq 2 ]
check "B4 fail: --check_ia before each retry (1 + 2)" [ "$(grep -cF -- '--check_ia' "$MOCK_MIPC_LOG")" -eq 3 ]
check "B4 fail: --check_nw_status after each failure (1 + 2)" [ "$(grep -cF -- '--check_nw_status' "$MOCK_MIPC_LOG")" -eq 3 ]
check "B4 fail: re-check follows the 1st failed dial" \
	[ "$(sed -n '/--data_call_act/{n;p;q}' "$MOCK_MIPC_LOG" | cut -d' ' -f1)" = "--check_ia" ]
check "B4 fail: CONNECT_FAILED_RETRY_LATER" has "$MOCK_UBUS_LOG" "CONNECT_FAILED_RETRY_LATER"
# first try fails, second succeeds -> re-check sits between the two dials
reset
export MOCK_MIPC_ACT=ok MOCK_MIPC_ACT_FAILS="$T/act-fails"
echo 1 > "$MOCK_MIPC_ACT_FAILS"
proto setup wan '{"apn":"du","auto_conf":0,"retry":2}'
check "B4 fail-then-ok: rc 0" [ "$rc" -eq 0 ]
check "B4 fail-then-ok: 2 dial attempts" [ "$(grep -cF -- '--data_call_act' "$MOCK_MIPC_LOG")" -eq 2 ]
check "B4 fail-then-ok: act, check_ia, check_nw_status, act" \
	[ "$(grep -F -e '--data_call_act' -e '--check_ia' -e '--check_nw_status' "$MOCK_MIPC_LOG" | cut -d' ' -f1 | tail -n 4 | tr '\n' ' ')" = "--data_call_act --check_ia --check_nw_status --data_call_act " ]
proto teardown wan '{}'
export MOCK_MIPC_ACT_FAILS=
# link down after a successful dial
reset
export MOCK_IP_LINK=down
proto setup wan "$CFG"
check "B4 link down: rc != 0" [ "$rc" -ne 0 ]
check "B4 link down: ip link show <ifname> up asked" has "$MOCK_IP_LOG" "link show ccmni3 up"
check "B4 link down: cid deactivated" has "$MOCK_MIPC_LOG" "--data_call_deact | 3"
check "B4 link down: logged re-connect" has "$MOCK_LOGGER_LOG" "ccmni3 is down & re-connect"
check "B4 link down: NOT blocked" hasnt "$MOCK_UBUS_LOG" '"action": 4'
check "B4 link down: no interface update sent" hasnt "$MOCK_UBUS_LOG" '"ifname": "ccmni3"'
check "B4 link down: no state file" [ ! -f "$T/state/mtkmipc-wan.state" ]
check "B4 link down: no ifname line" hasnt "$T/out" "ifname"
reset
proto setup wan "$CFG"
check "B4 link up: rc 0" [ "$rc" -eq 0 ]
check "B4 link up: link checked" has "$MOCK_IP_LOG" "link show ccmni3 up"
check "B4 link up: no deact" hasnt "$MOCK_MIPC_LOG" "--data_call_deact | "
check "B4 link up: interface update sent" has "$MOCK_UBUS_LOG" '"ifname": "ccmni3"'
proto teardown wan '{}'
# MTKMIPC_IP knob
reset
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$T/ip-knob.log" > "$T/ip-knob"
chmod +x "$T/ip-knob"; : > "$T/ip-knob.log"
MTKMIPC_IP="$T/ip-knob" proto setup wan "$CFG"
check "B4 MTKMIPC_IP knob: used for the link check" has "$T/ip-knob.log" "link show ccmni3 up"
check "B4 MTKMIPC_IP knob: empty output => rc != 0" [ "$rc" -ne 0 ]
reset

# --- B5. routed-mode parity (stock ql_mipc.sh:547-550), mode 2 refused ---
reset
proto setup wan "$CFG"
check "B5 routed: rc 0" [ "$rc" -eq 0 ]
check "B5 routed: zone[0] mtu_fix=1" has "$MOCK_PROTO_UCI_LOG" "-q set firewall.@zone[0].mtu_fix=1"
check "B5 routed: zone[1] mtu_fix=1" has "$MOCK_PROTO_UCI_LOG" "-q set firewall.@zone[1].mtu_fix=1"
check "B5 routed: firewall committed" has "$MOCK_PROTO_UCI_LOG" "-q commit firewall"
check "B5 routed: commit after both sets" before "$MOCK_PROTO_UCI_LOG" "zone[1].mtu_fix" "commit firewall"
check "B5 routed: update sent before mtu_fix" has "$MOCK_UBUS_LOG" '"ifname": "ccmni3"'
proto teardown wan '{}'
reset
proto setup wan '{"apn":"du","auto_conf":0,"mode":2}'
check "B5 mode 2: rc != 0" [ "$rc" -ne 0 ]
check "B5 mode 2: BRIDGE_MODE_UNSUPPORTED" has "$MOCK_UBUS_LOG" "BRIDGE_MODE_UNSUPPORTED"
check "B5 mode 2: restart blocked" has "$MOCK_UBUS_LOG" '"action": 4'
check "B5 mode 2: no modem call (refused before dialing)" [ ! -s "$MOCK_MIPC_LOG" ]
check "B5 mode 2: no uci write" [ ! -s "$MOCK_PROTO_UCI_LOG" ]
reset
proto setup wan '{"apn":"du","auto_conf":0,"pincode":"1234","ql_conf":1}'
check "B5 pincode/ql_conf accepted: rc 0" [ "$rc" -eq 0 ]
proto teardown wan '{}'
( cd "$T/root/lib/netifd/proto" && $PROTO_SHELL ./mtkmipc.sh mtkmipc dump ) > "$T/out" 2>&1
check "B5 dump: pincode option" has "$T/out" '"pincode"'
check "B5 dump: ql_conf option" has "$T/out" '"ql_conf"'
reset

# --- B6. data_call_act dial budget (stock ql_mipc.sh:436 is unbounded) ---
# The CLI activates the PDN, then polls get_global_ipv6_addr every 2 s for
# the SLAAC address before printing its JSON (20-40 s on device); the
# generic 10 s watchdog killed it mid-poll. The dial call gets its own
# budget (MTKMIPC_DIAL_TIMEOUT, default 60), every other call keeps
# MTKMIPC_CLI_TIMEOUT.
check "B6: MTKMIPC_DIAL_TIMEOUT declared, default 60, env-overridable" \
	grep -qF 'MTKMIPC_DIAL_TIMEOUT="${MTKMIPC_DIAL_TIMEOUT:-60}"' "$PROTO"
check "B6: generic watchdog default stays 10 s" \
	grep -qF 'MTKMIPC_CLI_TIMEOUT="${MTKMIPC_CLI_TIMEOUT:-10}"' "$PROTO"
check "B6: dial site runs under the dial budget" \
	grep -qF 'out="$(MTKMIPC_CLI_TIMEOUT="$MTKMIPC_DIAL_TIMEOUT" mtkmipc_cli_locked --data_call_act "$cmd_args")"' "$PROTO"
check "B6: budget override only on the data_call_act call" \
	[ "$(grep -c 'MTKMIPC_CLI_TIMEOUT=.*mtkmipc_cli_locked' "$PROTO")" -eq 1 ]
fw="$(sed -n 's/.*flock -w \([0-9]\{1,\}\) .*/\1/p' "$PROTO" | head -n 1)"
db="$(sed -n 's/.*MTKMIPC_DIAL_TIMEOUT:-\([0-9]\{1,\}\)}.*/\1/p' "$PROTO" | head -n 1)"
check "B6: flock -w $fw >= dial budget $db (lock hold time grows)" \
	sh -c '[ -n "$1" ] && [ -n "$2" ] && [ "$1" -ge "$2" ]' x "$fw" "$db"
# slow dial (12 s): must succeed under the 60 s dial budget
reset
export MOCK_MIPC_ACT_DELAY=12
proto setup wan "$CFG"
check "B6 slow dial (12 s): rc 0" [ "$rc" -eq 0 ]
check "B6 slow dial (12 s): dialed once (no spurious retry)" \
	[ "$(grep -cF -- '--data_call_act' "$MOCK_MIPC_LOG")" -eq 1 ]
check "B6 slow dial (12 s): ifname line" has "$T/out" "ifname ccmni3"
check "B6 slow dial (12 s): interface up" has "$MOCK_UBUS_LOG" '"ifname": "ccmni3"'
check "B6 slow dial (12 s): no watchdog kill logged" hasnt "$MOCK_LOGGER_LOG" "timed out"
proto teardown wan '{}'
export MOCK_MIPC_ACT_DELAY=
# dial budget is env-overridable: 4 s kills the 12 s dial
reset
export MOCK_MIPC_ACT_DELAY=12 MTKMIPC_DIAL_TIMEOUT=4
proto setup wan '{"apn":"du","auto_conf":0,"retry":1}'
check "B6 dial budget=4: rc != 0" [ "$rc" -ne 0 ]
check "B6 dial budget=4: dial killed at 4 s" has "$MOCK_LOGGER_LOG" "timed out after 4s"
check "B6 dial budget=4: one attempt (retry=1)" \
	[ "$(grep -cF -- '--data_call_act' "$MOCK_MIPC_LOG")" -eq 1 ]
check "B6 dial budget=4: CONNECT_FAILED_RETRY_LATER" has "$MOCK_UBUS_LOG" "CONNECT_FAILED_RETRY_LATER"
export MOCK_MIPC_ACT_DELAY=
# a NON-dial call keeps the short budget: hang the first CLI call
# (--nw_radio_state_get); MTKMIPC_CLI_TIMEOUT=3 must bound it even though
# the dial budget is 60
reset
export MOCK_MIPC_HANG=1 MTKMIPC_CLI_TIMEOUT=3
proto setup wan "$CFG"
check "B6 hang non-dial: rc != 0 (radio check failed)" [ "$rc" -ne 0 ]
check "B6 hang non-dial: killed at the short budget (3 s)" \
	has "$MOCK_LOGGER_LOG" "timed out after 3s"
check "B6 hang non-dial: never the dial budget" hasnt "$MOCK_LOGGER_LOG" "timed out after 60s"
check "B6 hang non-dial: CFUN_IS_OFF" has "$MOCK_UBUS_LOG" "CFUN_IS_OFF"
check "B6 hang non-dial: no data call" hasnt "$MOCK_MIPC_LOG" "--data_call_act"
export MOCK_MIPC_HANG=
reset

# --- B7. UCI rat_mode (v3.2.1 G5; stock encoding, sbin/firstboot:72-73) ---
# rat_mode unset: no RAT call at all
reset
export MOCK_MIPC_RAT=21
proto setup wan "$CFG"
check "B7 unset: rc 0" [ "$rc" -eq 0 ]
check "B7 unset: no --nw_get_rat" hasnt "$MOCK_MIPC_LOG" "--nw_get_rat"
check "B7 unset: no --nw_set_rat" hasnt "$MOCK_MIPC_LOG" "--nw_set_rat"
proto teardown wan '{}'
# rat_mode=15, modem on 21: one set 15, before the dial
reset
export MOCK_MIPC_RAT=21
proto setup wan '{"apn":"du","auto_conf":0,"sim":1,"rat_mode":15}'
check "B7 15 vs 21: rc 0" [ "$rc" -eq 0 ]
check "B7 15 vs 21: exactly one --nw_set_rat | 15" \
	[ "$(grep -cF -- '--nw_set_rat | 15' "$MOCK_MIPC_LOG")" -eq 1 ]
check "B7 15 vs 21: only one set call" [ "$(grep -cF -- '--nw_set_rat' "$MOCK_MIPC_LOG")" -eq 1 ]
check "B7 15 vs 21: set before --data_call_act" before "$MOCK_MIPC_LOG" "--nw_set_rat" "--data_call_act"
check "B7 15 vs 21: read before set" before "$MOCK_MIPC_LOG" "--nw_get_rat" "--nw_set_rat"
check "B7 15 vs 21: logged" has "$MOCK_LOGGER_LOG" "-> rat_mode 15"
proto teardown wan '{}'
# rat_mode=15, modem already on 15: no set
reset
export MOCK_MIPC_RAT=15
proto setup wan '{"apn":"du","auto_conf":0,"sim":1,"rat_mode":15}'
check "B7 15 vs 15: rc 0" [ "$rc" -eq 0 ]
check "B7 15 vs 15: read" has "$MOCK_MIPC_LOG" "--nw_get_rat | 0"
check "B7 15 vs 15: no --nw_set_rat" hasnt "$MOCK_MIPC_LOG" "--nw_set_rat"
proto teardown wan '{}'
# text form of the wanted mode: no set; different text: set
reset
export MOCK_MIPC_RAT=3/4/5G
proto setup wan '{"apn":"du","auto_conf":0,"sim":1,"rat_mode":21}'
check "B7 21 vs 3/4/5G: no --nw_set_rat" hasnt "$MOCK_MIPC_LOG" "--nw_set_rat"
proto teardown wan '{}'
reset
export MOCK_MIPC_RAT=3/4/5G
proto setup wan '{"apn":"du","auto_conf":0,"sim":1,"rat_mode":19}'
check "B7 19 vs 3/4/5G: one --nw_set_rat | 19" \
	[ "$(grep -cF -- '--nw_set_rat | 19' "$MOCK_MIPC_LOG")" -eq 1 ]
proto teardown wan '{}'
# invalid rat_mode: ignored, no RAT call, still dials
reset
proto setup wan '{"apn":"du","auto_conf":0,"sim":1,"rat_mode":7}'
check "B7 invalid 7: rc 0" [ "$rc" -eq 0 ]
check "B7 invalid 7: no RAT call" hasnt "$MOCK_MIPC_LOG" "--nw_"'get_rat'
check "B7 invalid 7: no --nw_set_rat" hasnt "$MOCK_MIPC_LOG" "--nw_set_rat"
check "B7 invalid 7: logged" has "$MOCK_LOGGER_LOG" "invalid rat_mode"
proto teardown wan '{}'
export MOCK_MIPC_RAT=
check "B7: rat_mode option declared" grep -qF 'proto_config_add_int rat_mode' "$PROTO"
reset

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
