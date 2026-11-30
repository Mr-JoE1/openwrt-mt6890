# v3.2.3 — VPN, QoS, failover, diagnostics on the vendor kernel

## Scope

"A router for people who use Kali": VPN, QoS, failover and diagnostics on the vendor 4.19 kernel
(see TASK-v3.2.3.md). P0 release hygiene (R1 publish-feed exclude, R2 LuCI cache-busting, R3 version
bump), P1 kernel-feature stubs (K0 track package/vendor Makefiles, K1 kmod-provides from evidence,
K2 sqm-scripts without cake), P2 package catalog, P3 #9 (USB Type-C AT port, needs a hardware probe).

## Commits (0396702..HEAD)

- R1 8069b2d publish-feed exclude vendor-*
- R2 luci-theme-argon JS loader URL versioning

## Build configuration

Start from the previous build's config, as for v3.2.2 (recipe from NOTES-v3.2.2.md):

```
cp bin/targets/mt6890/vk419/config.buildinfo .config; printf 'CONFIG_PACKAGE_iptables-zz-legacy=y\nCONFIG_PACKAGE_ip6tables-zz-legacy=y\n' >> .config; make defconfig
```

Config additions and the LuCI feed patch step are added per item (R2, P2); see NOTES-v3.2.2.md for
the v3.2.2 lines, which remain in effect. After defconfig check that `grep CONFIG_TARGET_mt6890 .config`
still matches (ath79 no-op warning, NOTES-v3.2.2.md).

K2 (sqm without cake): after EVERY `./scripts/feeds install` run `rm -f package/feeds/packages/sqm-scripts`
(the local `package/mt6890-sqm-scripts` replaces it), then append `../build/config-v3.2.3-adds.txt`
(`CONFIG_PACKAGE_sqm-scripts=y`, `CONFIG_PACKAGE_luci-app-sqm=y`) before `make defconfig`.

## Release procedure

1. Build.
2. Run verify-image on the result.
3. Flash the slot, boot, and confirm the device is up on v3.2.3.
4. Gate before publishing: `sh scripts/tests/publish-feed.sh` (must end `0 failed`).
5. Only then publish the feed (vendor-* is excluded by default and the index is regenerated and
   signed without it; the run ends with `ASSETS OK <n>`, exit 2 means a bad asset list):
   `python3 scripts/publish-feed.py --tag v3.2.3 --token-env GITHUB_TOKEN`
   Preview with `--dry-run` (no token, no network; prints the temp dir holding the filtered feed).
6. On the device `opkg update` must report 6 lists (mt6890_core + 5 openwrt_*).

## Hardware checklist

- [ ] R2: after flashing, Edge with the previous image's LuCI open shows the new wireless form after a normal reload (no private window)
- [ ] K2: on device: `sqm start; tc qdisc show dev ccmni2 | grep -c fq_codel` >= 1; LuCI SQM page lists simple.qos
- [ ] K3b: on device: `lua -e 'local n=require("nixio"); print(n.getpid())'` prints a pid
- [ ] K3: on device after flash: `lua -v` prints Lua 5.1.5; `ls -la /usr/lib/libstdc++.so.6` -> 6.0.32; mtk_netagent running (ps); Wi-Fi up:true x2 (the vendor /sbin/wifi Lua path still works)

## Items

### R1 publish-feed: exclude vendor-*, filtered signed index, asset assertion

Evidence: publishing v3.2.2 uploaded every file in bin/targets/mt6890/vk419/packages/, including the
four `vendor-*_*.ipk` (D-Link kernel modules, modem stack, Wi-Fi firmware, compat libs) that the
README says are never distributed. They were deleted by hand, but the signed `Packages` index still
listed them.

- `scripts/publish-feed.py --exclude GLOB` (repeatable, default `vendor-*`, fnmatch on the basename).
- When an ipk was excluded: filtered feed in a temp dir (kept ipks, `scripts/ipkg-make-index.sh .`,
  Packages with the package/Makefile filter and the usign SHA-512 padding workaround
  `(64 + len) % 128 in (110, 111)` -> append two newlines, deterministic Packages.gz, filtered
  Packages.manifest, `usign -S -m Packages -s $OPENWRT_TOP/key-build`). Upload comes from there.
  Missing usign/key/mkhash fails (exit 2) before any upload.
- After upload the release assets are re-listed: no asset matches an exclude glob, Packages,
  Packages.gz, Packages.sig and Packages.manifest are present, count equals the kept files.
  `ASSETS OK <n>` or exit 2 with the offending names.
- Test: `sh scripts/tests/publish-feed.sh` (standalone, not wired into mtkmipc run.sh): fake feed of
  3 real minimal ipks + fake usign, dry-run only; 26 checks.
- The post-upload assertion is not exercised offline (needs the GitHub API); first real run is the
  v3.2.3 publish.

### R2 luci-theme-argon: version the JS loader URL with the opkg status mtime

Evidence: after flashing a new image, MS Edge kept running the previous image's LuCI JS modules
(wireless.js) even after a hard refresh; Firefox showed the new form. Upstream luci-base header.ut
uses `luci.js?v={# PKG_VERSION #}-{{ pkgs_update_time }}` (pkgs_update_time = mtime of the apk/opkg
db, runtime.uc:182, changes on every flash/install). Argon's head.ut replaced it with
`luci.js?v={{ version.luciversion }}-argon-{{ readfile(.../js-version) }}`, constant per Argon build,
and luci.js copies its own ?v= to every module request, so every flash served the same URLs.

- `package/luci-theme-argon/ucode/template/themes/argon/head.ut`: `-{{ pkgs_update_time }}` appended
  (js-version part kept). pkgs_update_time is set on self.env in runtime.uc, the same env header.ut
  uses unprefixed, so theme templates see it. The file is a tracked local file (no patches/ dir).
- `PKG_RELEASE` 20261124 -> 20261130 so the ipk changes; UPSTREAM file records the local change.
- Test (target-image.sh, source file only): head.ut `luci.js?v=` line has js-version and
  pkgs_update_time; PKG_RELEASE bumped.
- The earlier R2 plan (luci-mod-network PKG_RELEASE suffix) is superseded: the cause was the theme's URL.

### K0 track the package/vendor Makefiles

Evidence: `.gitignore` `/package/vendor/` ignored the whole tree, so the four package Makefiles were
untracked, the public repo had no package/vendor, and import-stock.sh dies without a Makefile: a fresh
clone could not build.

- `.gitignore`: `/package/vendor/` -> `/package/vendor/*/files/` (stock binaries stay ignored).
- Tracked: `package/vendor/{vendor-compat-libs,vendor-kernel-4.19.205,vendor-modem-stack,vendor-mtwifi-fw}/Makefile`
  + new `package/vendor/README.md`. No patches/ dirs exist.
- Scrub: no AX5HPO serial, MAC, 15-digit number, /home/ path or non-192.168.1.1 IP in the Makefiles
  (only hit: the `libkvcutil.so.1.0.0.0` filename, a version string, not an IP).
- Test (target-image.sh): `git ls-files package/vendor` is exactly 4 Makefiles + README.md, nothing under
  files/; `.gitignore` has `/package/vendor/*/files/` and no bare `/package/vendor/`.

### K1 generate the kmod PROVIDES list from the device kernel

Inputs: `../build/stock-kernel/config.txt` (sha256 7ab0951b...a9fcc, 6084 lines), the 136 shipped `.ko`
(`../build/verify-rootfs/lib/modules/4.19.205`), `package/kernel/linux/modules/*.mk` (+ `include/netfilter.mk`
for the `nf_add` file lists). `scripts/kmod-provides.py ... -o target/linux/mt6890/kmod-provides.txt`.

Rule: >=1 KCONFIG symbol; each symbol present with its state (`=y` must be y, `=n` unset, plain y|m;
other-arch symbols such as `_OCTEON`/`_SSSE3`/`_ARM` ignored when absent); each FILES `.ko` built in or
shipped (netfilter lists per symbol; other lists: any plain symbol =y counts as built in - approximation).
Unresolvable blocks (conditionals, `$(if/wildcard)`) are listed `# unresolved:` and never emitted.
`--explain kmod-x` gives the per-symbol verdict.

Counts: 968 KernelPackage blocks, 145 emitted, 19 unresolved. Expected names present: tun ipsec ipsec4
ipsec6 ifb ipt-core nf-nat nf-conntrack l2tp pppol2tp gre br-netfilter crypto-{cbc,hmac,md5,des,echainiv,
authenc}. NOT emitted (correct or manual): sched-cake, wireguard, nft-core, ipt-tproxy; vxlan (no vxlan.ko
shipped, VXLAN=m); ipt-ipset (ip_set_hash_ipmac.ko missing); kmod-8021q has no 24.10 KernelPackage
(VLAN_8021Q=y is built in, nothing to depend on).

Makefile: `VENDOR_KMOD_GENERATED` = `grep '^kmod-'` of the data file (not `grep -v '^#'`: a `#` on a make
assignment line starts a comment); PROVIDES = `kernel $(strip generated manual)`. Old hand lists are
gone; the 19 old names the generator does not emit stay in `VENDOR_KMOD_MANUAL` with a reason each:
bluetooth crypto-sha1 crypto-user cryptodev ebtables-watchers fs-ext4 ipt-ipset ipt-nat l2tp-ip libphy
mppe nat46 nf-conntrack-netlink nf-conntrack6 pppox sched sched-core sound-core swconfig. Union = 164
names, superset of the old 67. Test: `sh scripts/tests/kmod-provides.sh`.

### K2 sqm-scripts without cake: local package shadowing the feed

Why: `feeds/packages/net/sqm-scripts/Makefile` has `DEPENDS:=+tc +kmod-sched-cake +kmod-ifb ...`; the
vendor kernel has no NET_SCH_CAKE (not in kmod-provides.txt, cannot be built), so build #7 failed on it.
The kernel has fq_codel/htb/ingress/mirred built in and ships ifb.ko, which `simple.qos` needs.

What: `package/mt6890-sqm-scripts/Makefile` = the feed Makefile with identical PKG_NAME/VERSION/
SOURCE_VERSION/URL/MIRROR_HASH, `PKG_RELEASE:=1-mt6890`, DEPENDS `+tc +kmod-ifb +iptables +iptables-mod-ipopt`.
Install runs `sed -i -f files/simple-qos.sed` on the STAGED `/etc/config/sqm` only: the first `config queue`
gets `option qdisc 'fq_codel'` and `option script 'simple.qos'` (old qdisc/script options dropped, later
queues untouched). conffiles unchanged. luci-app-sqm is the unmodified feed package.

Precedence (include/scan.mk + include/scan.awk, read, make not run): scan.awk splits `find -L package` hits
into feeds/* and the rest; a non-feed package whose basename equals a feed one is written to the OVERRIDELIST
and dropped from the package list, so the feed copy is what gets built. The local directory name
`mt6890-sqm-scripts` differs from `sqm-scripts`, so it is NOT an override: both define Package sqm-scripts
and the later `$package{name}` in metadata.pm wins (feeds are listed last), i.e. the feed copy. Naming the
dir `sqm-scripts` would make scan.awk drop OUR copy. Deterministic choice: delete the feed symlink
(`package/feeds/packages/sqm-scripts`, git-ignored, regenerated by `feeds install`), done in this working
tree and recorded in Build configuration. Not verified by a make run (no make allowed).

Test: `package/mt6890-mtkmipc/tests/target-image.sh` K2 block (no cake string, +kmod-ifb kept, feed still
has cake, source lines identical, kmod-provides has ifb not cake, sed behaviour on a fixture).
Device check: see the K2 line in the Hardware checklist.

### R3 version bump v3.2.3
Stamp `MT6890_PORT_VERSION=v3.2.3`; D4/E4 assertions in target-image.sh and D4 in sysupgrade run.sh follow (sysupgrade 158/0, target-image 374/0).

### P2 catalog config gate (host)
`../build/config-v3.2.3-adds.txt` (55 lines) appended to config-v3.2.2.full → `make defconfig` → all 55 survive; 109 new packages; 0 `kmod-*` pulled that are not in `target/linux/mt6890/kmod-provides.txt`/VENDOR_KMOD_MANUAL; dropped `libustream-mbedtls` (→ openssl, HTTPS LuCI). `mtr` is a virtual name → `mtr-nojson`. Out: `pbr` (24.10 pbr depends on kmod-nft-core/nftables-json; no iptables variant), strongswan `updown` plugin (needs xt_policy), tailscale/zerotier/tor (opkg later, size). Result saved as `../build/config-v3.2.3.full`.

### K3 vendor packages: lua and libstdc++ from 24.10
Evidence (build #10, `make package/install V=s`, /tmp/pkginst.log):
- `check_conflicts_for`: vendor-mtwifi-fw conflicts with `lua` (it had a package-level conflict on lua and installed the stock /usr/bin/lua, Lua 5.1.5, liblua.so.5.1.5). `lua` is now pulled by luci-app-openvpn -> luci-compat -> luci-lua-runtime. 24.10 `lua` is the same 5.1.5 / SONAME.
- `check_data_file_clashes`: vendor-modem-stack ships /usr/lib/libstdc++.so.6, already owned by libstdcpp6 (nmap). Vendor is 6.0.24 (GLIBCXX_3.4.24); 24.10 GCC 13 is 6.0.32 (3.4.32), a superset; mtk_netagent needs 3.4.20.
- libustream-openssl20201210 vs libustream-mbedtls20201210 both in .config: config bug, handled outside this commit.

Fix: vendor-mtwifi-fw drops the conflict, adds `+lua`, no longer installs usr/bin/lua (datconf, sbin/wifi, lua modules, lib/wifi kept). vendor-modem-stack adds `+libstdcpp` and removes the staged stock libstdc++.so.6* (VENDOR_SKIP_LIBS). vendor-compat-libs/vendor-kernel: nothing to change (grep). Stock files stay in files/ unused. Test: target-image.sh K3 block.

Checklist: on device after flash: `lua -v` prints Lua 5.1.5; `ls -la /usr/lib/libstdc++.so.6` -> 6.0.32; mtk_netagent running (ps); Wi-Fi up:true x2 (the vendor /sbin/wifi Lua path still works).

**K3b** (`make package/install V=s` after K3, /tmp/pkginst3.log:753): `check_data_file_clashes`: luci-lib-nixio wants /usr/lib/lua/nixio.so, already provided by vendor-mtwifi-fw (luci-app-openvpn -> luci-compat -> luci-lib-nixio). The stock Lua stack (mtkwifi.lua, lib/wifi/*.lua, sbin/wifi) uses only nixio.{chdir,dup,exec,fork,getpid,open,signal,stderr,stdin,stdout,syslog}; 24.10 luci-lib-nixio exports all of them. Fix: vendor-mtwifi-fw stops installing the stock nixio.so (datconf.so, ioctl_helper.so kept) and adds `+luci-lib-nixio`. iwinfo/lucihttp/map_helper/ubus.so stay uninstalled. Test: K3b checks.

Checklist: `lua -e 'local n=require("nixio"); print(n.getpid())'` prints a pid on the device.

### Build #10 → #10c (v3.2.3 image)
- #10 (4496dba): all 109 new packages compiled (52 min) but rootfs assembly failed on file clashes invisible to the dependency gate: vendor-mtwifi-fw `CONFLICTS:=lua` + stock /usr/bin/lua vs `lua` (via luci-app-openvpn→luci-compat); vendor-modem-stack libstdc++.so.6.0.24 vs `libstdcpp` (via nmap); vendor nixio.so vs luci-lib-nixio; libustream-openssl vs -mbedtls (CONFIG_DEFAULT_* leftovers). Fixed by K3/K3b + .config; **new pre-build gate: `make package/install V=s` must be rc=0** (2 min, catches this class).
- #10b (8402b54): MAKE_RC=0, 249 packages, squashfs 18.8 MiB; audit found `strongswan-charon` is NOT pulled by strongswan-swanctl → added to adds file.
- #10c: image `f7e78670cf358a7a`, 250 packages, verify PASS, stamp v3.2.3, charon+swanctl+openvpn present. Release staged in `../build/release-v3.2.3/`.


### V1 scripts/device-validate.sh - on-device release validation
Run: `sshpass -p '' scp -O scripts/device-validate.sh root@192.168.1.1:/tmp/ && sshpass -p '' ssh root@192.168.1.1 'sh /tmp/device-validate.sh'`
Flags: `--list` (ids only, no device calls), `--only CORE|LUCI|VPN|QOS|DNS|DIAG|RES`, `-q`. Output `[PASS|FAIL|SKIP] id: what`, `RESULT: N passed, M failed, K skipped`, exit 1 on FAIL (last 3 probe lines shown).
Proves: stamp/bootctl, both radios up, lua/nixio/libstdc++, signed opkg feeds, LuCI login + every app page renders and the R2 cache-buster, OpenVPN loopback tunnel, strongSwan/xfrm, xl2tpd/pppol2tp, SQM fq_codel+ifb, mwan3/vnstat, DoH proxy resolving, diagnostics tools, ttyd, HTTPS, memory/overlay/load/kernel log.
Non-destructive: never edits network/wireless/firewall/dhcp/system, no wifi/reboot/sysupgrade/killall; services it starts are stopped at exit; /tmp/devval.$$ removed.
Cannot prove: Edge/browser cache behaviour, a real ExpressVPN tunnel (needs the user's credentials).
Host test: `sh scripts/tests/device-validate.sh` (paths checked against ../build/verify-rootfs).
V1c: first device run 81/19 → root causes A-F:
A. LuCI pages empty: plain `ubus session login` has no `token` value, dispatcher.uc session_retrieve rejects it → now `session set token` + `session get` verify; page() keeps uclient-fetch stderr (2 lines in the FAIL note).
B. VPN-ovpn-tun false pass: poll() is correct (returns last probe status); the tun9/tun8 `ip link` probe was transient/unreliable (devices gone when checked later) → /sys/class/net test plus log proof; openvpn exited on BF-CBC (OpenSSL 3) → one invocation `--cipher AES-256-CBC --auth SHA256`; both logs must show `Initialization Sequence Completed`; ovpn-ping SKIPs (INPUT DROP, tun in no zone) when the tunnel initialised.
C. xl2tpd -v exits non-zero → judge by `xl2tpd-1.` in output.
D. CORE-15: 5/6 signature checks = SKIP (mt6890_core unpublished), <5 FAIL.
E. RES-load judged on the load at script start (own iperf3/nmap/openvpn inflated the end value).
F. New QOS-sqm-waniface: sqm interface must equal wan l3_device; stats check runs on that device (device fix = K2b).
V1d: final image run 97/2/2 → regex + boot-settle + CORE-00. LUCI-R2-version regex anchors only the tail (`-argon-<hash>-<digits>$`, LuCI version carries a `~cac97ed` suffix); RES-load SKIPs when uptime <600 s (boot settle, load ~4.3); new CORE-00 (first check): `ubus list` >= 20 objects and /var/run/ubus/ubus.sock is a socket, else FAIL and the LUCI group SKIPs (a wiped /tmp removed ubus.sock → sysupgrade 'Failed to connect to ubus').

### K2b sqm: follow the cellular WAN device (ccmniN)
Evidence (device, #10c): shipped /etc/config/sqm had `queue 'eth1'`, interface eth1, 85000/10000. The WAN is the mtkmipc data call (ccmni0..2, index assigned by the modem), eth1 carries no WAN traffic, so SQM enabled in LuCI shaped nothing. Measured link ~156 down / ~40 up Mbit.
Fix (sqm-scripts 2-mt6890): `files/sqm-wan-iface` -> /etc/hotplug.d/iface/20-sqm-wan-iface (0644, sourced: body in a function, no top-level exit/return). On ifup/ifupdate of `wan` it sets `sqm.@queue[0].interface` to `l3_device`, commits, logs `sqm-wan`, and restarts sqm if enabled. `files/sqm-defaults.sed` renames the first queue to 'wan', download 150000, upload 40000, adds a header comment; enabled stays 0. Test: target-image.sh K2b block (sed run on ../build/verify-rootfs/etc/config/sqm copy).

Checklist: `uci get sqm.@queue[0].interface` equals `ubus call network.interface.wan status | jsonfilter -e '@.l3_device'`; after enabling SQM in LuCI: `tc -s qdisc show dev $(uci get sqm.@queue[0].interface) | grep Sent` is non-zero and increases during a download.

### I1: install.sh
What: `scripts/install.sh` v1.0.0, the PC-side one-line installer (`curl -fsSL https://mr-joe1.github.io/openwrt-mt6890/install.sh | sh`; flags `--router --release --dir --validate --dry-run --yes`). POSIX sh, needs ssh + curl/wget + sha256sum/shasum.
Why: stock dropbear has PasswordAuth off and only an ssh-rsa host key; users had no scripted way in. Flow: enable SSH via web `admin/more/ssh_switch` (password read with stty -echo, sent to curl on stdin, never stored), detect stock vs port over ssh, download + sha256-verify img, then stock -> `dwr2000m-flash.sh flash <GitHub URL> <sha>` (router fetches with TLS wget), port -> ssh-cat image + `sysupgrade -n`; reboot wait, `mt6890-bootctl confirm`, release banner.
Safety: type FLASH (skip only with --yes), `--dry-run` is read-only (prints would-run lines), private known_hosts (`~/.ssh/known_hosts_dwr2000m`, host key forgotten after reboot), sha mismatch refuses.
Test: `sh scripts/tests/install.sh` (fake ssh/curl/sha256sum shims, no network; 57 asserts: users admin/root, ssh-rsa options, no password in argv/files, mismatch -> no flash, ssh_get off -> switch on, dry-run no flash/sysupgrade, sh/dash -n).
Not covered: real device run (needs a router); OpenSSH < 7.6 gets StrictHostKeyChecking=no.
