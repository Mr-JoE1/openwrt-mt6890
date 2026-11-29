#!/bin/sh
# Host test for the LuCI wireless.js patch (mtwifi encryption modes) and the
# vendor template CountryCode default. Pure text checks.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
P="$PKG/luci-patches/001-mtwifi-encryption-modes.patch"
MOD="$TOP/feeds/luci/modules/luci-mod-network"
JS=htdocs/luci-static/resources/view/network/wireless.js
TPL="$TOP/package/vendor/vendor-mtwifi-fw/files/etc/wireless/mediatek"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad() { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/luci-patch.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

check "tracked patch exists, < 60 lines" sh -c "[ -f '$P' ] && [ \$(wc -l < '$P') -lt 60 ]"

# vendor template default country
for b in b0 b1; do
	f="$TPL/mt7915.dbdc.$b.dat"
	check "$b template: CountryCode=AE" grep -qx 'CountryCode=AE' "$f"
	check "$b template: no CountryCode=FR" sh -c "! grep -q 'CountryCode=FR' '$f'"
done

if [ ! -f "$MOD/$JS" ]; then
	echo "SKIP: feeds/luci luci-mod-network absent (wireless.js patch not tested)"
else
	check "patch applies (dry-run -p1) to feeds tree" sh -c "cd '$MOD' && patch --dry-run -p1 < '$P' > '$T/dry.log' 2>&1"
	if [ -f "$MOD/patches/001-mtwifi-encryption-modes.patch" ]; then
		check "feeds copy identical to tracked patch" cmp -s "$P" "$MOD/patches/001-mtwifi-encryption-modes.patch"
	else
		echo "SKIP: feeds copy absent (run: cp package/mt6890-mtkwifi/luci-patches/*.patch feeds/luci/modules/luci-mod-network/patches/)"
	fi
	mkdir -p "$T/m/$(dirname "$JS")"
	cp "$MOD/$JS" "$T/m/$JS"
	(cd "$T/m" && patch -p1 < "$P" > "$T/apply.log" 2>&1)
	W="$T/m/$JS"
	check "patched: hwtype == 'mtwifi' exactly once" [ "$(grep -c "hwtype == 'mtwifi'" "$W")" -eq 1 ]
	awk "/hwtype == 'mtwifi'/{f=1} f{print} f&&/^\t\t\t\t}/{exit}" "$W" > "$T/branch"
	check "patched: sae-mixed inside the mtwifi branch" grep -q "'sae-mixed'" "$T/branch"
	check "patched: branch pushes 4 modes" [ "$(grep -c 'crypto_modes.push' "$T/branch")" -eq 4 ]
	check "patched: branch has no crypto_support/wep/owe/EAP" sh -c "! grep -Eq \"crypto_support|wep|owe|'wpa\" '$T/branch'"
	# brace balance (node absent on the build host)
	bal="$(awk '{ n=gsub(/\{/,"{"); m=gsub(/\}/,"}"); o+=n; c+=m } END { print o-c }' "$W")"
	bal0="$(awk '{ n=gsub(/\{/,"{"); m=gsub(/\}/,"}"); o+=n; c+=m } END { print o-c }' "$MOD/$JS")"
	check "patched: brace balance unchanged ($bal0 -> $bal)" [ "$bal" = "$bal0" ]
	# every encryption value the form offers must be one the handler maps
	for v in $(sed -n "s/.*push(\['\([^']*\)'.*/\1/p" "$T/branch"); do
		check "handler maps '$v'" grep -qE "^[[:space:]]*(.*\|)?$v([|)*+ ]|\$)" "$PKG/files/lib/netifd/wireless/mtwifi.sh"
	done
fi

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
