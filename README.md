<div align="center">

<a href="https://github.com/Mr-JoE1/openwrt-mt6890">
  <img alt="OpenWrt 24.10 on the D-Link DWR-2000M A3" src="docs/brand/hero.png" width="100%">
</a>

<h3>OpenWrt 24.10 for the D-Link DWR-2000M A3 (MediaTek MT6890 · Dimensity T750)</h3>

<p><strong>A current, open OpenWrt on a 5G CPE the vendor stopped updating.</strong></p>

<a href="https://buymeacoffee.com/mrjo3" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy me a coffee" height="60" width="257"></a>

<p>Stock kernel and modem firmware stay. The userspace becomes OpenWrt 24.10.8 with LuCI,<br>a VPN / SQM / diagnostics catalog, and A/B slots that keep the stock firmware one reboot away.</p>

[![Latest release](https://img.shields.io/github/v/release/Mr-JoE1/openwrt-mt6890?sort=semver&display_name=tag&color=00c27a&label=release)](https://github.com/Mr-JoE1/openwrt-mt6890/releases/latest) [![OpenWrt](https://img.shields.io/badge/OpenWrt-24.10.8-00B5E2?logo=openwrt&logoColor=white)](https://openwrt.org/releases/24.10/notes-24.10.8) [![Validated on device](https://img.shields.io/badge/on--device%20checks-102%20·%200%20failed-00c27a)](scripts/device-validate.sh) [![Mocked tests](https://img.shields.io/badge/mocked%20tests-1426%20·%200%20failed-00c27a)](#tests) [![License: MIT](https://img.shields.io/github/license/Mr-JoE1/openwrt-mt6890?color=blue)](LICENSE) [![Platform](https://img.shields.io/badge/target-mt6890%2Fvk419-555)](target/linux/mt6890)

<p>
  <a href="https://github.com/Mr-JoE1/openwrt-mt6890/wiki"><b>📖 Docs</b></a> ·
  <a href="#install"><b>⬇️ Install</b></a> ·
  <a href="https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Stock-SSH"><b>🔑 Stock SSH</b></a> ·
  <a href="https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Recovery"><b>🛟 Recovery</b></a> ·
  <a href="docs/README-engineering.md"><b>🔬 Engineering</b></a> ·
  <a href="SECURITY.md"><b>🛡️ Security</b></a>
</p>

</div>

## Install

<div align="center">
<a href="https://www.youtube.com/watch?v=UjxqD_XZX-8" title="Watch the full install, first boot & recovery walkthrough">
<img src="https://img.youtube.com/vi/UjxqD_XZX-8/maxresdefault.jpg" alt="Watch: OpenWrt on the DWR-2000M A3 — full install walkthrough" width="70%">
</a>
<br><sub>▶ Full install, first boot &amp; recovery — 2:44</sub>
</div>

```sh
curl -fsSL https://mr-joe1.github.io/openwrt-mt6890/install.sh | sh        # Linux / macOS / WSL, PC on the router's LAN
```

Runs on your PC, not on the router. It finds the unit at `192.168.1.1`, enables SSH on the stock firmware if it is off
(you type the web-UI admin password into the prompt; it is never stored), downloads the release image and checks it
against the release's `sha256sums.txt`, then drives the on-device flasher — which writes **only the idle A/B slot**, reads
it back, and switches the boot record last. Nothing is written before you type `FLASH`.

> [!TIP]
> Prefer to do it by hand, or coming from an earlier release of this port? Manual flashing, upgrading, the stock SSH
> switch and rollback are in the **[Installing](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Installing)** guide.

<table>
  <tr>
    <td width="33%" valign="top">
      <h4>1 · Pre-flight</h4>
      <p>Checks that the unit is a DWR-2000M A3 on stock or on this port, turns on SSH through the stock web API, backs up the partitions it is about to touch.</p>
    </td>
    <td width="33%" valign="top">
      <h4>2 · Verified flash</h4>
      <p>The image is sha256-gated twice (on the PC and on the router), written to the idle slot, read back and compared. The boot record switches only after that.</p>
    </td>
    <td width="33%" valign="top">
      <h4>3 · First boot</h4>
      <p>Reboot, log in as <code>root</code>, <code>mt6890-bootctl confirm</code>. Cellular registers, both Wi-Fi APs come up on the sticker SSIDs, LuCI is on <code>http://192.168.1.1</code>.</p>
    </td>
  </tr>
</table>

## Why this port

5G CPEs ship with a quad-core SoC, an integrated 5G modem and AX3000 Wi-Fi, and a userspace that stops receiving
updates years before the hardware wears out. The DWR-2000M A3's stock firmware is OpenWrt 19.07 on a heavily patched
Linux 4.19.205. This port keeps the parts that cannot be rebuilt — the vendor kernel, the modem stack and the Wi-Fi
driver — and replaces everything above them with OpenWrt 24.10, as a regular source target (`mt6890/vk419`) whose kernel
step is a no-op. The result is one 64 MiB rootfs-only UBI image that goes into the inactive slot.

## Features

| | On the device (v3.2.3) |
|---|---|
| **5G / LTE data** | netifd protocol handler over the stock MIPC daemon: registration, bearer, IPv4/IPv6, APN from UCI, cold-boot to internet with no manual steps |
| **Wi-Fi (MT7915 DBDC, 2.4 + 5 GHz)** | netifd wireless handler for the proprietary `mt_wifi` driver; WPA2/WPA3 mixed, sticker SSIDs preserved, LuCI wireless page editable, Wi-Fi LED |
| **A/B sysupgrade** | `sysupgrade` writes the idle slot, keeps config, arms the preloader's tries counter; `mt6890-bootctl` confirms or rolls back; the stock firmware stays in the other slot |
| **LuCI** | 24.10 LuCI with the Argon theme, HTTPS, apps for every service below; cache-busting fixed so a flash never serves stale JavaScript |
| **VPN** | OpenVPN 2.6, strongSwan 5.9 (`swanctl`, IKEv2 client), xl2tpd — on the kernel's built-in TUN / XFRM / PPPoL2TP |
| **Shaping / failover** | SQM (fq_codel) bound to the real cellular WAN device, mwan3 |
| **DNS / privacy** | DNS-over-HTTPS (https-dns-proxy), adblock |
| **Services** | ACME, ttyd, watchcat, vnstat2, luci-app-commands, SFTP |
| **Diagnostics** | nmap, tcpdump, iperf3, mtr, socat, dig, ethtool, ip-full/tc-full, ipset, iptables extras |
| **opkg** | 6 signed feeds: the official 24.10 `aarch64_cortex-a53` feeds plus this port's core feed (same ABI; tailscale, zerotier, tor, python3 install from upstream) |

Every row is exercised by [`scripts/device-validate.sh`](scripts/device-validate.sh) on the router before a release:
**102 checks, 99 passed, 0 failed, 3 skipped** on v3.2.3 after a cold power cycle
([what the skips are](docs/RELEASE-v3.2.3.md#on-device-validation)).

<p align="center">
  <img alt="Field-notes flow: stock 4.19 kernel → OpenWrt 24.10 → LuCI, VPN, SQM; 102 checks on the router, 0 failed" src="docs/brand/social-preview.png" width="80%">
</p>

## What stays stock, and what cannot be added

The vendor kernel is a binary with `MODVERSIONS`; its modules import symbols that exist only in that vmlinux, so it is
never rebuilt. [`scripts/kmod-provides.py`](scripts/kmod-provides.py) reads the device's kernel config and the 136 shipped
modules and emits the 145 `kmod-*` names the kernel genuinely satisfies — those become `Provides:` of the vendor-kernel
package, so OpenWrt packages resolve without fake modules. What the kernel **does not** have is listed instead of faked:
in-kernel WireGuard, nftables/fw4 (so no `pbr`/banIP), `sched-cake`, `xt_policy`/`TPROXY`/`NFLOG`, VXLAN, 802.1Q,
usb-serial. Details: [Catalog](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Catalog).

## Quick start after the first boot

```sh
ssh root@192.168.1.1                 # no password until you set one: passwd
mt6890-bootctl confirm               # disarm the fallback for this slot
opkg update                          # 6 lists, 6 signatures
sh /tmp/device-validate.sh -q        # optional: the release validator on your unit
```

LuCI: `http://192.168.1.1` (and `https://`). Cellular status is under *Status → Cellular*; the APN under
*Network → Interfaces → wan*. OpenVPN providers: import the `.ovpn` under *VPN → OpenVPN*.

## Documentation

| | |
|---|---|
| [Installing](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Installing) | one-liner, manual first install from stock, upgrades between releases |
| [Stock SSH](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Stock-SSH) | how the stock firmware's SSH switch works and the three ways to flip it |
| [Recovery](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Recovery) | A/B fallback, going back to stock, the things that look broken but are not |
| [Validating](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Validating) | `device-validate.sh`: what the 102 checks prove |
| [Catalog](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Catalog) | what is in the image, what installs later, what the kernel cannot do |
| [Architecture](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Architecture) · [Porting Analysis](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Porting-Analysis) · [Lessons](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Lessons) | the engineering: no-op kernel target, UBI/A/B layout, MIPC, the reverse-engineering record |
| [Engineering README](docs/README-engineering.md) | hardware table, architecture, build from source, test suites, repository layout |
| [Release notes](docs/RELEASE-v3.2.3.md) | v3.2.3 — and [`docs/NOTES-v3.2.3.md`](docs/NOTES-v3.2.3.md) for the per-change evidence |

## Build from source

The port is a normal OpenWrt target: copy `target/linux/mt6890` and `package/mt6890-*` into a 24.10.8 tree, populate the
four `package/vendor/*` packages from **your own** unit's stock dump (the proprietary modules, modem userspace and Wi-Fi
firmware are never published), `make menuconfig` → *MediaTek MT6890 → Vendor 4.19 kernel → D-Link DWR-2000M A3*,
`make`. Full steps and the build gates in the
[Engineering README](docs/README-engineering.md#quickstart) and [Getting Started](https://github.com/Mr-JoE1/openwrt-mt6890/wiki/Getting-Started).

## Tests

1,426 mocked host-side cases across the three packages (`mtkmipc` 1009, `sysupgrade` 158, `mtkwifi` 259) plus the
`kmod-provides`, `publish-feed`, `device-validate` and `install` suites; `scripts/verify-image.py` audits every image
before it is tagged. Nothing is released without the on-device validator at 0 failed and a cold power cycle.

## Privacy & security

- No vendor binaries, serials, IMEIs, SIM or APN data, Wi-Fi keys or MACs are in this repository or its releases;
  the release feed is filtered and signed (`scripts/publish-feed.py`).
- The installer never stores your password and prints every command it is about to run; `--dry-run` changes nothing.
- The image ships with **no root password** and SSH on the LAN. Set one on first login. Report issues privately per
  [SECURITY.md](SECURITY.md).

## Contributing

Issues and PRs are welcome — a bug report with `logread`, `mt6890-bootctl status` and the `device-validate.sh` output
is the fastest path. The rules for changes are in [CONTRIBUTING.md](CONTRIBUTING.md). Other MT6890 / T750 devices
(Quectel RG500L family) share most of this design; open an issue with your unit's `/proc/mtd` and `uname -a`.

## Support

This port is built and maintained in spare time, on hardware the vendor abandoned. If it brought your
router back to life, you can [**buy me a coffee ☕**](https://buymeacoffee.com/mrjo3) — it funds the next
device teardown. Starring the repo and filing good bug reports helps just as much.

<div align="center">
<a href="https://buymeacoffee.com/mrjo3" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy me a coffee" height="54" width="231"></a>
</div>

## License

MIT for everything in this repository. The vendor kernel, modules, modem stack and Wi-Fi firmware keep their original
licenses and are not distributed here. Port by Maher ([@Mr-JoE1](https://github.com/Mr-JoE1)). Not affiliated with
D-Link or MediaTek.

<div align="center">
<br>
<sub>Built for a router the vendor left behind.</sub>
</div>
