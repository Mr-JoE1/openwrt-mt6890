#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Boot-time APN provisioning (v3.2.0 C1) = the stock etc/init.d/mipc_wan.init
# role (boot() + check_sim()) and nothing more. Started once from
# /etc/init.d/mt6890-apn (procd one-shot, no respawn).
#
#   guards (stock boot()): meta mode, network config present,
#     system ql_wan_lan_auto_adapt=1, wan proto mipc/ql_mipc (or an mtkmipc
#     wan that already has an APN = provisioned before), auto_conf != 1
#   1. --nw_radio_state_set 1                         (stock check_sim)
#   2. wait for --show_sim_status COMPLETE_READY, bounded by
#      MT6890_APN_BUDGET (300 s) in MT6890_APN_POLL (10 s) steps
#      (NOT IN STOCK: our only deviation, this runs at boot before RIL is up)
#   2b. RAT default (v3.2.1 G5): raw non-stock --nw_get_rat mask -> set 21
#   3. --apn_provision_by_sim once; empty apn -> exit 0
#   4. provisioned plmn == network.wan.plmn -> exit 0
#   5. network.wan.proto=mtkmipc + apn auth username password iptype iaapn
#      iaiptype roamingtype rattype plmn mtu (non-empty values only),
#      commit, reload_config, ifup wan
# The data call itself is owned by the netifd proto (mtkmipc.sh), as in
# stock: this script never dials, never touches ip/route/firewall.
# Every mipc_wan_cli call goes through the 8 s probe() watchdog (live-
# proven pattern, verbatim): the CLI hangs forever when MIPC is down.
# POSIX sh (busybox ash: no timeout, no jq).
#
# Test-only overrides: MTKMIPC_NETWORK_CFG, MTKMIPC_DT_BOOT,
# MT6890_APN_BUDGET (s), MT6890_APN_POLL (s).

set -u

NETWORK_CFG="${MTKMIPC_NETWORK_CFG:-/etc/config/network}"
DT_BOOT="${MTKMIPC_DT_BOOT:-/proc/device-tree/chosen/atag,boot}"
BUDGET="${MT6890_APN_BUDGET:-300}"
POLL="${MT6890_APN_POLL:-10}"
PATH="$PATH:/usr/bin:/usr/sbin:/sbin"

log() {
	logger -t mt6890-apn "$*"
}

probe() {
  ( "$@" >/tmp/.g_out 2>&1 & gp=$!; sleep 8; kill $gp >/dev/null 2>&1
    wait $gp >/dev/null 2>&1 )
  out=$(cat /tmp/.g_out 2>/dev/null)
}

# jget <key>: value of "key": <v> / "key": "<v>" from the reply in $out
jget() {
	echo "$out" | sed -n "s/.*\"$1\": *\"\{0,1\}\([^\", }]*\)\"\{0,1\}.*/\1/p" | head -n1
}

# wset <option> <value>: network.wan.<option>=<value>, only if non-empty
wset() {
	[ -n "$2" ] && uci -q set "network.wan.$1=$2"
	return 0
}

# guard: meta/factory boot mode (stock: atag,boot hexdump field 6 = 0001)
if [ -e "$DT_BOOT" ]; then
	bootmode="$(hexdump -v "$DT_BOOT" 2>/dev/null | awk '{print $6; exit}')"
	if [ "$bootmode" = "0001" ]; then
		log "meta boot mode ($DT_BOOT = $bootmode): skip"
		exit 0
	fi
fi

# guard: a network config to extend
if [ ! -s "$NETWORK_CFG" ]; then
	log "$NETWORK_CFG missing or empty: skip"
	exit 0
fi

# guard: stock WAN/LAN auto-adapt owns the port layout
auto="$(uci -q get system.@system[0].ql_wan_lan_auto_adapt)"
if [ "$auto" = "1" ]; then
	log "system ql_wan_lan_auto_adapt=1: skip"
	exit 0
fi

# guard: WAN driven by a stock vendor MIPC proto (stock skips these), or an
# mtkmipc wan that already carries an APN (provisioned on an earlier boot
# or set by the user; stock reaches the same state via proto ql_mipc)
proto="$(uci -q get network.wan.proto)"
case "$proto" in
	mipc|ql_mipc)
		log "network.wan.proto already '$proto': skip"
		exit 0
		;;
	mtkmipc)
		if [ -n "$(uci -q get network.wan.apn)" ]; then
			log "network.wan is a configured mtkmipc interface: skip"
			exit 0
		fi
		;;
esac

# guard: auto provisioning must be on (default 1); 0 = manual APN setup
auto_conf="$(uci -q get network.wan.auto_conf)"
[ -z "$auto_conf" ] && auto_conf=1
if [ "$auto_conf" != "1" ]; then
	log "network.wan.auto_conf=$auto_conf: skip"
	exit 0
fi
cur_plmn="$(uci -q get network.wan.plmn)"

# 1. stock check_sim: radio on
probe mipc_wan_cli --nw_radio_state_set 1

# 2. bounded wait for the SIM (not in stock, see header)
elapsed=0
while :; do
	probe mipc_wan_cli --show_sim_status
	case "$out" in
	*MIPC_SIM_STATUS_COMPLETE_READY*)
		log "SIM ready after ${elapsed}s"
		break
		;;
	esac
	spent=8
	if [ "$spent" -lt "$POLL" ]; then
		sleep $((POLL - spent))
		spent=$POLL
	fi
	elapsed=$((elapsed + spent))
	if [ "$elapsed" -ge "$BUDGET" ]; then
		log "SIM not ready after ${elapsed}s (last '${out}'): provisioning anyway"
		break
	fi
done

# 2b. default RAT (v3.2.1 G5). Stock sbin/firstboot:72-73 forces
# --nw_set_rat 21 (3G/4G/5G); a modem NV left with a raw non-stock mask
# (e.g. "Current: 5" = LTE only) never attaches to NR. Only a plain integer
# outside the known modes 3 15 19 21 is rewritten, once. Text replies
# ("3/4/5G" = known mode), listed modes, timeout or empty output: do nothing
# (never blocks the dial; the probe watchdog bounds the call).
probe mipc_wan_cli --nw_get_rat 0
rat_cur="$(echo "$out" | sed -n 's/^[[:space:]]*Current:[[:space:]]*\([^[:space:]]*\).*/\1/p' | head -n1)"
case "$rat_cur" in
'' | *[!0-9]*) ;;
3 | 15 | 19 | 21) ;;
*)
	log "RAT mask '${rat_cur}' is not a stock mode: nw_set_rat 21 (stock firstboot:72-73)"
	probe mipc_wan_cli --nw_set_rat 21
	probe mipc_wan_cli --nw_get_rat 0
	log "RAT after set: $(echo "$out" | head -n1)"
	;;
esac

# 3. APN from the SIM database (stock check_sim)
probe mipc_wan_cli --apn_provision_by_sim
apn="$(jget apn)"
log "apn is ${apn}"
if [ -z "$apn" ]; then
	log "no APN from provisioning: nothing to do"
	exit 0
fi
auth_type="$(jget auth_type)"
user="$(jget user)"
password="$(jget password)"
protocol="$(jget protocol)"
iaapn="$(jget iaapn)"
iaprotocol="$(jget iaprotocol)"
roaming_protocol="$(jget roaming_protocol)"
rattype="$(jget rattype)"
plmn="$(jget plmn)"
mtu="$(jget mtu)"

# 4. same SIM/operator as last time: keep the config
log "${cur_plmn} & ${plmn}"
if [ "$plmn" = "$cur_plmn" ]; then
	log "plmn '${plmn}' unchanged: skip"
	exit 0
fi

# 5. hand the APN to the proto; netifd places the data call
[ -n "$(uci -q get network.wan)" ] || uci -q set network.wan=interface
uci -q set network.wan.proto='mtkmipc'
wset apn "$apn"
wset auth "$auth_type"
wset username "$user"
wset password "$password"
wset iptype "$protocol"
wset iaapn "$iaapn"
wset iaiptype "$iaprotocol"
wset roamingtype "$roaming_protocol"
wset rattype "$rattype"
wset plmn "$plmn"
wset mtu "$mtu"
uci -q commit network
log "APN provision done (apn ${apn}, plmn ${plmn:-none})"
reload_config >/dev/null 2>&1
ifup wan >/dev/null 2>&1
exit 0
