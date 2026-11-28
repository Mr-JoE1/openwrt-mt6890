#!/bin/sh
# Host test (v3.2.0 D3): target/linux/mt6890/Makefile DEFAULT_PACKAGES must
# name the CONCRETE iptables CLI packages, iptables-zz-legacy and
# ip6tables-zz-legacy (the packages that PROVIDES iptables/iptables-legacy
# and ip6tables/ip6tables-legacy, package/network/utils/iptables/Makefile),
# not the bare PROVIDES aliases: a v3.1.1 image built with the aliases had
# libip4tc/libxtables but "iptables: not found" on the device, while stock
# ships /usr/sbin/iptables (xtables-legacy-multi).
# Also covers D4 (version stamp + footer), E1-E3 (Argon), E4 (footer
# readfile try/catch: an uncaught fs.readfile exception in a footer.ut
# aborts the render, so every LuCI page would 500), E5 (one owner for
# themes/argon/footer.ut — opkg check_data_file_clashes at image build)
# and E6 (the Build/CoreTargets re-eval that makes the E5 override
# effective: include/package.mk:245 freezes $(Build/Compile) into the
# STAMP_BUILT recipe at eval time, luci.mk:355 evals it during the
# include before the define is parsed, and Build/DefaultTargets
# self-empties after the first BuildPackage eval).
# POSIX sh; no root, no network.
#
# Standalone: sh package/mt6890-mtkmipc/tests/target-image.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"

TM="$TOP/target/linux/mt6890/Makefile"
IPT="$TOP/package/network/utils/iptables/Makefile"

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }

[ -f "$TM" ] || { echo "missing $TM"; exit 2; }

# --- D3: DEFAULT_PACKAGES names concrete iptables packages ---
# the DEFAULT_PACKAGES assignment incl. its backslash continuation lines
dp="$(awk '/^DEFAULT_PACKAGES/{f=1} f{print} f && !/\\$/{exit}' "$TM" | tr '\\\n' '  ')"
check "D3: DEFAULT_PACKAGES block found" [ -n "$(printf '%s\n' $dp)" ]
check "D3: iptables-zz-legacy selected (concrete package)" \
	[ -n "$(printf '%s\n' $dp | grep -x 'iptables-zz-legacy')" ]
check "D3: ip6tables-zz-legacy selected (concrete package)" \
	[ -n "$(printf '%s\n' $dp | grep -x 'ip6tables-zz-legacy')" ]
check "D3: bare iptables-legacy (PROVIDES alias only) gone" \
	[ -z "$(printf '%s\n' $dp | grep -x 'iptables-legacy')" ]
check "D3: bare ip6tables-legacy (PROVIDES alias only) gone" \
	[ -z "$(printf '%s\n' $dp | grep -x 'ip6tables-legacy')" ]
check "D3: firewall fw3 kept" [ -n "$(printf '%s\n' $dp | grep -x 'firewall')" ]
# the names must be real packages that PROVIDE the CLI binaries
check "D3: iptables-zz-legacy is a package" grep -q '^define Package/iptables-zz-legacy$' "$IPT"
check "D3: ip6tables-zz-legacy is a package" grep -q '^define Package/ip6tables-zz-legacy$' "$IPT"
check "D3: iptables-zz-legacy PROVIDES iptables iptables-legacy" \
	[ -n "$(sed -n '/^define Package\/iptables-zz-legacy$/,/^endef/p' "$IPT" | grep 'PROVIDES:=iptables iptables-legacy')" ]
check "D3: ip6tables-zz-legacy PROVIDES ip6tables ip6tables-legacy" \
	[ -n "$(sed -n '/^define Package\/ip6tables-zz-legacy$/,/^endef/p' "$IPT" | grep 'PROVIDES:=ip6tables ip6tables-legacy')" ]
check "D3: zz-legacy installs /usr/sbin/iptables via ALTERNATIVES" \
	[ -n "$(sed -n '/^define Package\/iptables-zz-legacy$/,/^endef/p' "$IPT" | grep '200:/usr/sbin/iptables:/usr/sbin/xtables-legacy-multi')" ]

# --- D4: port version stamp (/etc/mt6890_release) + footer credit ---
REL="$TOP/target/linux/mt6890/base-files/etc/mt6890_release"
FOOT="$TOP/package/mt6890-luci-footer/files/usr/share/ucode/template/themes/bootstrap/footer.ut"
check "D4: /etc/mt6890_release shipped" [ -f "$REL" ]
check "D4: stamp says MT6890_PORT_VERSION=v3.2.0" grep -qx 'MT6890_PORT_VERSION=v3.2.0' "$REL"
check "D4: footer imports readfile from fs (ucode)" has "$FOOT" "import { readfile } from 'fs'"
check "D4: footer reads /etc/mt6890_release" has "$FOOT" "readfile('/etc/mt6890_release')"
check "D4: footer matches MT6890_PORT_VERSION= from the stamp" has "$FOOT" 'MT6890_PORT_VERSION=(\S+)'
check "D4: footer falls back to plain 'port' when the stamp is missing" has "$FOOT" "let portver = 'port';"
check "D4: footer credit renders the port version" has "$FOOT" "{{ portver }}"
check "D4: footer credit line kept (DWR-2000M + Maher)" has "$FOOT" "D-Link DWR-2000M A3 (MT6890)"

# --- E1: luci-theme-argon vendored at upstream 5d6a6e8 (v3.2.0) ---
ARG="$TOP/package/luci-theme-argon"
check "E1: package/luci-theme-argon vendored" [ -f "$ARG/Makefile" ]
check "E1: Makefile includes feeds/luci/luci.mk" \
	grep -q 'include \$(TOPDIR)/feeds/luci/luci.mk' "$ARG/Makefile"
check "E1: PKG_VERSION is 3.2.0 (upstream)" grep -qx 'PKG_VERSION:=3.2.0' "$ARG/Makefile"
check "E1: UPSTREAM records commit 5d6a6e8b86ea9aee0f3cbb9637f9140414153a45" \
	grep -q '5d6a6e8b86ea9aee0f3cbb9637f9140414153a45' "$ARG/UPSTREAM"
check "E1: luci.mk exists in this tree" [ -f "$TOP/feeds/luci/luci.mk" ]
check "E1: templates kept (ucode/themes/argon/header.ut)" \
	[ -f "$ARG/ucode/template/themes/argon/header.ut" ]
check "E1: ucode footer template kept (footer.ut)" \
	[ -f "$ARG/ucode/template/themes/argon/footer.ut" ]
check "E1: uci-defaults kept (30_luci-theme-argon)" \
	[ -f "$ARG/root/etc/uci-defaults/30_luci-theme-argon" ]
check "E1: htdocs kept (luci-static)" [ -d "$ARG/htdocs/luci-static" ]
check "E1: LICENSE kept" [ -f "$ARG/LICENSE" ]
check "E1: upstream uci-defaults is POSIX sh" sh -n "$ARG/root/etc/uci-defaults/30_luci-theme-argon"
check "E1: tree pruned: no .git" [ ! -e "$ARG/.git" ]
check "E1: tree pruned: no .github" [ ! -e "$ARG/.github" ]
check "E1: tree pruned: no .gitignore" [ ! -e "$ARG/.gitignore" ]
check "E1: tree pruned: no Screenshots" [ ! -e "$ARG/Screenshots" ]
check "E1: tree pruned: no docs" [ ! -e "$ARG/docs" ]
check "E1: tree pruned: no tests" [ ! -e "$ARG/tests" ]
check "E1: tree pruned: no tools" [ ! -e "$ARG/tools" ]
check "E1: tree pruned: no README*" [ -z "$(ls "$ARG"/README* 2>/dev/null)" ]
check "E1: tree pruned: no RELEASE*" [ -z "$(ls "$ARG"/RELEASE* 2>/dev/null)" ]

# --- E2: Argon footer credit + port version, Argon as default theme ---
AFOOT="$TOP/package/mt6890-luci-footer/files/usr/share/ucode/template/themes/argon/footer.ut"
FMK="$TOP/package/mt6890-luci-footer/Makefile"
THEME97="$TOP/package/mt6890-luci-footer/files/etc/uci-defaults/97-mt6890-luci-theme"
check "E2: argon footer override shipped in luci-footer" [ -f "$AFOOT" ]
check "E2: argon footer derived from upstream (footer-content kept)" has "$AFOOT" 'footer-content'
check "E2: argon footer keeps upstream links (Powered by / ArgonTheme)" has "$AFOOT" "ArgonTheme"
check "E2: argon footer keeps upstream modemenu ul (markup intact)" has "$AFOOT" 'id="modemenu"'
check "E2: argon footer keeps upstream page_scripts include (scripts intact)" \
	has "$AFOOT" "page_scripts"
check "E2: argon footer imports readfile from fs (ucode)" has "$AFOOT" "import { readfile } from 'fs'"
check "E2: argon footer reads /etc/mt6890_release" has "$AFOOT" "readfile('/etc/mt6890_release')"
check "E2: argon footer matches MT6890_PORT_VERSION= from the stamp" has "$AFOOT" 'MT6890_PORT_VERSION=(\S+)'
check "E2: argon footer falls back to plain 'port' when the stamp is missing" has "$AFOOT" "let portver = 'port';"
check "E2: argon footer credit renders the port version" has "$AFOOT" "{{ portver }}"
check "E2: argon footer credit line kept (DWR-2000M + Maher)" has "$AFOOT" "D-Link DWR-2000M A3 (MT6890)"
check "E2: Makefile DEPENDS on luci-theme-argon" grep -q '+luci-theme-argon' "$FMK"
check "E2: Makefile DEPENDS on luci-theme-bootstrap" grep -q '+luci-theme-bootstrap' "$FMK"
check "E2: Makefile installs the argon footer override" grep -q 'themes/argon/footer.ut' "$FMK"
check "E2: Makefile installs the 97 uci-defaults" grep -q '97-mt6890-luci-theme' "$FMK"
check "E2: Makefile PKG_VERSION bumped to 2" grep -qx 'PKG_VERSION:=2' "$FMK"
check "E2: 97 uci-defaults shipped" [ -f "$THEME97" ]
check "E2: 97 sets luci.main.mediaurlbase to argon" has "$THEME97" "mediaurlbase='/luci-static/argon'"
check "E2: 97 sets luci.themes.Argon" has "$THEME97" "luci.themes.Argon='/luci-static/argon'"
check "E2: 97 uci-defaults is POSIX sh" sh -n "$THEME97"
check "E2: 97 has no uci add/add_list (fixed values = idempotent)" \
	hasnt "$THEME97" "add_list"

# behavioural: run 97 twice against a recording uci stub -> identical calls
E2T="$(mktemp -d "${TMPDIR:-/tmp}/ti-e2.XXXXXX")" || bad "E2: mktemp failed"
if [ -d "$E2T" ]; then
	mkdir -p "$E2T/bin"
	cat > "$E2T/bin/uci" <<'EOF'
#!/bin/sh
echo "uci $*" >> "$UCI_E2_LOG"
exit 0
EOF
	chmod +x "$E2T/bin/uci"
	UCI_E2_LOG="$E2T/uci.log"; export UCI_E2_LOG
	: > "$UCI_E2_LOG"
	( PATH="$E2T/bin:$PATH" sh "$THEME97" ); r1=$?
	check "E2: 97 exits 0 (first run)" [ "$r1" -eq 0 ]
	cp "$UCI_E2_LOG" "$E2T/first.log"
	( PATH="$E2T/bin:$PATH" sh "$THEME97" ); r2=$?
	check "E2: 97 exits 0 (re-run)" [ "$r2" -eq 0 ]
	check "E2: 97 uci calls are exactly set/set/commit" \
		[ "$(cat "$E2T/first.log")" = "uci set luci.main.mediaurlbase=/luci-static/argon
uci set luci.themes.Argon=/luci-static/argon
uci commit luci" ]
	check "E2: 97 re-run issues the same fixed calls (idempotent)" \
		[ "$(cat "$E2T/first.log")" = "$(tail -n 3 "$UCI_E2_LOG")" ]
	rm -rf "$E2T"
fi

# --- E3: tracked DEFAULT_PACKAGES = full v3.2.0 image contents ---
e3_pkg_dir() { # e3_pkg_dir <name> -> first existing package dir (stdout)
	for d in "$TOP/package/$1" "$TOP/package/vendor/$1" \
		"$TOP"/feeds/luci/*/"$1"; do
		[ -d "$d" ] && { printf '%s\n' "$d"; return 0; }
	done
	return 1
}
for p in luci luci-light luci-base luci-mod-admin-full luci-mod-network \
	luci-mod-status luci-mod-system luci-app-firewall luci-app-package-manager \
	luci-proto-ppp luci-theme-bootstrap luci-theme-argon mt6890-luci-footer \
	mt6890-mtkmipc mt6890-mtkwifi mt6890-sysupgrade vendor-kernel-4.19.205 \
	vendor-modem-stack vendor-mtwifi-fw vendor-compat-libs; do
	check "E3: DEFAULT_PACKAGES selects $p" \
		[ -n "$(printf '%s\n' $dp | grep -x -- "$p")" ]
	d="$(e3_pkg_dir "$p")"
	check "E3: $p is a real package directory" [ -n "$d" ]
done
# every pre-E3 entry kept (iptables-zz-legacy covered by the D3 block)
for p in firewall swconfig; do
	check "E3: existing entry kept: $p" \
		[ -n "$(printf '%s\n' $dp | grep -x -- "$p")" ]
done
for p in -firewall4 -nftables -kmod-nft-offload -procd-ujail -procd-seccomp \
	-wpad-basic-mbedtls -iw -kmod-mt7915e; do
	check "E3: existing negative entry kept: $p" \
		[ -n "$(printf '%s\n' $dp | grep -x -- "$p")" ]
done

# --- E4: footer readfile try/catch (ENOENT must not 500 LuCI) ---
# The port-version idiom in BOTH footer overrides must wrap its
# readfile()/match() in a ucode try/catch: fs.readfile() on a missing
# /etc/mt6890_release returns null in the ucode shipped here (2025.07.18,
# lib/fs.c err_return) but raises in newer runtimes, and an uncaught
# exception in a .ut template aborts the render => every LuCI page 500s.
# No host ucode binary exists (the staging_dir one is aarch64-only; no
# build allowed), so the exact idiom text is extracted from each template
# and executed by a faithful POSIX re-implementation of its control flow
# against a stub readfile: (a) stamp content -> "port v3.2.0",
# (b) null -> "port", (c) throws -> "port" (pre-E4 idiom: render aborts).
E4T="$(mktemp -d "${TMPDIR:-/tmp}/ti-e4.XXXXXX")" || bad "E4: mktemp failed"
if [ -d "$E4T" ]; then
	e4_readfile() { # <a|b|c> <path>: a=stamp content, b=null, c=exception
		case "$1" in
		a) cat "$REL" ;;
		b) return 1 ;;
		c) printf 'Exception: open(%s): No such file or directory\n' "$2" >&2
			return 77 ;;
		esac
	}
	e4_match() { # <subject> <literal>: group 1 of /<literal>(\S+)/ or nothing
		[ -n "$1" ] || return 0
		printf '%s\n' "$1" | while IFS= read -r l; do
			case "$l" in
			*"$2"*)
				g="${l#*"$2"}"
				g="${g%%[[:space:]]*}"
				case "$g" in
				"") ;;
				*) printf '%s\n' "$g"; exit 0 ;;
				esac
				;;
			esac
		done
	}
	e4_stmts() { # <footer.ut>: the {% %} statements of the port idiom, trimmed
		sed -n 's/^[[:space:]]*{%\(.*\)%}[[:space:]]*$/\1/p' "$1" \
			| sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
			| grep -e portver -e "readfile('"
	}
	e4_is_try() { case "$1" in 'try {'*'} catch'*) return 0 ;; esac; return 1; }
	e4_preinit() { [ -n "$1" ] && [ -n "$2" ] && [ "$1" -lt "$2" ]; }
	e4_render() { # <footer.ut> <a|b|c> -> the portver value the template renders
		stmts="$(e4_stmts "$1")"
		letline="$(printf '%s\n' "$stmts" | grep -F "let portver = 'port';")"
		mtline="$(printf '%s\n' "$stmts" | grep -F "readfile('")"
		[ -n "$mtline" ] || { printf 'STRUCTURE\n'; return 0; }
		case "$mtline" in
		'try {'*'} catch'*)
			protected=1
			inner="${mtline#try \{}"
			inner="${inner%\} catch*}"
			inner="$(printf '%s' "$inner" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
			;;
		*) protected=0; inner="$mtline" ;;
		esac
		name="$(printf '%s' "$inner" | sed -n 's/^let \([A-Za-z_][A-Za-z0-9_]*\) = match(.*/\1/p')"
		path="$(printf '%s' "$inner" | sed -n "s/.*readfile('\([^']*\)').*/\1/p")"
		re="$(printf '%s' "$inner" | sed -n 's|.*/\([^/]*\)/).*|\1|p')"
		case "$re" in
		*'(\S+)') lit="$(printf '%s' "$re" | sed 's/(\\S+)$//')" ;;
		*) printf 'STRUCTURE\n'; return 0 ;;
		esac
		if [ "$protected" = 1 ]; then
			[ "$inner" = "let $name = match(readfile('$path'), /$re/); if ($name) portver = 'port ' + $name[1];" ] \
				|| { printf 'STRUCTURE\n'; return 0; }
			[ "$letline" = "let portver = 'port';" ] \
				|| { printf 'STRUCTURE\n'; return 0; }
			portver=port
		else
			# pre-E4 idiom: let portver = NAME ? 'port ' + NAME[1] : 'port';
			tern="$(printf '%s\n' "$stmts" | grep -F '?')"
			case "$tern" in
			*" : 'port';") portver=port ;;
			*) printf 'STRUCTURE\n'; return 0 ;;
			esac
		fi
		subject="$(e4_readfile "$2" "$path" 2>"$E4T/throw.log")"; rfrc=$?
		if [ "$rfrc" -eq 77 ]; then
			if [ "$protected" = 1 ]; then
				: # ucode: exception caught, control resumes after catch
			else
				printf 'RENDER_ERROR\n' # uncaught: render aborts (LuCI 500)
				return 0
			fi
		else
			g="$(e4_match "$subject" "$lit")"
			[ -n "$g" ] && portver="port $g"
		fi
		printf '%s\n' "$portver"
	}
	for f in "$FOOT" "$AFOOT"; do
		case "$f" in *bootstrap*) n=bootstrap ;; *) n=argon ;; esac
		r="$(e4_render "$f" a)"
		check "E4: $n: renders 'port v3.2.0' when the stamp exists" \
			[ "$r" = "port v3.2.0" ]
		r="$(e4_render "$f" b)"
		check "E4: $n: renders 'port' when readfile returns null" [ "$r" = "port" ]
		r="$(e4_render "$f" c)"
		check "E4: $n: renders 'port' when readfile throws (caught, no 500)" \
			[ "$r" = "port" ]
		[ "$r" = "port" ] || printf '  (render: %s; stub: %s)\n' "$r" \
			"$(cat "$E4T/throw.log" 2>/dev/null)"
		mtl="$(e4_stmts "$f" | grep -F "readfile('")"
		check "E4: $n: readfile/match wrapped in try/catch" e4_is_try "$mtl"
		lnl="$(grep -nF "let portver = 'port';" "$f" | cut -d: -f1 | head -n 1)"
		lnm="$(grep -nF "readfile('/etc/mt6890_release')" "$f" | cut -d: -f1 | head -n 1)"
		check "E4: $n: 'port' default declared before the try (survives a throw)" \
			e4_preinit "$lnl" "$lnm"
	done
	rm -rf "$E4T"
fi

# --- E5: one owner for argon footer.ut (opkg check_data_file_clashes) ---
# Image build ground truth (real opkg install into the image rootfs): both
# luci-theme-argon and mt6890-luci-footer shipped
# usr/share/ucode/luci/template/themes/argon/footer.ut, so opkg refused the
# install: "check_data_file_clashes: Package mt6890-luci-footer wants to
# install file .../root-mt6890/usr/share/ucode/luci/template/themes/argon/
# footer.ut — But that file is already provided by package
# luci-theme-argon" / "opkg_install_cmd: Cannot install package
# mt6890-luci-footer". The luci and luci-base packages ship no ucode theme
# templates, so only these two clashed. Fix: the theme defers the file to
# the port footer package — a Build/Compile override AFTER the luci.mk
# include (later define wins; luci.mk's own Build/Compile is a no-op
# without src/, and Build/Compile runs before the install that does
# cp -pR $(PKG_BUILD_DIR)/ucode/* into the ipk) trims the BUILD-DIR copy
# only, so mt6890-luci-footer stays the single owner and the vendored
# source tree stays upstream-identical.
AMK="$ARG/Makefile"
ASRC="$ARG/ucode/template/themes/argon/footer.ut"
# upstream sha256 of ucode/template/themes/argon/footer.ut at vendored
# commit 5d6a6e8b86ea9aee0f3cbb9637f9140414153a45 (computed from the
# upstream clone used for E1; update if the theme is ever re-vendored)
ARG_FOOTER_SHA256=6c52aba9c014d0e425c138449eecc7b9838daa3a6ae541c2fb9845315ea13728
e5_after() { # <lineA> <lineB>: both exist and lineA < lineB
	[ -n "$1" ] && [ -n "$2" ] && [ "$1" -lt "$2" ]
}
e5_bc="$(sed -n '/^define Build\/Compile$/,/^endef$/p' "$AMK")"
check "E5: argon Makefile overrides Build/Compile (luci.mk no-op replaced)" \
	[ -n "$e5_bc" ]
check "E5: Build/Compile rm -f the build-dir argon footer.ut" \
	[ -n "$(printf '%s\n' "$e5_bc" | grep -F 'rm -f $(PKG_BUILD_DIR)/ucode/template/themes/argon/footer.ut')" ]
check "E5: trim touches only the build-dir copy (never the ./ucode source)" \
	[ -z "$(printf '%s\n' "$e5_bc" | grep -F 'rm -f ./ucode')" ]
l_inc="$(grep -nF 'include $(TOPDIR)/feeds/luci/luci.mk' "$AMK" | head -n 1 | cut -d: -f1)"
l_bc="$(grep -n '^define Build/Compile$' "$AMK" | head -n 1 | cut -d: -f1)"
check "E5: override defined after the luci.mk include (later define wins)" \
	e5_after "$l_inc" "$l_bc"
# E6 regression: the STAMP_BUILT recipe of include/package.mk:245 expands
# $(Build/Compile) at eval time, and luci.mk:355 evals it during the include
# — BEFORE the define above is parsed — so the frozen recipe kept luci.mk's
# no-op and the rm never ran (the E5 ipk still shipped footer.ut; V=s showed
# the .built recipe doing rm/touch only). A trailing BuildPackage re-eval
# does NOT fix it: Build/DefaultTargets (package.mk:298) self-empties after
# the first BuildPackage eval, so only Build/CoreTargets — the define that
# actually carries the stamp recipe — can re-freeze it with the override in
# scope. A trailing BuildPackage eval would also dump the package stanza
# twice in metadata (DUMP) mode. The CoreTargets re-eval must be present
# and stay AFTER the "define Build/Compile" line.
l_eval="$(grep -nF '$(eval $(Build/CoreTargets))' "$AMK" | head -n 1 | cut -d: -f1)"
check "E6: Build/CoreTargets re-eval present and AFTER define Build/Compile (freeze-at-eval)" \
	e5_after "$l_bc" "$l_eval"
check "E6: no trailing BuildPackage re-eval (DefaultTargets self-empties; DUMP stanza x2)" \
	[ -z "$(grep -F '$(eval $(call BuildPackage,luci-theme-argon))' "$AMK" | grep -v '^#')" ]
fins="$(sed -n '/^define Package\/mt6890-luci-footer\/install$/,/^endef$/p' "$FMK")"
check "E5: mt6890-luci-footer installs themes/argon/footer.ut (single owner)" \
	[ -n "$(printf '%s\n' "$fins" | grep -F 'themes/argon/footer.ut')" ]
check "E5: footer pkg installs into /usr/share/ucode/luci/template/themes/argon" \
	[ -n "$(printf '%s\n' "$fins" | grep -F '$(1)/usr/share/ucode/luci/template/themes/argon')" ]
check "E5: argon Makefile itself installs no footer.ut (only the build trim)" \
	[ -z "$(grep -F 'footer.ut' "$AMK" | grep -v '^#' | grep -vF 'rm -f $(PKG_BUILD_DIR)/ucode/template/themes/argon/footer.ut')" ]
check "E5: argon source footer.ut still on disk (tree upstream-identical)" \
	[ -f "$ASRC" ]
if command -v sha256sum >/dev/null 2>&1; then
	check "E5: source footer.ut sha256 = upstream 5d6a6e8 (unmodified source)" \
		[ "$(sha256sum "$ASRC" 2>/dev/null | cut -d' ' -f1)" = "$ARG_FOOTER_SHA256" ]
else
	echo "E5: sha256sum unavailable, upstream-identity check skipped"
fi

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
