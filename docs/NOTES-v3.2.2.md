# v3.2.2 — Wi-Fi bring-up, Wi-Fi LED, opkg feeds, LuCI wireless

## Scope

Closes #8 (Wi-Fi LED), #10 (opkg feeds), #11 (RAT enforcement, verified on device), #12 (5 GHz
factory profile at boot) and #13 (LuCI Wireless editable, plus LuCI apps). Deferred to v3.2.3: #9
(USB AT port). Stage H below covers the Wi-Fi bring-up race.

## Commits (92cabff..HEAD)

- 755eca1 v3.2.2 H1: mtwifi handler - serialize the single-card vendor /sbin/wifi with flock, verify carrier and the applied profile, fail setup so netifd retries
- d89eb13 v3.2.2 H1b: mtwifi - whole-card reload once per boot, live iwpriv SSID apply as verification
- 9450d9d v3.2.2 H2: mt6890-wifi - drop the bare wifi-up retry loop, netifd owns Wi-Fi bring-up
- 15076a3 v3.2.2 H3: mt6890-leds - Wi-Fi LED follows carrier, not operstate (#8)
- 690c8dc v3.2.2 H3b: leds - per-process probe output file, test watchdog stub waits for the mock
- 4c492d7 v3.2.2 H4: luci.mt6890 - parse both RIL signal formats (LTE rssnr/cqi, NR ss_sinrs)
- d464259 v3.2.2 #10: opkg - self-hosted signed core feed on GitHub release assets + upstream aarch64_cortex-a53 arch feeds
- 01a7dce v3.2.2 #13: iwinfo mt_wifi backend so the stock LuCI Wireless page becomes editable; LuCI ecosystem apps
- (this commit) version bump

## Build configuration

Start from the previous build's config, as for v3.2.1 (recipe copied verbatim from NOTES-v3.2.1.md):

```
cp bin/targets/mt6890/vk419/config.buildinfo .config; printf 'CONFIG_PACKAGE_iptables-zz-legacy=y\nCONFIG_PACKAGE_ip6tables-zz-legacy=y\n' >> .config; make defconfig
```

Then append these lines before `make defconfig` (from ../build/config-v3.2.1-adds.txt):

```
CONFIG_PACKAGE_px5g-mbedtls=y
CONFIG_PACKAGE_luci-proto-mtkmipc=y
CONFIG_PACKAGE_luci-app-mt6890=y
CONFIG_BUSYBOX_CONFIG_HOSTNAME=y
CONFIG_BUSYBOX_CUSTOM=y
```

and these (from ../build/config-v3.2.2-adds.txt):

```
CONFIG_PACKAGE_iwinfo=y
CONFIG_PACKAGE_luci-app-sqm=y
CONFIG_PACKAGE_luci-app-statistics=y
CONFIG_PACKAGE_luci-app-nlbwmon=y
CONFIG_PACKAGE_luci-app-upnp=y
CONFIG_PACKAGE_luci-app-ddns=y
CONFIG_PACKAGE_luci-app-wol=y
CONFIG_PACKAGE_luci-app-attendedsysupgrade=y
```

Then `make defconfig`.

LuCI feed patch step (feeds/ is not git-tracked): after every `./scripts/feeds update luci` run
`mkdir -p feeds/luci/modules/luci-mod-network/patches && cp package/mt6890-mtkwifi/luci-patches/*.patch feeds/luci/modules/luci-mod-network/patches/`
(luci.mk Build/Prepare calls Build/Prepare/Default, which applies ./patches/*.patch via quilt).

Warning (ath79 no-op): a wrong argument order in scripts/config/conf once wiped CONFIG_TARGET from
.config; kconfig fell back to its default target (ath79) and the build "succeeded" as a no-op. Do not
hand-edit .config with scripts/config/conf. After defconfig check that `grep CONFIG_TARGET_mt6890 .config`
still matches. A real build is detected by a changed image SHA (sysupgrade/factory image in
bin/targets/mt6890/vk419), not by the make exit code.

## Release procedure

1. Build.
2. Run verify-image on the result.
3. Flash the slot, boot, and confirm the device is up on v3.2.2.
4. Only then publish the feed (the device distfeeds points at the v3.2.2 tag):
   `python3 scripts/publish-feed.py --tag v3.2.2 --token-env GITHUB_TOKEN`
5. On the device `opkg update` must report 6 lists (mt6890_core + 5 openwrt_*).

## Hardware checklist

From #13:
- `iwinfo` CLI shows Type mtwifi for ra0 and rai0.
- LuCI Wireless Security tab offers encryption choices.
- Connected phones appear in the Associated Stations list with RSSI.
- `ubus call iwinfo devices` lists ra0 and rai0.

From #10:
- `opkg update` reports 6 lists (mt6890_core + 5 openwrt_*); image and release tag carry the same
  version or the core URL 404s.

Additional:
- Cold boot: both sticker SSIDs visible from a phone within 60 s with no manual action.
- `ubus call network.wireless status` shows radio1 `up: true`, `retry_setup_failed: false`.
- LED green when any radio beacons.
- `luci.mt6890` status shows snr (and cqi on LTE).
- `opkg update` -> 6 lists; `opkg install luci-app-sqm` works.
- LuCI Wireless shows Type/encryption and the Associated Stations table with a connected phone.


## H1 mtwifi handler: serialize the card, verify the bounce

Evidence (device, v3.2.1): the vendor `/sbin/wifi` is single-card; `wifi down|up
MT7915D.1.x` re-inits the whole MT7915D. Overlapping instances print
`get_w_mode: ioctl fail` / `brctl: ... Resource busy` and leave the band on the
old .dat. At boot netifd ran setup for radio0 and radio1 concurrently (plus
`/etc/init.d/network` and the mt6890-wifi retry loop), so radio1 ended
`retry_setup_failed` with the factory .dat. Stock never races: its network init
brings the card up once (stock-root/etc/init.d/network:33/46).

Change (package/mt6890-mtkwifi/files/lib/netifd/wireless/mtwifi.sh):
- apply section (datconf writes + `wifi down` + `wifi up`) runs under
  `flock -w 60 9` on `${MTWIFI_LOCK:-/var/lock/mtwifi.lock}`; released before
  wireless_add_vif/wireless_set_up. Teardown takes the same lock. fd 9 is closed
  for the vendor commands.
- after `wifi up`, poll `<if>/carrier` (flags bit 0 only if carrier is
  unreadable) for `${MTWIFI_UP_WAIT:-10}` s; none -> `DRIVER_BUSY`, return 1
  (netifd retries; no loop in the handler). operstate is never used (always
  `unknown` on mt_wifi).
- re-read SSID1 from the .dat and compare; mismatch -> `PROFILE_NOT_APPLIED`.

Tests: tests/run.sh (mock-wifi-serial fails on overlap and sets carrier after
1 s; mock-datconf-drop drops writes): concurrent ra0+rai0 both succeed with no
overlap; no carrier -> DRIVER_BUSY within UP_WAIT+2 s; dropped writes ->
PROFILE_NOT_APPLIED; lock released after failures.

### H1b correction (device evidence, same day)

After an H1-style per-band bounce (`wifi down MT7915D.1.2; wifi up
MT7915D.1.2`) netifd said up:true, the .dat held the sticker SSID, carrier was
1, yet the driver KEPT BEACONING the factory 5 GHz profile (PC saw
DWR-2000M-5G). Only a WHOLE-CARD reload (`/sbin/wifi down; sleep 3; /sbin/wifi
up`, no devname) made both bands beacon the .dat contents. So on this DBDC
vendor driver the per-band devname bounce does not reload the profile; reload =
whole-card down/up. `iwpriv <if> set Key=Val` is accepted (vendor
lib/wifi/mt7615e.lua uses it for Channel/ApCli*); `iwpriv show` is not.

Change (mtwifi.sh apply): write this radio's .dat via datconf (changed keys
only), then under the flock reload the whole card (bare `wifi down`, `wifi up`)
only if `${MTWIFI_STATE:-/var/run/mtwifi}/card-applied` is absent or older than
the .dat of ANY radio in the l1profile (the marker is stamped before the
bounce); otherwise skip the bounce. Then wait for carrier on this ifname,
then the live SSID check (H1b used `iwpriv <if> set SSID1=` as verify; WRONG, see
H1c: the driver rejects that key). Failures drop the marker. Teardown only removes
the marker (no `wifi down`; the next netifd setup reloads). Net effect: one
reload per boot. A .dat written after another radio's reload just causes one
more reload (correct, not an error).

Tests: mock-wifi/mock-wifi-serial are whole-card (bare up sets carrier for both
ra0 and rai0; a devname argument fails); mock-iwpriv records argv, rc via
MOCK_IWPRIV_RC; mock-datconf-barrier makes both radios' writes precede the
reload. Concurrent setups -> one bare down, one bare up, two iwpriv calls (H1c: `set SSID=`);
unchanged .dat -> zero wifi calls; iwpriv rc 1 -> PROFILE_NOT_APPLIED.

## H1c (#12): live SSID key is `SSID=`, verify via iwinfo ESSID

Evidence (v3.2.2 flashed, 2026-11-29): netifd logs for every radio at every
boot: `mtwifi: iwpriv rai0 set SSID1=dlink_... failed` / `set (8BE2): Invalid
argument` / `Device setup failed: PROFILE_NOT_APPLIED`; netifd retries then
marks radio0+radio1 `up:false, retry_setup_failed:true` while the card is
beaconing (carrier 1, clients connected). On the device `iwpriv rai0 set
SSID1=<x>` -> rc 255 "Invalid argument" (SSID1 is a .dat key, not an iwpriv
command); `iwpriv rai0 set SSID=<x>` -> rc 0 and takes effect. `iwinfo rai0 info`
prints `rai0      ESSID: "dlink_DWR-2000M-5G-XXXX"` as its first line. A bare
whole-card reload alone gives both bands the correct .dat SSIDs.

Change (mtwifi.sh): `mtwifi_live_ssid` uses `set SSID=`. New
`mtwifi_live_ssid_get` reads the live ESSID from the first line of
`$MTWIFI_IWINFO <if> info` (default `iwinfo`). After carrier: live == wanted ->
OK, no iwpriv call; else `set SSID=`, sleep 2, re-read; still different ->
`mtwifi: <if> beacons '<live>' not '<ssid>'`, PROFILE_NOT_APPLIED, marker
removed. iwinfo absent or no ESSID line -> `mtwifi: iwinfo unavailable, trusting
iwpriv rc` and the iwpriv rc decides. The .dat SSID1 re-read stays.

Tests: tests/mock-iwinfo (ESSID from `$MOCK_IWINFO_DIR/<if>.essid`); mock-iwpriv
rejects `set SSID1=` (rc 255 + device line), accepts `set SSID=` and flips the
essid file. Checks: live correct -> no iwpriv; wrong -> one `SSID=` call, no
`SSID1=`; stays wrong -> PROFILE_NOT_APPLIED + marker removed; iwinfo missing ->
rc fallback; SSID with spaces round-trips.

Hardware checklist: `ubus call network.wireless status` -> radio0/radio1
`up:true`, `retry_setup_failed:false` after a cold boot.

## H2 - mt6890-wifi: drop the bare `wifi up` retry loop

Evidence: at boot netifd (radio0 + radio1 setups) and the v3.1 relic
`/etc/init.d/mt6890-wifi` (bare `/sbin/wifi up` every 15 s, up to 10x) all
re-init the single MT7915D card; overlapping runs left radio1 on the factory
.dat. Change: start_service is a no-op that logs `netifd owns Wi-Fi bring-up
(v3.2.2)`; only stop_service (`/sbin/wifi down`) remains. Stock never raced:
stock-root/etc/init.d/network reloads the card once (`/sbin/wifi reload_legacy`,
lines 33/46; `wifi down` at line 38). Test: tests/wifi-boot.sh rewritten (no
`wifi up` in the file, no loop/procd one-shot, start_service logs, sh -n).

Maintainer tweak (issue #12, same commit): `MTWIFI_UP_WAIT` default 10 -> 25 s in
mtwifi.sh (both places); a whole-card reload was observed to take up to ~15 s
on hardware.

## H3 (issue #8): Wi-Fi LED follows carrier

Evidence: mt_wifi never sets operstate (`/sys/class/net/ra0|rai0/operstate`
reads `unknown` always), so v3.2.1 G6 (operstate == up) never lit the LED.
`carrier` reads 1 while the AP beacons; `ip link` shows UP,LOWER_UP. Change
(mt6890-leds): LED on iff ra0 or rai0 carrier == 1; only when the carrier file
is unreadable, the IFF_UP bit (0x1) of `<if>/flags` decides; operstate is never
read. Written only on change. Tests (tests/leds.sh L6): fixtures use
operstate=unknown always; carrier 0/1 toggles; carrier missing + flags 0x1003 ->
on, 0x1002 -> off; operstate=up + carrier=0 -> off.

## H4 luci.mt6890: both RIL signal formats; busybox hostname

Evidence: the RIL log has two shapes. LTE `hlos_nw_fill_signal_info_ind:2486,
ss_rsrp 102,ss_rsrq 12,rssnr 45, cqi 11`; NR `...:2526, NR ss_rssi 16,ss_rsrq 12
ss_rsrp 92,ss_sinrs 10` (double space, leading NR token). The old parser read
only rssnr/cqi, so NR gave snr/cqi null. NOT IN STOCK (stock has its own UI).

Change (package/luci-app-mt6890/root/usr/libexec/rpcd/luci.mt6890): take the
LAST matching logread line; NR (` NR ` token or ss_sinrs) -> snr=ss_sinrs,
cqi=null, rat="NR"; else LTE -> snr=rssnr, cqi=cqi, rat="LTE". rsrp/rsrq are
magnitudes, negated; snr signed as printed. Unparsable -> all null (rat null).
New `signal.rat` field (string or null).

Tests (mtkmipc/tests/target-image.sh, H4 block, via mocked logread): LTE line,
NR line, neither -> nulls, LTE-then-NR -> NR wins, NR-then-LTE -> LTE wins,
negative ss_sinrs.

hostname: the busybox `hostname` applet is missing on the device (`-ash:
hostname: not found`). Applets live in .config, not the kernel config; .config
is NOT edited here. Maintainer must set: CONFIG_BUSYBOX_CONFIG_HOSTNAME=y
(printed by the target-image.sh self-audit). luci.mt6890 already reads
/proc/sys/kernel/hostname first.

## #10 opkg feeds dead on the device: self-hosted signed core feed + a53 arch feeds

Evidence (measured): all six stock distfeeds URLs 404. Upstream has
no mt6890 target and no aarch64_cortex-a55 arch feed (only aarch64_cortex-a53
and aarch64_generic, HTTP 200), so `opkg update` fetched 0 lists. a53 packages
run on a55 (same ABI); opkg refuses them only over the arch string. NOT IN STOCK.

Change:
- /etc/opkg/distfeeds.conf is a file in target/linux/mt6890/base-files/etc/opkg:
  `mt6890_core` = https://github.com/Mr-JoE1/openwrt-mt6890/releases/download/<port version>
  (opkg appends /Packages.gz) + openwrt_{base,luci,packages,routing,telephony}
  on releases/24.10.8/packages/aarch64_cortex-a53/. The placeholder
  @MT6890_PORT_VERSION@ is replaced at image build with MT6890_PORT_VERSION
  read from etc/mt6890_release (target/linux/mt6890/base-files.mk), so the
  stamp and the feed URL cannot drift.
- Mechanism (deterministic): package/base-files/Makefile copies the target
  base-files tree, runs Package/base-files/install-target, then APPENDS
  FeedSourcesAppendOPKG to distfeeds.conf. base-files.mk redefines that macro
  to a no-op, so nothing stock is appended whatever CONFIG_VERSION_REPO /
  PER_FEED_REPO say. (CONFIG_CLEAN_IPKG=y still removes the file as before.)
- package/system/opkg/files/opkg.conf (sole owner of /etc/opkg.conf; the
  Makefile appends `option check_signature` under CONFIG_SIGNATURE_CHECK) adds
  arch all 1, noarch 1, aarch64_cortex-a53 10, aarch64_cortex-a55 15. opkg
  prefers the HIGHER number (libopkg/pkg.c compare, pkg_hash.c max prio), so
  our a55 packages win over a53. Listing arches replaces opkg's built-in
  default list; hence all/noarch are explicit.
- scripts/publish-feed.py uploads the feed dir as flat release assets.

Release procedure:
1. Build; bin/targets/mt6890/vk419/packages/ holds *.ipk, Packages, Packages.gz,
   Packages.manifest, Packages.sig (key-build, 289669337fb2f83a, already in the image).
2. Create the GitHub release for the tag equal to MT6890_PORT_VERSION
   (etc/mt6890_release), e.g. v3.2.1.
3. `GITHUB_TOKEN=... python3 scripts/publish-feed.py --tag vX.Y.Z`
   (`--dry-run` first: lists files and sizes, no network). Existing assets
   with the same size are skipped.
4. On the device: `opkg update` must report 6 lists (mt6890_core + 5 openwrt_*).
   Image and release tag must carry the same version or the core URL 404s.

## #13 LuCI Wireless page read-only: libiwinfo mt_wifi backend

Problem: stock libiwinfo here is built with BACKENDS="nl80211". mt_wifi is a
closed WEXT-only driver (ra0 2.4G, rai0 5G; apcli0/apclii0 client vifs), so
iwinfo found no backend: LuCI Wireless showed no device info, no encryption
choices, no associated stations (page read-only).

Change: package/network/utils/iwinfo/patches/200-mtwifi-backend.patch (applies
after 100-multi_radio.patch) adds iwinfo_mtwifi.c, registers mtwifi_ops before
wext_ops in backends[], exports a htmode stub in wext_ops, and the package
Makefile now builds BACKENDS="nl80211 mtwifi" (PKG_RELEASE 2). What LuCI/rpcd
gets: devices (ra0, rai0), info (mode, channel, frequency, bitrate, signal,
ssid, bssid, country, hardware name "MediaTek MT7915D (mt_wifi)"),
encryption (from the .dat AuthMode/EncrypType, WPA2/SAE shown), htmodelist,
hwmodelist, freqlist and countrylist (from country channel tables), assoclist
(driver station table) and scanlist (iwpriv get_site_survey ioctl).

Station-table stride correction (evidence: disassembly of stock D-Link
ioctl_helper.so, StaInfo): ioctl SIOCIWFIRSTPRIV+0x1F (0x8BFF), buffer
calloc(0x5698) = 8 + 554 * 40, entries at tab + 8 + i * 40 (stride computed
as n*5<<3). Per entry: MAC +1, AvgRssi0..3 int8 at +0xC..+0xF, ConnectTime
u32 +0x10, LastTxRate u16 +0x14. The x28 patch uses 0x7938 / 56 (another
driver build); same field offsets, but a 56-byte stride would misread every
entry after the first on our driver. Set to 0x5698 / 40.

Origin: zlt-x28-openwrt (mralinp, Ali Naderi Parizi, commit 6a0e08a,
2026-11-26), GPL-2.0 like iwinfo, tested on x28 hardware. Adapted: table
constants, hardware_name, Origin header; everything else unchanged.

.config additions (maintainer; also in ../build/config-v3.2.2-adds.txt):
CONFIG_PACKAGE_iwinfo=y, luci-app-sqm, luci-app-statistics, luci-app-nlbwmon,
luci-app-upnp, luci-app-ddns, luci-app-wol, luci-app-attendedsysupgrade
(each CONFIG_PACKAGE_<name>=y).

Hardware checklist:
- `iwinfo` CLI shows Type mtwifi for ra0 and rai0.
- LuCI Wireless Security tab offers encryption choices.
- Connected phones appear in the Associated Stations list with RSSI.
- `ubus call iwinfo devices` lists ra0 and rai0.

## #13b iwinfo mtwifi: ship channel/region tables (5 GHz freqlist empty, LuCI form blank)

Evidence (v3.2.2 flashed): `iwinfo rai0 freqlist` -> "No frequency
information available"; `iwinfo rai0 scan` printed nothing; `iwinfo ra0
freqlist` -> 13 channels. LuCI Wireless edit form showed no Operating
frequency block and encryption stuck on "No Encryption" although
`iwinfo ra0 info` reported mixed WPA2/WPA3 PSK/SAE (CCMP). Cause: the backend
fopen()ed /usr/share/x28-wifi/{channels5,regions} (ZLT X28 data, never
shipped), and the X28 channels5 has no row 18 anyway (device .dat:
CountryCode=AE CountryRegion=1 CountryRegionABand=18).

Fix: package mt6890-mtkwifi now installs /usr/share/mt6890-wifi/
{channels5,channels2,regions}; the patch reads them (all x28-wifi paths gone).
- channels5 (31 rows, regions 0-22,30-37) and channels2 (11 rows) are
  generated from the stock D-Link Lua table usr/lib/lua/mtkwifi.lua
  ChannelList_5G_All / ChannelList_2G_All (per-channel region bitmaps).
  Row 18 = 36-64 100-116 132-140 (16 channels incl. 100 and 140); 2.4 GHz
  row 1 = 1..13.
- regions = X28 country->region map (181 rows, same driver family) with ONE
  edit: `AE 1 21` -> `AE 1 18`, matching the stock profile of this device.
- freqlist: 2.4 GHz reads the CountryRegion row of channels2 (fallback 1..13
  if file/row missing); 5 GHz falls back to row 1 when the ABand row is
  missing, returns -1 only when channels5 itself is missing.
- DFS: iwinfo_freqlist_entry has `restricted` in this iwinfo version, so
  channels 52-64 and 100-144 get restricted = 1.
- Scan parser: mtwifi_scan_line already matches the device header (Ch at col
  4, SSID 33 wide at col 8, BSSID col 41, Security col 61, "Siganl" column
  parsed as a token); unchanged. By design a call starts a PartialScan and
  returns nothing until it finishes (about 11 s 2.4G / 18 s 5G, then cached
  60 s), so the first `iwinfo rai0 scan` is empty; re-run after ~20 s.
- Tests: iwinfo-backend.sh (+ table/Makefile/AE checks, aarch64 cross-compile
  with -Wall, zero warnings). run.sh: 218 passed, 0 failed.

Hardware checklist:
- `iwinfo rai0 freqlist` lists 16 channels incl. 100 and 140 (DFS ones flagged).
- LuCI Wireless edit form shows the channel list + width + encryption
  "WPA2-PSK/WPA3-SAE Mixed Mode".
- `iwinfo rai0 scan` twice, ~20 s apart: second call lists neighbours.

## H1d - mtwifi: IFNAME_MISSING raced the card load at boot (#12)

Hardware evidence (v3.2.2 build #8, cold boot, full logread with log_size=2048):
21:18:33 netifd: radio1 (4739): Device setup failed: IFNAME_MISSING
21:18:33 netifd: Wireless device 'radio1' setup failed, retry=0 / is now down
21:18:33 netifd: radio0 (4738): rai0 No such device   (x12, radio0 doing the whole-card load under the flock)
21:18:52 netifd: Wireless device 'radio0' is now up

Root cause: drv_mtwifi_setup() checked /sys/class/net/<ifname> before the
card was loaded. At boot netifd starts both handlers in the same second and
the vendor driver creates ra0/rai0 only when the card loads (~19 s), so radio1
failed, and netifd never retries (retry_setup_failed). The card then beaconed
both bands but radio1 stayed up:false.

Fix (mtwifi.sh only): the early IFNAME_MISSING check is removed. The apply
path (render .dat, flock, reload only if the marker is stale, wait_up, live
SSID verify) now handles an interface that appears after the reload.
mtwifi_wait_up tests the sysfs dir first (non-zero when absent or carrier!=1);
after the wait an absent ifname reports IFNAME_MISSING with
"mtwifi: <if> did not appear within <N>s" (carrier failures stay DRIVER_BUSY).
The second handler, after the flock, still skips the reload when the marker
exists and is not older than its band's .dat (mtwifi_card_stale, unchanged).
Tests: mock-wifi-boot creates ra0+rai0 on `wifi up`; run.sh section "H1d"
covers (a) absent->OK, (b) never appears->IFNAME_MISSING + marker removed,
(c) two handlers, one reload, (d) one IFNAME_MISSING, after the wait_up call.

Hardware checklist:
- cold boot: logread shows no IFNAME_MISSING; ubus call network.wireless status -> both radios up:true without any manual action; LuCI Wireless Overview shows both radios active

## #13c - LuCI Wireless Security offered only "No Encryption" (hwtype mtwifi)

Evidence (build #8): Network -> Wireless -> Edit -> Wireless Security listed only "No Encryption (open
network)" although UCI had encryption=sae-mixed and iwinfo reported mixed WPA2/WPA3 PSK/SAE (CCMP).
Saving that form would have written encryption=none.
Cause: feeds/luci/modules/luci-mod-network/htdocs/luci-static/resources/view/network/wireless.js:1326-1461
fills `crypto_modes` only for hwtype 'mac80211' (1328, WPA3 gated on L.hasSystemFeature('hostapd'), absent
here) and 'broadcom' (1455); for 'mtwifi' only ['none'] (1463) was pushed.
Fix: quilt patch luci-patches/001-mtwifi-encryption-modes.patch adds `else if (hwtype == 'mtwifi')` after the
broadcom branch: psk2 (35), sae (31), sae-mixed (30), psk-mixed (22). Plain `psk` (WPA-PSK) is NOT offered:
mtwifi.sh mtwifi_crypto() (lines 172-182) has no mapping for it (UNSUPPORTED_ENCRYPTION), and the task says
to drop rather than add handler code. No EAP/WEP/OWE. The cipher/key/ppsk dependencies in wireless.js are keyed
on the encryption value, not hwtype (cipher: psk, psk2, psk-mixed; key: psk2, psk-mixed, sae, sae-mixed), so
they already follow; encr.validate/crypto_support are mac80211-only and not referenced.
Patch location: tracked copy package/mt6890-mtkwifi/luci-patches/; the build picks it up from
feeds/luci/modules/luci-mod-network/patches/ (see Build configuration for the cp step). feeds/luci is a git
checkout (cac97ed6), left with the untracked patches/ dir so this build applies it; wireless.js itself is unmodified.
Template: vendor-mtwifi-fw mt7915.dbdc.b0.dat / b1.dat line 93 CountryCode FR -> AE (CountryRegion=1,
CountryRegionABand=18 unchanged); the handler-rendered overlay copy is what normally runs. package/vendor/ is
gitignored (vendor bytes, untracked), so this edit is in the working tree only, NOT in the commit; tests/luci-patch.sh checks it.
Tests: tests/luci-patch.sh (wired into run.sh): patch dry-run applies, `hwtype == 'mtwifi'` once, 'sae-mixed' in
branch, brace balance via awk (no JS parse), every offered value is mapped by the handler, both .dat AE not FR.

Hardware checklist:
- LuCI Wireless -> Edit -> Wireless Security lists WPA2-PSK, WPA3-SAE, WPA2-PSK/WPA3-SAE Mixed Mode, WPA-PSK/WPA2-PSK Mixed Mode, No Encryption (plain WPA-PSK omitted: handler cannot map it); current value shows WPA2-PSK/WPA3-SAE Mixed Mode
