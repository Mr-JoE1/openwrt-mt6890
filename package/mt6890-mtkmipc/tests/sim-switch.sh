#!/bin/sh
# Host test (v3.2.0 D5): target/linux/mt6890/base-files/etc/init.d/
# mt6890-simswitch = stock etc/init.d/sim_switch (S99, STOP=01,
# start_service only): three defaultsim branches, each one sysfs line +
# AT+ESIMMAP=1|1|2, AT+CFUN=0, sleep 1 + AT+CFUN=1, AT+CFUN=1 (verbatim);
# any other value (or no /etc/config/sim) is a no-op, as in stock. Every
# mipc_wan_cli call must go through the 8 s probe() watchdog.
# The modem is the shared tests/mock-mipc_wan_cli (argv in MOCK_MIPC_LOG);
# sleep/uci/logger stubs on a private PATH (the 8 s probe window runs at
# MOCK_SLEEP_REAL seconds). POSIX sh; no root, no network.
#
# Standalone: sh package/mt6890-mtkmipc/tests/sim-switch.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
INIT="$TOP/target/linux/mt6890/base-files/etc/init.d/mt6890-simswitch"
CONF="$TOP/target/linux/mt6890/base-files/etc/config/sim"
SH="${PROTO_SHELL:-sh}"

REAL_SLEEP="$(command -v sleep)"

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-sim.XXXXXX")"
HANG_PIDS="$T/hang.pids"
reap() {
	[ -f "$HANG_PIDS" ] || return 0
	while read -r p; do kill "$p" 2>/dev/null; done < "$HANG_PIDS"
}
trap 'reap; rm -rf "$T"' EXIT INT TERM
mkdir -p "$T/bin"

cp "$HERE/mock-mipc_wan_cli" "$T/bin/mipc_wan_cli"
cat > "$T/bin/sleep" <<EOF2
#!/bin/sh
echo "\$*" >> "\$MOCK_SLEEP_LOG"
exec "$REAL_SLEEP" "\${MOCK_SLEEP_REAL:-0.2}"
EOF2
cat > "$T/bin/uci" <<'EOF2'
#!/bin/sh
[ "${1:-}" = -q ] && shift
echo "$*" >> "$MOCK_UCI_LOG"
if [ "$1" = get ]; then
	case "$2" in
	sim.sim_switch.defaultsim) [ -n "${MOCK_UCI_SIM:-}" ] && echo "$MOCK_UCI_SIM" ;;
	esac
fi
exit 0
EOF2
cat > "$T/bin/logger" <<'EOF2'
#!/bin/sh
echo "$*" >> "$MOCK_LOGGER_LOG"
exit 0
EOF2
chmod +x "$T/bin/"*
export MOCK_MIPC_LOG="$T/cli.log" MOCK_SLEEP_LOG="$T/sleep.log" \
	MOCK_UCI_LOG="$T/uci.log" MOCK_LOGGER_LOG="$T/logger.log" \
	MOCK_MIPC_HANG_PIDS="$HANG_PIDS" MOCK_SLEEP_REAL=0.1

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
eq()   { [ "$1" = "$2" ] || { echo "      got '$1' want '$2'"; return 1; }; }
has()  { grep -qF -- "$2" "$1"; }

at_seq() { grep -- '--at_cmd' "$MOCK_MIPC_LOG" | sed 's/.*| AT/AT/' | tr '\n' ' '; }
at_n()   { grep -c -- '--at_cmd' "$MOCK_MIPC_LOG" || true; }
uci_gets() { grep -c 'get sim.sim_switch.defaultsim' "$MOCK_UCI_LOG" || true; }

run_init() { # <defaultsim> [extra env as MOCK_* set before the call]
	: > "$MOCK_MIPC_LOG"; : > "$MOCK_SLEEP_LOG"; : > "$MOCK_UCI_LOG"
	: > "$T/sysfs"; : > "$T/err"
	MOCK_UCI_SIM="$1"; export MOCK_UCI_SIM
	MT6890_SIM_SYSFS="$T/sysfs"; export MT6890_SIM_SYSFS
	( PATH="$T/bin:$PATH" $SH -c ". '$INIT'; start_service" ) >/dev/null 2>"$T/err"
	rc=$?
}

# --- S1. the init, the default config, the mock ---
check "S1: init shipped" [ -f "$INIT" ]
check "S1: default config /etc/config/sim shipped" [ -f "$CONF" ]
check "S1: config is the stock one (section sim_switch, defaultsim 1)" \
	grep -q "^config sim 'sim_switch'\$" "$CONF" && \
	grep -q "^\t*option defaultsim '1'\$" "$CONF"
check "S1: mock answers --at_cmd with OK" \
	eq "$("$T/bin/mipc_wan_cli" --at_cmd AT+CFUN=1)" "OK"

# --- S2. defaultsim=1: USIM0 A, ESIMMAP=1 ---
run_init 1
check "S2 (sim=1): rc 0" [ "$rc" -eq 0 ]
check "S2 (sim=1): sysfs line 'USIM0 A ON,USIM1 A OFF'" eq "$(cat "$T/sysfs")" "USIM0 A ON,USIM1 A OFF"
check "S2 (sim=1): AT seq ESIMMAP=1, CFUN=0, CFUN=1, CFUN=1" \
	eq "$(at_seq)" "AT+ESIMMAP=1 AT+CFUN=0 AT+CFUN=1 AT+CFUN=1 "
check "S2 (sim=1): sleep 1 between CFUN=0 and CFUN=1 (stock)" grep -qx 1 "$MOCK_SLEEP_LOG"
check "S2 (sim=1): exactly one uci get" [ "$(uci_gets)" -eq 1 ]

# --- S3. defaultsim=2: USIM0 B, ESIMMAP=1 ---
run_init 2
check "S3 (sim=2): rc 0" [ "$rc" -eq 0 ]
check "S3 (sim=2): sysfs line 'USIM0 B ON,USIM1  A OFF' (stock double space)" \
	eq "$(cat "$T/sysfs")" "USIM0 B ON,USIM1  A OFF"
check "S3 (sim=2): AT seq ESIMMAP=1, CFUN=0, CFUN=1, CFUN=1" \
	eq "$(at_seq)" "AT+ESIMMAP=1 AT+CFUN=0 AT+CFUN=1 AT+CFUN=1 "

# --- S4. defaultsim=3: USIM1 A, ESIMMAP=2 ---
run_init 3
check "S4 (sim=3): rc 0" [ "$rc" -eq 0 ]
check "S4 (sim=3): sysfs line 'USIM1 A ON,USIM0 A OFF'" eq "$(cat "$T/sysfs")" "USIM1 A ON,USIM0 A OFF"
check "S4 (sim=3): AT seq ESIMMAP=2, CFUN=0, CFUN=1, CFUN=1" \
	eq "$(at_seq)" "AT+ESIMMAP=2 AT+CFUN=0 AT+CFUN=1 AT+CFUN=1 "

# --- S5. no branch: empty / unknown defaultsim is a no-op (stock) ---
run_init ""
check "S5 (no sim config): rc 0, no CLI call, sysfs untouched, still reads uci" \
	[ "$rc" -eq 0 ] && [ "$(at_n)" -eq 0 ] && [ ! -s "$T/sysfs" ] && [ "$(uci_gets)" -eq 1 ]
run_init 9
check "S5 (defaultsim=9): rc 0, no CLI call" [ "$rc" -eq 0 ] && [ "$(at_n)" -eq 0 ]

# --- S6. MIPC down (CLI hangs forever): every call bounded by the probe ---
: > "$MOCK_MIPC_LOG"; : > "$MOCK_SLEEP_LOG"; : > "$T/sysfs"
MOCK_UCI_SIM=1; MOCK_MIPC_HANG=1; MOCK_REAL_SLEEP="$REAL_SLEEP"
export MOCK_UCI_SIM MOCK_MIPC_HANG MOCK_REAL_SLEEP
t0=$(date +%s)
( PATH="$T/bin:$PATH" MT6890_SIM_SYSFS="$T/sysfs" $SH -c ". '$INIT'; start_service" ) >/dev/null 2>&1
rc=$?
t1=$(date +%s)
unset MOCK_MIPC_HANG MOCK_REAL_SLEEP
check "S6 (MIPC down): rc 0, all 4 AT attempts still made" [ "$rc" -eq 0 ] && [ "$(at_n)" -eq 4 ]
check "S6 (MIPC down): bounded - watchdog killed each hanging CLI" [ $((t1 - t0)) -lt 8 ]

# --- S7. init shape: stock START/STOP, sysfs knob, watchdog only ---
check "S7: START=99 (stock S99)" eq "$(sed -n 's/^START=//p' "$INIT")" 99
check "S7: STOP=01 (stock)" eq "$(sed -n 's/^STOP=//p' "$INIT")" 01
check "S7: default sysfs path is the stock one" \
	has "$INIT" 'MT6890_SIM_SYSFS:-/sys/devices/platform/simcards/device'
check "S7: 12 probe-watched mipc_wan_cli calls (4 per branch)" \
	eq "$(grep -c 'probe mipc_wan_cli' "$INIT")" 12
check "S7: no mipc_wan_cli outside probe (excl. comments)" \
	eq "$(grep 'mipc_wan_cli' "$INIT" | grep -v '^#' | grep -vc 'probe mipc_wan_cli' || true)" 0
check "S7: probe is the verbatim 8 s watchdog" has "$INIT" 'sleep 8; kill $gp'
check "S7: $SH -n parses the init" $SH -n "$INIT"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
