#!/bin/sh
# Host tests for the mtkmipc netifd proto. POSIX sh; no root, no network.
#
# The proto itself is run the way netifd runs it:
#   <proto.sh> mtkmipc setup|teardown <interface> '<config json>' '<ifname>'
# from inside lib/netifd/proto/ of a scratch root, using the real
# netifd-proto.sh/utils.sh from the staging dir and the host jshn.
# PROTO_SHELL: shell to run the proto with (jshn.sh needs ash/bash, not dash).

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

T="$(mktemp -d "${TMPDIR:-/tmp}/mtkmipc-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

# scratch root
mkdir -p "$T/root/lib/netifd/proto" "$T/bin" "$T/state"
sed "s|/usr/share/libubox/jshn.sh|$JSHN_SH|" "$NETIFD_SRC/netifd-proto.sh" \
	> "$T/root/lib/netifd/netifd-proto.sh"
cp "$NETIFD_SRC/utils.sh" "$T/root/lib/netifd/utils.sh"
cp "$PROTO" "$T/root/lib/netifd/proto/mtkmipc.sh"
cp "$HERE/mock-mipc_wan_cli" "$T/bin/mipc_wan_cli"
chmod +x "$T/bin/mipc_wan_cli"
# ubus stub: record notify_proto payloads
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
printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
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
chmod +x "$T/bin/ubus" "$T/bin/logger"

export PATH="$T/bin:$TOP/staging_dir/host/bin:$PATH"
export NETIFD_MAIN_DIR="$T/root/lib/netifd"
export MTKMIPC_LOCK="$T/mtkmipc.lock" MTKMIPC_STATEDIR="$T/state"
export MTKMIPC_IMEI_CACHE="$T/imei"
export MOCK_MIPC_LOG="$T/argv.log" MOCK_UBUS_LOG="$T/ubus.log"
export MTKMIPC_RETRY_SLEEP=0

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { # check <desc> <cmd...>
	d="$1"; shift
	if "$@"; then ok "$d"; else bad "$d"; fi
}
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }

proto() { # proto <cmd> <iface> <json> -> stdout in $T/out
	( cd "$T/root/lib/netifd/proto" && \
	  $PROTO_SHELL ./mtkmipc.sh mtkmipc "$1" "$2" "$3" "" ) > "$T/out" 2> "$T/err"
}
reset() { : > "$MOCK_MIPC_LOG"; : > "$MOCK_UBUS_LOG"; }

echo "PROTO_SHELL=$PROTO_SHELL"

# --- dump (netifd probes the handler) ---
( cd "$T/root/lib/netifd/proto" && $PROTO_SHELL ./mtkmipc.sh mtkmipc dump ) > "$T/out" 2>"$T/err"
check "dump: name mtkmipc" has "$T/out" '"name": "mtkmipc"'
check "dump: pdn option" has "$T/out" '"pdn"'
check "dump: vlan option (stock)" has "$T/out" '"vlan"'
check "dump: sim option" has "$T/out" '"sim"'

# --- 1. setup, primary PDN ---
reset
export MOCK_MIPC_ACT=ok MOCK_MIPC_CID=3
proto setup wan '{"apn":"du","plmn":"42403","auto_conf":0,"sim":1,"metric":10}'
rc=$?
check "setup: rc 0" [ "$rc" -eq 0 ]
check "setup: prints ifname line" has "$T/out" "ifname ccmni3"
check "setup: prints metric" has "$T/out" "metric 10"
check "setup: prints dns" has "$T/out" "dns 94.200.200.200 94.200.200.201 2001:db8::53"
check "setup: radio check argv" has "$MOCK_MIPC_LOG" "--nw_radio_state_get | 0"
check "setup: check_ia argv" has "$MOCK_MIPC_LOG" "--check_ia | du | 0 | 3 | 3 |  |  | 0 | 0xfffdffff"
check "setup: primary deact_apn argv" has "$MOCK_MIPC_LOG" "--data_call_deact_apn | du"
act="$(grep -F -- '--data_call_act' "$MOCK_MIPC_LOG")"
check "setup: data_call_act single JSON arg" \
	[ "$act" = '--data_call_act | { "apn": "du", "ip_type": 3, "roaming_type": 3, "auth_type": 0, "username": "", "password": "", "bearer_bitmask": "0xfffdffff", "mtu": 1500, "mode": 1 }' ]
check "setup: no apn provisioning when auto_conf=0" hasnt "$MOCK_MIPC_LOG" "--apn_provision_by_sim"
check "setup: state file" [ -f "$T/state/mtkmipc-wan.state" ]
check "setup: state cid=3" has "$T/state/mtkmipc-wan.state" "cid=3"
check "setup: state pdn=0" has "$T/state/mtkmipc-wan.state" "pdn=0"
check "setup: notify ifname" has "$MOCK_UBUS_LOG" '"ifname": "ccmni3"'
check "setup: notify ipv4" has "$MOCK_UBUS_LOG" '"ipaddr": "10.20.30.40"'
check "setup: notify data.cid" has "$MOCK_UBUS_LOG" '"cid": "3"'

# --- 2. status ---
( cd "$T/root/lib/netifd/proto" && $PROTO_SHELL ./mtkmipc.sh mtkmipc status wan ) > "$T/out" 2>&1
check "status: cid" has "$T/out" "cid 3"
check "status: ifname" has "$T/out" "ifname ccmni3"
check "status: state up" has "$T/out" "state up"

# --- 3. vlan -> pdn alias (second interface, secondary PDN) ---
reset
export MOCK_MIPC_CID=5
proto setup wan2 '{"apn":"uenms","iaapn":"etisalat.ae","vlan":2,"auto_conf":1}'
check "alias: rc 0" [ $? -eq 0 ]
check "alias: state pdn=2 from vlan" has "$T/state/mtkmipc-wan2.state" "pdn=2"
check "alias: secondary skips deact_apn" hasnt "$MOCK_MIPC_LOG" "--data_call_deact_apn"
check "alias: secondary forces auto_conf=0" hasnt "$MOCK_MIPC_LOG" "--apn_provision_by_sim"
check "alias: iaapn used for check_ia" has "$MOCK_MIPC_LOG" "--check_ia | etisalat.ae |"
check "alias: ifname ccmni5" has "$T/out" "ifname ccmni5"
reset
proto setup wan3 '{"apn":"x","vlan":2,"pdn":1}'
check "alias: pdn wins over vlan" has "$T/state/mtkmipc-wan3.state" "pdn=1"
proto teardown wan3 '{}'

# --- 4. teardown releases only the saved CID ---
reset
proto teardown wan '{"apn":"du"}'
check "teardown: rc 0" [ $? -eq 0 ]
check "teardown: deact argv = saved cid" [ "$(cat "$MOCK_MIPC_LOG")" = "--data_call_deact | 3" ]
check "teardown: state removed" [ ! -f "$T/state/mtkmipc-wan.state" ]
check "teardown: wan2 state untouched" has "$T/state/mtkmipc-wan2.state" "cid=5"
check "teardown: link-down notify" has "$MOCK_UBUS_LOG" '"link-up": false'
reset
proto teardown wan '{}'
check "teardown again: no mipc call" [ ! -s "$MOCK_MIPC_LOG" ]
( cd "$T/root/lib/netifd/proto" && $PROTO_SHELL ./mtkmipc.sh mtkmipc status wan ) > "$T/out" 2>&1
check "status after teardown: down" has "$T/out" "state down"
reset
proto teardown wan2 '{}'
check "teardown wan2: deact cid 5" [ "$(cat "$MOCK_MIPC_LOG")" = "--data_call_deact | 5" ]

# --- 5. failure case ---
reset
export MOCK_MIPC_ACT=fail
proto setup wan '{"apn":"du","auto_conf":0,"retry":2}'
rc=$?
check "fail: rc != 0" [ "$rc" -ne 0 ]
check "fail: retried retry=2 times" [ "$(grep -cF -- '--data_call_act' "$MOCK_MIPC_LOG")" -eq 2 ]
check "fail: no ifname line" hasnt "$T/out" "ifname"
check "fail: no state file" [ ! -f "$T/state/mtkmipc-wan.state" ]
check "fail: error notified" has "$MOCK_UBUS_LOG" "CONNECT_FAILED_RETRY_LATER"
export MOCK_MIPC_ACT=ok

# --- 6. SIM not ready / invalid sim ---
reset
MOCK_MIPC_SIM=MIPC_SIM_STATUS_SIM_PIN proto setup wan '{"apn":"du","auto_conf":0}'
check "sim pin: rc != 0" [ $? -ne 0 ]
check "sim pin: error" has "$MOCK_UBUS_LOG" "SIM_PIN_LOCKED"
check "sim pin: no data call" hasnt "$MOCK_MIPC_LOG" "--data_call_act"
reset
proto setup wan '{"apn":"du","sim":7}'
check "invalid sim: rc != 0" [ $? -ne 0 ]
check "invalid sim: no mipc call" [ ! -s "$MOCK_MIPC_LOG" ]

# --- 7. auto APN provisioning fills an empty APN ---
reset
MOCK_MIPC_PROV='{"apn":"du","auth_type":"0","user":"","password":"","protocol":"3","iaapn":"du","rattype":"0","plmn":"42403"}' \
	proto setup wan '{"plmn":"42403"}'
check "autoapn: rc 0" [ $? -eq 0 ]
check "autoapn: provisioning called" has "$MOCK_MIPC_LOG" "--apn_provision_by_sim"
check "autoapn: apn from SIM db" has "$MOCK_MIPC_LOG" '"apn": "du"'
proto teardown wan '{}'

# --- 8. lock file used ---
check "flock: lock file created" [ -e "$MTKMIPC_LOCK" ]

# --- 9. apn-wan-setup.sh: boot-time guards (issue #2) ---
# The provisioning flow itself (v3.2.0 C1, stock mipc_wan.init role) is
# covered by apn-retry.sh (section 12); here only the skip guards, which
# must exit 0 before any modem call.
APN="$PKG/files/lib/mt6890/apn-wan-setup.sh"
APNBIN="$T/apnbin"
APN_NET="$T/apn/network"
MOCK_UCI_LOG="$T/apn-uci.log"
MOCK_APN_LOG="$T/apn-logger.log"
mkdir -p "$APNBIN" "$(dirname "$APN_NET")"

# stubs on a private PATH (proto tests above are unaffected):
#   uci      -q get <selector> answers from MOCK_UCI_AUTOADAPT/_PROTO/_AUTOCONF/_APN
#             (empty = option unset); every other call is recorded
#   hexdump  one canned line, MOCK_HEXDUMP_LINE (field 6 = meta flag)
#   logger   records every call (tag must be mt6890-apn)
cat > "$APNBIN/uci" <<'EOF2'
#!/bin/sh
if [ "${2:-}" = get ]; then
	if [ "$3" = "system.@system[0].ql_wan_lan_auto_adapt" ]; then
		[ -n "${MOCK_UCI_AUTOADAPT:-}" ] && echo "$MOCK_UCI_AUTOADAPT"
	elif [ "$3" = "network.wan.proto" ]; then
		[ -n "${MOCK_UCI_PROTO:-}" ] && echo "$MOCK_UCI_PROTO"
	elif [ "$3" = "network.wan.auto_conf" ]; then
		[ -n "${MOCK_UCI_AUTOCONF:-}" ] && echo "$MOCK_UCI_AUTOCONF"
	elif [ "$3" = "network.wan.apn" ]; then
		[ -n "${MOCK_UCI_APN:-}" ] && echo "$MOCK_UCI_APN"
	fi
	exit 0
fi
echo "$*" >> "${MOCK_UCI_LOG:-/dev/null}"
exit 0
EOF2
cat > "$APNBIN/hexdump" <<'EOF2'
#!/bin/sh
echo "${MOCK_HEXDUMP_LINE:-0000000 0000 0000 0000 0000 0000 0000 0000 0000}"
exit 0
EOF2
cat > "$APNBIN/logger" <<'EOF2'
#!/bin/sh
echo "$*" >> "${MOCK_APN_LOG:-/dev/null}"
exit 0
EOF2
chmod +x "$APNBIN/uci" "$APNBIN/hexdump" "$APNBIN/logger"
export MOCK_UCI_LOG MOCK_APN_LOG

apn_reset() {
	: > "$MOCK_UCI_LOG"; : > "$MOCK_APN_LOG"; : > "$MOCK_MIPC_LOG"
	printf 'config interface "loopback"\n' > "$APN_NET"
	export MOCK_UCI_AUTOADAPT= MOCK_UCI_PROTO= MOCK_UCI_AUTOCONF= MOCK_UCI_APN=
	export MOCK_HEXDUMP_LINE= MOCK_MIPC_HANG=
}
apn_run() { # apn_run [dt_node] (default: node does not exist); bounded
	( PATH="$APNBIN:$PATH" \
	  MTKMIPC_NETWORK_CFG="$APN_NET" \
	  MTKMIPC_DT_BOOT="${1:-$T/apn/no-such-dt-node}" \
	  timeout 60 sh "$APN" ) > "$T/apn-out" 2> "$T/apn-err"
}
apn_skipped() { # every guard: rc 0, no uci write, no modem call, logged
	check "$1: rc 0" [ "$rc" -eq 0 ]
	check "$1: no uci write" [ ! -s "$MOCK_UCI_LOG" ]
	check "$1: no mipc_wan_cli call" [ ! -s "$MOCK_MIPC_LOG" ]
	check "$1: logged skip" has "$MOCK_APN_LOG" "mt6890-apn"
}

# meta boot mode: atag,boot hexdump field 6 == 0001 -> skip (guard 1)
apn_reset
export MOCK_HEXDUMP_LINE="0000000 0000 0000 0000 0000 0001"
apn_run "$APN_NET"; rc=$?
apn_skipped "apn meta"

# /etc/config/network empty -> skip (guard 2)
apn_reset
: > "$APN_NET"
apn_run; rc=$?
apn_skipped "apn empty cfg"

# stock ql_wan_lan_auto_adapt=1 -> skip (guard 3)
apn_reset
export MOCK_UCI_AUTOADAPT=1
apn_run; rc=$?
apn_skipped "apn autoadapt"

# WAN proto = stock vendor mipc/ql_mipc -> skip (guard 4)
for p in ql_mipc mipc; do
	apn_reset
	export MOCK_UCI_PROTO="$p"
	apn_run; rc=$?
	apn_skipped "apn proto=$p"
done

# WAN proto = user-configured mtkmipc (APN set) -> skip (guard 4b)
apn_reset
export MOCK_UCI_PROTO=mtkmipc MOCK_UCI_APN=internet
apn_run; rc=$?
apn_skipped "apn proto=mtkmipc+apn"

# auto_conf=0 -> skip (guard 5)
apn_reset
export MOCK_UCI_AUTOCONF=0
apn_run; rc=$?
apn_skipped "apn auto_conf=0"
apn_reset

# --- 10. hanging mipc_wan_cli (MIPC server down): watchdog (v3.1 C) ---
# Separate script (own scratch root, bounded by host `timeout`); its
# per-check results are folded into this suite's totals.
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/hang-cli.sh" > "$T/hang.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/hang.out"
hp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/hang.out")"
hf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/hang.out")"
if [ -n "$hp" ] && [ -n "$hf" ]; then
	PASS=$((PASS + hp)); FAIL=$((FAIL + hf))
else
	bad "hang-cli.sh: no RESULT line"; cat "$T/hang.out"
fi

# --- 11. mt6890-modem radio_on one-shot: gated + watchdogged (v3.1.1 item 6) ---
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/radio-on.sh" > "$T/radio.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/radio.out"
rp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/radio.out")"
rf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/radio.out")"
if [ -n "$rp" ] && [ -n "$rf" ]; then
	PASS=$((PASS + rp)); FAIL=$((FAIL + rf))
else
	bad "radio-on.sh: no RESULT line"; cat "$T/radio.out"
fi

# --- 12. mt6890-apn boot APN provisioning (v3.2.0 C1, stock mipc_wan.init) ---
PROTO_SHELL="$PROTO_SHELL" sh "$HERE/apn-retry.sh" > "$T/apnr.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/apnr.out"
ap="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/apnr.out")"
af="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/apnr.out")"
if [ -n "$ap" ] && [ -n "$af" ]; then
	PASS=$((PASS + ap)); FAIL=$((FAIL + af))
else
	bad "apn-retry.sh: no RESULT line"; cat "$T/apnr.out"
fi

# --- 13. mt6890-leds cellular status LED service (v3.1.1 item 3) ---
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/leds.sh" > "$T/leds.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/leds.out"
lp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/leds.out")"
lf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/leds.out")"
if [ -n "$lp" ] && [ -n "$lf" ]; then
	PASS=$((PASS + lp)); FAIL=$((FAIL + lf))
else
	bad "leds.sh: no RESULT line"; cat "$T/leds.out"
fi

# --- 14. import-stock.sh vendor payload: daemons, libstdc++, /etc (v3.2.0 A1/A2) ---
OPENWRT_TOP="$TOP" sh "$HERE/import-stock.sh" > "$T/imp.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/imp.out"
ip_="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/imp.out")"
if_="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/imp.out")"
if [ -n "$ip_" ] && [ -n "$if_" ]; then
	PASS=$((PASS + ip_)); FAIL=$((FAIL + if_))
else
	bad "import-stock.sh: no RESULT line"; cat "$T/imp.out"
fi

# --- 15. mt6890-modem daemon start order (v3.2.0 A3) ---
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/modem-init.sh" > "$T/mi.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/mi.out"
mp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/mi.out")"
mf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/mi.out")"
if [ -n "$mp" ] && [ -n "$mf" ]; then
	PASS=$((PASS + mp)); FAIL=$((FAIL + mf))
else
	bad "modem-init.sh: no RESULT line"; cat "$T/mi.out"
fi

# --- 16. proto stock dial sequence gates (v3.2.0 B1-B5) ---
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/proto-dial.sh" > "$T/pd.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/pd.out"
pp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/pd.out")"
pf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/pd.out")"
if [ -n "$pp" ] && [ -n "$pf" ]; then
	PASS=$((PASS + pp)); FAIL=$((FAIL + pf))
else
	bad "proto-dial.sh: no RESULT line"; cat "$T/pd.out"
fi

# --- 17. uci-defaults wan migration v3.1.1 proto none -> mtkmipc (v3.2.0 C2) ---
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/wan-migrate.sh" > "$T/wm.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/wm.out"
wp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/wm.out")"
wf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/wm.out")"
if [ -n "$wp" ] && [ -n "$wf" ]; then
	PASS=$((PASS + wp)); FAIL=$((FAIL + wf))
else
	bad "wan-migrate.sh: no RESULT line"; cat "$T/wm.out"
fi

# --- 18. target image bits: concrete iptables CLI packages (v3.2.0 D3) ---
OPENWRT_TOP="$TOP" sh "$HERE/target-image.sh" > "$T/ti.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/ti.out"
tp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/ti.out")"
tf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/ti.out")"
if [ -n "$tp" ] && [ -n "$tf" ]; then
	PASS=$((PASS + tp)); FAIL=$((FAIL + tf))
else
	bad "target-image.sh: no RESULT line"; cat "$T/ti.out"
fi

# --- 19. mt6890-simswitch SIM slot select at boot (v3.2.0 D5, stock sim_switch) ---
PROTO_SHELL="$PROTO_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/sim-switch.sh" > "$T/sim.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/sim.out"
sp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/sim.out")"
sf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/sim.out")"
if [ -n "$sp" ] && [ -n "$sf" ]; then
	PASS=$((PASS + sp)); FAIL=$((FAIL + sf))
else
	bad "sim-switch.sh: no RESULT line"; cat "$T/sim.out"
fi

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
