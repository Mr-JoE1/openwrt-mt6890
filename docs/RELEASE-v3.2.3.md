# v3.2.3 — the security-practitioner catalog, validated on the device (2026-12-01)

Image: `release/img.bin` — factory-rootfs UBI, 67,108,864 bytes,
sha256 `fd4006f622535c92` (full hash in `release/img.bin.sha256` on the release page).
250 packages, 18.8 MiB squashfs.

## What this release is

v3.2.2 proved the platform (cellular, Wi-Fi, A/B upgrade, LuCI). v3.2.3 turns it into a router for people who use Kali:
every package that the vendor 4.19.205 kernel can actually support is in the image and was **exercised on the device**,
not just installed. Nothing in the catalog reports green while doing nothing — that was the acceptance rule.

## The kernel question, settled with evidence

The vendor kernel is a binary we never rebuild, so OpenWrt's `kmod-*` packages cannot be built for it. Instead
`scripts/kmod-provides.py` reads the device's `/proc/config.gz` (6,084 options, 1,454 `=y`) and the 136 shipped `.ko`
files, matches them against OpenWrt's 1,802 `KernelPackage` definitions and emits
`target/linux/mt6890/kmod-provides.txt` — 145 kmod names the kernel satisfies (TUN, XFRM/ESP/AH, PPPoL2TP, GRE, ifb,
fq_codel/HTB, conntrack/NAT/raw/mark, ipset, crypto-*, usb-storage, vfat). The `vendor-kernel-4.19.205` package carries
them as `Provides:` so opkg resolves OpenVPN, strongSwan, SQM, mwan3 and the iptables extras without a single fake
module. Run `scripts/kmod-provides.py --explain <name>` for the reason behind each entry.

Proven **absent** (not shipped, not claimed): in-kernel WireGuard, nftables/fw4 (and therefore `pbr`, banIP), `sched-cake`,
`xt_policy` (strongSwan's `updown` plugin), `xt_TPROXY`, `xt_NFLOG`, VXLAN, 802.1Q, usb-serial/cdc-acm.

## In the image

| Group | Packages |
|---|---|
| VPN | openvpn-openssl + luci-app-openvpn; strongswan swanctl/charon + 19 plugins + luci-app-strongswan-swanctl (IKEv2 client, kernel-netlink); xl2tpd |
| Shaping / failover | sqm-scripts (`package/mt6890-sqm-scripts`: cake dependency removed, fq_codel + simple.qos, queue bound to the cellular WAN device by an iface hotplug) + luci-app-sqm; mwan3 + luci-app-mwan3 |
| DNS / privacy | https-dns-proxy + LuCI (DoH on 5053/5054), adblock + LuCI |
| Services | acme + LuCI, HTTPS LuCI (px5g-openssl), ttyd + LuCI, luci-app-commands, watchcat + LuCI, vnstat2 + LuCI, openssh-sftp-server |
| Diagnostics | nmap, tcpdump-mini, iperf3, mtr, socat, bind-dig, ethtool, ip-full, tc-full, ipset, iptables-mod-{conntrack-extra,filter,nat-extra,ipopt} |

Installable later with `opkg` from the official `aarch64_cortex-a53` feeds (same ABI): tailscale, zerotier, tor,
python3-light, nmap-full.

ExpressVPN and similar providers: import the provider's OpenVPN `.ovpn` + service credentials in LuCI → VPN → OpenVPN.
Expect ~60–100 Mbit/s through a single AES tunnel on this SoC.

## What changed under the hood

- **Vendor packages take `lua`, `libstdc++` and `nixio.so` from OpenWrt 24.10** instead of the stock copies (identical
  Lua 5.1.5 ABI; GLIBCXX_3.4.32 is a superset of the 3.4.24 the modem daemons need; 24.10's nixio exports every call the
  stock Wi-Fi Lua stack uses). Found by the new pre-build gate `make package/install` — the dependency gate cannot see
  file clashes, and build #10 compiled all 109 new packages before failing on them.
- **LuCI cache-busting fixed in the Argon theme**: `head.ut` now appends the opkg status mtime to `luci.js?v=` like upstream,
  so a browser picks up the new LuCI modules after a flash instead of serving the previous image's JavaScript.
- **Release feed never carries D-Link binaries**: `scripts/publish-feed.py` excludes `vendor-*`, regenerates and signs a
  filtered index, and asserts the asset list. The v3.2.2 feed was regenerated with it.
- `package/vendor/*/Makefile` and the README are now tracked (only `files/` stays ignored) so a fresh clone builds after
  `scripts/import-stock.sh`.
- `strongswan-charon` is listed explicitly — `strongswan-swanctl` does not pull the daemon.

## On-device validation

`scripts/device-validate.sh` (POSIX sh, runs on the router, non-destructive, restores service state on exit) —
102 checks in 7 groups. Final image, slot B, after a cold power cycle: **99 passed, 0 failed, 3 skipped**:

- CORE: stamp, boot slot, both radios up, 0 `IFNAME_MISSING`, sticker SSIDs, Wi-Fi LED, Lua/nixio/libstdc++, `mtk_netagent`,
  ubus liveness, opkg signatures.
- LUCI: menu + ACL + view for all 12 apps, every admin page rendered through a real session, `luci.js?v=…-<mtime>`.
- VPN: loopback OpenVPN p2p over `tun` ("Initialization Sequence Completed" on both ends), charon answers
  `swanctl --stats`, `ip xfrm`, xl2tpd + `/proc/net/pppol2tp`.
- QOS: SQM on the real WAN device (`uci sqm.@queue[0].interface` == `network.interface.wan` `l3_device`), fq_codel + ifb,
  mwan3, vnstat.
- DNS: DoH listeners on 5053/5054, resolution through them, adblock.
- DIAG: nmap, tcpdump, iperf3 loopback (~9 Gbit/s), mtr, dig, ethtool, ipset, conntrack, ttyd on 7681, sftp, acme, HTTPS on 443.
- RES: memory, overlay, load, no Oops/segfault/OOM.

Skips: `CORE-15` (the core feed is published after validation, by design), `VPN-ovpn-ping` (default INPUT policy, tunnel
itself initialised), `RES-load` (sampled within the 10-minute boot settle).

Run it yourself after flashing: copy the script to `/tmp` and `sh /tmp/device-validate.sh` (`--list`, `--only GROUP`, `-q`).

## Known issues

- [#9](https://github.com/Mr-JoE1/openwrt-mt6890/issues/9) USB Type-C AT port — narrowed to the USB gadget side; the kernel
  has no usb-serial/cdc-acm.
- Anything that wipes `/tmp/*` removes `/var/run/ubus/ubus.sock` (ubusd keeps running, every ubus client fails, `sysupgrade`
  says "Failed to connect to ubus"). Don't; the validator's `CORE-00` catches it and the recovery is in the notes.

## Upgrade

From v3.2.x: copy `release/img.bin` to the router's `/tmp`, run `sysupgrade -n /tmp/img.bin` (writes the inactive slot
and reboots into it), then `mt6890-bootctl confirm` once it is reachable. From stock: `scripts/dwr2000m-flash.sh`.
Then `opkg update` → 6 lists, signatures verified.

Details per item: `docs/NOTES-v3.2.3.md`.
