#!/bin/sh
# Regression test (v3.1.1 item 3): mt6890-leds cellular status LED service.
# State -> brightness table, 2-poll debounce, MD-down (hung CLI) handling,
# "never write other nodes", per-process probe temp file. POSIX sh; no root.
#
# The loop body (LEDS_SH) is taken from the real init script and run against
# a fake sysfs (MT6890_LEDS_SYSFS) for a bounded number of polls
# (MT6890_LEDS_POLLS). Stubs: `sleep` (logs its arg; the 8 s probe window
# sleeps MOCK_PROBE_REAL real seconds, anything else returns at once),
# mipc_wan_cli (scripted per poll from MOCK_SEQ, one word per poll; the poll
# index advances on each --show_sim_status), logger (records).
# The probe() writes ${TMPDIR:-/tmp}/.mt6890_leds_g_out.<loop pid> on the host.
# The `sleep 8` watchdog stub waits for the mock CLI's marker file
# (MOCK_DONE_DIR/<probe pid>, or hang.<pid>) instead of a fixed real second.
#
# Poll words: lte nr roam5 roam4 search notreg unknown mdown regmdown
#             norat lte5old (rat: earlier line 5G, last line 4G)
#
# Standalone: sh package/mt6890-mtkmipc/tests/leds.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
INIT="$TOP/target/linux/mt6890/base-files/etc/init.d/mt6890-leds"
SH="${PROTO_SHELL:-sh}"

command -v timeout >/dev/null 2>&1 || { echo "missing host timeout"; exit 2; }
[ -f "$INIT" ] || { echo "missing $INIT"; exit 2; }
REAL_SLEEP="$(command -v sleep)"

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-leds.XXXXXX")"
HANG_PIDS="$T/hang.pids"
reap() {
	[ -f "$HANG_PIDS" ] || return 0
	while read -r p; do kill "$p" 2>/dev/null; done < "$HANG_PIDS"
}
MARK=
trap 'reap; [ -n "$MARK" ] && pkill -KILL -f -- "$MARK" 2>/dev/null; rm -rf "$T"' EXIT INT TERM
mkdir -p "$T/bin"

cat > "$T/bin/mipc_wan_cli" <<EOF
#!/bin/sh
echo "\$*" >> "\$MOCK_MIPC_LOG"
if [ "\$1" = --show_sim_status ]; then
	n=\$(cat "\$MOCK_CALLS" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "\$MOCK_CALLS"
	w=mdown i=0
	for s in \$MOCK_SEQ; do i=\$((i + 1)); [ "\$i" -eq "\$n" ] && w="\$s"; done
	echo "\$w" > "\$MOCK_CUR"
fi
cur=\$(cat "\$MOCK_CUR" 2>/dev/null)
hang() { echo "\$\$" >> "$HANG_PIDS"; : > "\$MOCK_DONE_DIR/hang.\$PPID"; exec "$REAL_SLEEP" 300; }
# last act on every answering path: tell the stubbed 'sleep 8' watchdog
# (same parent, the probe subshell) that the answer is in the output file
mark() { : > "\$MOCK_DONE_DIR/\$PPID"; }
case "\$1" in
--show_sim_status)
	[ "\$cur" = mdown ] && hang
	echo MIPC_SIM_STATUS_COMPLETE_READY ;;
--show_register_status)
	case "\$cur" in
	lte|nr|lte5old|norat) echo MIPC_NW_REGISTER_STATE_HOME ;;
	roam4|roam5) echo MIPC_NW_REGISTER_STATE_ROAMING ;;
	search) echo MIPC_NW_REGISTER_STATE_SEARCHING ;;
	notreg) echo MIPC_NW_REGISTER_STATE_NOT_REGISTERED ;;
	unknown) echo MIPC_NW_REGISTER_STATE_UNKNOWN ;;
	regmdown) hang ;;
	esac ;;
--nw_get_rat)
	case "\$cur" in
	nr|roam5) printf 'RAT info\nCurrent: 5G\n\n' ;;
	lte|roam4) echo "Current: 4G" ;;
	lte5old) printf 'Supported: 5G\nCurrent: 4G\n' ;;
	norat) hang ;;
	esac ;;
*) echo "unexpected \$1" >&2; mark; exit 1 ;;
esac
mark
exit 0
EOF
# v3.2.2 H3b: sleep stub generator. The 8 s probe watchdog does not sleep a
# wall-clock second (false under host load: the mock CLI may not have run
# yet); it polls for the marker the mock CLI leaves (answered: \$PPID, about
# to hang: hang.\$PPID) and returns then. Ceiling 60 s. The poll interval
# (sleep 10) returns at once, after running the optional hook.
mk_sleep_stub() { # mk_sleep_stub [<shell hook run on 'sleep 10'>]
	hook="${1:-:}"
	cat > "$T/bin/sleep" <<EOF
#!/bin/sh
echo "\$*" >> "\$MOCK_SLEEP_LOG"
[ "\$1" = 10 ] && { $hook; }
if [ "\$1" = 8 ]; then
	i=0
	while [ "\$i" -lt 1200 ]; do
		if [ -e "\$MOCK_DONE_DIR/\$PPID" ]; then
			rm -f "\$MOCK_DONE_DIR/\$PPID"; exit 0
		fi
		if [ -e "\$MOCK_DONE_DIR/hang.\$PPID" ]; then
			"$REAL_SLEEP" 0.2
			rm -f "\$MOCK_DONE_DIR/hang.\$PPID"; exit 0
		fi
		"$REAL_SLEEP" 0.05; i=\$((i + 1))
	done
fi
exit 0
EOF
	chmod +x "$T/bin/sleep"
}
mk_sleep_stub
cat > "$T/bin/logger" <<'EOF'
#!/bin/sh
echo "$*" >> "$MOCK_LOGGER_LOG"
exit 0
EOF
chmod +x "$T/bin/mipc_wan_cli" "$T/bin/logger"

mkdir -p "$T/done"
export MOCK_DONE_DIR="$T/done"
export MOCK_MIPC_LOG="$T/argv.log" MOCK_LOGGER_LOG="$T/logger.log"
export MOCK_SLEEP_LOG="$T/sleep.log" MOCK_CALLS="$T/calls" MOCK_CUR="$T/cur"
SYS="$T/sys"

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
cnt()   { grep -cF -- "$2" "$1"; }
alive() {
	[ -f "$HANG_PIDS" ] || return 1
	while read -r p; do kill -0 "$p" 2>/dev/null && return 0; done < "$HANG_PIDS"
	return 1
}

PWR="led9514:green:power"; G4="led9511:green:lte-rssi"; G5="led9508:green:nr-rssi"
R4="led9502:red:cellular-stat"; R5="led9507:red:nr-rssi"
# nodes with no visible light / wifi / other functions: must never be written
OTHERS="led9501:red:sim led9504:red:cellular-data led9505:red:cellular-rat \
led9509:blue:nr-rssi led9510:red:lte-rssi led9512:blue:lte-rssi \
led9513:red:power led9515:blue:power"
# v3.2.1 G6: the wifi-led nodes are now driven (see section L6)
WR="led9515:red:wifi-led"; WG="led9516:green:wifi-led"; WB="led9517:blue:wifi-led"
NET="$T/net"

mknode() { # mknode <name> <brightness> <max>
	mkdir -p "$SYS/$1"
	echo "$2" > "$SYS/$1/brightness"; echo "$3" > "$SYS/$1/max_brightness"
	echo "timer" > "$SYS/$1/trigger"
}
reset() {
	rm -rf "$SYS"; mkdir -p "$SYS"
	for n in $PWR $G4 $G5 $R4 $R5; do mknode "$n" 0 1; done
	for n in $OTHERS; do mknode "$n" 7 1; done
	: > "$MOCK_MIPC_LOG"; : > "$MOCK_LOGGER_LOG"; : > "$MOCK_SLEEP_LOG"
	: > "$HANG_PIDS"; echo 0 > "$MOCK_CALLS"; : > "$MOCK_CUR"
	rm -rf "$MOCK_DONE_DIR"; mkdir -p "$MOCK_DONE_DIR"
}
br() { cat "$SYS/$1/brightness"; }
leds() { echo "$(br $PWR)$(br $G4)$(br $G5)$(br $R4)$(br $R5)"; } # pwr 4G 5G 4R 5R
run_leds() { # run_leds <polls> <seq words...>; sets rc
	p="$1"; shift
	( PATH="$T/bin:$PATH" MOCK_SEQ="$*" MT6890_LEDS_SYSFS="$SYS" \
	  MT6890_LEDS_NET="$NET" \
	  MT6890_LEDS_LOCK="$T/leds.lock" MT6890_LEDS_PIDFILE="$T/leds.pid" \
	  MT6890_LEDS_POLLS="$p" timeout 120 $SH -c "$BODY" ) > "$T/out" 2> "$T/err"
	rc=$?
}
others_untouched() {
	for n in $OTHERS; do
		[ "$(br "$n")" = 7 ] && [ "$(cat "$SYS/$n/trigger")" = timer ] || return 1
	done
}

# --- L0. extract the loop body + check the procd wiring / watchdog ---
BODY="$($SH -c ". '$INIT'; printf '%s' \"\$LEDS_SH\"")"
check "leds: LEDS_SH defined" [ -n "$BODY" ]
check "leds: per-process probe temp file name" \
	eval "printf '%s' \"\$BODY\" | grep -qF 'g_out=\"\${TMPDIR:-/tmp}/.mt6890_leds_g_out.\$\$\"'"
check "leds: 8 s probe watchdog (own temp file)" \
	eval "printf '%s' \"\$BODY\" | grep -qF '( \"\$@\" >\"\$g_out\" 2>&1 & gp=\$!; sleep 8; kill \$gp >/dev/null 2>&1'"
check "leds: probe reads its own temp file" \
	eval "printf '%s' \"\$BODY\" | grep -qF 'out=\$(cat \"\$g_out\" 2>/dev/null)'"
check "leds: never the shared /tmp/.g_out (apn runs concurrently)" \
	eval "! grep -v '^[[:space:]]*#' '$INIT' | grep -qF '/tmp/.g_out'"
check "leds: every mipc_wan_cli call via probe" \
	eval "[ \"\$(printf '%s' \"\$BODY\" | grep -c 'mipc_wan_cli')\" -eq \"\$(printf '%s' \"\$BODY\" | grep -c 'probe mipc_wan_cli')\" ]"
check "leds: no stale leds-update.sh loop" eval "! grep -qF 'leds-update.sh' '$INIT'"
$SH -c "
procd_open_instance() { echo \"open \$1\"; }
procd_set_param() { echo \"param \$*\"; }
procd_close_instance() { echo close; }
. '$INIT'
start_service
" > "$T/procd" 2>&1
check "leds: instance opened" has "$T/procd" "open leds"
check "leds: respawn (long-running)" has "$T/procd" "param respawn"
check "leds: command runs LEDS_SH" has "$T/procd" "param command /bin/sh -c PATH="
check "leds: USE_PROCD=1" has "$INIT" "USE_PROCD=1"

# --- L1. state -> brightness table (2 identical polls each) ---
# expected: pwr 4G-green 5G-green 4G-red 5G-red
table() { # table <word> <expected leds> <state name>
	reset
	run_leds 2 "$1" "$1"
	check "table $1: rc 0" [ "$rc" -eq 0 ]
	check "table $1: leds=$2" [ "$(leds)" = "$2" ]
	check "table $1: logged state $3" has "$MOCK_LOGGER_LOG" "state -> $3"
	check "table $1: other nodes untouched" others_untouched
}
table lte      11000 lte
table nr       10100 nr
table roam4    11000 lte
table roam5    10100 nr
table lte5old  11000 lte
table search   10010 search
table notreg   10010 search
table unknown  10010 search
table mdown    10001 mdown
table regmdown 10001 mdown
table norat    11000 lte

# --- L2. probe sequence / RAT only when registered ---
reset
run_leds 2 search search
check "probe: no nw_get_rat when not registered" hasnt "$MOCK_MIPC_LOG" "--nw_get_rat"
check "probe: sim + register per poll" [ "$(cnt "$MOCK_MIPC_LOG" '--show_register_status')" -eq 2 ]
reset
run_leds 2 nr nr
check "probe: nw_get_rat when registered" [ "$(cnt "$MOCK_MIPC_LOG" '--nw_get_rat')" -eq 2 ]
reset
run_leds 2 mdown mdown
check "probe: MD down skips register query" hasnt "$MOCK_MIPC_LOG" "--show_register_status"
check "probe: hung CLIs killed" eval "! alive"
check "probe: watchdog sleep 8 used" has "$MOCK_SLEEP_LOG" "8"
check "probe: poll interval 10 s" [ "$(cnt "$MOCK_SLEEP_LOG" '10')" -eq 1 ]

# --- L3. debounce ---
reset
run_leds 1 lte
check "debounce 1 poll: rc 0" [ "$rc" -eq 0 ]
check "debounce 1 poll: power on, status LEDs untouched" [ "$(leds)" = 10000 ]
check "debounce 1 poll: nothing applied" hasnt "$MOCK_LOGGER_LOG" "state ->"

reset
run_leds 3 lte search lte
check "debounce flap: nothing applied" [ "$(leds)" = 10000 ]
check "debounce flap: no state log" hasnt "$MOCK_LOGGER_LOG" "state ->"

reset
run_leds 5 lte lte search lte lte
check "debounce blip: lte shown" [ "$(leds)" = 11000 ]
check "debounce blip: single search poll ignored" hasnt "$MOCK_LOGGER_LOG" "state -> search"
check "debounce blip: lte applied once" [ "$(cnt "$MOCK_LOGGER_LOG" 'state -> lte')" -eq 1 ]

reset
run_leds 4 lte lte search search
check "debounce change: search applied after 2 polls" [ "$(leds)" = 10010 ]
check "debounce change: lte then search" \
	[ "$(sed -n 's/^.*state -> //p' "$MOCK_LOGGER_LOG" | tr '\n' ' ')" = "lte search " ]

reset
run_leds 6 search search nr nr mdown mdown
check "debounce sequence: final mdown" [ "$(leds)" = 10001 ]
check "debounce sequence: search nr mdown" \
	[ "$(sed -n 's/^.*state -> //p' "$MOCK_LOGGER_LOG" | tr '\n' ' ')" = "search nr mdown " ]
check "debounce sequence: other nodes untouched" others_untouched

reset
run_leds 5 nr nr nr nr nr
check "debounce steady: applied once (no rewrites)" [ "$(cnt "$MOCK_LOGGER_LOG" 'state ->')" -eq 1 ]

# --- L4. sysfs edge cases ---
reset
echo 255 > "$SYS/$G5/max_brightness"; echo 255 > "$SYS/$PWR/max_brightness"
run_leds 2 nr nr
check "max_brightness: 5G green = 255" [ "$(br $G5)" = 255 ]
check "max_brightness: power = 255" [ "$(br $PWR)" = 255 ]
check "trigger: driven nodes set to none" [ "$(cat "$SYS/$G5/trigger")" = none ]
check "trigger: power trigger untouched" [ "$(cat "$SYS/$PWR/trigger")" = timer ]

reset
rm -rf "$SYS/$G4"
run_leds 2 lte lte
check "missing node: rc 0" [ "$rc" -eq 0 ]
check "missing node: not created" [ ! -e "$SYS/$G4" ]
check "missing node: others still driven" [ "$(br $PWR)$(br $R4)$(br $R5)" = 100 ]

# --- L5. v3.2.0 D1: single-instance loop + clean stop ---
# Loops run in the background with an unbounded poll count; each body
# carries a marker comment ($T) so `pgrep -f` counts only this test's
# processes (the loop and the subshells it forks share its argv).
MARK="mt6890-leds-test-$$-$(basename "$T")"
MBODY="# $MARK
$BODY"
LK="$T/leds.lock" PF="$T/leds.pid"
# survivors (old code: stop leaves the loop running) are killed after the
# checks so a RED run ends instead of waiting forever
reap_mark() { pkill -KILL -f -- "$MARK" 2>/dev/null; return 0; }
nproc_mark() { pgrep -f -- "$MARK" 2>/dev/null | wc -l | tr -d ' '; }
start_bg() { # start_bg <setsid|plain> <seq...>; pid of the loop -> $bgpid
	m="$1"; shift
	if [ "$m" = setsid ]; then
		PATH="$T/bin:$PATH" MOCK_SEQ="$*" MT6890_LEDS_SYSFS="$SYS" \
		MT6890_LEDS_LOCK="$LK" MT6890_LEDS_PIDFILE="$PF" \
		setsid $SH -c "$MBODY" > /dev/null 2>&1 &
	else
		PATH="$T/bin:$PATH" MOCK_SEQ="$*" MT6890_LEDS_SYSFS="$SYS" \
		MT6890_LEDS_LOCK="$LK" MT6890_LEDS_PIDFILE="$PF" \
		$SH -c "$MBODY" > /dev/null 2>&1 &
	fi
	bgpid=$!
}
wait_pidfile() { # wait_pidfile [<pid>]: until the pidfile names <pid> (default $bgpid)
	w="${1:-$bgpid}" i=0
	while [ "$(cat "$PF" 2>/dev/null)" != "$w" ] && [ "$i" -lt 50 ]; do
		"$REAL_SLEEP" 0.1; i=$((i + 1))
	done
}
do_stop() {
	$SH -c "
	logger() { echo \"\$*\" >> '$MOCK_LOGGER_LOG'; }
	. '$INIT'
	MT6890_LEDS_PIDFILE='$PF' stop_service
	" > /dev/null 2>&1
}
wait_gone() { i=0; while [ "$(nproc_mark)" -ne 0 ] && [ "$i" -lt 50 ]; do "$REAL_SLEEP" 0.1; i=$((i + 1)); done; }
second_run() { # second loop started while the first holds the lock (bounded)
	( PATH="$T/bin:$PATH" MOCK_SEQ="lte lte" MT6890_LEDS_SYSFS="$SYS" \
	  MT6890_LEDS_LOCK="$LK" MT6890_LEDS_PIDFILE="$PF" \
	  MT6890_LEDS_POLLS=3 timeout 30 $SH -c "$MBODY" ) > /dev/null 2>&1
	rc2=$?
}

if command -v pgrep >/dev/null 2>&1 && command -v flock >/dev/null 2>&1 && \
   command -v setsid >/dev/null 2>&1; then
	for mode in plain setsid; do
		reset; rm -f "$LK" "$PF"
		# long run: steady lte; MD-down words keep a hung CLI child around
		seq="lte"; k=0; while [ "$k" -lt 200 ]; do seq="$seq lte"; k=$((k + 1)); done
		[ "$mode" = setsid ] && seq="mdown mdown $seq"
		start_bg "$mode" $seq
		first="$bgpid"
		wait_pidfile
		check "single[$mode]: first loop records its pid" [ "$(cat "$PF" 2>/dev/null)" = "$first" ]
		check "single[$mode]: first loop running" kill -0 "$first"
		second_run
		check "single[$mode]: second loop exits at once (rc 0)" [ "$rc2" -eq 0 ]
		check "single[$mode]: second loop logs already running" has "$MOCK_LOGGER_LOG" "already running"
		check "single[$mode]: pidfile still names the first loop" [ "$(cat "$PF" 2>/dev/null)" = "$first" ]
		check "single[$mode]: first loop still running" kill -0 "$first"
		check "single[$mode]: lock not kept by the running loop (children never inherit it)" flock -n "$LK" true
		second_run
		check "single[$mode]: third start refused too" [ "$(cnt "$MOCK_LOGGER_LOG" 'already running')" -eq 2 ]
		check "single[$mode]: lock busy => immediate exit" eval "flock '$LK' sh -c 'PATH=\"$T/bin:\$PATH\" MT6890_LEDS_LOCK=\"$LK\" MT6890_LEDS_PIDFILE=\"$T/other.pid\" MT6890_LEDS_POLLS=1 timeout 5 $SH -c \"\$0\"' \"\$MBODY\" >/dev/null 2>&1 && has '$MOCK_LOGGER_LOG' 'already starting' && [ ! -e '$T/other.pid' ]"
		if [ "$mode" = setsid ]; then
			# one loop inside a probe window: the probe subshell is a fork of
			# the loop shell with the same argv, so ps/grep sees >1 "loop"
			mx=0 k=0
			while [ "$k" -lt 15 ]; do
				n=$(nproc_mark); [ "$n" -gt "$mx" ] && mx="$n"
				"$REAL_SLEEP" 0.1; k=$((k + 1))
			done
			check "single[$mode]: one loop shows >1 ps entries (probe fork)" [ "$mx" -ge 2 ]
		fi
		do_stop
		wait_gone
		check "stop[$mode]: zero loops left" [ "$(nproc_mark)" -eq 0 ]
		check "stop[$mode]: loop pid gone" eval "! kill -0 $first 2>/dev/null"
		check "stop[$mode]: pidfile removed" [ ! -e "$PF" ]
		check "stop[$mode]: lock free again" flock -n "$LK" true
		check "stop[$mode]: logged" has "$MOCK_LOGGER_LOG" "stopped poll loop pid $first"
		reap_mark; wait "$first" 2>/dev/null
	done
	check "stop: hung CLI children killed too" eval "! alive"
	# procd respawn path: procd TERMs the instance pid (or it dies), procd
	# starts a new one -> the new loop takes the lock; never two loops
	reset; rm -f "$LK" "$PF"
	seq="lte"; k=0; while [ "$k" -lt 200 ]; do seq="$seq lte"; k=$((k + 1)); done
	start_bg plain $seq; old="$bgpid"; wait_pidfile
	kill -TERM "$old" 2>/dev/null; wait "$old" 2>/dev/null
	# dash leaves the pidfile (no EXIT trap on a signal), bash removes it;
	# force the stale case, it is the one that must not block a respawn
	echo "$old" > "$PF"
	check "respawn: old loop dead, pidfile stale" eval "! kill -0 $old 2>/dev/null"
	start_bg plain $seq; new="$bgpid"; wait_pidfile
	check "respawn: new loop owns the pidfile" [ "$(cat "$PF" 2>/dev/null)" = "$new" ]
	check "respawn: new loop got the lock (not refused)" hasnt "$MOCK_LOGGER_LOG" "already running"
	second_run
	check "respawn: a further start is still refused" has "$MOCK_LOGGER_LOG" "already running"
	do_stop; wait_gone
	check "respawn: zero loops after stop" [ "$(nproc_mark)" -eq 0 ]
	reap_mark; wait "$new" 2>/dev/null
	# stop with no loop / garbage pidfile: no error, nothing killed
	reset; echo "garbage" > "$PF"
	do_stop; rcs=$?
	check "stop: garbage pidfile tolerated" [ "$rcs" -eq 0 ]
	check "stop: garbage pidfile removed" [ ! -e "$PF" ]
	# a normal bounded run removes its own pidfile on exit
	reset; rm -f "$PF"
	run_leds 2 lte lte
	check "pidfile: removed on normal exit" [ ! -e "$T/leds.pid" ]
else
	bad "single/stop: host pgrep/flock/setsid missing"
fi

# --- L6. v3.2.1 G6 / v3.2.2 H3 (#8): Wi-Fi LED follows carrier ---
# Real mt_wifi shape: <if>/operstate is "unknown" ALWAYS, <if>/carrier is 1
# while the AP beacons (0 otherwise), <if>/flags carries IFF_UP (0x1).
# mocked sysfs: $NET/<if>/{operstate,carrier,flags} + led951{5,6,7} nodes
wifi_reset() { # wifi_reset <ra0 carrier|-|none> <rai0 carrier|-|none>
	# "-" = netdev absent; "none" = netdev present, carrier file missing
	reset; rm -rf "$NET"; mkdir -p "$NET"
	for pair in "ra0 $1" "rai0 $2"; do
		set -- $pair
		[ "$2" = - ] && continue
		mkdir -p "$NET/$1"; echo unknown > "$NET/$1/operstate"
		echo 0x1003 > "$NET/$1/flags"
		[ "$2" = none ] || echo "$2" > "$NET/$1/carrier"
	done
	mknode "$WR" 9 255; mknode "$WG" 9 255; mknode "$WB" 9 255
}
wleds() { echo "$(br "$WR") $(br "$WG") $(br "$WB")"; } # red green blue

wifi_reset 1 0
run_leds 2 lte lte
check "wifi: ra0 carrier 1 -> rc 0" [ "$rc" -eq 0 ]
check "wifi: ra0 carrier 1 -> green 255, red/blue 0" [ "$(wleds)" = "0 255 0" ]
check "wifi: cellular LEDs unaffected" [ "$(leds)" = 11000 ]
check "wifi: other nodes untouched" others_untouched

wifi_reset 0 0
run_leds 2 lte lte
check "wifi: both carrier 0 -> green 0, red/blue 0" [ "$(wleds)" = "0 0 0" ]

wifi_reset 0 1
run_leds 2 lte lte
check "wifi: rai0 carrier 1 only -> green 255" [ "$(wleds)" = "0 255 0" ]

wifi_reset 1 1
run_leds 2 lte lte
check "wifi: both carrier 1 -> green 255" [ "$(wleds)" = "0 255 0" ]

# operstate is ignored: up + carrier 0 stays off, unknown + carrier 1 is on
wifi_reset 0 0
echo up > "$NET/ra0/operstate"; echo up > "$NET/rai0/operstate"
run_leds 2 lte lte
check "wifi: operstate=up but carrier=0 -> green 0 (operstate ignored)" [ "$(wleds)" = "0 0 0" ]
wifi_reset 1 -
check "wifi: fixture operstate is unknown (real driver)" [ "$(cat "$NET/ra0/operstate")" = unknown ]
run_leds 2 lte lte
check "wifi: operstate=unknown + carrier=1 -> green 255" [ "$(wleds)" = "0 255 0" ]

# carrier unreadable -> flags bit 0 (IFF_UP) decides
wifi_reset none -
echo 0x1003 > "$NET/ra0/flags"
run_leds 2 lte lte
check "wifi: carrier missing, flags=0x1003 -> green 255" [ "$(wleds)" = "0 255 0" ]
wifi_reset none -
echo 0x1002 > "$NET/ra0/flags"
run_leds 2 lte lte
check "wifi: carrier missing, flags=0x1002 -> green 0" [ "$(wleds)" = "0 0 0" ]
wifi_reset - none
echo 0x1003 > "$NET/rai0/flags"
run_leds 2 lte lte
check "wifi: rai0 carrier missing, flags=0x1003 -> green 255" [ "$(wleds)" = "0 255 0" ]
wifi_reset none -
rm -f "$NET/ra0/flags"
run_leds 2 lte lte
check "wifi: carrier and flags missing -> green 0" [ "$(wleds)" = "0 0 0" ]
wifi_reset none -
echo garbage > "$NET/ra0/flags"
run_leds 2 lte lte
check "wifi: carrier missing, garbage flags -> green 0, rc 0" [ "$rc" -eq 0 ] && [ "$(wleds)" = "0 0 0" ]
# a readable carrier wins over flags (flags UP but carrier 0 -> off)
wifi_reset 0 -
echo 0x1003 > "$NET/ra0/flags"
run_leds 2 lte lte
check "wifi: carrier 0 beats flags UP -> green 0" [ "$(wleds)" = "0 0 0" ]

wifi_reset - -
run_leds 2 lte lte
check "wifi: netdevs absent -> rc 0" [ "$rc" -eq 0 ]
check "wifi: netdevs absent -> green 0" [ "$(wleds)" = "0 0 0" ]
check "wifi: netdevs absent -> cellular LEDs still driven" [ "$(leds)" = 11000 ]

wifi_reset 1 -
rm -rf "$SYS/$WR" "$SYS/$WG" "$SYS/$WB"
run_leds 2 lte lte
check "wifi: led nodes absent -> rc 0" [ "$rc" -eq 0 ]
check "wifi: led nodes absent -> not created" [ ! -e "$SYS/$WG" ]
check "wifi: led nodes absent -> cellular LEDs still driven" [ "$(leds)" = 11000 ]

# red/blue forced to 0 once at start; green written only on change
wifi_reset 1 -
echo 1 > "$SYS/$WR/brightness"; echo 1 > "$SYS/$WB/brightness"
run_leds 1 lte
check "wifi: red/blue forced to 0 at start" [ "$(br "$WR")$(br "$WB")" = 00 ]
wifi_reset 1 -
# make the green node a counter-free probe: a rewrite resets it to 255, so
# poke a marker in between via a stub sleep hook (the poll interval sleep
# runs between polls)
mk_sleep_stub "echo 77 > \"$SYS/$WG/brightness\""
run_leds 3 lte lte lte
check "wifi: unchanged state not rewritten (no sysfs spam)" [ "$(br "$WG")" = 77 ]
# state change is written: ra0 carrier drops between polls
wifi_reset 1 -
mk_sleep_stub "echo 0 > \"$NET/ra0/carrier\""
run_leds 2 lte lte
check "wifi: carrier 1->0 between polls -> green 0" [ "$(br "$WG")" = 0 ]
check "wifi: init script documents stock behaviour" has "$INIT" "solid green"
check "wifi: init script never reads operstate" eval "! grep -v '^[[:space:]]*#' '$INIT' | grep -qF operstate"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
