#!/bin/sh
# Host test (v3.2.3 V1): scripts/device-validate.sh
# Syntax, id table, forbidden strings, and every absolute path / init script the
# script tests must exist in the built image ../build/verify-rootfs.
# Standalone: sh scripts/tests/device-validate.sh

HERE="$(cd "$(dirname "$0")" && pwd)"
TOP="$(cd "$HERE/../.." && pwd)"
S="$TOP/scripts/device-validate.sh"
ROOT="${VERIFY_ROOTFS:-$TOP/../build/verify-rootfs}"
T="$(mktemp -d "${TMPDIR:-/tmp}/devval-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

check "script exists" [ -f "$S" ]
check "rootfs exists ($ROOT)" [ -d "$ROOT" ]
check "sh -n" sh -n "$S"

sh "$S" --list >"$T/ids" 2>&1
check "--list exit 0" [ $? -eq 0 ]
n=$(wc -l <"$T/ids")
check "--list has >= 60 ids ($n)" [ "$n" -ge 60 ]
for g in CORE LUCI VPN QOS DNS DIAG RES; do
	check "group $g present" grep -q "^$g-" "$T/ids"
done
check "ids unique" [ "$(sort "$T/ids" | uniq -d | wc -l)" -eq 0 ]
check "ids well-formed" [ "$(grep -Evc '^[A-Z]+-[A-Za-z0-9.-]+$' "$T/ids")" -eq 0 ]
for i in CORE-00 CORE-01 LUCI-sqm-menu VPN-ovpn-tun QOS-sqm-waniface; do
	check "id $i" grep -qx "$i" "$T/ids"
done
# V1c regressions
check "LuCI session token is set" grep -q 'session set' "$S"
check "single static-key cipher, no fallback loop" sh -c "! grep -q 'for ex in' '$S' && grep -q -- '--cipher AES-256-CBC --auth SHA256' '$S'"
check "xl2tpd judged by output" grep -q "xl2tpd-1" "$S"
check "load captured at script start" grep -q '^LOAD0=\$(' "$S"
# V1d regressions
check "CORE-00 is the first id" [ "$(head -n 1 "$T/ids")" = CORE-00 ]
check "CORE-00 tests the ubus socket" grep -q '\[ -S /var/run/ubus/ubus.sock \]' "$S"
check "LUCI group skipped when CORE-00 failed" grep -q 'CORE-00 failed' "$S"
check "R2 regex anchors only the tail" grep -q -- "-argon-\[0-9a-f\]+-\[0-9\]+\$'" "$S"
check "R2 regex has no ^[0-9.]+ prefix" sh -c "! grep -q -- \"'^\\[0-9.\\]+-argon\" '$S'"
check "RES-load skips under 600 s uptime" grep -q 'boot settle' "$S"
check "no check function missing" sh -c "sh '$S' --table | awk '{print \$2}' | sort -u | while read f; do grep -q \"^\$f()\" '$S' || exit 1; done"

for f in 'killall' 'wifi down' 'wifi up' ' reboot' 'sysupgrade ' 'uci set network' \
	'uci set wireless' 'uci set firewall' 'cci_mdinit'; do
	# the CORE-00 FAIL text names sysupgrade as a victim, it never runs it
	if grep -v 'ubus unreachable' "$S" | grep -qF -- "$f"; then bad "forbidden string absent: '$f'"; else ok "forbidden string absent: '$f'"; fi
done
for f in 'mtk_netagent' 'netifd'; do
	# only allowed as read-only probes
	if grep -E "(kill|stop|restart).*$f" "$S" | grep -v pgrep >/dev/null; then bad "no action on $f"; else ok "no action on $f"; fi
done
check "no write to protected /etc/config files" sh -c "! grep -E '>>?[[:space:]]*/etc/config/(network|wireless|firewall|dhcp|system)' '$S'"
check "has trap EXIT" grep -q 'trap cleanup EXIT' "$S"
check "removes temp dir" grep -q 'rm -rf "\$T"' "$S"

# --- paths tested by the script must exist in the image
grep -oE '\[ !? ?-[exfd] "?/[^] "]+' "$S" | sed 's/.*-[exfd] "*//' | grep -v '\$' | sort -u >"$T/paths"
grep -oE '/etc/init\.d/[A-Za-z0-9._-]+' "$S" | sort -u >>"$T/paths"
# LuCI view/menu/ACL paths, expanded from the app table
sed -n '/^APPS="/,/"$/p' "$S" | sed 's/^APPS="//; s/"$//' | while IFS=: read app p; do
	[ -n "$app" ] || continue
	echo "/usr/share/luci/menu.d/luci-app-$app.json"
	echo "/usr/share/rpcd/acl.d/luci-app-$app.json"
	if [ -d "$ROOT/www/luci-static/resources/view/$app" ]; then
		echo "/www/luci-static/resources/view/$app"
	elif [ -f "$ROOT/www/luci-static/resources/view/$app.js" ]; then
		echo "/www/luci-static/resources/view/$app.js"
	else
		echo "/www/luci-static/resources/view/network/$app.js"
	fi
done >>"$T/paths"
cat >>"$T/paths" <<'EOF'
/etc/mt6890_release
/etc/opkg/distfeeds.conf
/etc/config/sqm
/etc/config/https-dns-proxy
/usr/lib/lua/luci/controller/openvpn.lua
/usr/share/rpcd/acl.d/luci-app-openvpn.json
/www/luci-static/resources/view/network/wireless.js
/usr/lib/libstdc++.so.6
EOF
sort -u "$T/paths" >"$T/paths.u"
np=$(wc -l <"$T/paths.u")
check "extracted paths ($np) >= 25" [ "$np" -ge 25 ]
missing=0
while read -r p; do
	[ -n "$p" ] || continue
	if [ -e "$ROOT$p" ] || [ -L "$ROOT$p" ]; then :; else
		echo "  missing in image: $p"
		missing=$((missing + 1))
	fi
done <"$T/paths.u"
check "all tested paths exist in verify-rootfs (missing $missing)" [ "$missing" -eq 0 ]

# --- content facts
check "release stamp v3.2.3" grep -qx 'MT6890_PORT_VERSION=v3.2.3' "$ROOT/etc/mt6890_release"
check "feed line in distfeeds" grep -qxF 'src/gz mt6890_core https://github.com/Mr-JoE1/openwrt-mt6890/releases/download/v3.2.3' "$ROOT/etc/opkg/distfeeds.conf"
check "sqm simple.qos" grep -q "option script 'simple.qos'" "$ROOT/etc/config/sqm"
check "sqm fq_codel" grep -q "option qdisc 'fq_codel'" "$ROOT/etc/config/sqm"
check "hdp 5053" grep -Eq 'listen_port.*5053' "$ROOT/etc/config/https-dns-proxy"
check "hdp 5054" grep -Eq 'listen_port.*5054' "$ROOT/etc/config/https-dns-proxy"
check "wireless.js mtwifi" grep -q "hwtype=='mtwifi'" "$ROOT/www/luci-static/resources/view/network/wireless.js"
check "libstdc++ link target" [ "$(readlink "$ROOT/usr/lib/libstdc++.so.6")" = libstdc++.so.6.0.32 ]
check "openvpn controller names openvpn" grep -q '"openvpn"' "$ROOT/usr/lib/lua/luci/controller/openvpn.lua"
for app in strongswan-swanctl sqm mwan3 ttyd commands vnstat2 https-dns-proxy adblock acme watchcat mt6890; do
	p=$(sed -n "s/^$app:\(.*\)\$/\1/p;s/^APPS=\"$app:\(.*\)\$/\1/p" "$S" | head -n 1)
	[ -n "$p" ] && check "menu.d $app lists $p" grep -q "$p" "$ROOT/usr/share/luci/menu.d/luci-app-$app.json" || bad "app table has $app"
done

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
