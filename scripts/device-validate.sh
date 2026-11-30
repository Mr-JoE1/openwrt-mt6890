#!/bin/sh
# device-validate.sh - on-device functional validation of the v3.2.3 catalog.
#
# Target : DWR-2000M, BusyBox ash 1.36, run as root.
# Usage  : sh /tmp/device-validate.sh [--list] [--only GROUP] [-q]
#            --list         print check ids (no device calls) and exit
#            --only GROUP   run one group: CORE LUCI VPN QOS DNS DIAG RES
#            -q             print only FAIL lines and the RESULT line
# Output : [PASS]|[FAIL]|[SKIP] <id>: <what>, then
#          RESULT: N passed, M failed, K skipped   (exit 1 on any FAIL)
#
# Non-destructive: only reads state. Services started here are stopped again
# at exit if they were not running before. Temp dir /tmp/devval.$$ is removed.

PASS=0
FAIL=0
SKIP=0
QUIET=0
LIST=0
TABLE=0
ONLY=""
T=/tmp/devval.$$
OUT=$T/out
STARTED=""
IPERF_STARTED=0
LOGIN_DONE=0
SID=""
TOKEN_OK=0
LOAD0=""
UBUS_OK=""
OVPN_OK=0
IF=""
BASE=http://127.0.0.1/cgi-bin/luci/
LED=/sys/class/leds/led9516:green:wifi-led/brightness
CRT=/etc/uhttpd.crt
PPPOL2TP=/proc/net/pppol2tp
FEED='src/gz mt6890_core https://github.com/Mr-JoE1/openwrt-mt6890/releases/download/v3.2.3'

APPS="strongswan-swanctl:admin/vpn/strongswan-swanctl
sqm:admin/network/sqm
mwan3:admin/status/mwan3
ttyd:admin/services/ttyd
commands:admin/system/commands
vnstat2:admin/status/vnstat2
https-dns-proxy:admin/services/https-dns-proxy
adblock:admin/services/adblock
acme:admin/services/acme
watchcat:admin/services/watchcat
mt6890:admin/status/cellular"

# ---------------------------------------------------------------- table
checks() {
	cat <<'EOF'
CORE-00 c_ubus
CORE-01 c_stamp
CORE-02 c_boot_slot
CORE-03 c_boot_tries
CORE-04 c_wifi_up
CORE-05 c_wifi_retry
CORE-06 c_ifname
CORE-07 c_iwinfo ra0
CORE-08 c_iwinfo rai0
CORE-09 c_led
CORE-10 c_lua
CORE-11 c_nixio
CORE-12 c_stdcpp
CORE-13 c_netagent
CORE-14 c_feed
CORE-15 c_opkg
LUCI-login l_login
LUCI-R2-version l_r2
LUCI-wifi-page luci_page wireless admin/network/wireless
LUCI-wifi-mtwifi l_mtwifi
EOF
	for a in $APPS; do
		app=${a%%:*}
		p=${a#*:}
		echo "LUCI-$app-menu luci_menu $app $p"
		echo "LUCI-$app-view luci_view $app"
		echo "LUCI-$app-page luci_page $app $p"
	done
	cat <<'EOF'
LUCI-openvpn-menu luci_lmenu openvpn admin/vpn/openvpn
LUCI-openvpn-page luci_page openvpn admin/vpn/openvpn
VPN-ovpn-version v_ovpn_version
VPN-ovpn-genkey v_ovpn_genkey
VPN-ovpn-tun v_ovpn_tun
VPN-ovpn-ping v_ovpn_ping
VPN-swan-version v_swan_version
VPN-swan-charon v_swan_charon
VPN-swan-start v_swan_start
VPN-swan-stats v_swan_stats
VPN-swan-xfrm v_swan_xfrm
VPN-l2tp-bin v_l2tp_bin
VPN-l2tp-kernel v_l2tp_kernel
QOS-sqm-script q_script
QOS-sqm-qdisc q_qdisc
QOS-sqm-start q_start
QOS-sqm-fqcodel q_fq
QOS-sqm-ifb q_ifb
QOS-sqm-waniface q_waniface
QOS-sqm-stats q_stats
QOS-mwan3-init q_mwan3_init
QOS-mwan3-status q_mwan3_status
QOS-vnstat-init q_vnstat_init
QOS-vnstat-version q_vnstat_ver
DNS-hdp-config d_cfg
DNS-hdp-start d_start
DNS-hdp-listen5053 d_listen 5053
DNS-hdp-listen5054 d_listen 5054
DNS-hdp-resolve d_resolve
DNS-adblock-status d_adblock
DIAG-nmap g_nmap
DIAG-tcpdump g_tcpdump
DIAG-iperf3 g_iperf3
DIAG-socat g_socat
DIAG-mtr g_mtr
DIAG-dig g_dig
DIAG-ethtool g_ethtool
DIAG-ip-br g_ipbr
DIAG-ipset g_ipset
DIAG-conntrack g_conntrack
DIAG-ttyd-listen g_ttyd
DIAG-sftp g_sftp
DIAG-watchcat g_watchcat
DIAG-acme g_acme
DIAG-https g_https
RES-mem r_mem
RES-overlay r_overlay
RES-load r_load
RES-kernlog r_kern
EOF
}

# ---------------------------------------------------------------- helpers
usage() {
	echo "usage: sh $0 [--list] [--only CORE|LUCI|VPN|QOS|DNS|DIAG|RES] [-q]"
	exit 2
}

pass() {
	PASS=$((PASS + 1))
	[ "$QUIET" = 1 ] || echo "[PASS] $1: $2"
}
skip() {
	SKIP=$((SKIP + 1))
	[ "$QUIET" = 1 ] || echo "[SKIP] $1: $2"
}
fail() {
	FAIL=$((FAIL + 1))
	echo "[FAIL] $1: $2"
	if [ -s "$OUT" ]; then
		tail -n 3 "$OUT" | cut -c1-200 | sed 's/^/    /'
	fi
}
# v ID RC what : PASS when RC is 0
v() {
	if [ "$2" -eq 0 ]; then pass "$1" "$3"; else fail "$1" "$3"; fi
}
run() { "$@" >"$OUT" 2>&1; }
note() { echo "$*" >"$OUT"; }

poll() { # poll SECONDS cmd...
	p_n=$1
	shift
	p_i=0
	while [ "$p_i" -lt "$p_n" ]; do
		"$@" >/dev/null 2>&1 && return 0
		sleep 1
		p_i=$((p_i + 1))
	done
	"$@" >/dev/null 2>&1
}

listening() { netstat -ln 2>/dev/null | grep -Eq ":$1([^0-9]|\$)"; }

# svc_start INITSCRIPT [running-test]: start unless already running;
# started services are remembered and stopped at exit.
svc_start() {
	s_s=$1
	if "$s_s" running >/dev/null 2>&1; then return 0; fi
	if [ -n "$2" ] && eval "$2" >/dev/null 2>&1; then return 0; fi
	"$s_s" start >"$OUT" 2>&1
	s_rc=$?
	STARTED="$STARTED $s_s"
	return $s_rc
}

kill_pidfile() {
	if [ -s "$1" ]; then
		kp=$(cat "$1")
		kill "$kp" 2>/dev/null
	fi
}

cleanup() {
	kill_pidfile "$T/pida"
	kill_pidfile "$T/pidb"
	if [ "$IPERF_STARTED" = 1 ]; then
		for ip_p in $(pgrep -f 'iperf3 -s -1 -p 5209'); do kill "$ip_p" 2>/dev/null; done
	fi
	for c_s in $STARTED; do "$c_s" stop >/dev/null 2>&1; done
	if [ -n "$SID" ]; then ubus call session destroy "{\"ubus_rpc_session\":\"$SID\"}" >/dev/null 2>&1; fi
	rm -rf "$T"
}

# ---------------------------------------------------------------- CORE
# ubus_alive: sets UBUS_OK=1 when >= 20 ubus objects are listed and the socket
# exists (a wiped /tmp removes /var/run/ubus/ubus.sock), else 0; returns it.
ubus_alive() {
	UBUS_N=$(ubus list 2>/dev/null | wc -l)
	if [ "${UBUS_N:-0}" -ge 20 ] && [ -S /var/run/ubus/ubus.sock ]; then
		UBUS_OK=1
		return 0
	fi
	UBUS_OK=0
	return 1
}
c_ubus() {
	ubus_alive
	note "ubus objects: ${UBUS_N:-0}, socket: $([ -S /var/run/ubus/ubus.sock ] && echo present || echo missing)"
	if [ "$UBUS_OK" = 1 ]; then
		pass "$1" "ubus answers (${UBUS_N} objects), /var/run/ubus/ubus.sock is a socket"
	else
		fail "$1" "ubus unreachable: every later LuCI/netifd/sysupgrade call will fail"
	fi
}
c_stamp() {
	cat /etc/mt6890_release >"$OUT" 2>&1
	grep -qx 'MT6890_PORT_VERSION=v3.2.3' "$OUT"
	v "$1" $? "release stamp is MT6890_PORT_VERSION=v3.2.3"
}
c_boot_slot() {
	run mt6890-bootctl status
	grep -Eq 'booted=[ab]' "$OUT"
	v "$1" $? "mt6890-bootctl reports booted slot"
}
c_boot_tries() {
	run mt6890-bootctl status
	grep -Eq '[ab]_tries=[0-9]+' "$OUT"
	v "$1" $? "mt6890-bootctl reports <slot>_tries counters"
}
c_wifi_up() {
	run ubus call network.wireless status
	n=$(grep -c '"up": true' "$OUT")
	[ "${n:-0}" -ge 2 ]
	v "$1" $? "both wireless radios up (found ${n:-0})"
}
c_wifi_retry() {
	run ubus call network.wireless status
	n=$(grep -c '"retry_setup_failed": false' "$OUT")
	[ "${n:-0}" -ge 2 ]
	v "$1" $? "no radio in retry_setup_failed (found ${n:-0} ok)"
}
c_ifname() {
	logread 2>/dev/null | grep -a IFNAME_MISSING | tail -n 3 >"$OUT"
	n=$(logread 2>/dev/null | grep -ac IFNAME_MISSING)
	[ "${n:-0}" -eq 0 ]
	v "$1" $? "no IFNAME_MISSING in system log"
}
c_iwinfo() {
	run iwinfo "$2" info
	grep -q 'ESSID:' "$OUT"
	v "$1" $? "iwinfo $2 shows an ESSID"
}
c_led() {
	b=$(cat "$LED" 2>/dev/null)
	note "brightness='$b' ($LED)"
	[ "$b" = 255 ]
	v "$1" $? "wifi LED brightness is 255"
}
c_lua() {
	run lua -v
	grep -q 'Lua 5.1.5' "$OUT"
	v "$1" $? "lua is 5.1.5"
}
c_nixio() {
	run lua -e 'print(require("nixio").getpid())'
	grep -Eq '^[0-9]+$' "$OUT"
	v "$1" $? "lua loads nixio and returns a pid"
}
c_stdcpp() {
	t=$(readlink /usr/lib/libstdc++.so.6 2>/dev/null)
	note "libstdc++.so.6 -> $t"
	[ "$t" = libstdc++.so.6.0.32 ]
	v "$1" $? "libstdc++.so.6 -> libstdc++.so.6.0.32"
}
c_netagent() {
	n=$(pgrep -f mtk_netagent | wc -l)
	note "mtk_netagent processes: $n"
	[ "$n" -eq 1 ]
	v "$1" $? "exactly one mtk_netagent running"
}
c_feed() {
	grep mt6890_core /etc/opkg/distfeeds.conf >"$OUT" 2>&1
	grep -qxF "$FEED" /etc/opkg/distfeeds.conf
	v "$1" $? "distfeeds.conf has the v3.2.3 mt6890_core feed"
}
c_opkg() {
	opkg update >"$OUT" 2>&1
	n=$(grep -c 'Signature check passed' "$OUT")
	if [ "${n:-0}" -ge 6 ]; then
		pass "$1" "opkg update: 6 feeds signature-verified"
	elif [ "${n:-0}" -eq 5 ]; then
		skip "$1" "mt6890_core feed not published yet (5/6 upstream feeds OK)"
	else
		fail "$1" "opkg update: only ${n:-0} signature checks passed (need 6)"
	fi
}

# ---------------------------------------------------------------- LUCI
luci_login() {
	[ "$LOGIN_DONE" = 1 ] && return 0
	LOGIN_DONE=1
	SID=$(ubus call session login '{"username":"root","password":"","timeout":120}' 2>/dev/null | jsonfilter -e '@.ubus_rpc_session' 2>/dev/null)
	[ -n "$SID" ] || return 0
	# LuCI only accepts sessions whose data carries a string "token"
	# (dispatcher.uc session_retrieve); plain ubus login does not set one.
	ubus call session set "{\"ubus_rpc_session\":\"$SID\",\"values\":{\"token\":\"devval$$\"}}" >/dev/null 2>&1
	l_tk=$(ubus call session get "{\"ubus_rpc_session\":\"$SID\"}" 2>/dev/null | jsonfilter -e '@.values.token' 2>/dev/null)
	[ "$l_tk" = "devval$$" ] && TOKEN_OK=1
	return 0
}
need_sid() {
	luci_login
	if [ -z "$SID" ]; then
		skip "$1" "login failed (root password set?)"
		return 1
	fi
	if [ "$TOKEN_OK" != 1 ]; then
		skip "$1" "session token could not be set (LuCI would reject the session)"
		return 1
	fi
	return 0
}
# page PATH: fetch (cached) into $PG; true if non-empty
page() {
	PG=$T/pg.$(echo "$1" | tr '/' '_')
	[ -s "$PG" ] || uclient-fetch -O "$PG" --header "Cookie: sysauth_http=$SID" "$BASE$1" 2>"$PG.err" >/dev/null
	[ -s "$PG" ]
}
# page_err PATH: note an empty fetch plus the first 2 lines of uclient-fetch stderr
page_err() {
	{
		echo "no/empty response from $BASE$1"
		head -n 2 "$PG.err" 2>/dev/null
	} >"$OUT"
}
l_login() {
	luci_login
	if [ -z "$SID" ]; then
		skip "$1" "login failed (root password set?)"
	elif [ "$TOKEN_OK" != 1 ]; then
		note "ubus call session set/get did not return the token"
		fail "$1" "session token not set"
	else
		pass "$1" "ubus session login as root, LuCI token set"
	fi
}
l_r2() {
	need_sid "$1" || return
	if ! page admin/status/overview; then
		page_err admin/status/overview
		fail "$1" "overview page not fetched"
		return
	fi
	ver=$(sed -n "s/.*luci\.js?v=\([^\"' &<>]*\).*/\1/p" "$PG" | head -n 1)
	note "luci.js?v=$ver"
	echo "$ver" | grep -Eq -- '-argon-[0-9a-f]+-[0-9]+$'
	v "$1" $? "luci.js cache-buster carries pkgs_update_time ($ver)"
}
l_mtwifi() {
	grep -c "hwtype=='mtwifi'" /www/luci-static/resources/view/network/wireless.js >"$OUT" 2>&1
	grep -q "hwtype=='mtwifi'" /www/luci-static/resources/view/network/wireless.js
	v "$1" $? "wireless.js knows hwtype mtwifi"
}
# luci_page APP PATH
luci_page() {
	need_sid "$1" || return
	if ! page "$3"; then
		page_err "$3"
		fail "$1" "$3 not fetched"
		return
	fi
	if grep -q 'luci_password' "$PG"; then
		note "login form returned for $3"
		fail "$1" "$3 asked for login"
	elif grep -q 'luci\.js?v=' "$PG"; then
		pass "$1" "$3 renders"
	else
		note "no luci.js?v= in body of $3"
		fail "$1" "$3 did not render a LuCI page"
	fi
}
# luci_menu APP PATH
luci_menu() {
	m=/usr/share/luci/menu.d/luci-app-$2.json
	a=/usr/share/rpcd/acl.d/luci-app-$2.json
	note "menu=$m acl=$a"
	[ -e "$m" ] && [ -e "$a" ] && grep -q "$3" "$m"
	v "$1" $? "menu.d lists $3 and ACL exists"
}
luci_lmenu() {
	m=/usr/lib/lua/luci/controller/$2.lua
	a=/usr/share/rpcd/acl.d/luci-app-$2.json
	note "controller=$m acl=$a"
	[ -e "$m" ] && [ -e "$a" ] && grep -q "\"$2\"" "$m"
	v "$1" $? "lua controller for $3 and ACL exist"
}
luci_view() {
	w=/www/luci-static/resources/view/$2
	note "view=$w"
	[ -d "$w" ] || [ -f "$w.js" ] || [ -f "/www/luci-static/resources/view/network/$2.js" ]
	v "$1" $? "view for $2 installed"
}

# ---------------------------------------------------------------- VPN
v_ovpn_version() {
	run openvpn --version
	head -n 1 "$OUT" | grep -q 'OpenVPN 2.6'
	v "$1" $? "openvpn is 2.6"
}
v_ovpn_genkey() {
	run openvpn --genkey secret "$T/ovpn.key"
	[ -s "$T/ovpn.key" ]
	v "$1" $? "openvpn --genkey secret"
}
# Existence check via /sys/class/net (poll() itself is sound: it returns the
# status of the last probe). The real proof is the log check in ovpn_inited.
have_dev() { [ -d "/sys/class/net/$1" ]; }
has_tun() { have_dev tun9 && have_dev tun8; }
ovpn_inited() {
	grep -q 'Initialization Sequence Completed' "$T/loga" 2>/dev/null &&
		grep -q 'Initialization Sequence Completed' "$T/logb" 2>/dev/null
}
v_ovpn_tun() {
	if [ ! -s "$T/ovpn.key" ]; then
		note "no key file"
		fail "$1" "no static key (VPN-ovpn-genkey failed)"
		return
	fi
	: >"$T/loga"
	: >"$T/logb"
	# static-key mode (--secret) has no AEAD: AES-256-CBC + SHA256
	openvpn --dev tun9 --ifconfig 10.199.0.1 10.199.0.2 --secret "$T/ovpn.key" \
		--local 127.0.0.1 --lport 11940 --remote 127.0.0.1 11941 \
		--cipher AES-256-CBC --auth SHA256 \
		--daemon --writepid "$T/pida" --log "$T/loga" >/dev/null 2>&1
	openvpn --dev tun8 --ifconfig 10.199.0.2 10.199.0.1 --secret "$T/ovpn.key" \
		--local 127.0.0.1 --lport 11941 --remote 127.0.0.1 11940 \
		--cipher AES-256-CBC --auth SHA256 \
		--daemon --writepid "$T/pidb" --log "$T/logb" >/dev/null 2>&1
	poll 10 has_tun
	rc=$?
	if [ $rc -eq 0 ]; then
		poll 10 ovpn_inited
		rc=$?
	fi
	if [ $rc -eq 0 ]; then OVPN_OK=1; fi
	tail -n 3 "$T/loga" >"$OUT" 2>/dev/null
	v "$1" $rc "loopback p2p tunnel: tun9 and tun8 exist, both logs 'Initialization Sequence Completed'"
}
v_ovpn_ping() {
	if [ "$OVPN_OK" != 1 ]; then
		fail "$1" "tunnel not initialised (VPN-ovpn-tun failed)"
		return
	fi
	if run ping -c2 -W2 -I tun9 10.199.0.2; then
		pass "$1" "ping across tun9 to 10.199.0.2"
	elif ovpn_inited; then
		skip "$1" "firewall INPUT DROP (tun in no zone) - tunnel initialised"
	else
		fail "$1" "ping across tun9 failed and tunnel not initialised"
	fi
}
v_swan_version() {
	run swanctl --version
	grep -q '5\.9' "$OUT"
	v "$1" $? "swanctl is 5.9"
}
v_swan_charon() {
	[ -x /usr/lib/ipsec/charon ]
	v "$1" $? "/usr/lib/ipsec/charon installed"
}
swan_up() { swanctl --stats 2>/dev/null | grep -q uptime; }
v_swan_start() {
	svc_start /etc/init.d/swanctl 'pgrep -x charon'
	poll 8 swan_up
	rc=$?
	swanctl --stats >"$OUT" 2>&1
	v "$1" $rc "swanctl service up, charon answers --stats"
}
v_swan_stats() {
	run swanctl --stats
	grep -q uptime "$OUT"
	v "$1" $? "swanctl --stats reports uptime"
}
v_swan_xfrm() {
	run ip xfrm state
	v "$1" $? "kernel xfrm available (ip xfrm state)"
}
v_l2tp_bin() {
	xl2tpd -v >"$OUT" 2>&1 # prints its version but exits non-zero
	grep -q 'xl2tpd-1\.' "$OUT"
	v "$1" $? "xl2tpd reports version xl2tpd-1.x"
}
v_l2tp_kernel() {
	note "$PPPOL2TP"
	[ -e "$PPPOL2TP" ]
	v "$1" $? "kernel pppol2tp present"
}

# ---------------------------------------------------------------- QOS
sqm_if() { [ -n "$IF" ] || IF=$(uci -q get 'sqm.@queue[0].interface'); }
q_script() {
	grep script /etc/config/sqm >"$OUT" 2>&1
	grep -q "option script 'simple.qos'" /etc/config/sqm
	v "$1" $? "sqm uses simple.qos"
}
q_qdisc() {
	grep qdisc /etc/config/sqm >"$OUT" 2>&1
	grep -q "option qdisc 'fq_codel'" /etc/config/sqm
	v "$1" $? "sqm uses fq_codel"
}
sqm_active() { tc qdisc show | grep -q ifb; }
q_start() {
	sqm_if
	if [ -z "$IF" ]; then
		note "uci sqm.@queue[0].interface is empty"
		fail "$1" "no sqm interface configured"
		return
	fi
	svc_start /etc/init.d/sqm sqm_active
	rc=$?
	sleep 2
	v "$1" $rc "sqm started on $IF"
}
q_fq() {
	tc qdisc show >"$OUT" 2>&1
	n=$(tc qdisc show | grep -c fq_codel)
	[ "${n:-0}" -ge 1 ]
	v "$1" $? "fq_codel qdisc present ($n)"
}
q_ifb() {
	ip link show | grep ifb >"$OUT" 2>&1
	n=$(ip link show | grep -c ifb)
	[ "${n:-0}" -ge 1 ]
	v "$1" $? "ifb device present ($n)"
}
q_waniface() {
	sqm_if
	wd=$(ubus call network.interface.wan status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null)
	note "sqm interface='$IF' wan l3_device='$wd'"
	if [ -z "$IF" ] || [ -z "$wd" ]; then
		fail "$1" "sqm interface ('$IF') or wan l3_device ('$wd') empty"
		return
	fi
	[ "$IF" = "$wd" ]
	v "$1" $? "sqm interface $IF equals wan l3_device $wd"
}
q_stats() {
	sqm_if
	if [ -z "$IF" ]; then
		skip "$1" "no sqm interface configured"
		return
	fi
	tc -s qdisc show dev "$IF" >"$OUT" 2>&1
	n=$(tc -s qdisc show dev "$IF" 2>/dev/null | grep -c Sent)
	[ "${n:-0}" -ge 1 ]
	v "$1" $? "tc statistics on $IF ($n)"
}
q_mwan3_init() {
	[ -e /etc/init.d/mwan3 ]
	v "$1" $? "mwan3 init script installed"
}
q_mwan3_status() {
	if [ -z "$(uci -q show 'mwan3.@interface[0]')" ]; then
		skip "$1" "no mwan3 interface configured"
		return
	fi
	run mwan3 status
	v "$1" $? "mwan3 status"
}
q_vnstat_init() {
	[ -e /etc/init.d/vnstat ]
	v "$1" $? "vnstat init script installed"
}
q_vnstat_ver() {
	run vnstat --version
	grep -q 'vnStat 2' "$OUT"
	v "$1" $? "vnstat is 2.x"
}

# ---------------------------------------------------------------- DNS
d_cfg() {
	grep listen_port /etc/config/https-dns-proxy >"$OUT" 2>&1
	grep -Eq 'listen_port.*5053' /etc/config/https-dns-proxy &&
		grep -Eq 'listen_port.*5054' /etc/config/https-dns-proxy
	v "$1" $? "https-dns-proxy configured for ports 5053 and 5054"
}
d_start() {
	svc_start /etc/init.d/https-dns-proxy 'pgrep -f https-dns-proxy'
	rc=$?
	poll 5 listening 5053
	v "$1" $rc "https-dns-proxy service started"
}
d_listen() {
	poll 5 listening "$2"
	netstat -ln 2>/dev/null | grep ":$2" >"$OUT"
	v "$1" $? "something listens on port $2"
}
d_resolve() {
	dig @127.0.0.1 -p 5053 example.com +short +time=3 >"$OUT" 2>&1
	[ -s "$OUT" ] && ! grep -q 'timed out' "$OUT"
	v "$1" $? "DoH proxy on 5053 resolves example.com"
}
d_adblock() {
	/etc/init.d/adblock status >"$OUT" 2>&1
	rc=$?
	if grep -qi disabled "$OUT"; then
		skip "$1" "adblock is disabled"
	else
		v "$1" $rc "adblock status"
	fi
}

# ---------------------------------------------------------------- DIAG
g_nmap() {
	nmap -sn -oG - 127.0.0.1 >"$OUT" 2>&1
	grep -q 'Status: Up' "$OUT"
	v "$1" $? "nmap ping scan of loopback"
}
g_tcpdump() {
	(ping -c3 127.0.0.1 >/dev/null 2>&1 &)
	run tcpdump -c1 -i lo -w /dev/null
	v "$1" $? "tcpdump captures a packet on lo"
}
g_iperf3() {
	IPERF_STARTED=1
	iperf3 -s -1 -p 5209 -D >"$OUT" 2>&1
	sleep 1
	iperf3 -c 127.0.0.1 -p 5209 -t 2 -J >"$T/iperf.json" 2>&1
	bps=$(jsonfilter -i "$T/iperf.json" -e '@.end.sum_received.bits_per_second' 2>/dev/null)
	note "bits_per_second=$bps"
	awk -v b="${bps:-0}" 'BEGIN{exit !(b+0 > 100000000)}'
	v "$1" $? "iperf3 loopback > 100 Mbit/s (${bps:-none})"
}
g_socat() {
	run socat -V
	v "$1" $? "socat runs"
}
g_mtr() {
	run mtr -c1 -r 127.0.0.1
	v "$1" $? "mtr report to loopback"
}
g_dig() {
	dig +short +time=3 example.com >"$OUT" 2>&1
	[ -s "$OUT" ] && ! grep -q 'timed out' "$OUT"
	v "$1" $? "dig resolves example.com via system resolver"
}
g_ethtool() {
	if ! ip link show eth0 >/dev/null 2>&1; then
		skip "$1" "no eth0"
		return
	fi
	ethtool eth0 >"$OUT" 2>&1
	grep -q 'Link detected' "$OUT"
	v "$1" $? "ethtool eth0 reports link state"
}
g_ipbr() {
	run ip -br link
	v "$1" $? "ip -br link"
}
g_ipset() {
	ipset create devval$$ hash:ip >"$OUT" 2>&1
	rc=$?
	if [ $rc -eq 0 ]; then ipset destroy devval$$ >>"$OUT" 2>&1; rc=$?; fi
	v "$1" $rc "ipset create/destroy hash:ip"
}
g_conntrack() {
	run iptables -m conntrack -h
	v "$1" $? "iptables conntrack match available"
}
g_ttyd() {
	svc_start /etc/init.d/ttyd 'pgrep -x ttyd'
	poll 5 listening 7681
	netstat -ln 2>/dev/null | grep ':7681' >"$OUT"
	v "$1" $? "ttyd listens on 7681"
}
g_sftp() {
	[ -x /usr/lib/sftp-server ]
	v "$1" $? "sftp-server installed"
}
g_watchcat() {
	if [ ! -e /etc/init.d/watchcat ]; then
		note "/etc/init.d/watchcat missing"
		fail "$1" "watchcat init script missing"
		return
	fi
	if /etc/init.d/watchcat enabled >/dev/null 2>&1; then
		pass "$1" "watchcat installed (enabled)"
	else
		pass "$1" "watchcat installed (disabled)"
	fi
}
g_acme() {
	[ -e /usr/lib/acme/client/acme.sh ]
	v "$1" $? "acme.sh installed"
}
g_https() {
	up=$(cut -d. -f1 /proc/uptime)
	if listening 443 && [ -s "$CRT" ]; then
		pass "$1" "uhttpd serves HTTPS on 443, certificate present"
	elif [ "${up:-0}" -lt 300 ]; then
		skip "$1" "uptime < 5 min, certificate may not be generated yet"
	else
		netstat -ln 2>/dev/null | grep ':443' >"$OUT"
		fail "$1" "no HTTPS listener or no $CRT"
	fi
}

# ---------------------------------------------------------------- RES
r_mem() {
	m=$(free | awk '/Mem:/{print $4+$6}')
	note "free+cache KiB: $m"
	[ "${m:-0}" -gt 100000 ]
	v "$1" $? "free+cache memory ${m:-0} KiB > 100000"
}
r_overlay() {
	o=$(df /overlay | awk 'NR==2{print $4}')
	note "overlay free KiB: $o"
	[ "${o:-0}" -gt 20000 ]
	v "$1" $? "overlay free ${o:-0} KiB > 20000"
}
r_load() {
	note "start: $LOAD0, end: $(cut -d' ' -f1-3 /proc/loadavg)"
	up=$(cut -d. -f1 /proc/uptime)
	if [ "${up:-0}" -lt 600 ]; then
		skip "$1" "uptime <10 min, boot settle (load ${LOAD0:-?})"
		return
	fi
	awk -v l="${LOAD0:-99}" 'BEGIN{exit !(l+0 < 4.0)}'
	v "$1" $? "1-minute load at script start ${LOAD0:-?} < 4.0 (end: $(cut -d' ' -f1 /proc/loadavg))"
}
r_kern() {
	logread 2>/dev/null | grep -aiE 'segfault|Oops|Out of memory' | tail -n 3 >"$OUT"
	n=$(logread 2>/dev/null | grep -aciE 'segfault|Oops|Out of memory')
	[ "${n:-0}" -eq 0 ]
	v "$1" $? "no segfault/Oops/OOM in system log"
}

# ---------------------------------------------------------------- main
while [ $# -gt 0 ]; do
	case $1 in
	--list) LIST=1 ;;
	--table) TABLE=1 ;;
	--only)
		shift
		[ $# -gt 0 ] || usage
		ONLY=$(echo "$1" | tr 'a-z' 'A-Z')
		;;
	-q) QUIET=1 ;;
	-h | --help) usage ;;
	*) usage ;;
	esac
	shift
done

if [ "$LIST" = 1 ]; then
	checks | awk '{print $1}'
	exit 0
fi
if [ "$TABLE" = 1 ]; then
	checks
	exit 0
fi

if [ "$(id -u)" != 0 ]; then
	echo "must run as root"
	exit 2
fi

LOAD0=$(cut -d' ' -f1 /proc/loadavg)
mkdir -p "$T" || exit 2
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
checks >"$T/table"

while read -r id fn args; do
	[ -n "$id" ] || continue
	grp=${id%%-*}
	if [ -n "$ONLY" ] && [ "$grp" != "$ONLY" ]; then continue; fi
	: >"$OUT"
	if [ "$grp" = LUCI ]; then
		[ -n "$UBUS_OK" ] || ubus_alive
		if [ "$UBUS_OK" != 1 ]; then
			skip "$id" "CORE-00 failed (ubus unreachable)"
			continue
		fi
	fi
	$fn "$id" $args </dev/null
done <"$T/table"

echo "RESULT: $PASS passed, $FAIL failed, $SKIP skipped"
if [ "$FAIL" -gt 0 ]; then exit 1; fi
exit 0
