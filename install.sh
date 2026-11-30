#!/bin/sh
# install.sh - PC-side one-line installer for the D-Link DWR-2000M A3 OpenWrt port.
#
#   curl -fsSL https://mr-joe1.github.io/openwrt-mt6890/install.sh | sh
#   sh install.sh [--router IP] [--release vX.Y.Z] [--dir DIR] [--validate]
#                 [--dry-run] [--yes]
#
# POSIX sh. Needs on the PC: ssh (OpenSSH), curl or wget, sha256sum or shasum.
# The router password is NEVER stored: it is typed into ssh prompts, or read
# with stty -echo for the one web-UI login curl (via stdin, not argv).
#
# Test hooks (undocumented): INSTALL_TTY (default /dev/tty), INSTALL_PROBE=curl.

INSTALLER_VERSION=1.0.0
REPO=Mr-JoE1/openwrt-mt6890
GH=https://github.com/$REPO
API=https://api.github.com/repos/$REPO/releases/latest

ROUTER=192.168.1.1
TAG=
DIR=
DRY=0
YES=0
VALIDATE=0
TTY=${INSTALL_TTY:-/dev/tty}
TMPD=
SSH_OPTS=
KH=

if [ -t 1 ]; then
	C_R=$(printf '\033[31m'); C_G=$(printf '\033[32m'); C_Y=$(printf '\033[33m')
	C_B=$(printf '\033[1m'); C_0=$(printf '\033[0m')
else
	C_R=; C_G=; C_Y=; C_B=; C_0=
fi

info() { printf '%s\n' "[INFO] $*"; }
ok() { printf '%s\n' "${C_G}[ OK ]${C_0} $*"; }
warn() { printf '%s\n' "${C_Y}[WARN]${C_0} $*"; }
would() { printf '%s\n' "[DRY ] would run: $*"; }
fail() {
	printf '%s\n' "${C_R}[FAIL]${C_0} $*" >&2
	exit 1
}

cleanup() { [ -n "$TMPD" ] && rm -rf "$TMPD"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

have() { command -v "$1" >/dev/null 2>&1; }

usage() {
	cat <<EOF
Usage: sh install.sh [--router IP] [--release vX.Y.Z] [--dir DIR]
                     [--validate] [--dry-run] [--yes]
  --router IP     router address (default 192.168.1.1)
  --release TAG   release to install (default: latest GitHub release)
  --dir DIR       download cache (default \$HOME/.cache/openwrt-mt6890/<tag>)
  --validate      after an upgrade, run device-validate.sh on the router
  --dry-run       read-only steps only; print what would be run
  --yes           skip the "type FLASH" confirmation
EOF
}

banner() {
	cat <<EOF
${C_B}DWR-2000M A3 OpenWrt installer${C_0}  v$INSTALLER_VERSION
This script will:
  1. check your PC tools and reach the router at $ROUTER over SSH
     (turning the stock SSH switch on through the web UI if needed);
  2. detect stock firmware (first install) or this port (upgrade);
  3. download the release image and verify its SHA-256;
  4. ask you to type FLASH, then flash it on the router;
  5. wait for the reboot, confirm the boot and print the release banner.
Ctrl-C any time before you type FLASH changes nothing (SSH enable aside).
EOF
}

# ---------------------------------------------------------------- helpers
sleepn() { sleep "$1"; }

sha_of() { # file -> hex digest
	if have sha256sum; then
		sha256sum "$1" 2>/dev/null | awk '{print $1; exit}'
	else
		shasum -a 256 "$1" 2>/dev/null | awk '{print $1; exit}'
	fi
}

fetch() { # url out
	if have curl; then
		curl -fL --progress-bar -o "$2.part" "$1" </dev/null || { rm -f "$2.part"; return 1; }
	else
		wget -q -O "$2.part" "$1" </dev/null || { rm -f "$2.part"; return 1; }
	fi
	mv "$2.part" "$2"
}

fetch_stdout() { # url
	if have curl; then
		curl -fsSL "$1" </dev/null
	else
		wget -qO- "$1" </dev/null
	fi
}

init_ssh() {
	have ssh || fail "ssh (OpenSSH client) not found. Install it (apt install openssh-client / brew install openssh / Windows: use WSL)."
	[ -n "$HOME" ] || fail "HOME is not set."
	mkdir -p "$HOME/.ssh" 2>/dev/null && chmod 700 "$HOME/.ssh" 2>/dev/null
	KH="$HOME/.ssh/known_hosts_dwr2000m"
	_v=$(ssh -V 2>&1 | sed -n 's/^OpenSSH_\([0-9]*\)\.\([0-9]*\).*/\1 \2/p' | head -1)
	_maj=${_v%% *}
	_min=${_v##* }
	_num=0
	[ -n "$_maj" ] && _num=$((_maj * 100 + _min))
	_strict=no
	[ "$_num" -ge 706 ] && _strict=accept-new
	SSH_OPTS="-o HostKeyAlgorithms=+ssh-rsa -o StrictHostKeyChecking=$_strict -o UserKnownHostsFile=$KH -o ConnectTimeout=10 -o LogLevel=ERROR"
	# dropbear on stock only has an ssh-rsa key
	if [ "$_num" -ge 805 ]; then
		SSH_OPTS="$SSH_OPTS -o PubkeyAcceptedAlgorithms=+ssh-rsa"
	elif [ "$_num" -ge 700 ]; then
		SSH_OPTS="$SSH_OPTS -o PubkeyAcceptedKeyTypes=+ssh-rsa"
	fi
}

# sshx USER REMOTE-COMMAND   (SSH_EXTRA: extra ssh flags, SSH_IN: stdin file)
# stdin is /dev/null by default so ssh can never eat a piped install script.
sshx() {
	_u=$1
	_c=$2
	# shellcheck disable=SC2086
	ssh $SSH_OPTS $SSH_EXTRA "$_u@$ROUTER" "$_c" <"${SSH_IN:-/dev/null}"
}

ssh_forget_host() {
	have ssh-keygen && ssh-keygen -R "$ROUTER" -f "$KH" >/dev/null 2>&1
	rm -f "$KH.old"
	return 0
}

port22_open() {
	if [ "${INSTALL_PROBE:-}" != curl ] && have bash; then
		if have timeout; then
			timeout 3 bash -c "exec 3<>/dev/tcp/$ROUTER/22" >/dev/null 2>&1
		else
			bash -c "exec 3<>/dev/tcp/$ROUTER/22" >/dev/null 2>&1
		fi
		return $?
	fi
	have curl || return 1
	curl -s --connect-timeout 3 --max-time 3 "telnet://$ROUTER:22" </dev/null 2>/dev/null | head -c 64 | grep -q 'SSH-'
}

wait_port22() { # seconds
	_n=0
	while [ "$_n" -lt "$1" ]; do
		port22_open && return 0
		sleepn 1
		_n=$((_n + 1))
	done
	return 1
}

# ------------------------------------------------- stock: enable SSH (web)
read_password() { # sets PW
	printf 'Router admin password (web UI): ' >&2
	stty -echo <"$TTY" 2>/dev/null
	PW=
	read -r PW <"$TTY"
	stty echo <"$TTY" 2>/dev/null
	printf '\n' >&2
}

web_login() { # -> 0 when a sysauth cookie was issued
	JAR="$TMPD/jar"
	read_password
	_esc=$(printf '%s' "$PW" | sed 's/\\/\\\\/g; s/"/\\"/g')
	_hdr=$(printf 'data-urlencode = "luci_username=admin"\ndata-urlencode = "luci_password=%s"\n' "$_esc" |
		curl -s -o /dev/null -D - -c "$JAR" -K - "http://$ROUTER/cgi-bin/luci/" 2>/dev/null)
	PW=
	_esc=
	unset PW _esc
	printf '%s\n' "$_hdr" | head -1 | grep -q ' 302' || return 1
	[ -f "$JAR" ] && grep -q sysauth "$JAR"
}

manual_ssh_help() {
	cat >&2 <<EOF
Could not enable SSH automatically. Do it by hand, then press Enter:
  Web UI : http://$ROUTER/  ->  More  ->  Service  ->  tick "SSH"  ->  Save
  API    : log in as admin, then GET
           http://$ROUTER/cgi-bin/luci/admin/more/ssh_switch?ssh_switch=on
EOF
}

enable_ssh_web() {
	if [ "$DRY" = 1 ]; then
		would "web login + GET http://$ROUTER/cgi-bin/luci/admin/more/ssh_switch?ssh_switch=on"
		return 0
	fi
	have curl || fail "curl is needed to enable SSH through the web UI. Install curl or enable SSH by hand (web UI -> More -> Service -> SSH)."
	info "Logging in to the web UI as admin to check the SSH switch."
	if ! web_login; then
		warn "web-UI login failed (HTTP 403 / no session cookie)."
		manual_ssh_help
		read -r _x <"$TTY"
		port22_open || fail "port 22 on $ROUTER is still closed. Enable SSH in the web UI (More -> Service -> SSH) and re-run."
		return 0
	fi
	_cur=$(curl -s -b "$JAR" "http://$ROUTER/cgi-bin/luci/admin/more/ssh_get" </dev/null 2>/dev/null)
	if printf '%s' "$_cur" | grep -q '"ssh_switch" *: *"on"'; then
		ok "SSH switch is already on."
	else
		info "SSH switch is off; switching it on."
		_res=$(curl -s -b "$JAR" "http://$ROUTER/cgi-bin/luci/admin/more/ssh_switch?ssh_switch=on" </dev/null 2>/dev/null)
		printf '%s' "$_res" | grep -q '"status" *: *0' ||
			warn "unexpected reply to ssh_switch: $_res"
		sleepn 2
		if wait_port22 10; then
			ok "dropbear is listening on port 22."
		else
			warn "port 22 did not open within 10 s."
			manual_ssh_help
			read -r _x <"$TTY"
			port22_open || fail "port 22 on $ROUTER is still closed. Enable SSH in the web UI and re-run."
		fi
	fi
	rm -f "$JAR"
}

# -------------------------------------------------------------- detection
MODE=
DETECT=
detect_router() {
	_probe='cat /etc/mt6890_release 2>/dev/null; echo @@1; cat /etc/openwrt_release 2>/dev/null; echo @@2; [ -x /usr/sbin/dd-nand ] && echo HAVE_DDNAND; echo @@3; cat /proc/mtd 2>/dev/null'
	port22_open || enable_ssh_web
	# 1) this port? (root, no password prompt allowed)
	DETECT=$(SSH_EXTRA="-o BatchMode=yes" sshx root "$_probe" 2>/dev/null)
	if printf '%s' "$DETECT" | grep -q 'MT6890_PORT_VERSION='; then
		MODE=port
		SSH_USER=root
		return 0
	fi
	# 2) stock (admin; ssh asks for the password itself)
	SSH_USER=admin
	info "Connecting as admin - type the router admin password at the ssh prompt."
	DETECT=$(sshx admin "$_probe")
	_rc=$?
	if [ "$_rc" -ne 0 ] || [ -z "$DETECT" ]; then
		warn "ssh as admin failed (rc=$_rc); checking the web-UI SSH switch."
		enable_ssh_web
		if [ "$DRY" = 1 ]; then
			MODE=unknown
			return 0
		fi
		DETECT=$(sshx admin "$_probe")
		_rc=$?
		[ "$_rc" -eq 0 ] && [ -n "$DETECT" ] ||
			fail "cannot ssh to admin@$ROUTER (rc=$_rc). Check the IP (--router), the admin password and that SSH is on (web UI -> More -> Service -> SSH)."
	fi
	printf '%s' "$DETECT" | grep -q '19\.07' || fail "not a DWR-2000M A3: /etc/openwrt_release has no 19.07."
	printf '%s' "$DETECT" | grep -q 'HAVE_DDNAND' || fail "not a DWR-2000M A3: /usr/sbin/dd-nand missing."
	printf '%s' "$DETECT" | grep -q 'rootfs_a' && printf '%s' "$DETECT" | grep -q 'rootfs_b' ||
		fail "not a DWR-2000M A3: /proc/mtd has no rootfs_a/rootfs_b."
	MODE=stock
}

# --------------------------------------------------------------- download
IMG=
SUMS=
FLASHSH=
EXPECT=
download_assets() {
	base="$GH/releases/download/$TAG"
	[ -n "$DIR" ] || DIR="$HOME/.cache/openwrt-mt6890/$TAG"
	mkdir -p "$DIR" || fail "cannot create $DIR."
	SUMS="$DIR/sha256sums.txt"
	IMG="$DIR/img-$TAG.bin"
	FLASHSH="$DIR/dwr2000m-flash.sh"
	info "Downloading release $TAG to $DIR"
	fetch "$base/sha256sums.txt" "$SUMS" || fail "cannot download $base/sha256sums.txt. Check the tag (--release) and your network."
	EXPECT=$(awk -v f="img-$TAG.bin" '$2==f || $2=="*" f {print $1; exit}' "$SUMS")
	case "$EXPECT" in
	*[!0-9a-fA-F]* | "") fail "no valid img-$TAG.bin line in sha256sums.txt." ;;
	esac
	[ "${#EXPECT}" -eq 64 ] || fail "sha256 for img-$TAG.bin in sha256sums.txt is not 64 hex digits."
	if [ -f "$IMG" ] && [ "$(sha_of "$IMG")" = "$EXPECT" ]; then
		ok "cached image already verified."
	else
		fetch "$base/img-$TAG.bin" "$IMG" || fail "cannot download img-$TAG.bin from $base."
	fi
	_got=$(sha_of "$IMG")
	if [ "$_got" != "$EXPECT" ]; then
		rm -f "$IMG"
		fail "SHA-256 mismatch for img-$TAG.bin (got $_got, want $EXPECT). Image deleted; re-run, and report it if it repeats. Nothing was changed on the router."
	fi
	ok "img-$TAG.bin sha256 $EXPECT verified."
	if [ "$MODE" = stock ] || [ "$MODE" = unknown ]; then
		fetch "$base/dwr2000m-flash.sh" "$FLASHSH" || fail "cannot download dwr2000m-flash.sh from $base."
	fi
	if [ "$VALIDATE" = 1 ]; then
		fetch "$base/device-validate.sh" "$DIR/device-validate.sh" || warn "cannot download device-validate.sh; --validate will be skipped."
	fi
}

confirm_flash() {
	if [ "$YES" = 1 ]; then
		info "--yes given: skipping the FLASH confirmation."
		return 0
	fi
	cat <<EOF

About to write $TAG to $ROUTER ($MODE mode). This replaces the firmware.
EOF
	printf 'Type FLASH to continue (anything else aborts): '
	_a=
	read -r _a <"$TTY" || fail "no terminal to read the confirmation from. Re-run interactively, or pass --yes."
	[ "$_a" = FLASH ] || fail "aborted (you did not type FLASH). Nothing was changed."
}

wait_for_root() { # after reboot
	ssh_forget_host
	info "Waiting for the router to come back (up to 5 min)..."
	sleepn 25
	_n=0
	while [ "$_n" -lt 60 ]; do
		if SSH_EXTRA="-o BatchMode=yes" sshx root true 2>/dev/null; then
			return 0
		fi
		sleepn 5
		_n=$((_n + 1))
	done
	return 1
}

post_boot() {
	wait_for_root || fail "router did not answer ssh as root within 5 min. Check the LEDs, wait a bit longer, then run: ssh root@$ROUTER mt6890-bootctl confirm"
	ok "router is back."
	sshx root 'mt6890-bootctl confirm' || warn "mt6890-bootctl confirm failed; run it by hand: ssh root@$ROUTER mt6890-bootctl confirm"
	printf '%s\n' "---- /etc/mt6890_release ----"
	sshx root 'cat /etc/mt6890_release'
	printf '%s\n' "-----------------------------"
}

# ------------------------------------------------------------------ paths
do_stock() {
	url="$GH/releases/download/$TAG/img-$TAG.bin"
	if [ "$DRY" = 1 ]; then
		would "ssh admin@$ROUTER 'cat > /tmp/dwr2000m-flash.sh' < $FLASHSH"
		would "ssh -t admin@$ROUTER 'sh /tmp/dwr2000m-flash.sh flash $url $EXPECT'"
		would "ssh admin@$ROUTER reboot; wait; ssh root@$ROUTER mt6890-bootctl confirm"
		return 0
	fi
	confirm_flash
	info "Copying dwr2000m-flash.sh to the router."
	SSH_IN="$FLASHSH" sshx admin 'cat > /tmp/dwr2000m-flash.sh' || fail "could not copy dwr2000m-flash.sh to the router."
	info "Running dwr2000m-flash.sh (the router downloads the image itself over TLS; follow its prompts)."
	SSH_EXTRA="-t" SSH_IN="$TTY" sshx admin "sh /tmp/dwr2000m-flash.sh flash $url $EXPECT"
	_rc=$?
	[ "$_rc" -eq 0 ] || fail "dwr2000m-flash.sh exited $_rc; the router was NOT rebooted. Read its output above, fix the cause and re-run."
	ok "flash finished. The router must now be rebooted."
	if [ "$YES" != 1 ]; then
		printf 'Press Enter to reboot now (or Ctrl-C and run: ssh admin@%s reboot): ' "$ROUTER"
		read -r _x <"$TTY"
	fi
	sshx admin reboot
	post_boot
	cat <<EOF

Done. Notes:
  - root has NO password until you set one:  ssh root@$ROUTER passwd
  - Wi-Fi SSIDs and keys are the ones on the router's sticker.
EOF
}

do_port() {
	if [ "$DRY" = 1 ]; then
		would "ssh root@$ROUTER 'cat > /tmp/img.bin' < $IMG"
		would "ssh root@$ROUTER 'sha256sum /tmp/img.bin'   (must be $EXPECT)"
		would "ssh -t root@$ROUTER 'sysupgrade -n /tmp/img.bin'"
		would "wait; ssh root@$ROUTER mt6890-bootctl confirm"
		return 0
	fi
	confirm_flash
	if have pv; then
		info "Copying the 64 MiB image (pv progress)."
		pv "$IMG" | SSH_IN=/dev/stdin sshx root 'cat > /tmp/img.bin' || fail "image copy to the router failed."
	else
		info "Copying the 64 MiB image (no progress bar; install pv to see one). Please wait."
		SSH_IN="$IMG" sshx root 'cat > /tmp/img.bin' || fail "image copy to the router failed."
	fi
	_rsum=$(sshx root 'sha256sum /tmp/img.bin' | awk '{print $1}')
	[ "$_rsum" = "$EXPECT" ] || fail "image on the router has sha256 '$_rsum', expected $EXPECT. Not flashing; re-run."
	ok "image on the router verified."
	info "Running sysupgrade -n (the ssh connection will drop: that is success)."
	SSH_EXTRA="-t" SSH_IN="$TTY" sshx root 'sysupgrade -n /tmp/img.bin'
	post_boot
	if [ "$VALIDATE" = 1 ] && [ -f "$DIR/device-validate.sh" ]; then
		info "Running device-validate.sh on the router."
		SSH_IN="$DIR/device-validate.sh" sshx root 'cat > /tmp/device-validate.sh' &&
			sshx root 'sh /tmp/device-validate.sh -q'
	fi
	printf '%s\n' "Done. If root still has no password, set one: ssh root@$ROUTER passwd"
}

# ------------------------------------------------------------------- main
main() {
	while [ $# -gt 0 ]; do
		case "$1" in
		--router) [ $# -ge 2 ] || fail "--router needs an IP"; ROUTER=$2; shift ;;
		--release) [ $# -ge 2 ] || fail "--release needs a tag"; TAG=$2; shift ;;
		--dir) [ $# -ge 2 ] || fail "--dir needs a path"; DIR=$2; shift ;;
		--dry-run) DRY=1 ;;
		--yes) YES=1 ;;
		--validate) VALIDATE=1 ;;
		-h | --help) usage; exit 0 ;;
		*) usage >&2; fail "unknown option: $1" ;;
		esac
		shift
	done
	case "$ROUTER" in
	*[!A-Za-z0-9.:-]* | "") fail "invalid --router value." ;;
	esac
	case "$TAG" in
	*[!A-Za-z0-9._-]*) fail "invalid --release value." ;;
	esac

	banner
	[ "$DRY" = 1 ] && info "DRY RUN: read-only steps only, nothing on the router changes."
	have curl || have wget || fail "need curl or wget on the PC."
	have sha256sum || have shasum || fail "need sha256sum or shasum on the PC."
	init_ssh
	TMPD=$(mktemp -d "${TMPDIR:-/tmp}/dwr-install.XXXXXX") || fail "mktemp failed."

	if [ -z "$TAG" ]; then
		TAG=$(fetch_stdout "$API" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
		[ -n "$TAG" ] || fail "cannot find the latest release tag (network? rate limit?). Pass --release vX.Y.Z."
	fi
	info "Release: $TAG   Router: $ROUTER"

	detect_router
	case "$MODE" in
	port) ok "router already runs this port: upgrade path (user root)." ;;
	stock) ok "stock DWR-2000M A3 firmware detected: first-install path (user admin)." ;;
	*) warn "router not reachable over ssh; dry-run continues with download + verify only." ;;
	esac

	download_assets
	case "$MODE" in
	port) do_port ;;
	stock) do_stock ;;
	*) do_stock ;;
	esac
	exit 0
}

main "$@"
