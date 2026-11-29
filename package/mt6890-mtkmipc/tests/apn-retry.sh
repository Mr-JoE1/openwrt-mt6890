#!/bin/sh
# Regression test (v3.2.0 C1): apn-wan-setup.sh = stock mipc_wan.init role.
# Boot provisioning only: radio on, bounded SIM wait, --apn_provision_by_sim,
# write network.wan (proto mtkmipc) and hand over to netifd. It must never
# dial, never set proto none, never touch ip/route/firewall, never re-run
# ccci_mdinit. POSIX sh; no root, no network. Needs host `timeout`.
#
# The modem is the shared tests/mock-mipc_wan_cli (MOCK_MIPC_SIM_SEQ,
# MOCK_MIPC_PROV, MOCK_MIPC_HANG ...). Other stubs on a private PATH:
#   sleep         logs its arg, sleeps MOCK_SLEEP_REAL real seconds (the 8 s
#                 probe window and the poll stay fast)
#   uci           -q get answers from MOCK_UCI_PROTO/_AUTOCONF/_APN/_PLMN;
#                 every other call is logged (leading -q dropped)
#   ip, ccci_mdinit, $MT6890_INITD/{network,firewall}: log only (must stay
#                 empty), reload_config + ifup: log to MOCK_INITD_LOG
#   logger, hexdump: record / canned non-meta line
# Note: the verbatim probe() writes /tmp/.g_out (device path) on the host too.
#
# Standalone: sh package/mt6890-mtkmipc/tests/apn-retry.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
APN="$PKG/files/lib/mt6890/apn-wan-setup.sh"
INIT="$PKG/files/etc/init.d/mt6890-apn"
SH="${PROTO_SHELL:-sh}"

command -v timeout >/dev/null 2>&1 || { echo "missing host timeout"; exit 2; }
REAL_SLEEP="$(command -v sleep)"

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-apn.XXXXXX")"
HANG_PIDS="$T/hang.pids"
reap() {
	[ -f "$HANG_PIDS" ] || return 0
	while read -r p; do kill "$p" 2>/dev/null; done < "$HANG_PIDS"
}
trap 'reap; rm -rf "$T"' EXIT INT TERM
mkdir -p "$T/bin" "$T/initd"

cp "$HERE/mock-mipc_wan_cli" "$T/bin/mipc_wan_cli"
cat > "$T/bin/sleep" <<EOF2
#!/bin/sh
echo "\$*" >> "\$MOCK_SLEEP_LOG"
exec "$REAL_SLEEP" "\${MOCK_SLEEP_REAL:-0.2}"
EOF2
cat > "$T/bin/uci" <<'EOF2'
#!/bin/sh
[ "${1:-}" = -q ] && shift
if [ "$1" = get ]; then
	case "$2" in
	network.wan) echo interface ;;
	network.wan.proto) [ -n "${MOCK_UCI_PROTO:-}" ] && echo "$MOCK_UCI_PROTO" ;;
	network.wan.auto_conf) [ -n "${MOCK_UCI_AUTOCONF:-}" ] && echo "$MOCK_UCI_AUTOCONF" ;;
	network.wan.apn) [ -n "${MOCK_UCI_APN:-}" ] && echo "$MOCK_UCI_APN" ;;
	network.wan.plmn) [ -n "${MOCK_UCI_PLMN:-}" ] && echo "$MOCK_UCI_PLMN" ;;
	esac
	exit 0
fi
echo "$*" >> "$MOCK_UCI_LOG"
exit 0
EOF2
for s in ip ccci_mdinit; do
	printf '#!/bin/sh\necho "%s $*" >> "$MOCK_FORBID_LOG"\nexit 0\n' "$s" > "$T/bin/$s"
done
for s in network firewall; do
	printf '#!/bin/sh\necho "initd-%s $*" >> "$MOCK_FORBID_LOG"\nexit 0\n' "$s" > "$T/initd/$s"
done
for s in reload_config ifup; do
	printf '#!/bin/sh\necho "%s $*" >> "$MOCK_INITD_LOG"\nexit 0\n' "$s" > "$T/bin/$s"
done
cat > "$T/bin/logger" <<'EOF2'
#!/bin/sh
echo "$*" >> "$MOCK_LOGGER_LOG"
exit 0
EOF2
cat > "$T/bin/hexdump" <<'EOF2'
#!/bin/sh
echo "0000000 0000 0000 0000 0000 0000 0000 0000 0000"
EOF2
chmod +x "$T/bin/"* "$T/initd/"*
printf 'config interface "loopback"\n' > "$T/network"

export MOCK_MIPC_LOG="$T/argv.log" MOCK_LOGGER_LOG="$T/logger.log"
export MOCK_SLEEP_LOG="$T/sleep.log" MOCK_UCI_LOG="$T/uci.log"
export MOCK_FORBID_LOG="$T/forbid.log" MOCK_INITD_LOG="$T/initd.log"
export MOCK_MIPC_HANG_PIDS="$HANG_PIDS" MOCK_REAL_SLEEP="$REAL_SLEEP"
export MOCK_MIPC_SIM_N="$T/sim.n"
PROV_DU='{"apn":"du","auth_type":"0","user":"","password":"","protocol":"3","iaapn":"du.ia","iaprotocol":"2","roaming_protocol":"1","rattype":"0","plmn":"42403","mtu":"1430"}'

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
cnt()   { grep -cF -- "$2" "$1"; }
before_l() { # first line with $2 precedes first line with $3
	la="$(grep -nF -- "$2" "$1" | head -n 1 | cut -d: -f1)"
	lb="$(grep -nF -- "$3" "$1" | head -n 1 | cut -d: -f1)"
	[ -n "$la" ] && [ -n "$lb" ] && [ "$la" -lt "$lb" ]
}
alive() {
	[ -f "$HANG_PIDS" ] || return 1
	while read -r p; do kill -0 "$p" 2>/dev/null && return 0; done < "$HANG_PIDS"
	return 1
}
reset() {
	for f in "$MOCK_MIPC_LOG" "$MOCK_LOGGER_LOG" "$MOCK_SLEEP_LOG" "$MOCK_UCI_LOG" \
		"$MOCK_FORBID_LOG" "$MOCK_INITD_LOG" "$HANG_PIDS"; do
		: > "$f"
	done
	rm -f "$MOCK_MIPC_SIM_N"
	export MOCK_MIPC_SIM_SEQ= MOCK_MIPC_SIM= MOCK_MIPC_HANG= MOCK_MIPC_PROV="$PROV_DU"
	export MOCK_MIPC_RAT= MOCK_MIPC_RAT_HANG=
	export MOCK_UCI_PROTO=mtkmipc MOCK_UCI_AUTOCONF= MOCK_UCI_APN= MOCK_UCI_PLMN=
}
run_apn() { # bounded run; sets rc, el
	t0=$(date +%s)
	( PATH="$T/bin:$PATH" MTKMIPC_NETWORK_CFG="$T/network" \
	  MTKMIPC_DT_BOOT="$T/no-such-dt" MTKMIPC_MDINIT="$T/bin/ccci_mdinit" \
	  MT6890_INITD="$T/initd" MT6890_APN_SETTLE=0 \
	  timeout 120 $SH "$APN" ) > "$T/out" 2> "$T/err"
	rc=$?
	el=$(( $(date +%s) - t0 ))
}
nocode() { grep -v '^[[:space:]]*#' "$APN"; }

# --- C0. static checks: watchdog everywhere, removed v3.1.1 paths, procd one-shot ---
check "apn: verbatim 8 s probe watchdog" \
	has "$APN" '( "$@" >/tmp/.g_out 2>&1 & gp=$!; sleep 8; kill $gp >/dev/null 2>&1'
check "apn: every mipc_wan_cli call via probe" \
	[ "$(nocode | grep -c 'mipc_wan_cli')" -eq "$(nocode | grep -c 'probe mipc_wan_cli')" ]
check "apn: no old 10 s mipc_wd watchdog" hasnt "$APN" "mipc_wd"
check "apn: code never calls --data_call_act" eval "! nocode | grep -q -- '--data_call_act'"
check "apn: code never polls --show_register_status" eval "! nocode | grep -q -- '--show_register_status'"
check "apn: code never re-runs ccci_mdinit" eval "! nocode | grep -q ccci_mdinit"
check "apn: code never sets proto none" eval "! nocode | grep -q \"proto='none'\""
check "apn: code never edits firewall" eval "! nocode | grep -q firewall"
check "apn: code never runs ip" eval "! nocode | grep -qE '(^|[[:space:];(])ip(_tol)? '"
$SH -c "
procd_open_instance() { echo \"open \$1\"; }
procd_set_param() { echo \"param \$*\"; }
procd_close_instance() { echo close; }
. '$INIT'
start_service
" > "$T/procd" 2>&1
check "init: USE_PROCD" has "$INIT" "USE_PROCD=1"
check "init: START=99" has "$INIT" "START=99"
check "init: runs apn-wan-setup.sh" has "$T/procd" "param command /bin/sh /lib/mt6890/apn-wan-setup.sh"
check "init: one-shot (exit 0)" has "$T/procd" "param exit 0"
check "init: no respawn" hasnt "$T/procd" "respawn"

# --- C1. SIM ready, new plmn: provision network.wan, hand over to netifd ---
reset
run_apn
echo "  happy: rc=$rc elapsed=${el}s"
check "happy: rc 0" [ "$rc" -eq 0 ]
check "happy: radio on (stock check_sim)" has "$MOCK_MIPC_LOG" "--nw_radio_state_set | 1"
check "happy: 1 SIM poll" [ "$(cnt "$MOCK_MIPC_LOG" '--show_sim_status')" -eq 1 ]
check "happy: provisioned once" [ "$(cnt "$MOCK_MIPC_LOG" '--apn_provision_by_sim')" -eq 1 ]
check "happy: order radio, sim, rat read, provision" \
	[ "$(cut -d' ' -f1 "$MOCK_MIPC_LOG" | tr '\n' ' ')" = "--nw_radio_state_set --show_sim_status --nw_get_rat --apn_provision_by_sim " ]
check "happy: never calls data_call_act" hasnt "$MOCK_MIPC_LOG" "--data_call_act"
check "happy: never polls register status" hasnt "$MOCK_MIPC_LOG" "--show_register_status"
check "happy: never sets proto none" hasnt "$MOCK_UCI_LOG" "proto=none"
check "happy: sets wan.proto mtkmipc" has "$MOCK_UCI_LOG" "set network.wan.proto=mtkmipc"
check "happy: sets wan.apn from provisioning" has "$MOCK_UCI_LOG" "set network.wan.apn=du"
check "happy: auth from auth_type" has "$MOCK_UCI_LOG" "set network.wan.auth=0"
check "happy: iptype from protocol" has "$MOCK_UCI_LOG" "set network.wan.iptype=3"
check "happy: iaapn" has "$MOCK_UCI_LOG" "set network.wan.iaapn=du.ia"
check "happy: iaiptype from iaprotocol" has "$MOCK_UCI_LOG" "set network.wan.iaiptype=2"
check "happy: roamingtype from roaming_protocol" has "$MOCK_UCI_LOG" "set network.wan.roamingtype=1"
check "happy: rattype" has "$MOCK_UCI_LOG" "set network.wan.rattype=0"
check "happy: plmn" has "$MOCK_UCI_LOG" "set network.wan.plmn=42403"
check "happy: mtu" has "$MOCK_UCI_LOG" "set network.wan.mtu=1430"
check "happy: empty user not written" hasnt "$MOCK_UCI_LOG" "network.wan.username"
check "happy: empty password not written" hasnt "$MOCK_UCI_LOG" "network.wan.password"
check "happy: commit network" has "$MOCK_UCI_LOG" "commit network"
check "happy: no firewall uci" hasnt "$MOCK_UCI_LOG" "firewall"
check "happy: no device/dns/ifname writes" eval "! grep -qE 'network\.wan\.(device|dns|ifname)' '$MOCK_UCI_LOG'"
check "happy: reload_config then ifup wan" \
	[ "$(tr '\n' ' ' < "$MOCK_INITD_LOG")" = "reload_config  ifup wan " ]
check "happy: no ip / ccci_mdinit / init.d network|firewall" [ ! -s "$MOCK_FORBID_LOG" ]
check "happy: logged provision done" has "$MOCK_LOGGER_LOG" "APN provision done"

# --- C2. plmn unchanged (stock: [ "$plmn" = "$1" ] && return) ---
reset
export MOCK_UCI_PLMN=42403
run_apn
check "plmn same: rc 0" [ "$rc" -eq 0 ]
check "plmn same: provisioning asked" has "$MOCK_MIPC_LOG" "--apn_provision_by_sim"
check "plmn same: skips when plmn unchanged (no uci write)" [ ! -s "$MOCK_UCI_LOG" ]
check "plmn same: no ifup" [ ! -s "$MOCK_INITD_LOG" ]
check "plmn same: never calls data_call_act" hasnt "$MOCK_MIPC_LOG" "--data_call_act"
check "plmn same: logged unchanged" has "$MOCK_LOGGER_LOG" "unchanged"

# --- C3. plmn changed (SIM swap): re-provisioned ---
reset
export MOCK_UCI_PLMN=42402
run_apn
check "plmn changed: wan.plmn rewritten" has "$MOCK_UCI_LOG" "set network.wan.plmn=42403"
check "plmn changed: ifup wan" has "$MOCK_INITD_LOG" "ifup wan"

# --- C4. provisioning returns no APN: log + exit 0, nothing written ---
for prov in '{}' '{"apn":"","plmn":"42403"}'; do
	reset
	export MOCK_MIPC_PROV="$prov"
	run_apn
	check "no apn $prov: rc 0" [ "$rc" -eq 0 ]
	check "no apn $prov: no uci write" [ ! -s "$MOCK_UCI_LOG" ]
	check "no apn $prov: no ifup" [ ! -s "$MOCK_INITD_LOG" ]
	check "no apn $prov: logged" has "$MOCK_LOGGER_LOG" "no APN from provisioning"
done

# --- C5. SIM not ready at first: bounded wait, then provision once ---
reset
export MOCK_MIPC_SIM_SEQ="MIPC_SIM_STATUS_NOT_INSERT MIPC_SIM_STATUS_BUSY MIPC_SIM_STATUS_COMPLETE_READY"
run_apn
check "sim wait: rc 0" [ "$rc" -eq 0 ]
check "sim wait: 3 SIM polls" [ "$(cnt "$MOCK_MIPC_LOG" '--show_sim_status')" -eq 3 ]
check "sim wait: poll every 10 s (8 s probe + sleep 2)" [ "$(grep -cx 2 "$MOCK_SLEEP_LOG")" -eq 2 ]
check "sim wait: provisioned once after ready" [ "$(cnt "$MOCK_MIPC_LOG" '--apn_provision_by_sim')" -eq 1 ]
check "sim wait: apn set" has "$MOCK_UCI_LOG" "set network.wan.apn=du"

# --- C6. SIM never ready: 300 s budget / 10 s = 30 polls, provision once, exit 0 ---
reset
export MOCK_MIPC_SIM=MIPC_SIM_STATUS_BUSY MOCK_MIPC_PROV='{}'
run_apn
echo "  sim never: rc=$rc elapsed=${el}s"
check "sim never: rc 0" [ "$rc" -eq 0 ]
check "sim never: 30 polls in the 300 s budget" [ "$(cnt "$MOCK_MIPC_LOG" '--show_sim_status')" -eq 30 ]
check "sim never: provisioned exactly once" [ "$(cnt "$MOCK_MIPC_LOG" '--apn_provision_by_sim')" -eq 1 ]
check "sim never: logged budget" has "$MOCK_LOGGER_LOG" "SIM not ready after 300s"
check "sim never: no data call" hasnt "$MOCK_MIPC_LOG" "--data_call_act"

# --- C7. MIPC down (CLI hangs): watchdog kills it, bounded, exit 0 ---
reset
export MOCK_MIPC_HANG=1 MT6890_APN_BUDGET=30
run_apn
echo "  mipc down: rc=$rc elapsed=${el}s"
unset MT6890_APN_BUDGET
check "mipc down: rc 0 (not killed by outer timeout)" [ "$rc" -eq 0 ]
check "mipc down: 3 SIM polls in a 30 s budget" [ "$(cnt "$MOCK_MIPC_LOG" '--show_sim_status')" -eq 3 ]
check "mipc down: no uci write" [ ! -s "$MOCK_UCI_LOG" ]
check "mipc down: no ccci_mdinit re-run" [ ! -s "$MOCK_FORBID_LOG" ]
check "mipc down: hung CLIs killed" eval "! alive"

# --- C8. v3.1 mtkmipc wan without APN is provisioned (not skipped); other protos too ---
for p in mtkmipc none ''; do
	reset
	export MOCK_UCI_PROTO="$p"
	run_apn
	check "proto '$p' without apn: provisioned" has "$MOCK_UCI_LOG" "set network.wan.proto=mtkmipc"
done

# --- C9. default RAT (v3.2.1 G5; stock sbin/firstboot:72-73 forces 21) ---
# raw non-stock mask (LTE only "5"): exactly one --nw_set_rat 21, before provisioning
reset
export MOCK_MIPC_RAT=5
run_apn
check "rat 5: rc 0" [ "$rc" -eq 0 ]
check "rat 5: exactly one --nw_set_rat 21" [ "$(cnt "$MOCK_MIPC_LOG" '--nw_set_rat | 21')" -eq 1 ]
check "rat 5: only one set call" [ "$(cnt "$MOCK_MIPC_LOG" '--nw_set_rat')" -eq 1 ]
check "rat 5: set before provisioning" before_l "$MOCK_MIPC_LOG" "--nw_set_rat" "--apn_provision_by_sim"
check "rat 5: logged before" has "$MOCK_LOGGER_LOG" "RAT mask '5' is not a stock mode"
check "rat 5: logged after" has "$MOCK_LOGGER_LOG" "RAT after set:"
check "rat 5: provisioning still runs" has "$MOCK_UCI_LOG" "set network.wan.apn=du"
# text form of a known mode, and listed modes: untouched
for r in '3/4/5G' 4G/5G 21 19 15 3; do
	reset
	export MOCK_MIPC_RAT="$r"
	run_apn
	check "rat $r: no --nw_set_rat" hasnt "$MOCK_MIPC_LOG" "--nw_set_rat"
	check "rat $r: provisioning still runs" has "$MOCK_MIPC_LOG" "--apn_provision_by_sim"
done
# read hangs 20 s: watchdog (8 s) kills it, no set, script carries on
reset
export MOCK_MIPC_RAT_HANG=1
run_apn
echo "  rat hang: rc=$rc elapsed=${el}s"
check "rat hang: rc 0" [ "$rc" -eq 0 ]
check "rat hang: no --nw_set_rat" hasnt "$MOCK_MIPC_LOG" "--nw_set_rat"
check "rat hang: continues to provisioning" has "$MOCK_MIPC_LOG" "--apn_provision_by_sim"
check "rat hang: within the watchdog budget (< 20 s)" [ "$el" -lt 20 ]
check "rat hang: hung CLI killed" eval "! alive"
check "rat hang: apn still written" has "$MOCK_UCI_LOG" "set network.wan.apn=du"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
