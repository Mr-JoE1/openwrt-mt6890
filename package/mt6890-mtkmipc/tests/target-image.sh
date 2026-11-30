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
check "D4: stamp says MT6890_PORT_VERSION=v3.2.3 (v3.2.3 bump)" \
	grep -qx 'MT6890_PORT_VERSION=v3.2.3' "$REL"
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

# --- R2 (v3.2.3): the JS loader URL must change on every flash/install ---
# luci.js copies its own ?v= to every module request; a constant ?v= (Argon js-version
# only) made browsers keep the previous image's wireless.js. Source file check, not the image.
ARGHEAD="$ARG/ucode/template/themes/argon/head.ut"
check "R2: argon head.ut has a luci.js?v= line with js-version and pkgs_update_time" \
	sh -c 'grep "luci\.js?v=" "$1" | grep "js-version" | grep -q "pkgs_update_time"' _ "$ARGHEAD"
check "R2: argon PKG_RELEASE is not the previous 20261124" \
	sh -c '! grep -qx "PKG_RELEASE:=20261124" "$1"' _ "$ARG/Makefile"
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

# --- G1 (v3.2.1): hostname default Mr-JoE1-DWR2000M, guarded ---
# Stock shipped hostname 'MobileRouter' (evidence/uci-full.txt:
# system.@system[0].hostname='MobileRouter'); v3.2.0 set the same name
# unconditionally. v3.2.1: default Mr-JoE1-DWR2000M (owner credit) but ONLY
# while the hostname is still a default (empty/OpenWrt/MobileRouter) - a
# name restored from a kept config (sysupgrade) is never clobbered.
# Behavioural: run 90-mt6890-defaults with board_name predefined (the
# script sources /lib/functions.sh only when board_name is undefined) and a
# recording uci stub; MOCK_G1_HOSTNAME feeds `uci -q get ...hostname`.
G1UD="$TOP/target/linux/mt6890/base-files/etc/uci-defaults/90-mt6890-defaults"
check "G1: 90-mt6890-defaults shipped" [ -f "$G1UD" ]
check "G1: still sources /lib/functions.sh on the device" \
	has "$G1UD" ". /lib/functions.sh"
check "G1: no MobileRouter default left as a value" \
	hasnt "$G1UD" "set system.@system[0].hostname='MobileRouter'"
G1T="$(mktemp -d "${TMPDIR:-/tmp}/ti-g1.XXXXXX")" || bad "G1: mktemp failed"
if [ -d "$G1T" ]; then
	mkdir -p "$G1T/bin"
	cat > "$G1T/bin/uci" <<'EOF'
#!/bin/sh
if [ "${1:-}" = -q ] && [ "$2" = get ]; then
	case "$3" in
	'system.@system[0].hostname') [ -n "${MOCK_G1_HOSTNAME:-}" ] && echo "$MOCK_G1_HOSTNAME" ;;
	esac
	exit 0
fi
if [ "${1:-}" = -q ] && [ "$2" = batch ]; then
	while IFS= read -r line; do
		[ -n "$line" ] && echo "uci $line" >> "$UCI_G1_LOG"
	done
	exit 0
fi
echo "uci $*" >> "$UCI_G1_LOG"
exit 0
EOF
	chmod +x "$G1T/bin/uci"
	UCI_G1_LOG="$G1T/uci.log"; export UCI_G1_LOG
	g1_run() { # sets rc; UCI_G1_LOG holds the emitted batch lines
		: > "$UCI_G1_LOG"
		( PATH="$G1T/bin:$PATH"
		  export MOCK_G1_HOSTNAME="${MOCK_G1_HOSTNAME:-}"
		  board_name() { echo dlink,dwr-2000m-a3; }
		  . "$G1UD" ) > "$G1T/out" 2> "$G1T/err"
		rc=$?
	}
	g1_new() { # a default hostname is replaced
		g1_run
		check "G1: hostname '$1' -> rc 0" [ "$rc" -eq 0 ]
		check "G1: hostname '$1' -> Mr-JoE1-DWR2000M set" \
			has "$UCI_G1_LOG" "set system.@system[0].hostname='Mr-JoE1-DWR2000M'"
	}
	g1_keep() { # a user hostname is kept
		g1_run
		check "G1: hostname '$1' kept -> rc 0" [ "$rc" -eq 0 ]
		check "G1: hostname '$1' kept (no write)" \
			hasnt "$UCI_G1_LOG" "system.@system[0].hostname"
	}
	for h in "" OpenWrt MobileRouter; do
		MOCK_G1_HOSTNAME="$h" g1_new "$h"
	done
	MOCK_G1_HOSTNAME="my-router" g1_keep "my-router"
	# zone defaults still applied in both branches (stock ground truth)
	MOCK_G1_HOSTNAME=""
	g1_run
	check "G1: zonename Asia/Dubai (stock)" has "$UCI_G1_LOG" "set system.@system[0].zonename='Asia/Dubai'"
	check "G1: timezone '<+04>-4' (stock)" has "$UCI_G1_LOG" "set system.@system[0].timezone='<+04>-4'"
	check "G1: commit system" has "$UCI_G1_LOG" "commit system"
	MOCK_G1_HOSTNAME="my-router"
	g1_run
	check "G1: zone defaults also on a kept hostname" \
		has "$UCI_G1_LOG" "set system.@system[0].zonename='Asia/Dubai'"
	# other board: nothing written
	: > "$UCI_G1_LOG"
	( PATH="$G1T/bin:$PATH"
	  board_name() { echo mediatek,other-board; }
	  . "$G1UD" ) > "$G1T/out" 2>&1
	check "G1: other board: no uci write" [ ! -s "$UCI_G1_LOG" ]
	check "G1: 90-mt6890-defaults is POSIX sh" sh -n "$G1UD"
	rm -rf "$G1T"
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
# against a stub readfile: (a) stamp content -> "port v3.2.1",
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
		check "E4: $n: renders 'port v3.2.3' when the stamp exists" \
			[ "$r" = "port v3.2.3" ]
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

# --- G3: HTTPS - px5g shipped so uhttpd generates its cert at first start ---
# NOT IN STOCK (stock serves http only). uhttpd.init generates
# /etc/uhttpd.{crt,key} only if /usr/sbin/px5g exists; .config selects
# libustream-mbedtls, so the matching variant is px5g-mbedtls (PROVIDES px5g).
check "G3: DEFAULT_PACKAGES selects px5g-mbedtls" \
	[ -n "$(printf '%s\n' $dp | grep -x -- px5g-mbedtls)" ]
check "G3: px5g-mbedtls is a real package directory" \
	[ -f "$TOP/package/utils/px5g-mbedtls/Makefile" ]
G3UD="$TOP/package/mt6890-luci-footer/files/etc/uci-defaults/95-mt6890-uhttpd-https"
check "G3: 95-mt6890-uhttpd-https shipped" [ -f "$G3UD" ]
check "G3: uci-default is POSIX sh" sh -n "$G3UD"
check "G3: uci-default sets cert file path" has "$G3UD" "uhttpd.main.cert='/etc/uhttpd.crt'"
check "G3: uci-default sets key file path" has "$G3UD" "uhttpd.main.key='/etc/uhttpd.key'"
check "G3: luci-footer Makefile installs the 95 uci-default" \
	grep -q '95-mt6890-uhttpd-https' "$FMK"
G3T="$(mktemp -d "${TMPDIR:-/tmp}/ti-g3.XXXXXX")" || bad "G3: mktemp failed"
if [ -d "$G3T" ]; then
	# run the script against a sandbox: rewrite /etc/ paths, stub uci
	mkdir -p "$G3T/bin" "$G3T/etc/uhttpd.crt"
	printf '#!/bin/sh\necho "uci $*" >> "%s/uci.log"\n' "$G3T" > "$G3T/bin/uci"
	chmod +x "$G3T/bin/uci"
	sed "s#/etc/uhttpd#$G3T/etc/uhttpd#g" "$G3UD" > "$G3T/run.sh"
	# the sed also rewrote the uci value strings; the log check uses the tail
	PATH="$G3T/bin:$PATH" sh "$G3T/run.sh"
	check "G3: stray directory at uhttpd.crt removed" [ ! -d "$G3T/etc/uhttpd.crt" ]
	check "G3: uci commit uhttpd issued" grep -q 'uci -q commit uhttpd' "$G3T/uci.log"
	rm -rf "$G3T"
fi

# --- G4: branded banner + login status (NOT IN STOCK) ---
# /etc/profile cats /etc/banner, sources /etc/profile.d/*.sh and prints the
# no-root-password warning itself, so the banner file stays static and the
# warning is untouched.
G4B="$TOP/target/linux/mt6890/base-files/etc/banner"
G4S="$TOP/target/linux/mt6890/base-files/etc/profile.d/20-mt6890-status.sh"
check "G4: banner exists" [ -f "$G4B" ]
check "G4: banner is pure ASCII" eval "! LC_ALL=C grep -qP '[^\\x00-\\x7F]' '$G4B'"
check "G4: banner credits Mr-JoE1" has "$G4B" "Mr-JoE1"
check "G4: banner has the github URL" has "$G4B" "https://github.com/Mr-JoE1/openwrt-mt6890"
check "G4: banner width <= 70 cols" eval "! awk 'length(\$0) > 70 { f = 1 } END { exit !f }' '$G4B'"
check "G4: banner has no placeholders" eval "! grep -q '%[A-Za-z]' '$G4B'"
check "G4: status script shipped" [ -f "$G4S" ]
check "G4: status script is POSIX sh" sh -n "$G4S"
check "G4: status script has no set -e" hasnt "$G4S" "set -e"
check "G4: stock profile still emits the root-password warning" \
	grep -q 'no root password defined' "$TOP/package/base-files/files/etc/profile"
G4T="$(mktemp -d "${TMPDIR:-/tmp}/ti-g4.XXXXXX")" || bad "G4: mktemp failed"
if [ -d "$G4T" ]; then
	M="$G4T/mock"; E="$G4T/etc"; mkdir -p "$M" "$E"
	printf "MT6890_PORT_VERSION=v9.9.9\n" > "$E/mt6890_release"
	printf "DISTRIB_RELEASE='24.10.9'\nDISTRIB_REVISION='r12345-abc'\n" > "$E/openwrt_release"
	printf '#!/bin/sh\necho "booted=B"\necho "active=A"\n' > "$M/mt6890-bootctl"
	printf '#!/bin/sh\necho "$*" >> "%s/mipc.log"\nexec sleep 20\n' "$G4T" > "$M/mipc_wan_cli"
	cat > "$M/ubus" <<'UBUS'
#!/bin/sh
echo '{ "up": true, "ipv4-address": [ { "mask": 30, "address": "10.20.30.40" } ], "ipv6-address": [ ] }'
UBUS
	cat > "$M/uci" <<'UCI'
#!/bin/sh
case "$*" in
*network.lan.ipaddr*) echo 192.168.77.1 ;;
*"show wireless"*) echo "wireless.default_radio0.ssid='SsidTwo'"; echo "wireless.default_radio1.ssid='SsidFive'" ;;
esac
UCI
	chmod +x "$M"/*
	# restricted PATH: only the basic utilities the script needs, no mocks
	B="$G4T/basic"; mkdir -p "$B"
	for t in sh sed grep tr date uname cat rm sleep kill printf head mktemp; do
		p="$(command -v "$t" 2>/dev/null)"
		case "$p" in /*) ln -sf "$p" "$B/$t" ;; esac
	done
	g4run() { # $1 = PATH, $2 = out file; prints elapsed seconds
		t0="$(date +%s)"
		PATH="$1" MT6890_STATUS_ETC="$E" MT6890_STATUS_CACHE="$G4T/cache" \
			"$B/sh" -ic ". '$G4S'" </dev/null >"$2" 2>/dev/null
		rc=$?
		echo "$(( $(date +%s) - t0 ))" > "$G4T/elapsed"; return $rc
	}
	g4run "$M:$B" "$G4T/out1"; rc=$?
	check "G4: mocked run exits 0" [ "$rc" -eq 0 ]
	check "G4: mocked run finishes within 10 s (8 s watchdog beats 20 s modem hang)" \
		[ "$(cat "$G4T/elapsed")" -le 10 ]
	for l in "Port:" "OpenWrt:" "Boot slot:" "Hostname:" "LAN IPv4:" "WAN IPv4:" "Wi-Fi:" "Cellular:"; do
		check "G4: mocked output has label $l" has "$G4T/out1" "$l"
	done
	check "G4: port version printed" grep -q 'Port: *v9.9.9' "$G4T/out1"
	check "G4: OpenWrt release+revision printed" grep -q 'OpenWrt: *24.10.9 (r12345-abc)' "$G4T/out1"
	check "G4: boot slot from bootctl booted=" grep -q 'Boot slot: *B$' "$G4T/out1"
	check "G4: LAN IPv4 from uci" grep -q 'LAN IPv4: *192.168.77.1$' "$G4T/out1"
	check "G4: WAN IPv4 parsed from ubus (sed fallback, no jsonfilter)" grep -q 'WAN IPv4: *10.20.30.40$' "$G4T/out1"
	check "G4: both SSIDs listed" grep -q 'Wi-Fi: *SsidTwo, SsidFive$' "$G4T/out1"
	check "G4: timed-out modem degrades to n/a" grep -q 'Cellular: *n/a$' "$G4T/out1"
	check "G4: exactly one mipc_wan_cli call" [ "$(wc -l < "$G4T/mipc.log")" -eq 1 ]
	check "G4: mipc_wan_cli called with --show_register_status" has "$G4T/mipc.log" "--show_register_status"
	# cache hit: fresh cache, fast, no new modem call
	printf '%s\nHOME\n' "$(date +%s)" > "$G4T/cache"
	g4run "$M:$B" "$G4T/out2"
	check "G4: cache hit < 2 s" [ "$(cat "$G4T/elapsed")" -le 1 ]
	check "G4: cache hit prints cached registration" grep -q 'Cellular: *HOME$' "$G4T/out2"
	check "G4: cache hit makes no new modem call" [ "$(wc -l < "$G4T/mipc.log")" -eq 1 ]
	# stale cache (> 60 s) is not used
	printf '%s\nSTALE\n' "$(( $(date +%s) - 120 ))" > "$G4T/cache"
	g4run "$M:$B" "$G4T/out3"
	check "G4: stale cache ignored" hasnt "$G4T/out3" "STALE"
	# working modem: registration text from the CLI is shown and cached
	printf '#!/bin/sh\necho MIPC_NW_REGISTER_STATE_HOME\n' > "$M/mipc_wan_cli"
	rm -f "$G4T/cache"
	g4run "$M:$B" "$G4T/out4"
	check "G4: registration state shown (prefix stripped)" grep -q 'Cellular: *HOME$' "$G4T/out4"
	check "G4: registration cached" [ -s "$G4T/cache" ]
	# tools missing: every field is n/a, exit 0
	rm -f "$G4T/cache"; rm -rf "$E"; mkdir -p "$E"
	g4run "$B" "$G4T/out5"; rc=$?
	check "G4: tools missing exits 0" [ "$rc" -eq 0 ]
	for l in "Port:" "OpenWrt:" "Boot slot:" "LAN IPv4:" "WAN IPv4:" "Wi-Fi:" "Cellular:"; do
		check "G4: tools missing -> $l n/a" grep -q "$l *n/a\$" "$G4T/out5"
	done
	# non-interactive shell prints nothing
	PATH="$M:$B" MT6890_STATUS_ETC="$E" "$B/sh" -c ". '$G4S'" </dev/null >"$G4T/out6" 2>&1
	check "G4: non-interactive shell prints nothing" [ ! -s "$G4T/out6" ]
	rm -rf "$G4T"
fi

# --- G7: luci-proto-mtkmipc (NOT IN STOCK: stock has its own web UI) ---
# LuCI JS client-side protocol, modelled on feeds/luci/protocols/luci-proto-qmi.
# Every exposed option must be one the proto declares (proto_config_add_*)
# and none may be invented. pincode is declared by the proto but never read
# (stock config parity only), so no PIN field: NOT IMPLEMENTED.
G7D="$TOP/package/luci-proto-mtkmipc"
G7J="$G7D/htdocs/luci-static/resources/protocol/mtkmipc.js"
G7P="$TOP/package/mt6890-mtkmipc/files/lib/netifd/proto/mtkmipc.sh"
check "G7: package dir exists" [ -d "$G7D" ]
check "G7: Makefile exists" [ -f "$G7D/Makefile" ]
check "G7: Makefile title" has "$G7D/Makefile" "LUCI_TITLE:=Support for MediaTek MIPC cellular WAN (DWR-2000M)"
check "G7: Makefile depends on mt6890-mtkmipc" has "$G7D/Makefile" "LUCI_DEPENDS:=+mt6890-mtkmipc"
check "G7: Makefile license Apache-2.0" has "$G7D/Makefile" "PKG_LICENSE:=Apache-2.0"
check "G7: Makefile includes feeds/luci/luci.mk" \
	grep -q '^include \$(TOPDIR)/feeds/luci/luci.mk' "$G7D/Makefile"
check "G7: mtkmipc.js exists" [ -f "$G7J" ]
# netifd/LuCI API: registerProtocol(name, ...) is the protocol name hook
# (LuCI has no getProtocolName); the name must be the netifd proto name.
check "G7: registers protocol 'mtkmipc'" has "$G7J" "network.registerProtocol('mtkmipc'"
check "G7: getI18n label" has "$G7J" "_('MediaTek MIPC cellular')"
check "G7: getPackageName mt6890-mtkmipc" has "$G7J" "return 'mt6890-mtkmipc';"
# mtkmipc.sh declares no_device=1 -> floating + virtual like qmi.js
check "G7: proto is no_device (js mirrors: floating)" has "$G7P" "no_device=1"
check "G7: isFloating true (no_device proto)" \
	[ -n "$(sed -n '/isFloating: function/,/},/p' "$G7J" | grep -F 'return true;')" ]
g7_cfg="$(sed -n '/^proto_mtkmipc_init_config()/,/^}/p' "$G7P")"
g7_opts="$(sed -n "s/.*s\.taboption('[a-z]*', *form\.[A-Za-z]*, *'\([a-z_]*\)'.*/\1/p" "$G7J")"
check "G7: js exposes options" [ -n "$g7_opts" ]
for o in auto_conf apn plmn iptype roamingtype auth username password rat_mode metric; do
	check "G7: js exposes $o" [ -n "$(printf '%s\n' $g7_opts | grep -x -- "$o")" ]
done
for o in $g7_opts; do
	# metric comes from proto_config_add_defaults (netifd-proto.sh)
	if [ "$o" = metric ]; then
		check "G7: option metric declared via proto_config_add_defaults" \
			[ -n "$(printf '%s\n' "$g7_cfg" | grep -F proto_config_add_defaults)" ]
	else
		check "G7: option $o is in the proto_config_add block" \
			[ -n "$(printf '%s\n' "$g7_cfg" | grep -E "proto_config_add_(string|int) $o\$")" ]
	fi
done
check "G7: option names the proto reads (json_get_vars) include every exposed one" \
	eval 'for o in $g7_opts; do grep -qw -- "$o" "$G7P" || exit 1; done'
check "G7: no PIN field (pincode is not read by the proto: NOT IMPLEMENTED)" \
	hasnt "$G7J" "pincode"
check "G7: rat_mode values 21 19 15 3 + keep" \
	eval "grep -q \"o.value('21'\" '$G7J' && grep -q \"o.value('19'\" '$G7J' && grep -q \"o.value('15'\" '$G7J' && grep -q \"o.value('3', _('4G only'))\" '$G7J' && grep -q \"o.value('', \" '$G7J'"
check "G7: iptype values 1 2 3 (proto default 3)" \
	eval "sed -n \"/'iptype'/,/o.depends/p\" '$G7J' | grep -q \"value('3'\" && sed -n \"/'iptype'/,/o.depends/p\" '$G7J' | grep -q \"value('1'\" && sed -n \"/'iptype'/,/o.depends/p\" '$G7J' | grep -q \"value('2'\""
check "G7: password field masked" has "$G7J" "o.password = true;"
check "G7: apn placeholder internet" has "$G7J" "o.placeholder = 'internet';"
check "G7: plmn datatype 5-6 digits" has "$G7J" "and(uinteger,minlength(5),maxlength(6))"
check "G7: DEFAULT_PACKAGES selects luci-proto-mtkmipc" \
	[ -n "$(printf '%s\n' $dp | grep -x -- luci-proto-mtkmipc)" ]
if command -v node >/dev/null 2>&1; then
	# LuCI JS modules are function bodies (return at top level): wrap to parse
	check "G7: mtkmipc.js parses (node)" \
		node -e "var s=require('fs').readFileSync(process.argv[1],'utf8'); new Function(s)" "$G7J"
else
	ok "G7: node not on host, JS syntax check skipped"
fi

# --- G8: luci-app-mt6890 (Status > Cellular, rpcd shell plugin) ---
G8D="$TOP/package/luci-app-mt6890"
G8R="$G8D/root/usr/libexec/rpcd/luci.mt6890"
G8A="$G8D/root/usr/share/rpcd/acl.d/luci-app-mt6890.json"
G8M="$G8D/root/usr/share/luci/menu.d/luci-app-mt6890.json"
G8J="$G8D/htdocs/luci-static/resources/view/mt6890/status.js"
check "G8: Makefile exists" [ -f "$G8D/Makefile" ]
check "G8: Makefile title" has "$G8D/Makefile" "LUCI_TITLE:=Cellular status for the DWR-2000M (MT6890)"
check "G8: Makefile depends" has "$G8D/Makefile" "LUCI_DEPENDS:=+mt6890-mtkmipc +rpcd +jsonfilter"
check "G8: Makefile includes luci.mk" has "$G8D/Makefile" 'include $(TOPDIR)/feeds/luci/luci.mk'
check "G8: rpcd plugin exists + executable" [ -x "$G8R" ]
check "G8: acl file exists" [ -f "$G8A" ]
check "G8: menu file exists" [ -f "$G8M" ]
check "G8: view js exists" [ -f "$G8J" ]
check "G8: sh -n on the rpcd plugin" sh -n "$G8R"
check "G8: plugin is POSIX sh" eval "head -n1 '$G8R' | grep -qx '#!/bin/sh'"
check "G8: every mipc_wan_cli call goes through the watchdog helper" \
	eval "[ \"\$(grep -c '^[[:space:]]*mipc_wan_cli ' '$G8R')\" = 1 ]"
check "G8: DEFAULT_PACKAGES selects luci-app-mt6890 after luci-proto-mtkmipc" \
	eval "printf '%s\n' \$dp | grep -x -A1 -- luci-proto-mtkmipc | grep -qx -- luci-app-mt6890"
check "G8: js polls every 10 s" eval "grep -q 'poll.add' '$G8J' && grep -q '}, 10);' '$G8J'"
check "G8: js uses L.resolveDefault(rpc.declare)" \
	eval "grep -q 'rpc.declare' '$G8J' && grep -q 'L.resolveDefault' '$G8J' && grep -q \"object: 'luci.mt6890'\" '$G8J'"
check "G8: js has Modem and Bearer sections" eval "grep -q \"_('Modem')\" '$G8J' && grep -q \"_('Bearer')\" '$G8J'"
check "G8: menu path admin/status/cellular view mt6890/status" \
	eval "grep -q '\"admin/status/cellular\"' '$G8M' && grep -q '\"path\": \"mt6890/status\"' '$G8M'"
check "G8: acl grants luci.mt6890 status" \
	eval "tr -d ' \n' < '$G8A' | grep -q '\"luci-app-mt6890\":{.*\"read\":{\"ubus\":{\"luci.mt6890\":\[\"status\"\]'"
if command -v node >/dev/null 2>&1; then
	check "G8: status.js parses (node)" \
		node -e "var s=require('fs').readFileSync(process.argv[1],'utf8'); new Function(s)" "$G8J"
fi
if command -v python3 >/dev/null 2>&1; then
	jv() { python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1"; }
	check "G8: acl json parses" jv "$G8A"
	check "G8: menu json parses" jv "$G8M"
else
	jv() { return 0; }
	ok "G8: python3 not on host, json parse checks skipped"
fi

G8T="$(mktemp -d "${TMPDIR:-/tmp}/g8.XXXXXX")"
mkdir -p "$G8T/bin"
cat > "$G8T/bin/mipc_wan_cli" <<'EOF'
#!/bin/sh
echo "$*" >> "$G8_LOG"
[ -n "${G8_HANG:-}" ] && exec sleep 30
case "$1" in
--show_register_status) echo "Register status: MIPC_NW_REGISTER_STATE_HOME" ;;
--show_sim_status) echo "MIPC_SIM_STATUS_COMPLETE_READY" ;;
--get_imei) [ "$2" = 0 ] && echo "356789012345678" ;;
--nw_get_rat) echo "Current: 3/4/5G" ;;
--nw_radio_state_get) echo "Get SW radio state:MIPC_NW_RADIO_STATE_ON" ;;
--at_cmd_old) echo 'AT response:+COPS: 0,2,"42403",13' ;;
--data_call_get) echo '{"CID":3,"APN":"internet","v4_addr":"10.20.30.40","v4_gw":"10.20.30.1","v4_dns1":"94.200.200.200","v4_dns2":"94.200.200.201","iface":"ccmni3"}' ;;
*) exit 1 ;;
esac
EOF
cat > "$G8T/bin/logread" <<'EOF'
#!/bin/sh
[ -z "${G8_SIGFILE:-}" ] || { cat "$G8_SIGFILE"; exit 0; }
echo 'Nov 28 10:00:00 kern hlos_nw_fill_signal_info_ind: ss_rsrp 90,ss_rsrq 12,rssnr 3, cqi 5'
echo 'Nov 28 10:00:10 kern hlos_nw_fill_signal_info_ind: ss_rsrp 102,ss_rsrq 11,rssnr 15, cqi 9'
echo 'Nov 28 10:00:11 other noise'
EOF
cat > "$G8T/bin/ubus" <<'EOF'
#!/bin/sh
echo '{"up":true,"ipv4-address":[{"address":"10.20.30.40","mask":30}]}'
EOF
cat > "$G8T/bin/jsonfilter" <<'EOF'
#!/bin/sh
cat >/dev/null
case "$2" in
'@.up') echo true ;;
*address*) echo 10.20.30.40 ;;
esac
EOF
cat > "$G8T/bin/mt6890-bootctl" <<'EOF'
#!/bin/sh
echo "active=a"; echo "booted=b"
EOF
chmod +x "$G8T"/bin/*
printf 'MT6890_PORT_VERSION=v3.2.1\n' > "$G8T/rel"
printf "DISTRIB_DESCRIPTION='OpenWrt 24.10.0'\n" > "$G8T/owrt"
g8run() { # <outfile> [env...]: run `call status` on the mock PATH
	o="$1"; shift
	env PATH="$G8T/bin:$PATH" G8_LOG="$G8T/log" MT6890_STATUS_CACHE="$G8T/cache.json" \
		MT6890_RELEASE="$G8T/rel" MT6890_OPENWRT_RELEASE="$G8T/owrt" "$@" \
		sh "$G8R" call status > "$o" 2>"$G8T/err" < /dev/null
}

PATH="$G8T/bin:$PATH" sh "$G8R" list > "$G8T/list.json" 2>/dev/null
check "G8: list is valid JSON" jv "$G8T/list.json"
check "G8: list names status" grep -q '"status"' "$G8T/list.json"

: > "$G8T/log"; rm -f "$G8T/cache.json"
g8run "$G8T/ok.json"
check "G8: status is valid JSON" jv "$G8T/ok.json"
for g8kv in '"registration":"HOME"' '"sim":"COMPLETE_READY"' '"operator_plmn":"42403"' \
	'"act":"NR-SA"' '"rat_mode":"3/4/5G"' '"imei":"356789012345678"' '"radio":"ON"' \
	'"wan_up":true' '"wan_ipv4":"10.20.30.40"' '"bearer_iface":"ccmni3"' '"apn":"internet"' \
	'"gateway":"10.20.30.1"' '"dns":"94.200.200.200 94.200.200.201"' \
	'"port_version":"v3.2.1"' '"boot_slot":"b"' '"openwrt_release":"OpenWrt 24.10.0"' \
	'"rsrp":-102' '"rsrq":-11' '"snr":15' '"cqi":9'; do
	check "G8: status contains $g8kv" grep -qF -- "$g8kv" "$G8T/ok.json"
done
if command -v python3 >/dev/null 2>&1; then
	check "G8: signal.rsrp == -102 (parsed)" \
		python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d["signal"]["rsrp"]==-102 else 1)' "$G8T/ok.json"
fi
check "G8: 7 CLI calls (register sim rat imei radio cops data_call_get), none bare, no signal call" \
	eval "[ \"\$(wc -l < '$G8T/log')\" = 7 ] && ! grep -qx '' '$G8T/log' && ! grep -qi signal '$G8T/log'"
n1="$(wc -l < "$G8T/log")"
g8run "$G8T/ok2.json"
check "G8: second call within 10 s is served from the cache (no new CLI call)" \
	eval "[ \"\$(wc -l < '$G8T/log')\" = '$n1' ] && cmp -s '$G8T/ok.json' '$G8T/ok2.json'"
touch -d '1 minute ago' "$G8T/cache.json" 2>/dev/null || touch -t 200001010000 "$G8T/cache.json"
g8run "$G8T/ok3.json"
check "G8: stale cache is refreshed" eval "[ \"\$(wc -l < '$G8T/log')\" -gt '$n1' ]"

rm -f "$G8T/cache.json"
g8n2="$(wc -l < "$G8T/log")"
g8t0="$(date +%s)"
g8run "$G8T/hang.json" G8_HANG=1
g8t1="$(date +%s)"
check "G8: hanging CLI -> status returns within 45 s ($((g8t1 - g8t0)) s)" [ $((g8t1 - g8t0)) -le 45 ]
check "G8: hanging CLI -> valid JSON" jv "$G8T/hang.json"
for g8kv in '"registration":"n/a"' '"sim":"n/a"' '"act":"n/a"' '"imei":"n/a"' '"apn":"n/a"' '"rsrp":-102'; do
	check "G8: hanging CLI -> $g8kv" grep -qF -- "$g8kv" "$G8T/hang.json"
done
check "G8: hanging CLI -> modem marked dead after the first timeout (exactly 1 call)" \
	[ "$(( $(wc -l < "$G8T/log") - g8n2 ))" = 1 ]

# H4: both RIL signal formats (exact device lines) through the mocked logread
H4LTE='Nov 29 10:00:00 daemon.debug user.debug : [RIL-NW]hlos_nw_fill_signal_info_ind:2486, ss_rsrp 102,ss_rsrq 12,rssnr 45, cqi 11'
H4NR='Nov 29 10:00:05 daemon.debug user.debug : [RIL-NW]hlos_nw_fill_signal_info_ind:2526, NR ss_rssi 16,ss_rsrq 12  ss_rsrp 92,ss_sinrs 10'
h4run() { # <name> <logread-file-content...>: sets $G8T/<name>.json
	h4n="$1"; shift
	printf '%s\n' "$@" > "$G8T/$h4n.sig"
	rm -f "$G8T/cache.json"
	g8run "$G8T/$h4n.json" G8_SIGFILE="$G8T/$h4n.sig"
}
check "H4: default mock (old LTE line) -> rat LTE" grep -qF -- '"cqi":9,"rat":"LTE"}' "$G8T/ok.json"
h4run lte "$H4LTE"
check "H4: LTE line -> rsrp -102 rsrq -12 snr 45 cqi 11 rat LTE" \
	grep -qF -- '"signal":{"rsrp":-102,"rsrq":-12,"snr":45,"cqi":11,"rat":"LTE"}' "$G8T/lte.json"
h4run nr "$H4NR"
check "H4: NR line -> rsrp -92 rsrq -12 snr 10 cqi null rat NR" \
	grep -qF -- '"signal":{"rsrp":-92,"rsrq":-12,"snr":10,"cqi":null,"rat":"NR"}' "$G8T/nr.json"
check "H4: NR status is valid JSON" jv "$G8T/nr.json"
h4run none 'Nov 29 10:00:00 other noise' 'Nov 29 10:00:01 more noise'
check "H4: logread with neither format -> all null" \
	grep -qF -- '"signal":{"rsrp":null,"rsrq":null,"snr":null,"cqi":null,"rat":null}' "$G8T/none.json"
check "H4: all-null status is valid JSON" jv "$G8T/none.json"
h4run mixed "$H4LTE" "$H4NR"
check "H4: LTE then NR -> NR values win" \
	grep -qF -- '"signal":{"rsrp":-92,"rsrq":-12,"snr":10,"cqi":null,"rat":"NR"}' "$G8T/mixed.json"
h4run mixed2 "$H4NR" "$H4LTE"
check "H4: NR then LTE -> last (LTE) line wins" \
	grep -qF -- '"signal":{"rsrp":-102,"rsrq":-12,"snr":45,"cqi":11,"rat":"LTE"}' "$G8T/mixed2.json"
h4run negsnr 'x hlos_nw_fill_signal_info_ind:2526, NR ss_rssi 16,ss_rsrq 12  ss_rsrp 92,ss_sinrs -3'
check "H4: NR negative ss_sinrs kept as printed (-3)" \
	grep -qF -- '"snr":-3,"cqi":null,"rat":"NR"' "$G8T/negsnr.json"
rm -f "$G8T/cache.json"
rm -rf "$G8T"

# --- I1 (issue #10): opkg feeds -------------------------------------------
# Stock distfeeds pointed at downloads.openwrt.org/.../targets/mt6890 and
# .../packages/aarch64_cortex-a55/*: all six 404 (upstream has no mt6890 target
# and no a55 arch feed). The image now ships our signed core feed on GitHub
# release assets + the five upstream aarch64_cortex-a53 feeds, and opkg.conf
# accepts a53 packages (same ABI).
DF="$TOP/target/linux/mt6890/base-files/etc/opkg/distfeeds.conf"
BFM="$TOP/target/linux/mt6890/base-files.mk"
OPC="$TOP/package/system/opkg/files/opkg.conf"
OPM="$TOP/package/system/opkg/Makefile"
PF="$TOP/scripts/publish-feed.py"
check "I1: distfeeds.conf shipped by the target" [ -f "$DF" ]
check "I1: exactly 6 src/gz lines" [ "$(grep -c '^src/gz ' "$DF" 2>/dev/null)" = 6 ]
check "I1: no other active (non-comment) lines" \
	[ "$(grep -v '^[[:space:]]*\(#\|$\)' "$DF" 2>/dev/null | grep -vc '^src/gz ')" = 0 ]
check "I1: core line = GitHub release download base + port version placeholder, no trailing slash" \
	grep -qx 'src/gz mt6890_core https://github.com/Mr-JoE1/openwrt-mt6890/releases/download/@MT6890_PORT_VERSION@' "$DF"
check "I1: no hardcoded vX.Y.Z in distfeeds.conf" [ -z "$(grep -E 'v[0-9]+\.[0-9]+\.[0-9]+' "$DF" 2>/dev/null | grep -v '^#')" ]
for i1f in base luci packages routing telephony; do
	check "I1: openwrt_$i1f -> upstream aarch64_cortex-a53/$i1f" \
		grep -qx "src/gz openwrt_$i1f https://downloads.openwrt.org/releases/24.10.8/packages/aarch64_cortex-a53/$i1f" "$DF"
done
check "I1: no a55 in any feed line" [ -z "$(grep '^src/gz ' "$DF" 2>/dev/null | grep 'a55')" ]
check "I1: no downloads.openwrt.org URL mentions mt6890" \
	[ -z "$(grep 'downloads\.openwrt\.org' "$DF" 2>/dev/null | grep -i 'mt6890')" ]
check "I1: base-files.mk derives the version from the etc/mt6890_release stamp" \
	sh -c 'grep -q "mt6890_release" "$1" && grep -q "@MT6890_PORT_VERSION@" "$1"' _ "$BFM"
check "I1: base-files.mk substitutes the placeholder in install-target (before the append step)" \
	sh -c 'sed -n "/^define Package\/base-files\/install-target/,/^endef/p" "$1" | grep -q "etc/opkg/distfeeds.conf"' _ "$BFM"
check "I1: base-files.mk neutralises FeedSourcesAppendOPKG (no stock lines appended)" \
	grep -q '^define FeedSourcesAppendOPKG' "$BFM"
check "I1: opkg.conf keeps dest/lists_dir/overlay_root" \
	sh -c 'for l in "dest root /" "dest ram /tmp" "lists_dir ext /var/opkg-lists" "option overlay_root /overlay"; do grep -qx "$l" "$1" || exit 1; done' _ "$OPC"
for i1a in 'all 1' 'noarch 1'; do
	check "I1: opkg.conf has arch $i1a" grep -qx "arch $i1a" "$OPC"
done
check "I1: opkg.conf has an a55 arch line" grep -q '^arch aarch64_cortex-a55 [0-9]' "$OPC"
check "I1: opkg.conf has an a53 arch line" grep -q '^arch aarch64_cortex-a53 [0-9]' "$OPC"
i1p55="$(sed -n 's/^arch aarch64_cortex-a55 \([0-9]*\)$/\1/p' "$OPC")"
i1p53="$(sed -n 's/^arch aarch64_cortex-a53 \([0-9]*\)$/\1/p' "$OPC")"
check "I1: a55 priority number > a53 (opkg prefers the higher number)" \
	[ -n "$i1p55" ] && [ -n "$i1p53" ] && [ "$i1p55" -gt "$i1p53" ]
check "I1: a53 priority > all/noarch" [ -n "$i1p53" ] && [ "$i1p53" -gt 1 ]
check "I1: opkg.conf comment explains why (no a55 feed upstream)" grep -q '^#.*no .*a55' "$OPC"
check "I1: check_signature stays (opkg Makefile appends it under SIGNATURE_CHECK)" \
	sh -c 'sed -n "/ifneq (\$(CONFIG_SIGNATURE_CHECK),)/,/endif/p" "$1" | grep -q "option check_signature"' _ "$OPM"
check "I1: publish-feed.py present" [ -f "$PF" ]
I1T="$(mktemp -d "${TMPDIR:-/tmp}/i1.XXXXXX")"
check "I1: publish-feed.py compiles" env PYTHONPYCACHEPREFIX="$I1T/pyc" python3 -m py_compile "$PF"
mkdir -p "$I1T/feed"
printf 'gz' > "$I1T/feed/Packages.gz"; printf 'sig' > "$I1T/feed/Packages.sig"; printf 'ipkdata' > "$I1T/feed/x.ipk"
# no-network proof: sockets are disabled inside the interpreter
i1run() { # <dir> [args...]
	d="$1"; shift
	PYTHONPYCACHEPREFIX="$I1T/pyc" python3 -c '
import runpy, socket, sys
def _no(*a, **k): raise SystemExit("NETWORK ATTEMPTED")
socket.socket.connect = _no
socket.create_connection = _no
socket.getaddrinfo = _no
sys.argv = ["publish-feed.py"] + sys.argv[1:]
runpy.run_path("'"$PF"'", run_name="__main__")
' --tag v0.0.0 --token-env I1_NO_SUCH_TOKEN --dir "$d" "$@"
}
i1run "$I1T/feed" --dry-run > "$I1T/dry.out" 2>"$I1T/dry.err"; i1rc=$?
check "I1: --dry-run exits 0 with no network and no token" [ "$i1rc" = 0 ]
check "I1: --dry-run lists exactly 3 files" [ "$(grep -c 'x\.ipk\|Packages\.gz\|Packages\.sig' "$I1T/dry.out")" = 3 ]
check "I1: --dry-run prints sizes" grep -q 'x\.ipk.*7' "$I1T/dry.out"
rm -f "$I1T/feed/Packages.sig"
i1run "$I1T/feed" --dry-run > "$I1T/nosig.out" 2>"$I1T/nosig.err"; i1rc=$?
check "I1: missing Packages.sig -> non-zero" [ "$i1rc" != 0 ]
check "I1: missing Packages.sig is named in the error" grep -q 'Packages\.sig' "$I1T/nosig.err"
printf 'sig' > "$I1T/feed/Packages.sig"; rm -f "$I1T/feed/Packages.gz"
i1run "$I1T/feed" --dry-run > /dev/null 2>&1; i1rc=$?
check "I1: missing Packages.gz -> non-zero" [ "$i1rc" != 0 ]
printf 'gz' > "$I1T/feed/Packages.gz"
i1run "$I1T/feed" > "$I1T/real.out" 2>"$I1T/real.err"; i1rc=$?
check "I1: real run without the token env var -> non-zero, before any network" [ "$i1rc" != 0 ]
check "I1: token value is never echoed (only the env var name)" \
	sh -c '! grep -q "ghp_\|github_pat_" "$1" "$2"' _ "$I1T/real.out" "$I1T/real.err"
rm -rf "$I1T"

# K0: package/vendor Makefiles + README are tracked, stock binaries (files/) are not
k0want="package/vendor/README.md
package/vendor/vendor-compat-libs/Makefile
package/vendor/vendor-kernel-4.19.205/Makefile
package/vendor/vendor-modem-stack/Makefile
package/vendor/vendor-mtwifi-fw/Makefile"
k0have="$(git -C "$TOP" ls-files package/vendor | LC_ALL=C sort)"
check "K0: git ls-files package/vendor is exactly the 4 Makefiles + README.md" [ "$k0have" = "$k0want" ]
check "K0: nothing under package/vendor/*/files/ is tracked" \
	sh -c '! git -C "$1" ls-files package/vendor | grep -q "/files/"' _ "$TOP"
check "K0: .gitignore ignores /package/vendor/*/files/" has "$TOP/.gitignore" '/package/vendor/*/files/'
check "K0: .gitignore has no bare /package/vendor/ line" \
	sh -c '! grep -qx "/package/vendor/" "$1"' _ "$TOP/.gitignore"

# K2 (v3.2.3): sqm-scripts without cake (vendor kernel has no NET_SCH_CAKE)
K2M="$TOP/package/mt6890-sqm-scripts/Makefile"
K2S="$TOP/package/mt6890-sqm-scripts/files/simple-qos.sed"
K2F="$TOP/feeds/packages/net/sqm-scripts/Makefile"
K2P="$TOP/target/linux/mt6890/kmod-provides.txt"
check "K2: local sqm-scripts Makefile exists" [ -f "$K2M" ]
check "K2: PKG_NAME stays sqm-scripts" has "$K2M" "PKG_NAME:=sqm-scripts"
check "K2: PKG_RELEASE is 2-mt6890" has "$K2M" "PKG_RELEASE:=2-mt6890"
check "K2: no kmod-sched-cake string anywhere in our Makefile" hasnt "$K2M" "kmod-sched-cake"
check "K2: DEPENDS keeps +kmod-ifb" \
	sh -c 'grep "^  DEPENDS:=" "$1" | grep -qF "+kmod-ifb"' _ "$K2M"
check "K2: DEPENDS is tc kmod-ifb iptables iptables-mod-ipopt" \
	has "$K2M" "DEPENDS:=+tc +kmod-ifb +iptables +iptables-mod-ipopt"
check "K2: header explains why (vendor kernel, no cake)" \
	sh -c 'grep -q "^#.*vendor kernel" "$1" && grep -q "^#.*NET_SCH_CAKE" "$1"' _ "$K2M"
check "K2: install seds the staged copy (\$(1)/etc/config/sqm), not the source" \
	has "$K2M" 'sed -i -f $(CURDIR)/files/simple-qos.sed $(1)/etc/config/sqm'
check "K2: sed script shipped" [ -f "$K2S" ]
if [ -f "$K2F" ]; then
	check "K2: upstream feed Makefile still has kmod-sched-cake (check is meaningful)" has "$K2F" "kmod-sched-cake"
	check "K2: PKG_SOURCE_VERSION identical to the feed" \
		[ "$(grep '^PKG_SOURCE_VERSION' "$K2M")" = "$(grep '^PKG_SOURCE_VERSION' "$K2F")" ]
	check "K2: PKG_VERSION identical to the feed" \
		[ "$(grep '^PKG_VERSION' "$K2M")" = "$(grep '^PKG_VERSION' "$K2F")" ]
	check "K2: PKG_SOURCE_PROTO/URL identical to the feed" \
		[ "$(grep '^PKG_SOURCE_\(PROTO\|URL\)' "$K2M")" = "$(grep '^PKG_SOURCE_\(PROTO\|URL\)' "$K2F")" ]
	check "K2: PKG_MIRROR_HASH identical to the feed" \
		[ "$(grep '^PKG_MIRROR_HASH' "$K2M")" = "$(grep '^PKG_MIRROR_HASH' "$K2F")" ]
else
	ok "K2: feed Makefile not present, identity checks skipped"
fi
check "K2: kmod-provides.txt has kmod-ifb" grep -qx 'kmod-ifb' "$K2P"
check "K2: kmod-provides.txt has no kmod-sched-cake" sh -c '! grep -qx "kmod-sched-cake" "$1"' _ "$K2P"
# behavioural: the sed turns only the FIRST queue section into fq_codel/simple.qos
K2T="$(mktemp -d "${TMPDIR:-/tmp}/ti-k2.XXXXXX")" || bad "K2: mktemp failed"
if [ -d "$K2T" ]; then
	cat > "$K2T/sqm" <<'EOF'
config queue 'eth1'
	option enabled '0'
	option interface 'eth1'
	option qdisc 'cake'
	option script 'piece_of_cake.qos'
	option download '85000'

config queue 'second'
	option qdisc 'cake'
	option script 'layer_cake.qos'
EOF
	sed -f "$K2S" "$K2T/sqm" > "$K2T/out"
	check "K2: first queue gets qdisc fq_codel" \
		[ "$(sed -n "1,/^\$/p" "$K2T/out" | grep -c "option qdisc 'fq_codel'")" = 1 ]
	check "K2: first queue gets script simple.qos" \
		[ "$(sed -n "1,/^\$/p" "$K2T/out" | grep -c "option script 'simple.qos'")" = 1 ]
	check "K2: first queue keeps no cake option" \
		[ "$(sed -n "1,/^\$/p" "$K2T/out" | grep -c "cake")" = 0 ]
	check "K2: first queue keeps its other options" \
		sh -c 'grep -q "option download .85000." "$1" && grep -q "option enabled .0." "$1"' _ "$K2T/out"
	check "K2: second queue untouched" \
		[ "$(sed -n "/^config queue 'second'/,\$p" "$K2T/out")" = "$(sed -n "/^config queue 'second'/,\$p" "$K2T/sqm")" ]
	sed -f "$K2S" "$K2T/out" > "$K2T/out2"
	check "K2: sed is idempotent on its own output" \
		[ "$(sort "$K2T/out")" = "$(sort "$K2T/out2")" ]
	rm -rf "$K2T"
fi

# K2b (v3.2.3): follow the cellular WAN device (ccmniN) via iface hotplug; 150/40 defaults
K2H="$TOP/package/mt6890-sqm-scripts/files/sqm-wan-iface"
K2D="$TOP/package/mt6890-sqm-scripts/files/sqm-defaults.sed"
K2R="$TOP/../build/verify-rootfs/etc/config/sqm"
check "K2b: hotplug file exists" [ -f "$K2H" ]
check "K2b: hotplug has no top-level exit/return" \
	sh -c '! grep -qE "^(exit|return)([[:space:]]|$)" "$1"' _ "$K2H"
check "K2b: hotplug references network.interface.wan" has "$K2H" "network.interface.wan"
check "K2b: hotplug references sqm.@queue[0].interface" has "$K2H" 'sqm.@queue[0].interface'
check "K2b: hotplug is a POSIX sh function called at the end" \
	sh -c 'sh -n "$1" && [ "$(tail -n 1 "$1")" = "sqm_wan_iface_main" ]' _ "$K2H"
check "K2b: Makefile installs 20-sqm-wan-iface as DATA (0644)" \
	sh -c 'grep -q "INSTALL_DATA.*sqm-wan-iface.*etc/hotplug.d/iface/20-sqm-wan-iface" "$1"' _ "$K2M"
check "K2b: Makefile applies sqm-defaults.sed" has "$K2M" 'sed -i -f $(CURDIR)/files/sqm-defaults.sed $(1)/etc/config/sqm'
check "K2b: sqm-defaults.sed shipped" [ -f "$K2D" ]
if [ -f "$K2R" ] && [ -f "$K2D" ]; then
	K2U="$(mktemp -d "${TMPDIR:-/tmp}/ti-k2b.XXXXXX")" || bad "K2b: mktemp failed"
	if [ -d "$K2U" ]; then
		cp "$K2R" "$K2U/sqm"
		sed -i -f "$K2S" "$K2U/sqm"
		sed -i -f "$K2D" "$K2U/sqm"
		check "K2b: section renamed to 'wan'" grep -qx "config queue 'wan'" "$K2U/sqm"
		check "K2b: no eth1-named section left" sh -c '! grep -q "^config queue .eth1." "$1"' _ "$K2U/sqm"
		check "K2b: download 150000" sh -c 'grep -q "option download .150000." "$1" && ! grep -q "85000" "$1"' _ "$K2U/sqm"
		check "K2b: upload 40000" sh -c 'grep -q "option upload .40000." "$1" && ! grep -q "option upload .10000." "$1"' _ "$K2U/sqm"
		check "K2b: enabled stays 0" grep -q "option enabled .0." "$K2U/sqm"
		check "K2b: interface option kept" grep -q "option interface" "$K2U/sqm"
		check "K2b: simple.qos/fq_codel still set" \
			sh -c 'grep -q "option script .simple.qos." "$1" && grep -q "option qdisc .fq_codel." "$1"' _ "$K2U/sqm"
		check "K2b: header comment on line 1" \
			sh -c 'head -n 1 "$1" | grep -qF "# DWR-2000M: interface is set to the cellular WAN device (ccmniN) by /etc/hotplug.d/iface/20-sqm-wan-iface on every wan ifup"' _ "$K2U/sqm"
		cp "$K2U/sqm" "$K2U/once"
		sed -i -f "$K2D" "$K2U/sqm"
		check "K2b: sed idempotent" cmp -s "$K2U/once" "$K2U/sqm"
		rm -rf "$K2U"
	fi
else
	bad "K2b: fixture $K2R or $K2D missing"
fi

# K3 (v3.2.3): lua and libstdc++ come from 24.10, not from the vendor packages
K3W="$TOP/package/vendor/vendor-mtwifi-fw/Makefile"
K3M="$TOP/package/vendor/vendor-modem-stack/Makefile"
k3inst() { sed -n "/^define Package\/$2\/install/,/^endef/p" "$1"; }
check "K3: vendor-mtwifi-fw has no CONFLICTS line" hasnt "$K3W" "CONFLICTS"
check "K3: vendor-mtwifi-fw DEPENDS has +lua" \
	sh -c 'grep "^  DEPENDS:=" "$1" | grep -qE "\+lua( |$)"' _ "$K3W"
check "K3: vendor-mtwifi-fw install recipe has no usr/bin/lua line" \
	sh -c '! sed -n "/^define Package\/vendor-mtwifi-fw\/install/,/^endef/p" "$1" | grep -q "usr/bin/lua"' _ "$K3W"
check "K3: vendor-mtwifi-fw still installs datconf, sbin/wifi, lua modules, lib/wifi" \
	sh -c 'r=$(sed -n "/^define Package\/vendor-mtwifi-fw\/install/,/^endef/p" "$1"); echo "$r" | grep -q "usr/bin/datconf" && echo "$r" | grep -q "sbin/wifi" && echo "$r" | grep -q "usr/lib/lua/\*.lua" && echo "$r" | grep -q "lib/wifi/\*.lua"' _ "$K3W"
check "K3b: vendor-mtwifi-fw install recipe does not install nixio.so" \
	sh -c '! sed -n "/^define Package\/vendor-mtwifi-fw\/install/,/^endef/p" "$1" | grep -q "nixio"' _ "$K3W"
check "K3b: vendor-mtwifi-fw DEPENDS has +luci-lib-nixio" \
	sh -c 'grep "^  DEPENDS:=" "$1" | grep -qE "\+luci-lib-nixio( |$)"' _ "$K3W"
check "K3b: vendor-mtwifi-fw still installs datconf.so and ioctl_helper.so" \
	sh -c 'r=$(sed -n "/^define Package\/vendor-mtwifi-fw\/install/,/^endef/p" "$1"); echo "$r" | grep -q "lua/datconf.so" && echo "$r" | grep -q "lua/ioctl_helper.so"' _ "$K3W"
check "K3b: vendor-mtwifi-fw install recipe names none of nixio/iwinfo/lucihttp/ubus .so" \
	sh -c '! sed -n "/^define Package\/vendor-mtwifi-fw\/install/,/^endef/p" "$1" | grep -qE "(nixio|iwinfo|lucihttp|ubus)\.so"' _ "$K3W"
check "K3: vendor-modem-stack install recipe has no libstdc++" \
	sh -c '! sed -n "/^define Package\/vendor-modem-stack\/install/,/^endef/p" "$1" | grep -q "libstdc++"' _ "$K3M"
check "K3: vendor-modem-stack skips the stock libstdc++ via VENDOR_SKIP_LIBS" \
	sh -c 'grep -q "^VENDOR_SKIP_LIBS:=libstdc++.so.6\*" "$1" && sed -n "/^define Package\/vendor-modem-stack\/install/,/^endef/p" "$1" | grep -q "rm -f.*VENDOR_SKIP_LIBS"' _ "$K3M"
check "K3: vendor-modem-stack DEPENDS has +libstdcpp" \
	sh -c 'grep -A1 "^  DEPENDS:=" "$1" | grep -qF "+libstdcpp"' _ "$K3M"
check "K3: no vendor Makefile CONFLICTS" \
	sh -c '! grep -q "^ *CONFLICTS" "$1"/package/vendor/*/Makefile' _ "$TOP"
check "K3: no vendor Makefile install recipe names libstdc++ or usr/bin/lua" \
	sh -c 'for f in "$1"/package/vendor/*/Makefile; do sed -n "/^define Package\/.*\/install/,/^endef/p" "$f"; done | grep -qE "libstdc\+\+|usr/bin/lua" && exit 1; exit 0' _ "$TOP"
check "K3: vendor-compat-libs has no libstdc++ or lua installs" \
	sh -c '! grep -qE "libstdc|usr/bin/lua" "$1"/package/vendor/vendor-compat-libs/Makefile' _ "$TOP"

# H4(b): the maintainer must enable the busybox hostname applet in .config
echo "AUDIT .config line the maintainer must set (do not edit .config here): CONFIG_BUSYBOX_CONFIG_HOSTNAME=y"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
