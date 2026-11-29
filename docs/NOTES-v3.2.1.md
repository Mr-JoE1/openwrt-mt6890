# NOTES v3.2.1

## Release scope

v3.2.1 makes the D-Link DWR-2000M A3 (MT6890) image usable out of the box by a non-technical owner:
the Wi-Fi comes up with the SSID and key printed on the sticker (read from /customer/cpe/code/user_code),
LuCI is reachable over https with a self-signed certificate, the router has its own hostname, banner and
login status line, and the green Wi-Fi LED reflects the radio state. It also closes two tracked issues:
#8 (Wi-Fi LED never lit) and #11 (modem NV could hold a non-stock RAT mask such as LTE-only; the default
is now the stock 3G/4G/5G, with an optional per-WAN `rat_mode`). The cellular WAN is configurable from
LuCI (APN/PLMN/IP type/auth/RAT) and Status > Cellular shows registration, RAT, signal, SIM, IMEI and
bearer data.

### Commits (0c51cfa..HEAD, branch v3.2.1-dev)

```
740e04a v3.2.1 G1: port version v3.2.1 + guarded hostname default Mr-JoE1-DWR2000M (stock: uci-full.txt hostname=MobileRouter)
40ef0cc v3.2.1 G2: Wi-Fi first-boot defaults from the sticker (stock: etc/init.d/cpe-daemon:95-120)
ef6179b v3.2.1 G3: HTTPS: ship px5g so uhttpd generates its self-signed cert at first boot (NOT IN STOCK: stock uses http only)
bbe76c7 v3.2.1 G4: branded banner + login status line (NOT IN STOCK)
d7516b7 v3.2.1 G5: enforce stock default RAT 3G/4G/5G when the modem NV holds a non-stock mask; UCI rat_mode (stock: sbin/firstboot:72-73)
da4f2cc v3.2.1 G6: drive the green Wi-Fi LED from mt6890-leds while ra0/rai0 is up (stock: solid green; trigger wifi-sta-con unfed by vendor driver)
5b6ca0f v3.2.1 G7: luci-proto-mtkmipc - configure the cellular WAN (APN/PLMN/IP type/auth/RAT) from LuCI (NOT IN STOCK: stock has its own web UI)
5294229 v3.2.1 G8: luci-app-mt6890 - Status > Cellular page (registration, RAT, signal, SIM, IMEI, bearer) via rpcd (NOT IN STOCK: stock has its own web UI)
```

G9 (this documentation commit) follows 5294229.

### Build config

The build config is regenerated from the previous build's saved config, plus the two legacy iptables
packages, then expanded by defconfig:

```
cp bin/targets/mt6890/vk419/config.buildinfo .config; printf 'CONFIG_PACKAGE_iptables-zz-legacy=y\nCONFIG_PACKAGE_ip6tables-zz-legacy=y\n' >> .config; make defconfig
```

Why this exact recipe: a call to scripts/config/conf with its arguments in the wrong order once wiped
CONFIG_TARGET from .config. kconfig then fell back to its default target (ath79) and the build "succeeded"
as a no-op: nothing for mt6890 was rebuilt, but make returned success. Do not hand-edit .config with
scripts/config/conf; use the recipe above.

Detection rule for a real build: the image SHA changed (compare the sha256 of the sysupgrade/factory image
in bin/targets/mt6890/vk419 before and after). Do NOT use MAKE_RC: a no-op ath79 fallback also exits 0.
Also check that `grep CONFIG_TARGET_mt6890 .config` still matches after defconfig.

The v3.2.1 additions below are not in config.buildinfo of the v3.2.0 build. They must be `=y` in .config
(append them before `make defconfig`, or verify them afterwards):

```
CONFIG_PACKAGE_px5g-mbedtls=y
CONFIG_PACKAGE_luci-proto-mtkmipc=y
CONFIG_PACKAGE_luci-app-mt6890=y
```

(The packages are also listed in the mt6890 DEFAULT_PACKAGES, but they are only built when the .config
selects them, so the lines must be present.)

## G2 - Wi-Fi first-boot defaults from the sticker

- Stock: etc/init.d/cpe-daemon:95-120 copies W2G_SSID/W2G_PWD/W5G_SSID/W5G_PWD from
  /customer/cpe/code/user_code (KEY=value, read via `cpe_code -r` = cfg_ctrl) into the .dat profiles.
- New: package/mt6890-mtkwifi/files/etc/uci-defaults/50-mt6890-wifi-defaults (installed by the
  package Makefile). Own POSIX parser, no cfg_ctrl, file may be absent.
- Runs only when `uci show wireless` has no wifi-iface. It replaces the shipped iface-less
  wifidev0/1 stubs with radio0 (ra0, 2g, HT40) and radio1 (rai0, 5g, VHT80): channel auto, country AE,
  one AP each in network lan.
- Encryption: `sae-mixed`. The mtwifi.sh auth map (mtwifi_crypto) supports it:
  sae-mixed -> AuthMode WPA2PSKWPA3PSK, EncrypType AES. Not `psk2`.
- Per-band fallback when the sticker SSID (1..32 chars) or key (8..63 chars) is missing/invalid:
  SSID `Mr-JoE1-DWR2000M-2.4G` / `-5G`, key = lowercase hex of the last 3 bytes of the ra0 MAC,
  written twice (aa:bb:cc:dd:ee:0f -> ddee0fddee0f, 12 chars). MAC source: /sys/class/net/ra0/address,
  then br-lan, then eth0.
- If a fallback key is needed and no MAC is readable, the script exits 1: uci-defaults keeps it and
  retries next boot rather than set a guessable key. (Open question: whether ra0 exists yet at the
  uci-defaults stage. If not, the br-lan/eth0 fallback applies; not verified on hardware.)
- Test overrides: MT6890_USER_CODE, MT6890_WIFI_MAC_FILE, MT6890_UCI_CONFDIR, MT6890_UCI.
- Tests: tests/wifi-defaults.sh (26 checks), wired into tests/run.sh. There is no host `uci` in
  this tree, so tests/mock-uci is a small emulator of the subset used (-c, show/get/set/delete/commit).
  It is not the real uci: on-device behaviour of the real uci is not exercised by the tests.

## G3 - HTTPS: ship px5g, cert/key as files (NOT IN STOCK: stock serves http only)

- uhttpd.init (package/network/services/uhttpd/files/uhttpd.init:198-201) generates /etc/uhttpd.crt and
  .key at first start only when /usr/sbin/px5g (or openssl) exists. The image had neither file nor px5g.
- .config selects libustream-mbedtls, so the matching variant is `px5g-mbedtls` (PROVIDES px5g); added to
  DEFAULT_PACKAGES. It is NOT built until the maintainer adds the .config line (see G9).
- New uci-default 95-mt6890-uhttpd-https (in mt6890-luci-footer, next to the 96 redirect one): pins
  uhttpd.main.cert=/etc/uhttpd.crt and .key=/etc/uhttpd.key (the shipped uhttpd.config already has both;
  this covers kept configs) and removes a directory at those paths, since a directory blocks generation.
- Cause of the v3.1.1 directory at /etc/uhttpd.crt: NOT traced, per the maintainer's pace directive.
  Only the missing px5g was established.
- Tests: target-image.sh G3 block (9 checks). RED before the Makefile change (px5g check failed), GREEN after.
  Not verified on hardware: first-boot cert generation.
- .config line needed: CONFIG_PACKAGE_px5g-mbedtls=y

## G4 - Branded banner + login status line (NOT IN STOCK)

- /etc/banner (target/linux/mt6890/base-files/etc/banner): static ASCII box, 70 cols max, title and credit
  (Maher / Mr-JoE1, github URL). No placeholders; replaces the stock OpenWrt banner (the %D %V one).
- The no-root-password warning is emitted by package/base-files/files/etc/profile (heredoc after the
  profile.d loop), not by the banner; /etc/profile is untouched.
- /etc/profile.d/20-mt6890-status.sh (sourced by /etc/profile for non-failsafe shells; script itself
  returns early unless the shell is interactive) prints: port version, OpenWrt release/revision, boot slot
  (mt6890-bootctl status booted=), hostname, LAN IPv4 (uci), WAN IPv4 (ubus + jsonfilter, sed fallback),
  Wi-Fi SSIDs (uci show wireless), cellular registration. Missing tool / empty value -> n/a.
- Cellular: one `mipc_wan_cli --show_register_status` (same call stock overview.htm:69 makes) under an
  8 s kill watchdog (pattern of mtkmipc_cli), cached 60 s in /tmp/mt6890-status.cache. Only the
  registration state is shown (operator/RAT would need more MIPC calls; the one-call budget forbids it).
- Tests: target-image.sh G4 block with mocked PATH (modem mock sleeps 20 s -> run finishes < 10 s,
  Cellular n/a, exactly one CLI call; cache hit/stale; tools missing -> n/a, exit 0). Host sh is not
  busybox ash; not verified on hardware.

## G5 (#11) default RAT 3G/4G/5G

- Stock: sbin/firstboot:72-73 runs `--nw_set_rat 21`. Encoding (trigger_set_nw_rat_*.htm): 3=4G only,
  15=5G only, 19=4G/5G, 21=3G/4G/5G. `--nw_get_rat 0` prints `Current: <n>` (raw mask) or text
  (`3/4/5G`) for known modes. The unit had NV `Current: 5` (LTE only, no NR).
- package/mt6890-mtkmipc/files/lib/mt6890/apn-wan-setup.sh step 2b (after the SIM wait, before
  --apn_provision_by_sim): one probe() (8 s watchdog) `--nw_get_rat 0`; a plain integer not in 3 15 19 21
  triggers one `--nw_set_rat 21` plus a re-read, both logged (logger -t mt6890-apn). Text, listed modes,
  timeout or empty output: nothing. Never blocks (worst case adds 8 s).
- proto mtkmipc: new option `rat_mode` (int, optional, 3|15|19|21). mtkmipc_rat_apply runs before
  --check_nw_status/dial: reads the current mode (locked, watchdog), skips when equal (numeric equal, or
  text 3/4/5G=21, 4G/5G=19, 5G=15, 4G=3), else `--nw_set_rat <rat_mode>`. A failed read counts as
  different (set is idempotent). Unset: no RAT call. Invalid value: logged, ignored. NOT IN STOCK: the
  rat_mode UCI option itself (stock always forces 21 in firstboot). The text spellings 5G / 4G are an
  assumption about the CLI, unverified on hardware; a wrong guess only costs one extra idempotent set.
- Tests: tests/apn-retry.sh C9 (Current: 5 -> one set 21 before provisioning; 3/4/5G, 4G/5G, 21, 19,
  15, 3 -> none; read hung 20 s -> no set, continues in < 20 s), tests/proto-dial.sh B7 (unset -> no RAT
  call; 15 vs 21 -> one set 15 before the dial; 15 vs 15 -> none; text forms; invalid). mock-mipc_wan_cli
  gained --nw_get_rat/--nw_set_rat (MOCK_MIPC_RAT, MOCK_MIPC_RAT_HANG). The happy-path call-order
  assertion in apn-retry.sh now includes --nw_get_rat. proto-dial.sh takes ~3m50s standalone (before G5 too).

## G6 - #8 Wi-Fi LED (mt6890-leds)
- target/linux/mt6890/base-files/etc/init.d/mt6890-leds: each 10 s poll first runs wifi_led(): ra0 (2.4G)
  or rai0 (5G) /sys/class/net/<if>/operstate == `up` -> led9516:green:wifi-led brightness 255, else 0.
  Written only when the value changes (last-state variable). led9515:red:wifi-led and
  led9517:blue:wifi-led forced to 0 once at start. Missing netdev/LED nodes silently tolerated.
- Stock behaviour = solid green while Wi-Fi is up (observed on stock hardware, no file citation: it is
  not in stock-root scripts). The vendor driver never feeds the wifi-sta-con trigger, so userspace drives it.
- New test knob MT6890_LEDS_NET (default /sys/class/net); LED base reuses MT6890_LEDS_SYSFS.
- Tests: tests/leds.sh L6 (mocked net + led tree): ra0 up, rai0 up only, both up/down, odd operstates,
  absent netdevs, absent LED nodes, red/blue forced 0, no rewrite when unchanged, up->down transition.
  RED on the old script: 9 failed; GREEN: 138 passed, 0 failed. The 0-brightness "wifi nodes never
  written" guard was removed from OTHERS (they are now driven).

## G7 - luci-proto-mtkmipc (NOT IN STOCK: stock has its own web UI)
- New package/luci-proto-mtkmipc (Makefile + htdocs/luci-static/resources/protocol/mtkmipc.js), modelled on
  feeds/luci/protocols/luci-proto-qmi. LUCI_DEPENDS +mt6890-mtkmipc, Apache-2.0. Added to DEFAULT_PACKAGES.
- Makefile includes $(TOPDIR)/feeds/luci/luci.mk (same line as package/luci-theme-argon); qmi's
  `include ../../luci.mk` only resolves inside the feed tree.
- JS: registerProtocol('mtkmipc'), getI18n "MediaTek MIPC cellular", getPackageName mt6890-mtkmipc (LuCI 24.10
  network.js has getPackageName; there is no getOpkgPackage/getProtocolName hook to override),
  isFloating/isVirtual true (proto sets no_device=1), ccmni* registered as virtual ifnames.
- Exposed options (all declared in proto_mtkmipc_init_config; metric via proto_config_add_defaults):
  auto_conf (Flag, default on), apn (placeholder internet), plmn (optional, 5-6 digits), iptype (3=IPv4/IPv6,
  1=IPv4, 2=IPv6), roamingtype (same values), auth (0 None, 1 PAP, 2 CHAP, 3 PAP/CHAP; values from stock
  mobile.htm apn_authType), username, password (masked), rat_mode (empty keep modem setting, 21 3G/4G/5G,
  19 4G/5G, 15 5G only, 3 4G only), metric (advanced tab).
- apn, plmn, iptype, roamingtype, auth, username, password depend on auto_conf=0. Stock ql_mipc.sh uses numeric
  iptype/auth (not the qmi ipv4/pap strings), so the lists use the numeric values the proto passes to the CLI.
- NOT IMPLEMENTED: SIM PIN field. The proto declares `pincode` (stock config parity) but never reads it
  (no SIM PIN apply path in stock ql_mipc.sh or here; only SIM_PIN_LOCKED error). Adding a field that does
  nothing is forbidden. Error codes SIM_PIN_LOCKED/PUK_LOCKED etc. are given translated labels.
- Tests: tests/target-image.sh G7 block (every js option must appear in the proto_config_add block,
  no PIN, DEFAULT_PACKAGES, node syntax check). 247 passed, 0 failed.
- .config line the maintainer must add: CONFIG_PACKAGE_luci-proto-mtkmipc=y

## G8 - luci-app-mt6890: Status > Cellular (NOT IN STOCK: stock has its own web UI)
- New package/luci-app-mt6890 (Makefile, rpcd plugin, ACL, menu, view js), modelled on
  feeds/luci/applications/luci-app-example. LUCI_DEPENDS +mt6890-mtkmipc +rpcd +jsonfilter. Added to
  DEFAULT_PACKAGES after luci-proto-mtkmipc. Makefile includes $(TOPDIR)/feeds/luci/luci.mk (as G7).
- Plugin /usr/libexec/rpcd/luci.mt6890 is POSIX sh (luci.example is Lua; the list/call protocol is the same:
  `list` -> {"status":{}}, `call status` -> JSON). Object name luci.mt6890, ACL grants read on `status` only.
- CLI calls (each one option, never bare; 8 s watchdog as mtkmipc_cli): --show_register_status,
  --show_sim_status, --nw_get_rat 0, --get_imei 0, --nw_radio_state_get 0, --at_cmd_old 'AT+COPS?' (PLMN + AcT
  7 LTE / 11 NR-NSA / 13 NR-SA), --data_call_get 0 (APN, v4_gw, v4_dns1/2, iface). 7 calls total: the brief
  named 4 + COPS, imei and radio are the two extra fields the spec asks for. A watchdog timeout marks the modem
  dead (remaining calls skipped, fields n/a) and a 20 s budget caps the run, so a hung CLI costs ~8 s.
- Signal from the last hlos_nw_fill_signal_info_ind line in logread (no MIPC call); rsrp/rsrq negated
  (logged absolute), snr/cqi as is; null when absent. WAN up/IPv4 via ubus + jsonfilter.
- Result cached 10 s in /tmp/mt6890-status.json (atomic mv). Boot slot from mt6890-bootctl status booted=.
- Tests: tests/target-image.sh G8 block (files, sh -n, json parse, mock PATH with canned outputs, cache hit
  and refresh, 30 s hanging CLI returns in ~9 s with n/a fields). 303 passed, 0 failed.
- .config line the maintainer must add: CONFIG_PACKAGE_luci-app-mt6890=y

## Hardware validation checklist (v3.2.1)

Nothing below has been run on hardware yet; the test suites use mocks. Tick each item on the device.

1. [ ] Cold power cycle (unplug, wait, replug) -> wan comes up and `ping` over wan gets 4/4 replies.
   This is the regression gate carried over from v3.2.0.
2. [ ] Wi-Fi: the sticker SSID is visible and the sticker key is accepted, on both bands (2.4G and 5G).
   Compare with W2G_SSID/W2G_PWD and W5G_SSID/W5G_PWD in /customer/cpe/code/user_code.
3. [ ] `uci get system.@system[0].hostname` and `hostname` print `Mr-JoE1-DWR2000M`.
4. [ ] SSH login shows the banner and the status line; the second login takes < 1 s (60 s cache).
5. [ ] `https://192.168.1.1` serves a self-signed certificate. `/etc/uhttpd.crt` and `/etc/uhttpd.key`
   exist as regular files (`ls -l`), not directories.
6. [ ] LuCI Network > Interfaces > wan (proto mtkmipc) shows the MIPC fields and the RAT selector.
7. [ ] LuCI Status > Cellular shows registration, RAT and signal.
8. [ ] The Wi-Fi LED is solid green while the APs are up (and off if ra0 and rai0 are both down).
9. [ ] G5 proof: `mipc_wan_cli --nw_set_rat 5`, reboot, then `mipc_wan_cli --nw_get_rat 0` reports
   3/4/5G (the boot path must have restored the stock default 21).
10. [ ] G5 text-spelling assumption: run `mipc_wan_cli --nw_set_rat <m>` then `--nw_get_rat 0` for
    m = 3, 15 and 19, and record the exact text printed. The code assumes `4G` (3), `5G` (15), `4G/5G` (19)
    and `3/4/5G` (21); if the CLI spells them differently, update mtkmipc_rat_apply (a wrong guess only
    costs one extra idempotent `--nw_set_rat`). Finish by setting 21 again.

    | mode | CLI prints after set |
    |------|----------------------|
    | 3    | (record here)        |
    | 15   | (record here)        |
    | 19   | (record here)        |
    | 21   | (record here)        |

## Known gaps

- SIM PIN is not applied. There is no apply path in stock (ql_mipc.sh only reports SIM_PIN_LOCKED) and
  none in the port; LuCI has no PIN field for that reason (see G7). A PIN-locked SIM stays unregistered.
- opkg core feed (#10): not addressed in v3.2.1.
- USB AT port / atcid (#9): not addressed in v3.2.1.
- The G8 rpcd plugin (luci.mt6890) has only run against mocked ubus/jsonfilter/logread/mipc_wan_cli. It has
  not been run against the real ubus, jsonfilter and logread on the device, so the signal parsing (last
  hlos_nw_fill_signal_info_ind line in logread) and the ubus/ACL wiring are unverified.
- Other items marked "not verified on hardware" in G2 (ra0 existence at uci-defaults time), G3 (first-boot
  cert generation) and G4 (busybox ash behaviour) are covered by the checklist above.
