# Security

## Reporting

Report vulnerabilities privately through **GitHub → Security → Report a vulnerability** on this repository, or by e-mail
to the maintainer listed in the commit log. Include the release (`cat /etc/mt6890_release`), `mt6890-bootctl status` and
how to reproduce. You will get an acknowledgement within 7 days.

Please do not open public issues for anything that gives network access, code execution or persistence on the router.

## Scope

- The port's own packages (`package/mt6890-*`), the target (`target/linux/mt6890`), the installer, the flasher, the
  release feed and the published images.
- Not in scope: the vendor kernel, modem firmware and Wi-Fi driver (the device's own, unchanged), and upstream OpenWrt
  24.10 packages — report those to [OpenWrt](https://openwrt.org/docs/guide-developer/security).

## Defaults you should know

- The image ships with **no root password**; SSH and LuCI listen on the LAN. Set a password on first login (`passwd`).
- Stock firmware: the installer enables the stock SSH switch (dropbear password auth) to flash. If you keep the stock
  slot, turn it back off in the stock UI (*More → Service → SSH*) when you are done.
- Images and the release feed are signed; `opkg` verifies 6 signatures. Compare any downloaded image with the release's
  `sha256sums.txt` before flashing.
