# TASK v3.2.1 — Stage G "plug-and-play defaults" (+ #8, #11)

Repo: <repo>/openwrt (OpenWrt 24.10 tree, target mt6890/vk419, D-Link DWR-2000M A3).
HEAD = 0c51cfa (v3.2.0 B6). Stock ground truth (read-only): <local>/stock-root
and build/stock-overlay. Current image rootfs for reference: build/verify-rootfs.
HARD RULES: see TASK-v3.2.0.md (POSIX sh / busybox ash for everything shipped; no make, no feeds, no network, no push;
one commit per item; commit body cites stock file:line when a stock behaviour is reproduced; every mipc_wan_cli call
site wrapped in the existing 8 s watchdog helper or an equivalent; tests extended for every shell change; NOTES entry
per item appended to NOTES-v3.2.1.md (create). Scrub apostrophes from nothing — this is a file, not a CLI prompt.)
Test suites: OPENWRT_TOP=$PWD sh package/mt6890-<mtkmipc|mtkwifi|sysupgrade>/tests/run.sh — all must end 0 failed.
Tool output is a claim; show RED->GREEN where a test is added for shipped behaviour.

Device facts (verified on hardware, 2026-11-28):
- /customer is mounted (ubifs ro) on the running image. /customer/cpe/code/user_code is a plain KEY=value text file:
  SN=..., W2G_SSID=dlink_DWR-2000M-2.4G-XXXX, W2G_PWD=..., W5G_SSID=dlink_DWR-2000M-5G-XXXX, W5G_PWD=..., WEB_NAME=admin.
  Stock reads it via `cpe_code -r KEY` = `/sbin/cfg_ctrl /customer/cpe/code/user_code -r KEY`
  (stock-root/sbin/cpe_code; stock-root/etc/init.d/cpe-daemon:95-120 applies W2G_*/W5G_* into the .dat profiles on first boot).
- `uci show wireless` is EMPTY on the shipped image; APs come from the raw vendor .dat defaults
  (SSID1=DWR-2000M_2.4G / _5G, WPAPSK1=12345678, CountryCode=FR) — unacceptable for a public image.
  Our netifd wireless handler is package/mt6890-mtkwifi (lib/netifd/wireless/mtwifi.sh) which renders UCI wireless into the .dat.
- /etc/uhttpd.crt in the image is a DIRECTORY (uhttpd.main.cert points at it) -> https fails. No px5g in the image.
- Hostname is stock's MobileRouter. /etc/banner is the stock OpenWrt banner. /etc/mt6890_release has MT6890_PORT_VERSION.
- mipc_wan_cli RAT mode (stock encoding, from stock-root/usr/lib/lua/luci/view/admin_telephony/trigger_set_nw_rat_*.htm
  and stock-root/sbin/firstboot:72-73 which forces 21): --nw_set_rat 3=4G only, 15=5G only, 19=4G/5G, 21=3G/4G/5G (default).
  --nw_get_rat 0 prints `Current: <n>` for raw masks or `Current: 3/4/5G` style text for known modes. On this unit NV held
  `Current: 5` (LTE only, no NR); `--nw_set_rat 21` fixed it and persisted across power cycle.
- Wi-Fi LED: /sys/class/leds/led9516:green:wifi-led works (brightness 0..255); vendor driver never feeds the
  wifi-sta-con trigger. Stock = solid green while Wi-Fi is up. Radios: ra0 (2.4G), rai0 (5G), both in br-lan.
- mt6890-leds (target/linux/mt6890/base-files/etc/init.d/mt6890-leds) is a 10 s poller, flock single-instance (D1).
- LuCI present: luci-mod-*, luci-app-firewall, luci-app-package-manager, Argon default via mt6890-luci-footer uci-default.
  There is NO luci-proto for mtkmipc -> WAN shows unsupported protocol; user cannot set APN/RAT/PIN from the UI.
- Owner / credit: Maher (GitHub Mr-JoE1), project https://github.com/Mr-JoE1/openwrt-mt6890.

## Items (one commit each, in this order)

G1  Version bump: MT6890_PORT_VERSION=v3.2.1 (etc/mt6890_release) + hostname default `Mr-JoE1-DWR2000M`
    (board.d or uci-default, only when hostname is still OpenWrt/MobileRouter — do not clobber a user-set name).
    Test: target-image.sh / modem-init style assertion.

G2  Wi-Fi first-boot defaults (package mt6890-mtkwifi, uci-defaults/50-mt6890-wifi-defaults): if `uci show wireless`
    has no wifi-iface, create radio0 (2.4G, ra0: 40 MHz, auto channel) and radio1 (5G, rai0: 80 MHz, auto channel),
    country AE, one AP each: ssid/key from /customer/cpe/code/user_code W2G_SSID/W2G_PWD and W5G_SSID/W5G_PWD read with
    a tiny POSIX parser (do NOT depend on cfg_ctrl; file may be absent); fallback SSIDs `Mr-JoE1-DWR2000M-2.4G` /
    `-5G` and key = lowercase hex of the last 3 bytes of the ra0 MAC repeated to 12 chars (document it); encryption
    `sae-mixed` if the mtwifi handler supports WPA3 mixed, else `psk2` (check the handler's auth map first and say which).
    Must produce exactly the UCI shape mtwifi.sh consumes (read the handler; mirror tests/config). Mock user_code in tests:
    present -> sticker values; absent -> fallback; existing wireless config -> untouched. Cite cpe-daemon:95-120.

G3  HTTPS: add px5g-wolfssl (or px5g-mbedtls, whichever the tree's uhttpd variant uses — check package/network/services/uhttpd
    and the ssl variant in .config / DEFAULT_PACKAGES) to target/linux/mt6890/Makefile DEFAULT_PACKAGES; fix uhttpd cert/key
    paths to files (/etc/uhttpd.crt /etc/uhttpd.key) via uci-default; uhttpd init generates the cert on first start when
    files are absent. Find why /etc/uhttpd.crt became a directory (grep the tree for it) and fix the cause, not the symptom.

G4  Banner: replace /etc/banner with a modern block (ASCII box, no figlet dependency): title `OpenWrt 24.10 for D-Link
    DWR-2000M A3 (MT6890)`, port version from /etc/mt6890_release, OpenWrt release/revision from /etc/openwrt_release,
    credit `Maher (Mr-JoE1) — https://github.com/Mr-JoE1/openwrt-mt6890`. Static part in /etc/banner; dynamic part in
    /etc/profile.d/20-mt6890-status.sh printed at interactive login: boot slot (mt6890-bootctl status booted=), cellular
    operator/RAT/registration (ONE mipc_wan_cli call max, 8 s watchdog, cached to /tmp for 60 s so logins stay fast),
    WAN IPv4 (ubus network.interface.wan), Wi-Fi SSIDs (uci), LAN IP. Keep the stock no-root-password warning (it is
    emitted by /etc/profile, not the banner — verify). Everything POSIX sh; must not block login if the modem is down.

G5  #11 RAT default: in the pre-dial path of mt6890-apn/apn-wan-setup.sh (after modem up, before provisioning) read
    `--nw_get_rat 0`; if the output is a raw `Current: <n>` with n not in 3 15 19 21, run `--nw_set_rat 21` once and log
    before/after. Add UCI `network.wan.rat_mode` (optional; values 3|15|19|21); when set and different from current, apply
    it in proto mtkmipc setup before the dial (no-op when equal). Cite firstboot:72-73. Tests with mock mipc_wan_cli
    returning `Current: 5` (expect one set 21), `Current: 3/4/5G` (expect none), rat_mode=15 (expect set 15).

G6  #8 Wi-Fi LED: in mt6890-leds, each poll: if ra0 or rai0 is UP (operstate / `ip link` carrier) -> led9516:green:wifi-led
    brightness 255, else 0 (red/blue channels stay 0). Cite stock behaviour (solid green). Test in tests/leds.sh with a mocked
    sysfs tree.

G7  luci-proto-mtkmipc (new package package/luci-proto-mtkmipc, LuCI JS client-side protocol like luci-proto-qmi as the
    template — read package/feeds/luci/protocols/luci-proto-qmi in the tree): fields: Mode auto/manual (auto_conf),
    APN, PDP type (ip|ipv6|ipv4v6 -> iptype), auth type, username, password, PLMN (optional), roaming allowed, RAT mode
    (select 21/19/15/3 labelled 3G/4G/5G, 4G/5G, 5G only, 4G only), SIM PIN (option pincode, stored; applied by the proto
    only if the SIM reports PIN required — implement the proto side guarded, cite stock mipc.sh if it has a pin path, else
    mark NOT IN STOCK in NOTES). Add the proto to luci-base's protocol list via the package's menu/ucode as the qmi
    package does. Add the package to DEFAULT_PACKAGES.

G8  luci-app-mt6890 (new package): one status page under Status -> Cellular using an rpcd ucode/shell plugin
    `/usr/libexec/rpcd/mt6890` exposing `status` (operator, RAT text, registration, signal rsrp/rsrq/snr if obtainable
    from one MIPC call, IMEI, SIM state, PDP IPv4, bearer uptime from ifstatus, boot slot, port version). Each
    mipc_wan_cli call under the 8 s watchdog, results cached 10 s in /tmp. ACL file for the rpcd object. Add to
    DEFAULT_PACKAGES. Keep it small; no graphs.

G9  Docs: NOTES-v3.2.1.md entries for G1-G8 (stock citations / NOT IN STOCK), and append to NOTES the .config rebuild recipe:
    `cp bin/targets/mt6890/vk419/config.buildinfo .config; printf 'CONFIG_PACKAGE_iptables-zz-legacy=y\nCONFIG_PACKAGE_ip6tables-zz-legacy=y\n' >> .config; make defconfig`
    (explain: a wrong-arg-order scripts/config/conf call once wiped CONFIG_TARGET and kconfig fell back to ath79).
    List the new packages that must be `=y` in .config (luci-proto-mtkmipc, luci-app-mt6890, px5g-*): the maintainer will
    add them — print the exact lines at the end of the self-audit.

SELF-AUDIT at the end: git log --oneline -10; RESULT lines of all three suites; sh -n on every edited/added shell file;
`git status --short` must show nothing beyond pre-existing untracked *.md / .config.bak-*; the exact .config lines needed.

## PACE DIRECTIVE (added by the maintainer mid-run)
- Do NOT re-run the full three suites between items. Per commit run ONLY the test file(s) you touched (each is <1 min)
  plus `sh -n`. Run the full suites exactly once, at the very end, with TMPDIR=/tmp.
- Do not `cat`/dump whole .dat files or large trees; use targeted grep. You already have the facts in this file.
- G3 finding accepted: the image ships neither /etc/uhttpd.crt file nor dir; fix = ship px5g + make uhttpd uci cert/key point
  at files; do not investigate further.
- Commit each item as soon as its own test is green. Keep the commit bodies <= 100 words.
