# /etc/profile.d/20-mt6890-status.sh - login status block (v3.2.1 G4).
# NOT IN STOCK. Sourced by /etc/profile for interactive shells only.
# Never blocks or fails login: every command is guarded, no errexit option is set,
# the single modem call runs under an 8 s watchdog and is cached for 60 s.
# busybox ash: no arrays, no [[ ]].
# Test hooks: MT6890_STATUS_ETC (default /etc), MT6890_STATUS_CACHE.

case "$-" in
*i*) ;;
*) return 0 2>/dev/null || exit 0 ;;
esac

# mipc_wan_cli has no timeout of its own (blocks forever when the MIPC server
# is down), so cap it exactly like mtkmipc_cli in proto/mtkmipc.sh does.
# Runs inside $( ) so the shell prints no job-control notices; the CLI writes
# to a file, not the pipe, so a killed straggler cannot hold the $( ) open.
mt6890_st_cli() {
	local tmp="/tmp/mt6890-status.$$" pid i=0
	mipc_wan_cli "$@" >"$tmp" 2>/dev/null &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		i=$((i + 1))
		if [ "$i" -ge 8 ]; then
			kill "$pid" 2>/dev/null
			wait "$pid" 2>/dev/null
			rm -f "$tmp"
			return 124
		fi
		sleep 1
	done
	wait "$pid" 2>/dev/null
	cat "$tmp" 2>/dev/null
	rm -f "$tmp"
	return 0
}

# Cellular registration: one CLI call at most, cached 60 s as "epoch\ntext".
mt6890_st_cell() {
	local cache="${MT6890_STATUS_CACHE:-/tmp/mt6890-status.cache}"
	local now ts val
	now="$(date +%s 2>/dev/null)"
	case "$now" in ''|*[!0-9]*) now=0 ;; esac
	if [ -f "$cache" ]; then
		ts="$(sed -n 1p "$cache" 2>/dev/null)"
		case "$ts" in
		''|*[!0-9]*) ;;
		*)
			if [ "$now" -ge "$ts" ] && [ $((now - ts)) -lt 60 ]; then
				sed -n 2p "$cache" 2>/dev/null
				return 0
			fi
			;;
		esac
	fi
	command -v mipc_wan_cli >/dev/null 2>&1 || { echo "n/a"; return 0; }
	val="$(mt6890_st_cli --show_register_status 2>/dev/null | sed -n 1p | sed 's/^MIPC_NW_REGISTER_STATE_//')"
	[ -n "$val" ] || val="n/a"
	[ "$now" -gt 0 ] && printf '%s\n%s\n' "$now" "$val" >"$cache" 2>/dev/null
	echo "$val"
	return 0
}

mt6890_st_row() {
	[ -n "$2" ] || set -- "$1" "n/a"
	printf ' %-10s %s\n' "$1:" "$2"
}

mt6890_st_main() {
	local etc="${MT6890_STATUS_ETC:-/etc}"
	local port rel rev slot host lan wan wifi cell

	port="$(sed -n 's/^MT6890_PORT_VERSION=//p' "$etc/mt6890_release" 2>/dev/null | sed -n 1p | tr -d "'\"")"
	rel="$(sed -n "s/^DISTRIB_RELEASE=//p" "$etc/openwrt_release" 2>/dev/null | sed -n 1p | tr -d "'\"")"
	rev="$(sed -n "s/^DISTRIB_REVISION=//p" "$etc/openwrt_release" 2>/dev/null | sed -n 1p | tr -d "'\"")"

	slot=""
	command -v mt6890-bootctl >/dev/null 2>&1 &&
		slot="$(mt6890-bootctl status 2>/dev/null | grep '^booted=' | sed -n 1p | sed 's/^booted=//')"

	host="$(uname -n 2>/dev/null)"

	lan=""
	command -v uci >/dev/null 2>&1 &&
		lan="$(uci -q get network.lan.ipaddr 2>/dev/null | sed -n 1p)"

	wan=""
	if command -v ubus >/dev/null 2>&1; then
		if command -v jsonfilter >/dev/null 2>&1; then
			wan="$(ubus call network.interface.wan status 2>/dev/null |
				jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null | sed -n 1p)"
		else
			wan="$(ubus call network.interface.wan status 2>/dev/null |
				sed -n 's/.*"address": *"\([0-9][0-9.]*\)".*/\1/p' | sed -n 1p)"
		fi
	fi

	wifi=""
	command -v uci >/dev/null 2>&1 &&
		wifi="$(uci -q show wireless 2>/dev/null | grep '\.ssid=' |
			sed -e "s/^[^=]*=//" -e "s/^'//" -e "s/'\$//" |
			tr '\n' ',' | sed -e 's/,$//' -e 's/,/, /g')"

	cell="$(mt6890_st_cell)"

	mt6890_st_row "Port" "$port"
	mt6890_st_row "OpenWrt" "${rel:+$rel${rev:+ ($rev)}}"
	mt6890_st_row "Boot slot" "$slot"
	mt6890_st_row "Hostname" "$host"
	mt6890_st_row "LAN IPv4" "$lan"
	mt6890_st_row "WAN IPv4" "$wan"
	mt6890_st_row "Wi-Fi" "$wifi"
	mt6890_st_row "Cellular" "$cell"
	echo
	return 0
}

mt6890_st_main || true
unset -f mt6890_st_cli mt6890_st_cell mt6890_st_row mt6890_st_main 2>/dev/null
true
