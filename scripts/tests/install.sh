#!/bin/sh
# Host test for scripts/install.sh: fake ssh/curl/sha256sum shims, no network.
# Run: sh scripts/tests/install.sh
HERE=$(cd "$(dirname "$0")" && pwd)
INST="$HERE/../install.sh"
W=$(mktemp -d /tmp/install-test.XXXXXX) || exit 2
[ -n "$KEEP" ] || trap 'rm -rf "$W"' EXIT
PASS=0
FAILN=0
PW='s3cretPW!xyz'
SHA=$(printf 'a%.0s' $(seq 1 64) 2>/dev/null || echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
BAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

ok() { PASS=$((PASS + 1)); echo "[PASS] $1"; }
no() { FAILN=$((FAILN + 1)); echo "[FAIL] $1"; }
t() { # desc, command...
	_d=$1; shift
	if "$@"; then ok "$_d"; else no "$_d"; fi
}
has() { grep -q -- "$2" "$1" 2>/dev/null; }
hasnt() { ! grep -q -- "$2" "$1" 2>/dev/null; }

SHIM="$W/shim"
mkdir -p "$SHIM"
cat >"$SHIM/ssh" <<'SH'
#!/bin/sh
echo "ssh $*" >>"$FX_LOG/ssh.log"
for a in "$@"; do [ "$a" = -V ] && { echo "OpenSSH_9.6p1, OpenSSL 3.0" >&2; exit 0; }; done
user=
for a in "$@"; do case "$a" in *" "*) ;; *@*) user=${a%%@*};; esac; done
for a in "$@"; do last=$a; done
case "$user" in
root)
	if [ ! -f "$FX_ST/flashed" ] && [ "$FX_MODE" != port ]; then exit 255; fi
	;;
admin)
	[ -f "$FX_ST/sshon" ] || exit 255
	[ -f "$FX_ST/flashed" ] && exit 255
	;;
*) exit 255 ;;
esac
case "$last" in
*@@1*)
	if [ "$FX_MODE" = port ] || [ -f "$FX_ST/flashed" ]; then
		printf 'MT6890_PORT_VERSION=v1.2.3\n@@1\nDISTRIB_RELEASE=23.05\n@@2\n@@3\n'
	elif [ "$FX_MODE" = other ]; then
		printf '@@1\nDISTRIB_RELEASE=21.02\n@@2\n@@3\nmtd0: x "boot"\n'
	else
		printf '@@1\nDISTRIB_RELEASE='"'"'19.07.8'"'"'\n@@2\nHAVE_DDNAND\n@@3\nmtd5: 0 "rootfs_a"\nmtd6: 0 "rootfs_b"\n'
	fi ;;
"cat > "*) cat >/dev/null ;;
"sha256sum /tmp/img.bin") echo "$FX_RSHA  /tmp/img.bin" ;;
"sh /tmp/dwr2000m-flash.sh flash "*) touch "$FX_ST/flashed"; echo "flash phases ok" ;;
"sysupgrade -n "*) touch "$FX_ST/flashed"; exit 255 ;;
reboot) ;;
"mt6890-bootctl confirm") echo confirmed ;;
"cat /etc/mt6890_release") echo "MT6890_PORT_VERSION=v1.2.3" ;;
*) : ;;
esac
exit 0
SH
cat >"$SHIM/curl" <<'SH'
#!/bin/sh
echo "curl $*" >>"$FX_LOG/curl.log"
out=; jar=; url=; cfg=0
while [ $# -gt 0 ]; do
	case "$1" in
	-o) out=$2; shift ;;
	-c) jar=$2; shift ;;
	-K) cfg=1; shift ;;
	-b|-D|--connect-timeout|--max-time) shift ;;
	-*) ;;
	*) url=$1 ;;
	esac
	shift
done
body=
[ "$cfg" = 1 ] && body=$(cat)
w() { if [ -n "$out" ] && [ "$out" != /dev/null ]; then printf '%s\n' "$1" >"$out"; else printf '%s\n' "$1"; fi; }
case "$url" in
*api.github.com*) printf '{\n  "tag_name": "v9.9.9",\n}\n' ;;
*sha256sums.txt) w "$FX_SUMSHA  img-${url%/*}.bin" ; tag=${url%/sha256sums.txt}; tag=${tag##*/}; w "$FX_SUMSHA  img-$tag.bin" ;;
*img-*.bin) w IMGDATA ;;
*dwr2000m-flash.sh) w 'echo flash' ;;
*device-validate.sh) w 'echo validate' ;;
*/cgi-bin/luci/)
	case "$body" in
	*wrongpw*) printf 'HTTP/1.1 403 Forbidden\r\n\r\n' ;;
	*) printf 'HTTP/1.1 302 Found\r\nSet-Cookie: sysauth=abc\r\n\r\n'
	   [ -n "$jar" ] && printf '#HttpOnly_h\tFALSE\t/\tFALSE\t0\tsysauth\tabc\n' >"$jar" ;;
	esac ;;
*ssh_get*) if [ -f "$FX_ST/sshon" ]; then echo '{"ssh_switch":"on"}'; else echo '{"ssh_switch":"off"}'; fi ;;
*ssh_switch*) touch "$FX_ST/sshon"; echo '{"status":0}' ;;
telnet://*) if [ "$FX_PORT22" = open ] || [ -f "$FX_ST/sshon" ]; then echo "SSH-2.0-dropbear"; fi ;;
*) exit 22 ;;
esac
exit 0
SH
cat >"$SHIM/sha256sum" <<'SH'
#!/bin/sh
echo "$FX_LOCALSHA  $1"
SH
printf '#!/bin/sh\nexit 0\n' >"$SHIM/sleep"
cp "$SHIM/sleep" "$SHIM/stty"
chmod +x "$SHIM"/*

N=0
# run NAME "ENV=.. ENV=.." tty-content args...
run() {
	N=$((N + 1)); S="$W/s$N"; mkdir -p "$S/st" "$S/log" "$S/tmp" "$S/home"
	_env=$1; _tty=$2; shift 2
	printf '%s\n' "$_tty" >"$S/tty"
	[ "$_ssh" = on ] && touch "$S/st/sshon"
	OUT="$S/out"
	( cd "$S" && env PATH="$SHIM:$PATH" HOME="$S/home" TMPDIR="$S/tmp" INSTALL_TTY="$S/tty" \
	  INSTALL_PROBE=curl FX_ST="$S/st" FX_LOG="$S/log" FX_MODE=stock FX_PORT22=closed \
	  FX_SUMSHA=$SHA FX_LOCALSHA=$SHA FX_RSHA=$SHA $_env \
	  sh "$INST" "$@" ) >"$OUT" 2>&1 </dev/null
	RC=$?
	SSHL="$S/log/ssh.log"; CURLL="$S/log/curl.log"; touch "$SSHL" "$CURLL"
}
_ssh=off

# ---- A: stock, ssh on, dry-run
_ssh=on; run "FX_PORT22=open" "$PW" --dry-run --release v1.2.3; _ssh=off
t "A dry-run stock exit 0" test $RC -eq 0
t "A ssh as admin@192.168.1.1" has "$SSHL" 'admin@192.168.1.1'
t "A ssh HostKeyAlgorithms=+ssh-rsa" has "$SSHL" 'HostKeyAlgorithms=+ssh-rsa'
t "A ssh PubkeyAcceptedAlgorithms=+ssh-rsa" has "$SSHL" 'PubkeyAcceptedAlgorithms=+ssh-rsa'
t "A private known_hosts file" has "$SSHL" 'known_hosts_dwr2000m'
t "A dry-run: no flash ssh call" hasnt "$SSHL" 'flash'
t "A dry-run: no sysupgrade/reboot call" hasnt "$SSHL" 'sysupgrade\|reboot'
t "A dry-run prints would-run commands" has "$OUT" 'would run: ssh -t admin'
t "A dry-run changes nothing (no flashed)" test ! -f "$S/st/flashed"
t "A dry-run: no img copy to router" hasnt "$SSHL" 'cat > /tmp/img.bin'

# ---- B: stock, port 22 closed, ssh off -> web enable, then flash with --yes
run "" "$PW" --yes --release v1.2.3
BS=$S; BOUT=$OUT
t "B stock flash exit 0" test $RC -eq 0
t "B web login called" has "$CURLL" 'luci/'
t "B ssh_get read" has "$CURLL" 'ssh_get'
t "B ssh_switch?ssh_switch=on called (ssh_get off)" has "$CURLL" 'ssh_switch?ssh_switch=on'
t "B flash command with release URL + sha" has "$SSHL" "flash https://github.com/Mr-JoE1/openwrt-mt6890/releases/download/v1.2.3/img-v1.2.3.bin $SHA"
t "B flash script copied via ssh cat" has "$SSHL" 'cat > /tmp/dwr2000m-flash.sh'
t "B reboot issued" has "$SSHL" 'admin@192.168.1.1 reboot'
t "B bootctl confirm as root" has "$SSHL" 'root@192.168.1.1 mt6890-bootctl confirm'
t "B no-password note printed" has "$OUT" 'NO password'
t "B password not in ssh argv" hasnt "$SSHL" "$PW"
t "B password not in curl argv" hasnt "$CURLL" "$PW"
t "B password not in any file under TMPDIR" test -z "$(grep -rlF -- "$PW" "$S/tmp" "$S/home" 2>/dev/null)"
t "B no sshpass" hasnt "$SSHL" sshpass
t "B tmp dir cleaned up" test -z "$(ls "$S/tmp")"

# ---- K: port 22 open but ssh switch off
run "FX_PORT22=open" "$PW" --yes --release v1.2.3
t "K ssh admin fail -> ssh_switch on requested" has "$CURLL" 'ssh_switch?ssh_switch=on'

# ---- C: port, --yes
run "FX_PORT22=open FX_MODE=port" "" --yes --release v1.2.3
t "C port upgrade exit 0" test $RC -eq 0
t "C ssh as root" has "$SSHL" 'root@192.168.1.1'
t "C never ssh as admin on port" hasnt "$SSHL" 'admin@'
t "C image copied" has "$SSHL" 'cat > /tmp/img.bin'
t "C remote sha256sum checked" has "$SSHL" 'sha256sum /tmp/img.bin'
t "C sysupgrade -n called" has "$SSHL" 'sysupgrade -n /tmp/img.bin'
t "C bootctl confirm" has "$SSHL" 'mt6890-bootctl confirm'
t "C HostKeyAlgorithms on root" has "$SSHL" 'HostKeyAlgorithms=+ssh-rsa'
t "C no web login on port" hasnt "$CURLL" "cgi-bin/luci"

# ---- D: port dry-run
run "FX_PORT22=open FX_MODE=port" "" --dry-run --release v1.2.3
t "D dry-run port exit 0" test $RC -eq 0
t "D dry-run: no sysupgrade call" hasnt "$SSHL" 'sysupgrade'
t "D dry-run: no image copy" hasnt "$SSHL" 'cat > /tmp'
t "D dry-run prints sysupgrade command" has "$OUT" 'would run: ssh -t root'

# ---- E: sha mismatch
run "FX_LOCALSHA=$BAD" "$PW" --yes --release v1.2.3
t "E stock sha mismatch exit 1" test $RC -eq 1
t "E mismatch reported" has "$OUT" 'mismatch'
t "E no flash call after mismatch" hasnt "$SSHL" 'flash '
run "FX_PORT22=open FX_MODE=port FX_LOCALSHA=$BAD" "" --yes --release v1.2.3
t "E port sha mismatch exit 1" test $RC -eq 1
t "E no sysupgrade after mismatch" hasnt "$SSHL" 'sysupgrade'
run "FX_PORT22=open FX_MODE=port FX_RSHA=$BAD" "" --yes --release v1.2.3
t "E remote sha mismatch exit 1, no sysupgrade" sh -c "[ $RC -eq 1 ] && ! grep -q sysupgrade '$SSHL'"

# ---- F: wrong device
_ssh=on; run "FX_MODE=other FX_PORT22=open" "$PW" --yes --release v1.2.3; _ssh=off
t "F other device exit 1" test $RC -eq 1
t "F not-a-DWR message" has "$OUT" 'not a DWR-2000M A3'
t "F no flash on wrong device" hasnt "$SSHL" 'flash '

# ---- G: web login 403
run "" "wrongpw" --yes --release v1.2.3
t "G 403 login exit 1" test $RC -eq 1
t "G manual path printed" has "$OUT" 'More  ->  Service'
t "G no ssh_switch after failed login" hasnt "$CURLL" 'ssh_switch'
t "G password not in files" test -z "$(grep -rlF -- wrongpw "$S/tmp" "$S/home" 2>/dev/null)"

# ---- H: latest tag from API
_ssh=on; run "FX_PORT22=open" "" --dry-run; _ssh=off
t "H latest tag parsed from API" has "$OUT" 'Release: v9.9.9'

# ---- I: FLASH confirmation
_ssh=on; run "FX_PORT22=open" "FLASH" --release v1.2.3; _ssh=off
t "I typing FLASH proceeds" test -f "$S/st/flashed"
_ssh=on; run "FX_PORT22=open" "no" --release v1.2.3; _ssh=off
t "I other answer aborts, exit 1, no flash" sh -c "[ $RC -eq 1 ] && [ ! -f '$S/st/flashed' ]"

# ---- syntax
t "sh -n install.sh" sh -n "$INST"
if command -v dash >/dev/null 2>&1; then
	t "dash -n install.sh" dash -n "$INST"
else
	ok "dash -n install.sh (dash not installed, skipped)"
fi
t "no bashisms ([[ / local / arrays)" sh -c "! grep -n '\[\[\|^[[:space:]]*local \|==\s' '$INST' | grep -v '^.*#' | grep -q ."

echo "RESULT: $PASS passed, $FAILN failed"
[ "$FAILN" -eq 0 ]
