#
# LuCI protocol page for the MT6890 "mtkmipc" netifd proto (DWR-2000M).
# Modelled on feeds/luci/protocols/luci-proto-qmi.
#
# This is free software, licensed under the Apache License, Version 2.0 .
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=Support for MediaTek MIPC cellular WAN (DWR-2000M)
LUCI_DEPENDS:=+mt6890-mtkmipc

PKG_LICENSE:=Apache-2.0
PKG_MAINTAINER:=Maher (Mr-JoE1) <https://github.com/Mr-JoE1/openwrt-mt6890>

# qmi uses "include ../../luci.mk", valid only inside feeds/luci/protocols/*;
# out-of-feed packages (luci-theme-argon here) include it by its feed path.
include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
