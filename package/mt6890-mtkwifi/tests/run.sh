#!/bin/sh
# Host tests for the mtwifi netifd wireless handler. POSIX sh; no root, no
# network, no vendor bytes (synthetic l1profile/.dat built below).
#
# The handler is run the way netifd runs it:
#   mtwifi.sh mtwifi setup|teardown <device> '<json>'      and   '' dump
# with the real netifd-wireless.sh (wifi-scripts) + utils.sh (staging) and the
# host jshn. Mocks: datconf (argv + edits the fake .dat), /sbin/wifi (argv +
# toggles fake sysfs flags), ubus (records network.wireless notify payloads).
# DRV_SHELL: shell to run the handler with (jshn.sh needs ash/bash, not dash).

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
DRV="$PKG/files/lib/netifd/wireless/mtwifi.sh"

if [ -z "${DRV_SHELL:-}" ]; then
	if command -v busybox >/dev/null 2>&1; then DRV_SHELL="busybox ash"
	else DRV_SHELL=bash; fi
fi

JSHN_SH="$TOP/staging_dir/host/share/libubox/jshn.sh"
WLSH="$TOP/package/network/config/wifi-scripts/files/lib/netifd/netifd-wireless.sh"
UTILS="$(ls "$TOP"/staging_dir/target-*/root-*/lib/netifd/utils.sh 2>/dev/null | head -n1)"
[ -f "$JSHN_SH" ] && [ -x "$TOP/staging_dir/host/bin/jshn" ] || { echo "missing host jshn"; exit 2; }
[ -f "$WLSH" ] || { echo "missing netifd-wireless.sh"; exit 2; }
[ -f "$UTILS" ] || { echo "missing netifd utils.sh in staging"; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/mtwifi-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

mkdir -p "$T/root/lib/netifd/wireless" "$T/bin" "$T/wl/mediatek" "$T/sys/ra0" "$T/sys/rai0"
sed "s|/usr/share/libubox/jshn.sh|$JSHN_SH|" "$WLSH" > "$T/root/lib/netifd/netifd-wireless.sh"
cp "$UTILS" "$T/root/lib/netifd/utils.sh"
cp "$DRV" "$T/root/lib/netifd/wireless/mtwifi.sh"
cp "$HERE/mock-datconf" "$T/bin/datconf"
cp "$HERE/mock-wifi" "$T/bin/wifi"
cp "$HERE/mock-iwpriv" "$T/bin/iwpriv"
cp "$HERE/mock-iwinfo" "$T/bin/iwinfo"
cat > "$T/bin/ubus" <<'EOF'
#!/bin/sh
for a in "$@"; do last="$a"; done
echo "$last" >> "$MOCK_UBUS_LOG"
EOF
chmod +x "$T/bin/datconf" "$T/bin/wifi" "$T/bin/ubus" "$T/bin/iwpriv" "$T/bin/iwinfo"

# synthetic l1profile, same keys/shape as the stock MT7915D DBDC one
cat > "$T/wl/l1profile.dat" <<EOF
Default
INDEX0=MT7915D
INDEX0_profile_path=$T/wl/mediatek/b0.dat;$T/wl/mediatek/b1.dat
INDEX0_init_script=/lib/wifi/mt7615e.lua;/lib/wifi/mt7615e.lua
INDEX0_init_compatible=mt7615e;mt7615e
INDEX0_main_ifname=ra0;rai0
INDEX0_ext_ifname=ra;rai
INDEX0_apcli_ifname=apcli;apclii
EOF
mkdat() { # <file> <WirelessMode> <Channel> <ssid>
	cat > "$1" <<EOF
Default
AuthMode=OPEN
AutoChannelSelect=0
BssidNum=1
Channel=$3
CountryCode=US
EncrypType=NONE
HideSSID=0
HT_BW=1
NoForwarding=0
SSID1=$4
VHT_BW=0
WirelessMode=$2
WPAPSK1=
EOF
}
reset_state() {
	mkdat "$T/wl/mediatek/b0.dat" 16 6 tmpl24
	mkdat "$T/wl/mediatek/b1.dat" 17 36 tmpl5
	mkdir -p "$T/sys/ra0" "$T/sys/rai0"
	echo 0x1002 > "$T/sys/ra0/flags"
	echo 0x1002 > "$T/sys/rai0/flags"
	: > "$MOCK_DATCONF_LOG"; : > "$MOCK_WIFI_LOG"; : > "$MOCK_UBUS_LOG"; : > "$MOCK_IWPRIV_LOG"
	rm -rf "$MTWIFI_STATE"
	rm -f "$MOCK_IWINFO_DIR"/*.essid
}

export PATH="$T/bin:$TOP/staging_dir/host/bin:$PATH"
export NETIFD_MAIN_DIR="$T/root/lib/netifd"
export MTWIFI_L1PROFILE="$T/wl/l1profile.dat" MTWIFI_SYSNET="$T/sys"
export MTWIFI_WIFI="$T/bin/wifi" MTWIFI_DATCONF="$T/bin/datconf" MTWIFI_LOCK="$T/mtwifi.lock"
export MTWIFI_IWPRIV="$T/bin/iwpriv" MTWIFI_STATE="$T/state" MOCK_IWPRIV_LOG="$T/iwpriv.log"
export MTWIFI_IWINFO="$T/bin/iwinfo" MOCK_IWINFO_DIR="$T/iwinfo"
mkdir -p "$MOCK_IWINFO_DIR"
export MOCK_DATCONF_LOG="$T/datconf.log" MOCK_WIFI_LOG="$T/wifi.log" MOCK_UBUS_LOG="$T/ubus.log"

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
empty() { [ ! -s "$1" ]; }

drv() { # drv <setup|teardown> <device> <json>
	(cd "$T/root/lib/netifd/wireless" && $DRV_SHELL ./mtwifi.sh mtwifi "$@") > "$T/out" 2>&1
}
# json <device-config> <iface-config> [<iface2-config>]
json() {
	if [ $# -ge 3 ]; then
		printf '{"config":{%s},"interfaces":{"0":{"config":{%s}},"1":{"config":{%s}}}}' "$1" "$2" "$3"
	else
		printf '{"config":{%s},"interfaces":{"0":{"config":{%s}}}}' "$1" "$2"
	fi
}

reset_state

# ---- dump: netifd handler registration
(cd "$T/root/lib/netifd/wireless" && $DRV_SHELL ./mtwifi.sh '' dump) > "$T/dump" 2>&1
check "dump: driver name mtwifi" has "$T/dump" '"name": "mtwifi"'
check "dump: device option main_ifname" has "$T/dump" '"main_ifname"'
check "dump: iface option hidden" has "$T/dump" '"hidden"'

# ---- detect lists both radios with the right band
$DRV_SHELL "$DRV" detect > "$T/detect" 2>&1
check "detect: ra0 wifi-device"  has "$T/detect" "config wifi-device 'ra0'"
check "detect: rai0 wifi-device" has "$T/detect" "config wifi-device 'rai0'"
check "detect: ra0 band 2g"  sh -c "grep -A3 \"wifi-device 'ra0'\" '$T/detect' | grep -q \"band '2g'\""
check "detect: rai0 band 5g" sh -c "grep -A3 \"wifi-device 'rai0'\" '$T/detect' | grep -q \"band '5g'\""
check "detect: type mtwifi x2" [ "$(grep -c "type 'mtwifi'" "$T/detect")" -eq 2 ]

# ---- up 2.4G: ssid+psk+channel to ra0's profile (b0) only
reset_state
drv setup ra0 "$(json '"main_ifname":"ra0","band":"2g","channel":"11","htmode":"HT20","country":"DE"' \
	'"mode":"ap","ssid":"DWR-2000M","encryption":"psk2","key":"secretpass1"')"
rc=$?
check "up ra0: rc 0" [ "$rc" -eq 0 ]
check "up ra0: SSID1 -> b0"    has "$MOCK_DATCONF_LOG" "datconf|-f|$T/wl/mediatek/b0.dat|set|SSID1|DWR-2000M"
check "up ra0: WPAPSK1 -> b0"  has "$MOCK_DATCONF_LOG" "datconf|-f|$T/wl/mediatek/b0.dat|set|WPAPSK1|secretpass1"
check "up ra0: Channel 11 -> b0" has "$MOCK_DATCONF_LOG" "datconf|-f|$T/wl/mediatek/b0.dat|set|Channel|11"
check "up ra0: AuthMode WPA2PSK" has "$MOCK_DATCONF_LOG" "b0.dat|set|AuthMode|WPA2PSK"
check "up ra0: EncrypType AES"   has "$MOCK_DATCONF_LOG" "b0.dat|set|EncrypType|AES"
check "up ra0: HT_BW 0 (HT20)"   has "$MOCK_DATCONF_LOG" "b0.dat|set|HT_BW|0"
check "up ra0: no VHT_BW on 2g"  hasnt "$MOCK_DATCONF_LOG" "VHT_BW"
check "up ra0: CountryCode DE"   has "$MOCK_DATCONF_LOG" "b0.dat|set|CountryCode|DE"
check "up ra0: 5G profile untouched" hasnt "$MOCK_DATCONF_LOG" "b1.dat"
check "up ra0: .dat really edited" has "$T/wl/mediatek/b0.dat" "SSID1=DWR-2000M"
check "up ra0: whole-card wifi down then up (no devname)" \
	[ "$(cat "$MOCK_WIFI_LOG")" = "wifi down
wifi up" ]
check "up ra0: iwpriv ra0 set SSID" has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=DWR-2000M"
check "up ra0: card-applied marker written" [ -e "$MTWIFI_STATE/card-applied" ]
check "up ra0: ubus add vif ifname ra0" has "$MOCK_UBUS_LOG" '"ifname": "ra0"'
check "up ra0: ubus set_up (command 0)" has "$MOCK_UBUS_LOG" '"command": 0'
check "up ra0: sysfs flags up" [ "$(cat "$T/sys/ra0/flags")" = 0x1003 ]

# ---- up 5G with two BSS: second vif is rai1, per-BSS lists
reset_state
drv setup rai0 "$(json '"main_ifname":"rai0","band":"5g","channel":"100","htmode":"VHT80"' \
	'"mode":"ap","ssid":"DWR-2000M-5G","encryption":"psk2","key":"secretpass5"' \
	'"mode":"ap","ssid":"guest5","encryption":"none","hidden":"1"')"
rc=$?
check "up rai0: rc 0" [ "$rc" -eq 0 ]
check "up rai0: SSID1 -> b1"   has "$MOCK_DATCONF_LOG" "datconf|-f|$T/wl/mediatek/b1.dat|set|SSID1|DWR-2000M-5G"
check "up rai0: WPAPSK1 -> b1" has "$MOCK_DATCONF_LOG" "b1.dat|set|WPAPSK1|secretpass5"
check "up rai0: Channel 100"   has "$MOCK_DATCONF_LOG" "b1.dat|set|Channel|100"
check "up rai0: SSID2 guest5"  has "$MOCK_DATCONF_LOG" "b1.dat|set|SSID2|guest5"
check "up rai0: BssidNum 2"    has "$MOCK_DATCONF_LOG" "b1.dat|set|BssidNum|2"
check "up rai0: AuthMode list" has "$MOCK_DATCONF_LOG" "b1.dat|set|AuthMode|WPA2PSK;OPEN"
check "up rai0: EncrypType list" has "$MOCK_DATCONF_LOG" "b1.dat|set|EncrypType|AES;NONE"
check "up rai0: HideSSID list" has "$MOCK_DATCONF_LOG" "b1.dat|set|HideSSID|0;1"
check "up rai0: VHT_BW 1 (VHT80)" has "$MOCK_DATCONF_LOG" "b1.dat|set|VHT_BW|1"
check "up rai0: 2.4G profile untouched" hasnt "$MOCK_DATCONF_LOG" "b0.dat"
check "up rai0: no WPAPSK2 for open BSS" hasnt "$MOCK_DATCONF_LOG" "WPAPSK2"
check "up rai0: vif rai0 + rai1" sh -c "grep -qF '\"ifname\": \"rai0\"' '$MOCK_UBUS_LOG' && grep -qF '\"ifname\": \"rai1\"' '$MOCK_UBUS_LOG'"
check "up rai0: bare wifi up" [ "$(grep -c '^wifi up$' "$MOCK_WIFI_LOG")" -eq 1 ]
check "up rai0: iwpriv rai0 set SSID" has "$MOCK_IWPRIV_LOG" "iwpriv|rai0|set|SSID=DWR-2000M-5G"

# ---- auto channel
reset_state
drv setup ra0 "$(json '"main_ifname":"ra0","channel":"auto"' '"mode":"ap","ssid":"a","encryption":"none"')"
check "auto channel: AutoChannelSelect 3" has "$MOCK_DATCONF_LOG" "b0.dat|set|AutoChannelSelect|3"
check "auto channel: Channel 0" has "$MOCK_DATCONF_LOG" "b0.dat|set|Channel|0"

# ---- down
reset_state
echo 0x1003 > "$T/sys/rai0/flags"
mkdir -p "$MTWIFI_STATE"; : > "$MTWIFI_STATE/card-applied"
drv teardown rai0 "$(json '"main_ifname":"rai0"' '"mode":"ap","ssid":"x"')"
check "down rai0: no wifi call (netifd setup reloads the card)" empty "$MOCK_WIFI_LOG"
check "down rai0: no profile writes" empty "$MOCK_DATCONF_LOG"
check "down rai0: card-applied marker removed" [ ! -e "$MTWIFI_STATE/card-applied" ]

# ---- status (canned sysfs + .dat)
reset_state
echo 0x1003 > "$T/sys/ra0/flags"
$DRV_SHELL "$DRV" status > "$T/status" 2>&1
check "status: ra0 up 2g ch6"   has "$T/status" "ra0 devname=MT7915D.1.1 band=2g state=up channel=6 ssid=tmpl24 auth=OPEN"
check "status: rai0 down 5g ch36" has "$T/status" "rai0 devname=MT7915D.1.2 band=5g state=down channel=36 ssid=tmpl5"

# ---- wrong-band option rejection (nothing applied, radio not bounced)
for case in \
	"band=2g on rai0|rai0|\"main_ifname\":\"rai0\",\"band\":\"2g\"|WRONG_BAND" \
	"band=5g on ra0|ra0|\"main_ifname\":\"ra0\",\"band\":\"5g\"|WRONG_BAND" \
	"channel 36 on ra0|ra0|\"main_ifname\":\"ra0\",\"channel\":\"36\"|WRONG_BAND_CHANNEL" \
	"channel 6 on rai0|rai0|\"main_ifname\":\"rai0\",\"channel\":\"6\"|WRONG_BAND_CHANNEL" \
	"VHT80 on ra0|ra0|\"main_ifname\":\"ra0\",\"htmode\":\"VHT80\"|WRONG_BAND_HTMODE"
do
	what="${case%%|*}"; r="${case#*|}"; dev="${r%%|*}"; r="${r#*|}"; cfg="${r%|*}"; err="${r##*|}"
	reset_state
	drv setup "$dev" "$(json "$cfg" '"mode":"ap","ssid":"x","encryption":"psk2","key":"secretpass1"')"
	rc=$?
	check "reject $what: rc!=0" [ "$rc" -ne 0 ]
	check "reject $what: $err reported" has "$T/out" "Device setup failed: $err"
	check "reject $what: no datconf"  empty "$MOCK_DATCONF_LOG"
	check "reject $what: no wifi up"  hasnt "$MOCK_WIFI_LOG" "wifi up"
done

# ---- other input validation
reset_state
drv setup ra0 "$(json '"main_ifname":"ra0"' '"mode":"ap","ssid":"x","encryption":"psk2","key":"short"')"
check "reject short psk: INVALID_KEY" has "$T/out" "Device setup failed: INVALID_KEY"
check "reject short psk: no datconf" empty "$MOCK_DATCONF_LOG"
reset_state
drv setup ra0 "$(json '"main_ifname":"ra0"' '"mode":"ap","ssid":"x","encryption":"wep-open","key":"12345"')"
check "reject wep: UNSUPPORTED_ENCRYPTION" has "$T/out" "Device setup failed: UNSUPPORTED_ENCRYPTION"

# ---- shipped default UCI
U="$PKG/files/etc/config/wireless"
check "uci: two device sections type mtwifi" [ "$(grep -c "option type 'mtwifi'" "$U")" -eq 2 ]
check "uci: ra0 main_ifname"  has "$U" "option main_ifname 'ra0'"
check "uci: rai0 main_ifname" has "$U" "option main_ifname 'rai0'"
check "uci: no key in image"  hasnt "$U" "option key"

# ---- v3.2.2 H1: single-card serialization, carrier wait, profile verify
cp "$HERE/mock-wifi-serial" "$T/bin/wifi-serial"
cp "$HERE/mock-datconf-drop" "$T/bin/datconf-drop"
cp "$HERE/mock-datconf-barrier" "$T/bin/datconf-barrier"
chmod +x "$T/bin/wifi-serial" "$T/bin/datconf-drop" "$T/bin/datconf-barrier"
export MTWIFI_LOCK="$T/mtwifi.lock" MOCK_BUSY="$T/card.busy" MOCK_OVERLAP="$T/overlap.log"
serial_reset() {
	reset_state
	rm -rf "$MOCK_BUSY" "$MOCK_OVERLAP"
	echo 0 > "$T/sys/ra0/carrier"; echo 0 > "$T/sys/rai0/carrier"
}
J24="$(json '"main_ifname":"ra0","band":"2g"' '"mode":"ap","ssid":"serial24","encryption":"psk2","key":"secretpass1"')"
J5="$(json '"main_ifname":"rai0","band":"5g"' '"mode":"ap","ssid":"serial5","encryption":"psk2","key":"secretpass5"')"

serial_reset
export MTWIFI_WIFI="$T/bin/wifi-serial" MTWIFI_UP_WAIT=5
# both radios finish their .dat writes before either reloads the card
rm -rf "$T/barrier"; mkdir -p "$T/barrier"
export MOCK_BARRIER_DIR="$T/barrier" MOCK_BARRIER_N=2 MTWIFI_DATCONF="$T/bin/datconf-barrier"
(cd "$T/root/lib/netifd/wireless" && $DRV_SHELL ./mtwifi.sh mtwifi setup ra0 "$J24" > "$T/out.a" 2>&1; echo $? > "$T/rc.a") &
pa=$!
(cd "$T/root/lib/netifd/wireless" && $DRV_SHELL ./mtwifi.sh mtwifi setup rai0 "$J5" > "$T/out.b" 2>&1; echo $? > "$T/rc.b") &
pb=$!
wait "$pa" "$pb"
export MTWIFI_DATCONF="$T/bin/datconf"
check "concurrent ra0+rai0: both rc 0" [ "$(cat "$T/rc.a")$(cat "$T/rc.b")" = 00 ]
check "concurrent: mock saw no overlap" [ ! -e "$MOCK_OVERLAP" ]
check "concurrent: ra0 profile applied"  has "$T/wl/mediatek/b0.dat" "SSID1=serial24"
check "concurrent: rai0 profile applied" has "$T/wl/mediatek/b1.dat" "SSID1=serial5"
check "concurrent: both carriers 1" [ "$(cat "$T/sys/ra0/carrier")$(cat "$T/sys/rai0/carrier")" = 11 ]
check "concurrent: exactly one bare wifi up"   [ "$(grep -c '^[0-9]* wifi up$' "$MOCK_WIFI_LOG")" -eq 1 ]
check "concurrent: exactly one bare wifi down" [ "$(grep -c '^[0-9]* wifi down$' "$MOCK_WIFI_LOG")" -eq 1 ]
check "concurrent: no devname wifi call" hasnt "$MOCK_WIFI_LOG" "DEVNAME"
check "concurrent: iwpriv ra0 SSID=serial24"  has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=serial24"
check "concurrent: iwpriv rai0 SSID=serial5"  has "$MOCK_IWPRIV_LOG" "iwpriv|rai0|set|SSID=serial5"
check "concurrent: exactly two iwpriv calls" [ "$(wc -l < "$MOCK_IWPRIV_LOG")" -eq 2 ]
check "concurrent: both vifs reported up" sh -c "grep -qF '\"ifname\": \"ra0\"' '$MOCK_UBUS_LOG' && grep -qF '\"ifname\": \"rai0\"' '$MOCK_UBUS_LOG'"

# second setup of the same radio, .dat unchanged -> zero wifi calls
: > "$MOCK_WIFI_LOG"; : > "$MOCK_DATCONF_LOG"; : > "$MOCK_IWPRIV_LOG"
drv setup ra0 "$J24"
rc=$?
check "unchanged .dat: rc 0" [ "$rc" -eq 0 ]
check "unchanged .dat: zero wifi calls" empty "$MOCK_WIFI_LOG"
check "unchanged .dat: zero datconf writes" empty "$MOCK_DATCONF_LOG"
check "unchanged .dat: iwpriv SSID still applied" has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=serial24"
# a changed .dat (newer than the marker) forces one more whole-card reload
sleep 1
J24b="$(json '"main_ifname":"ra0","band":"2g"' '"mode":"ap","ssid":"serial24b","encryption":"psk2","key":"secretpass1"')"
: > "$MOCK_WIFI_LOG"
drv setup ra0 "$J24b"
rc=$?
check "changed .dat: rc 0" [ "$rc" -eq 0 ]
check "changed .dat: one more bare down+up" [ "$(grep -c '^[0-9]* wifi \(up\|down\)$' "$MOCK_WIFI_LOG")" -eq 2 ]
# teardown invalidates the marker -> next setup reloads
drv teardown ra0 "$J24b"
: > "$MOCK_WIFI_LOG"
drv setup ra0 "$J24b"
check "after teardown: card reloaded again" has "$MOCK_WIFI_LOG" "wifi up"

# iwpriv failing -> PROFILE_NOT_APPLIED, lock released
serial_reset
MOCK_IWPRIV_RC=1 drv setup ra0 "$J24"
rc=$?
check "iwpriv fails: rc!=0" [ "$rc" -ne 0 ]
check "iwpriv fails: PROFILE_NOT_APPLIED reported" has "$T/out" "Device setup failed: PROFILE_NOT_APPLIED"
check "iwpriv fails: no vif reported" hasnt "$MOCK_UBUS_LOG" '"ifname"'
check "iwpriv fails: lock released" sh -c "flock -n -x 9 9>'$MTWIFI_LOCK'"

# no carrier ever -> DRIVER_BUSY within UP_WAIT+2 s (no loop in the handler)
serial_reset
export MTWIFI_UP_WAIT=2 MOCK_NOCARRIER=1
t0=$(date +%s)
drv setup ra0 "$J24"
rc=$?
t1=$(date +%s)
unset MOCK_NOCARRIER
check "no carrier: rc!=0" [ "$rc" -ne 0 ]
check "no carrier: DRIVER_BUSY reported" has "$T/out" "Device setup failed: DRIVER_BUSY"
# bare down+up of the mock take 2 s, then UP_WAIT 2 s of polling
check "no carrier: bounded wait" [ $((t1 - t0)) -le $((2 + 2 + 2)) ]
check "no carrier: no vif reported" hasnt "$MOCK_UBUS_LOG" '"ifname"'
check "no carrier: no iwpriv call" empty "$MOCK_IWPRIV_LOG"
check "no carrier: lock released" sh -c "flock -n -x 9 9>'$MTWIFI_LOCK'"

# datconf silently drops writes -> PROFILE_NOT_APPLIED
serial_reset
export MTWIFI_UP_WAIT=5
MTWIFI_DATCONF="$T/bin/datconf-drop" drv setup ra0 "$J24"
rc=$?
check "dropped writes: rc!=0" [ "$rc" -ne 0 ]
check "dropped writes: PROFILE_NOT_APPLIED reported" has "$T/out" "Device setup failed: PROFILE_NOT_APPLIED"
check "dropped writes: .dat still template" has "$T/wl/mediatek/b0.dat" "SSID1=tmpl24"
check "dropped writes: lock released" sh -c "flock -n -x 9 9>'$MTWIFI_LOCK'"

# ---- v3.2.2 H1c: live SSID key is SSID= (SSID1= is rejected by the driver);
# verification reads the live ESSID through iwinfo
serial_reset
export MTWIFI_WIFI="$T/bin/wifi-serial" MTWIFI_UP_WAIT=5
check "mock iwpriv rejects set SSID1= (rc 255)" sh -c "! '$T/bin/iwpriv' rai0 set SSID1=x 2>'$T/iwp.err'"
check "mock iwpriv SSID1= prints device error" has "$T/iwp.err" "set (8BE2): Invalid argument"
check "mock iwpriv accepts set SSID=" "$T/bin/iwpriv" rai0 set SSID=x
: > "$MOCK_IWPRIV_LOG"
mkdir -p "$MOCK_IWINFO_DIR"

# live ESSID already correct -> OK, iwpriv never called
serial_reset
echo serial24 > "$MOCK_IWINFO_DIR/ra0.essid"
drv setup ra0 "$J24"
rc=$?
check "live ok: rc 0" [ "$rc" -eq 0 ]
check "live ok: iwpriv NOT called" empty "$MOCK_IWPRIV_LOG"
check "live ok: vif reported" has "$MOCK_UBUS_LOG" '"ifname": "ra0"'

# live ESSID wrong, iwpriv fixes it -> exactly one `set SSID=`
serial_reset
echo DWR-2000M-5G > "$MOCK_IWINFO_DIR/ra0.essid"
drv setup ra0 "$J24"
rc=$?
check "live wrong->fixed: rc 0" [ "$rc" -eq 0 ]
check "live wrong->fixed: iwpriv called once" [ "$(wc -l < "$MOCK_IWPRIV_LOG")" -eq 1 ]
check "live wrong->fixed: set SSID=serial24" has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=serial24"
check "live wrong->fixed: no SSID1= in argv" hasnt "$MOCK_IWPRIV_LOG" "SSID1="
check "live wrong->fixed: essid flipped" has "$MOCK_IWINFO_DIR/ra0.essid" "serial24"
check "live wrong->fixed: vif reported" has "$MOCK_UBUS_LOG" '"ifname": "ra0"'

# live ESSID stays wrong -> PROFILE_NOT_APPLIED, marker removed, lock released
serial_reset
echo DWR-2000M-5G > "$MOCK_IWINFO_DIR/ra0.essid"
MOCK_IWPRIV_NOFLIP=1 drv setup ra0 "$J24"
rc=$?
check "live stays wrong: rc!=0" [ "$rc" -ne 0 ]
check "live stays wrong: PROFILE_NOT_APPLIED" has "$T/out" "Device setup failed: PROFILE_NOT_APPLIED"
check "live stays wrong: message names both" has "$T/out" "mtwifi: ra0 beacons 'DWR-2000M-5G' not 'serial24'"
check "live stays wrong: one iwpriv call" [ "$(wc -l < "$MOCK_IWPRIV_LOG")" -eq 1 ]
check "live stays wrong: marker removed" [ ! -e "$MTWIFI_STATE/card-applied" ]
check "live stays wrong: no vif reported" hasnt "$MOCK_UBUS_LOG" '"ifname"'
check "live stays wrong: lock released" sh -c "flock -n -x 9 9>'$MTWIFI_LOCK'"

# iwinfo missing -> trust the iwpriv rc (never fail setup for a missing tool)
serial_reset
MTWIFI_IWINFO=/nonexistent drv setup ra0 "$J24"
rc=$?
check "no iwinfo: rc 0" [ "$rc" -eq 0 ]
check "no iwinfo: logged fallback" has "$T/out" "mtwifi: iwinfo unavailable, trusting iwpriv rc"
check "no iwinfo: iwpriv set SSID= called" has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=serial24"
serial_reset
MTWIFI_IWINFO=/nonexistent MOCK_IWPRIV_RC=1 drv setup ra0 "$J24"
rc=$?
check "no iwinfo + iwpriv rc 1: PROFILE_NOT_APPLIED" has "$T/out" "Device setup failed: PROFILE_NOT_APPLIED"
# iwinfo present but no ESSID file (prints nothing) -> same fallback
serial_reset
drv setup ra0 "$J24"
rc=$?
check "iwinfo silent: rc 0 via rc fallback" [ "$rc" -eq 0 ]
check "iwinfo silent: logged fallback" has "$T/out" "iwinfo unavailable"

# SSID with a space round-trips (live ESSID read, no iwpriv needed)
serial_reset
JSP="$(json '"main_ifname":"ra0","band":"2g"' '"mode":"ap","ssid":"My Home WiFi","encryption":"psk2","key":"secretpass1"')"
echo "My Home WiFi" > "$MOCK_IWINFO_DIR/ra0.essid"
drv setup ra0 "$JSP"
rc=$?
check "ssid with spaces, live ok: rc 0" [ "$rc" -eq 0 ]
check "ssid with spaces, live ok: iwpriv NOT called" empty "$MOCK_IWPRIV_LOG"
serial_reset
echo old > "$MOCK_IWINFO_DIR/ra0.essid"
drv setup ra0 "$JSP"
rc=$?
check "ssid with spaces, fixed: rc 0" [ "$rc" -eq 0 ]
check "ssid with spaces, fixed: one argv word" has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=My Home WiFi"
check "ssid with spaces, fixed: essid round-trips" has "$MOCK_IWINFO_DIR/ra0.essid" "My Home WiFi"
rm -f "$MOCK_IWINFO_DIR"/*.essid

# ---- v3.2.2 H1d: cold-boot race. netifd starts both handlers at once and the
# vendor driver creates ra0/rai0 only when the card loads, so an absent
# interface at setup entry must NOT fail IFNAME_MISSING before the reload.
cp "$HERE/mock-wifi-boot" "$T/bin/wifi-boot"; chmod +x "$T/bin/wifi-boot"
boot_reset() { # interfaces absent, as on a cold boot
	serial_reset
	rm -rf "$T/sys/ra0" "$T/sys/rai0"
}
# rendered .dat copies (a first full pass) so a later handler writes nothing
serial_reset
export MTWIFI_WIFI="$T/bin/wifi-boot" MTWIFI_UP_WAIT=5
drv setup ra0 "$J24"; drv setup rai0 "$J5"
cp "$T/wl/mediatek/b0.dat" "$T/b0.rendered"; cp "$T/wl/mediatek/b1.dat" "$T/b1.rendered"

# (a) absent at entry, card reload creates both interfaces -> OK
boot_reset
echo serial24 > "$MOCK_IWINFO_DIR/ra0.essid"
drv setup ra0 "$J24"
rc=$?
check "boot race (a): rc 0" [ "$rc" -eq 0 ]
check "boot race (a): no IFNAME_MISSING" hasnt "$T/out" "IFNAME_MISSING"
check "boot race (a): .dat rendered" has "$T/wl/mediatek/b0.dat" "SSID1=serial24"
check "boot race (a): card reloaded once" [ "$(grep -c '^wifi up$' "$MOCK_WIFI_LOG")" -eq 1 ]
check "boot race (a): marker written" [ -e "$MTWIFI_STATE/card-applied" ]
check "boot race (a): live ESSID matches -> no iwpriv" empty "$MOCK_IWPRIV_LOG"
check "boot race (a): vif reported" has "$MOCK_UBUS_LOG" '"ifname": "ra0"'
check "boot race (a): lock released" sh -c "flock -n -x 9 9>'$MTWIFI_LOCK'"
boot_reset
echo DWR-2000M-5G > "$MOCK_IWINFO_DIR/ra0.essid"
drv setup ra0 "$J24"
rc=$?
check "boot race (a2): rc 0 with differing live ESSID" [ "$rc" -eq 0 ]
check "boot race (a2): iwpriv set SSID= called" has "$MOCK_IWPRIV_LOG" "iwpriv|ra0|set|SSID=serial24"
rm -f "$MOCK_IWINFO_DIR"/*.essid

# (b) absent and the reload never creates it -> IFNAME_MISSING after the wait
boot_reset
export MTWIFI_WIFI="$T/bin/wifi" MTWIFI_UP_WAIT=1
drv setup ra0 "$J24"
rc=$?
check "boot race (b): rc!=0" [ "$rc" -ne 0 ]
check "boot race (b): IFNAME_MISSING reported" has "$T/out" "Device setup failed: IFNAME_MISSING"
check "boot race (b): diagnostic line" has "$T/out" "mtwifi: ra0 did not appear within 1s"
check "boot race (b): not the carrier message" hasnt "$T/out" "has no carrier"
check "boot race (b): reload was attempted" has "$MOCK_WIFI_LOG" "wifi up"
check "boot race (b): marker removed" [ ! -e "$MTWIFI_STATE/card-applied" ]
check "boot race (b): no vif reported" hasnt "$MOCK_UBUS_LOG" '"ifname"'
check "boot race (b): lock released" sh -c "flock -n -x 9 9>'$MTWIFI_LOCK'"

# (c) two handlers in sequence: the first reloads, the second sees a fresh
# marker (its .dat is already rendered, so not newer) and must not reload
boot_reset
export MTWIFI_WIFI="$T/bin/wifi-boot" MTWIFI_UP_WAIT=5
cp "$T/b0.rendered" "$T/wl/mediatek/b0.dat"; cp "$T/b1.rendered" "$T/wl/mediatek/b1.dat"
echo serial24 > "$MOCK_IWINFO_DIR/ra0.essid"; echo serial5 > "$MOCK_IWINFO_DIR/rai0.essid"
drv setup ra0 "$J24"; rc1=$?
drv setup rai0 "$J5"; rc2=$?
check "boot race (c): both rc 0" [ "$rc1$rc2" = 00 ]
check "boot race (c): second handler did not reload (one wifi up)" [ "$(grep -c '^wifi up$' "$MOCK_WIFI_LOG")" -eq 1 ]
check "boot race (c): one wifi down" [ "$(grep -c '^wifi down$' "$MOCK_WIFI_LOG")" -eq 1 ]
check "boot race (c): second handler OK, no IFNAME_MISSING" hasnt "$T/out" "IFNAME_MISSING"
check "boot race (c): both vifs reported" sh -c "grep -qF '\"ifname\": \"ra0\"' '$MOCK_UBUS_LOG' && grep -qF '\"ifname\": \"rai0\"' '$MOCK_UBUS_LOG'"
rm -f "$MOCK_IWINFO_DIR"/*.essid

# (d) the early check is gone: the only IFNAME_MISSING left is after wait_up
check "boot race (d): exactly one IFNAME_MISSING in the handler" [ "$(grep -c IFNAME_MISSING "$DRV")" -eq 1 ]
wl="$(grep -n 'if ! mtwifi_wait_up "\$r_ifname"' "$DRV" | head -n1 | cut -d: -f1)"
il="$(grep -n IFNAME_MISSING "$DRV" | head -n1 | cut -d: -f1)"
check "boot race (d): IFNAME_MISSING comes after the wait_up call" [ -n "$wl" ] && [ -n "$il" ] && [ "$il" -gt "$wl" ]
check "boot race (d): wait_up tests the ifname before carrier" sh -c "grep -A4 '^mtwifi_wait_up()' '$DRV' | grep -q 'MTWIFI_SYSNET/\$1\"'"

# restore the interfaces for the remaining sections
mkdir -p "$T/sys/ra0" "$T/sys/rai0"
serial_reset

# restore the plain mocks for the remaining sections
export MTWIFI_WIFI="$T/bin/wifi"
unset MTWIFI_UP_WAIT
rm -f "$T/sys/ra0/carrier" "$T/sys/rai0/carrier"

# ---- mt6890-wifi boot one-shot: bounded retry (v3.1.1 item 1); separate
# script, its per-check results are folded into this suite's totals
DRV_SHELL="$DRV_SHELL" OPENWRT_TOP="$TOP" sh "$HERE/wifi-boot.sh" > "$T/wifiboot.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/wifiboot.out"
wp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/wifiboot.out")"
wf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/wifiboot.out")"
if [ -n "$wp" ] && [ -n "$wf" ]; then
	PASS=$((PASS + wp)); FAIL=$((FAIL + wf))
else
	bad "wifi-boot.sh: no RESULT line"; cat "$T/wifiboot.out"
fi

# ---- v3.2.1 G2: first-boot Wi-Fi defaults uci-default (separate script,
# results folded in the same way)
OPENWRT_TOP="$TOP" sh "$HERE/wifi-defaults.sh" > "$T/wifidef.out" 2>&1
grep -E '^\[(PASS|FAIL)\] ' "$T/wifidef.out"
dp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/wifidef.out")"
df="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/wifidef.out")"
if [ -n "$dp" ] && [ -n "$df" ]; then
	PASS=$((PASS + dp)); FAIL=$((FAIL + df))
else
	bad "wifi-defaults.sh: no RESULT line"; cat "$T/wifidef.out"
fi

# ---- v3.2.2 #13: libiwinfo mt_wifi backend patch (separate script, folded in)
OPENWRT_TOP="$TOP" sh "$HERE/iwinfo-backend.sh" > "$T/iwinfo.out" 2>&1
grep -E '^(\[(PASS|FAIL)\] |SKIP)' "$T/iwinfo.out"
iwp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/iwinfo.out")"
iwf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/iwinfo.out")"
if [ -n "$iwp" ] && [ -n "$iwf" ]; then
	PASS=$((PASS + iwp)); FAIL=$((FAIL + iwf))
else
	bad "iwinfo-backend.sh: no RESULT line"; cat "$T/iwinfo.out"
fi

# ---- v3.2.2 #13c: LuCI wireless.js patch + template CountryCode (folded in)
OPENWRT_TOP="$TOP" sh "$HERE/luci-patch.sh" > "$T/luci.out" 2>&1
grep -E '^(\[(PASS|FAIL)\] |SKIP)' "$T/luci.out"
lp="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p' "$T/luci.out")"
lf="$(sed -n 's/^RESULT: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p' "$T/luci.out")"
if [ -n "$lp" ] && [ -n "$lf" ]; then
	PASS=$((PASS + lp)); FAIL=$((FAIL + lf))
else
	bad "luci-patch.sh: no RESULT line"; cat "$T/luci.out"
fi

echo "---"
echo "RESULT: $PASS passed, $FAIL failed (shell: $DRV_SHELL)"
[ "$FAIL" -eq 0 ]
