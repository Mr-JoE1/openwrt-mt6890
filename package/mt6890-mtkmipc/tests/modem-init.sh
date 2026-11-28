#!/bin/sh
# Host test (v3.2.0 A3): target/linux/mt6890/base-files/etc/init.d/mt6890-modem
# must start the vendor daemons as procd instances in stock rc.d order
# (S001nvram_daemon S002ccci_fsd S003ccci_mdinit S22mtk_netagent
# S50thermal_core S85ql_ril_service S85ql_netd.init S96atci_service S96atcid
# S99mipc_submonitor.init), each guarded by "binary installed" (log + skip),
# thermal_core only when /etc/thermal/thermal.conf exists, radio_on last.
# The init is sourced with stubbed procd_* helpers; the bin dir and the
# thermal.conf path are test knobs (MT6890_MODEM_BINDIR, MT6890_THERMAL_CONF).
# POSIX sh; no root, no network.
#
# Standalone: sh package/mt6890-mtkmipc/tests/modem-init.sh
# Also run (and counted) by tests/run.sh.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
TOP="${OPENWRT_TOP:-$(cd "$PKG/../.." && pwd)}"
INIT="$TOP/target/linux/mt6890/base-files/etc/init.d/mt6890-modem"
SH="${PROTO_SHELL:-sh}"

[ -f "$INIT" ] || { echo "missing $INIT"; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/mt6890-modem-init.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM
mkdir -p "$T/bin" "$T/usrbin" "$T/etc/thermal"
cat > "$T/bin/logger" <<'EOT'
#!/bin/sh
echo "$*" >> "$MOCK_LOGGER_LOG"
exit 0
EOT
# sysctl stub (A4): echo argv to stdout, so the call order interleaves with
# the procd stub output in $T/procd (the init's start_service stdout)
cat > "$T/bin/sysctl" <<'EOT'
#!/bin/sh
echo "sysctl $*"
exit 0
EOT
chmod +x "$T/bin/logger" "$T/bin/sysctl"
export MOCK_LOGGER_LOG="$T/logger.log"

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); echo "[PASS] $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }
check() { d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
before() { # before <file> <a> <b>: first line with a precedes first with b
	la="$(grep -nF -- "$2" "$1" | head -n 1 | cut -d: -f1)"
	lb="$(grep -nF -- "$3" "$1" | head -n 1 | cut -d: -f1)"
	[ -n "$la" ] && [ -n "$lb" ] && [ "$la" -lt "$lb" ]
}

ALL="nvram_daemon ccci_fsd ccci_mdinit mtk_netagent ql_ril_service ql_netd atci_service atcid thermal_core mipc_submonitor"
EXPECT="nvram_daemon ccci_fsd ccci_mdinit mtk_netagent ql_ril_service ql_netd atci_service atcid thermal_core radio_on"

install_bins() { # install_bins <name...>: fake executables in the bin dir
	rm -f "$T/usrbin/"*
	for b in "$@"; do printf '#!/bin/sh\n' > "$T/usrbin/$b"; chmod +x "$T/usrbin/$b"; done
}
run_init() { # stub procd, source the init, call start_service -> $T/procd
	: > "$MOCK_LOGGER_LOG"
	( PATH="$T/bin:$PATH" MT6890_MODEM_BINDIR="$T/usrbin" \
	  MT6890_THERMAL_CONF="$T/etc/thermal/thermal.conf" $SH -c "
procd_open_instance() { echo \"open \$1\"; }
procd_set_param() { echo \"param \$*\"; }
procd_close_instance() { echo close; }
. '$INIT'
start_service
" ) > "$T/procd" 2> "$T/err"
	rc=$?
	order="$(sed -n 's/^open //p' "$T/procd" | tr '\n' ' ' | sed 's/ $//')"
}
inst() { sed -n "/^open $1\$/,/^close\$/p" "$T/procd"; } # one instance block
inst_has() { inst "$1" | grep -qxF -- "$2"; }

# --- M1. full payload + thermal.conf present: stock order ---
install_bins $ALL
: > "$T/etc/thermal/thermal.conf"
run_init
echo "  order: $order"
check "full: start_service rc 0" [ "$rc" -eq 0 ]
check "full: instance order = stock rc.d order (excl. mipc_submonitor)" \
	[ "$(echo "$order" | tr ' ' '\n' | grep -vx mipc_submonitor | tr '\n' ' ' | sed 's/ $//')" = "$EXPECT" ]
check "full: mipc_submonitor kept (stock S99) after thermal_core, before radio_on" \
	[ "$order" = "nvram_daemon ccci_fsd ccci_mdinit mtk_netagent ql_ril_service ql_netd atci_service atcid thermal_core mipc_submonitor radio_on" ]
check "full: radio_on last" [ "${order##* }" = radio_on ]
for b in mtk_netagent ql_netd atci_service atcid thermal_core; do
	check "full: $b respawn" inst_has "$b" "param respawn"
	check "full: $b command = bin dir/$b" inst_has "$b" "param command $T/usrbin/$b"
	check "full: $b stdout+stderr to logd" \
		eval "inst_has $b 'param stdout 1' && inst_has $b 'param stderr 1'"
done
check "full: ccci_fsd args kept (0 2 0)" inst_has ccci_fsd "param command $T/usrbin/ccci_fsd 0 2 0"
check "full: ccci_mdinit args kept (0)" inst_has ccci_mdinit "param command $T/usrbin/ccci_mdinit 0"
check "full: nvram_daemon no respawn (stock 1nvram_daemon)" eval "! inst nvram_daemon | grep -q respawn"
check "full: radio_on still a one-shot" inst_has radio_on "param exit 0"
check "full: nothing logged as skipped" hasnt "$MOCK_LOGGER_LOG" "skip"

# --- M2. mtk_netagent missing: skipped + logged, rest unchanged ---
install_bins nvram_daemon ccci_fsd ccci_mdinit ql_ril_service ql_netd atci_service atcid thermal_core mipc_submonitor
run_init
check "no netagent: rc 0" [ "$rc" -eq 0 ]
check "no netagent: instance not opened" eval "! grep -qx 'open mtk_netagent' '$T/procd'"
check "no netagent: skip logged" has "$MOCK_LOGGER_LOG" "mtk_netagent"
check "no netagent: other daemons in order" \
	[ "$order" = "nvram_daemon ccci_fsd ccci_mdinit ql_ril_service ql_netd atci_service atcid thermal_core mipc_submonitor radio_on" ]

# --- M3. thermal.conf absent: thermal_core skipped even if installed ---
install_bins $ALL
rm -f "$T/etc/thermal/thermal.conf"
run_init
check "no thermal.conf: thermal_core not opened" eval "! grep -qx 'open thermal_core' '$T/procd'"
check "no thermal.conf: skip logged" has "$MOCK_LOGGER_LOG" "thermal.conf"
check "no thermal.conf: atcid still started" grep -qx 'open atcid' "$T/procd"

# --- M4. no vendor payload at all (CI image): only radio_on, all logged ---
install_bins
: > "$T/etc/thermal/thermal.conf"
run_init
check "no payload: rc 0" [ "$rc" -eq 0 ]
check "no payload: only radio_on opened" [ "$order" = radio_on ]
for b in $ALL; do
	check "no payload: $b skip logged" has "$MOCK_LOGGER_LOG" "$b"
done

# --- M5. header comment documents the stock order ---
check "header: documents S22 mtk_netagent" grep -q 'S22.*mtk_netagent' "$INIT"
check "header: documents S85 ql_netd" grep -q 'S85.*ql_netd' "$INIT"

# --- M6. A4: accept_ra=2 on ccmni0-20 before mtk_netagent ---
# stock etc/init.d/mtk_netagent:10-12 runs the sysctl loop right before its
# procd_open_instance; our port must sit before the mtk_netagent spawn line.
install_bins $ALL
: > "$T/etc/thermal/thermal.conf"
run_init
check "A4: accept_ra helper function defined" grep -q 'accept_ra_all_ccmni()' "$INIT"
check "A4: stock loop shape (seq 0 1 20)" \
	grep -qF 'for i in $(seq 0 1 20)' "$INIT"
check "A4: stock key, -qw + missing-interface tolerant" \
	grep -qF 'sysctl -qw net.ipv6.conf.ccmni$i.accept_ra=2 2>/dev/null' "$INIT"
check "A4: 21 sysctl calls (ccmni0..ccmni20)" \
	[ "$(grep -c '^sysctl -qw net\.ipv6\.conf\.ccmni[0-9][0-9]*\.accept_ra=2$' "$T/procd")" -eq 21 ]
check "A4: ccmni0.accept_ra=2 set" grep -qx 'sysctl -qw net.ipv6.conf.ccmni0.accept_ra=2' "$T/procd"
check "A4: ccmni20.accept_ra=2 set" grep -qx 'sysctl -qw net.ipv6.conf.ccmni20.accept_ra=2' "$T/procd"
check "A4: no ccmni beyond 20" sh -c '! grep -q "^sysctl -qw net\.ipv6\.conf\.ccmni2[1-9]" "$1"' x "$T/procd"
check "A4: loop runs before the mtk_netagent instance" before "$T/procd" \
	"sysctl -qw net.ipv6.conf.ccmni0.accept_ra=2" "open mtk_netagent"
check "A4: loop runs after ccci_mdinit (stock order kept)" before "$T/procd" \
	"open ccci_mdinit" "sysctl -qw net.ipv6.conf.ccmni0.accept_ra=2"
ml="$(grep -n 'modem_daemon mtk_netagent respawn' "$INIT" | cut -d: -f1)"
sed -n "$((ml - 1))p" "$INIT" > "$T/prevline"
check "A4: call sits directly above the mtk_netagent modem_daemon line" \
	grep -q 'accept_ra_all_ccmni' "$T/prevline"

echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
