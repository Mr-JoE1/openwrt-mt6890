# v3.2.0 — cellular data works end to end (2026-11-28)

First release validated on hardware from a **cold power cycle**: registration → data call → internet within about a minute
of power-on, with no manual intervention. Also the first release that carries LuCI with the Argon theme.

Image: `release/img.bin` — factory-rootfs UBI, 67,108,864 bytes,
sha256 `0870c42bb582f5df4edeee0166b93f790ff54a93442ae0f61b402c127874a7b1`.

## Method

Every change in this release was derived from a file-by-file comparison of the stock 19.07 vendor rootfs against v3.1.1,
one commit per gap, each commit citing the stock file and line it reproduces. Nothing was tuned by trial: where the port
deviates from stock it is written down in `docs/NOTES-v3.2.0.md` with the reason. 24 commits, mocked suites 698 / 158 / 99,
0 failures.

## What was wrong in v3.1.1 and what changed

**A — vendor data-path chain.** v3.1.1 started the modem (`ccci_mdinit`, `ql_ril_service`) but not the daemons that own
the data path. Stock runs `mtk_netagent` (AP↔modem interface handshake), `ql_netd`, `atci_service`/`atcid` and
`thermal_core`; without `mtk_netagent` the bearer is granted but no packet ever leaves. These binaries plus their
dependencies (`libstdc++`, `libqlnet`, `libqlril`, `cpe_sim`, `default_apn.json`, thermal profiles) are now imported from
the owner's stock dump (sha256-pinned) and started in stock order by `mt6890-modem`.

**B — dial sequence.** `proto mtkmipc` now runs the stock pre-dial gates in stock order: modem-exception check, IMEI
present, `mtk_netagent` registered on ubus, `check_ia`, `check_nw_status`, `data_call_act`, retry, link-up check,
`mtu_fix`. Bridge mode (`mode=2`) is refused rather than silently misconfigured.

**C — boot provisioning.** APN/PLMN are taken from the SIM via `apn_provision_by_sim` exactly as stock does; the
protocol owns the bearer (no duplicate activation from init scripts). v3.1.1 UCI is migrated on first boot.

**D — maintenance fixes.** LED poller leak (one instance, flock-guarded); `sysupgrade` proves the running slot from
`/proc/cmdline` and refuses when it cannot; `iptables`/`ip6tables` CLIs ship (fw3 chains are inspectable again);
`/etc/mt6890_release` version stamp; stock-style SIM slot selection service.

**E — LuCI.** Argon 3.2.0 vendored and pinned to upstream commit `5d6a6e8`, default theme, port version in the footer
of both themes; a single package owns each shipped file (opkg clash fixed).

**A4 / B6 — found on the first cold boot of v3.2.0.** The warm reboot after flashing had internet; the cold power cycle
did not. Cause: `mipc_wan_cli --data_call_act` activates the bearer and then waits for a global IPv6 address before
returning; the protocol's 10 s watchdog killed it, and the kernel never accepted router advertisements on `ccmni*`
because the stock `accept_ra=2` loop (`etc/init.d/mtk_netagent:10-12`) had not been ported. Fixed by porting the loop
(A4) and giving the dial call its own 60 s budget while every other MIPC call keeps 10 s (B6). Proven on device: with the
fix, cold boot → `wan up`, default route, DNS, 4/4 to 8.8.8.8.

## Validated on device

- Cold power cycle: registration `HOME`, bearer on `ccmniN`, default route, carrier DNS, ICMP to 8.8.8.8 and 1.1.1.1.
- A/B: both slots upgraded with `sysupgrade -n`; new slot comes up armed, `mt6890-bootctl confirm` disarms the fallback;
  slot proof fields (`cmdline_mtd`, `cmdline_part`, `booted`, `target`) correct on both slots.
- Wi-Fi 2.4 + 5 GHz APs up, clients connect; LAN → cellular NAT (`MASQUERADE` on the wan zone).
- `iptables v1.8.10 (legacy)`, Argon default theme, one LED service instance, ~325 MB RAM free.

## Known issues (tracked)

- [#8](https://github.com/Mr-JoE1/openwrt-mt6890/issues/8) Wi-Fi status LED stays off (LED is functional; driver missing).
- [#9](https://github.com/Mr-JoE1/openwrt-mt6890/issues/9) USB Type-C AT port dead; `atcid` exits because the USB gadget
  (`/dev/ttyGS0`) is not configured. Shell AT passthrough via `mipc_wan_cli --at_cmd_old` works.
- [#10](https://github.com/Mr-JoE1/openwrt-mt6890/issues/10) `opkg update` fails on the core feed URL (target does not exist
  upstream). The arch feeds are valid once a self-hosted core feed is configured.
- Reported, under investigation: after a reboot the modem may camp on LTE (`+COPS … ,7`, `+C5GREG: 0,0`) while NR-NSA
  was used right after flashing; the 4G/5G LEDs reflect the real RAT. Network-side or modem RAT-preference behaviour,
  not a data-path fault.

## Upgrade

From v3.x: copy `img.bin` to the router, `sysupgrade --test /tmp/img.bin`, then `sysupgrade -n /tmp/img.bin` (writes the
inactive slot, ~3 min). When it is back: `mt6890-bootctl status`, then `mt6890-bootctl confirm` before any further
reboot. From stock: `scripts/dwr2000m-flash.sh` (see the wiki Flash Plan).
