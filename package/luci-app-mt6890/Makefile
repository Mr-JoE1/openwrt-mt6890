#
# Status > Cellular page for the DWR-2000M (MT6890), fed by an rpcd shell plugin.
# Modelled on feeds/luci/applications/luci-app-example.
#
# This is free software, licensed under the GNU General Public License v2.
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=Cellular status for the DWR-2000M (MT6890)
LUCI_DEPENDS:=+mt6890-mtkmipc +rpcd +jsonfilter
LUCI_PKGARCH:=all

PKG_LICENSE:=GPL-2.0
PKG_MAINTAINER:=Maher (Mr-JoE1) <https://github.com/Mr-JoE1/openwrt-mt6890>

# luci-app-example uses "include ../../luci.mk", valid only inside
# feeds/luci/applications/*; out-of-feed packages (luci-theme-argon,
# luci-proto-mtkmipc here) include it by its feed path.
include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
