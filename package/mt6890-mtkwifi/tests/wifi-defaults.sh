#!/bin/sh
# Host tests for uci-defaults/50-mt6890-wifi-defaults (v3.2.1 G2). POSIX sh.
# Uses the tests/mock-uci emulator with a temp config dir (uci -c) and a mock
# sticker file and MAC file; prints [PASS]/[FAIL] lines and a RESULT line.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
SCRIPT="$PKG/files/etc/uci-defaults/50-mt6890-wifi-defaults"
# no host uci binary in this tree: tests/mock-uci emulates the subset used
HOSTUCI="$HERE/mock-uci"
[ -x "$HOSTUCI" ] || { echo "missing tests/mock-uci"; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/wifidef-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad() { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

export MT6890_UCI="$HOSTUCI"
export MT6890_UCI_CONFDIR="$T/cfg"
export MT6890_WIFI_MAC_FILE="$T/mac"
export MT6890_USER_CODE="$T/user_code"

# shipped stub config (two wifi-device sections, no wifi-iface)
fresh() {
	rm -rf "$T/cfg"; mkdir -p "$T/cfg"
	cp "$PKG/files/etc/config/wireless" "$T/cfg/wireless"
	echo "AA:BB:CC:dd:ee:0F" > "$T/mac"
}
g() { "$HOSTUCI" -c "$T/cfg" -q get "$1"; }
eqv() { [ "$(g "$1")" = "$2" ]; }
run() { sh "$SCRIPT" > "$T/out" 2>&1; echo $? > "$T/rc"; }

# ---- 1: user_code present -> sticker values
fresh
cat > "$T/user_code" <<EOF
SN=1234567890
W2G_SSID=dlink_DWR-2000M-2.4G-A1B2
W2G_PWD=stick2gKey
W5G_SSID=dlink_DWR-2000M-5G-A1B2
W5G_PWD=stick5gKey
WEB_NAME=admin
EOF
run
check "sticker: rc 0" [ "$(cat "$T/rc")" = 0 ]
check "sticker: 2.4G ssid" eqv wireless.default_radio0.ssid dlink_DWR-2000M-2.4G-A1B2
check "sticker: 2.4G key"  eqv wireless.default_radio0.key stick2gKey
check "sticker: 5G ssid"   eqv wireless.default_radio1.ssid dlink_DWR-2000M-5G-A1B2
check "sticker: 5G key"    eqv wireless.default_radio1.key stick5gKey
check "sticker: radio0 shape" sh -c "
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio0.type)\" = mtwifi ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio0.main_ifname)\" = ra0 ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio0.band)\" = 2g ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio0.htmode)\" = HT40 ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio0.channel)\" = auto ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio0.country)\" = AE ]"
check "sticker: radio1 shape" sh -c "
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio1.main_ifname)\" = rai0 ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio1.band)\" = 5g ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio1.htmode)\" = VHT80 ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio1.channel)\" = auto ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.radio1.country)\" = AE ]"
check "sticker: iface shape (device/network/mode/enc)" sh -c "
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.default_radio0.device)\" = radio0 ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.default_radio1.device)\" = radio1 ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.default_radio0.network)\" = lan ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.default_radio0.mode)\" = ap ] &&
	[ \"\$('$HOSTUCI' -c '$T/cfg' -q get wireless.default_radio1.encryption)\" = sae-mixed ]"
check "sticker: old wifidev stubs removed" sh -c "! '$HOSTUCI' -c '$T/cfg' -q show wireless | grep -q wifidev"
check "sticker: exactly 2 wifi-device + 2 wifi-iface" sh -c "
	[ \$('$HOSTUCI' -c '$T/cfg' -q show wireless | grep -c '=wifi-device\$') = 2 ] &&
	[ \$('$HOSTUCI' -c '$T/cfg' -q show wireless | grep -c '=wifi-iface\$') = 2 ]"

# ---- 2: user_code absent -> fallback SSID + MAC-derived key
fresh
rm -f "$T/user_code"
run
check "fallback: rc 0" [ "$(cat "$T/rc")" = 0 ]
check "fallback: 2.4G ssid" eqv wireless.default_radio0.ssid Mr-JoE1-DWR2000M-2.4G
check "fallback: 5G ssid"   eqv wireless.default_radio1.ssid Mr-JoE1-DWR2000M-5G
check "fallback: 2.4G key = ddee0f.. (last 3 bytes x2, lowercase)" eqv wireless.default_radio0.key ddee0fddee0f
check "fallback: 5G key same" eqv wireless.default_radio1.key ddee0fddee0f
check "fallback: key is 12 chars" sh -c "[ \${#1} -eq 12 ]" _ "$(g wireless.default_radio0.key)"

# partial sticker (5G missing) -> per-band fallback
fresh
printf 'W2G_SSID=only2g\nW2G_PWD=only2gpass\n' > "$T/user_code"
run
check "partial: 2.4G from sticker" eqv wireless.default_radio0.ssid only2g
check "partial: 5G fallback ssid"  eqv wireless.default_radio1.ssid Mr-JoE1-DWR2000M-5G
check "partial: 5G fallback key"   eqv wireless.default_radio1.key ddee0fddee0f

# fallback needed but MAC unreadable -> exit 1, nothing created (retry next boot)
fresh
rm -f "$T/user_code" "$T/mac"
run
check "no MAC: rc 1 (script kept)" [ "$(cat "$T/rc")" = 1 ]
check "no MAC: no wifi-iface created" sh -c "! '$HOSTUCI' -c '$T/cfg' -q show wireless | grep -q '=wifi-iface\$'"

# ---- 3: existing wifi-iface -> untouched
fresh
cat > "$T/cfg/wireless" <<EOF
config wifi-device 'mydev'
	option type 'mtwifi'
	option main_ifname 'ra0'

config wifi-iface 'mine'
	option device 'mydev'
	option mode 'ap'
	option ssid 'UserNet'
	option encryption 'psk2'
	option key 'userpassword'
EOF
cp "$T/cfg/wireless" "$T/wireless.before"
cat > "$T/user_code" <<EOF
W2G_SSID=sticker2g
W2G_PWD=sticker2gpw
W5G_SSID=sticker5g
W5G_PWD=sticker5gpw
EOF
run
check "existing: rc 0" [ "$(cat "$T/rc")" = 0 ]
check "existing: config byte-identical" cmp -s "$T/cfg/wireless" "$T/wireless.before"
check "existing: user ssid kept" eqv wireless.mine.ssid UserNet

# ---- shipped file hygiene
check "script: executable bit" [ -x "$SCRIPT" ]
check "script: no cfg_ctrl dependency" sh -c "! grep -v '^#' '$SCRIPT' | grep -q cfg_ctrl"

echo "---"
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
