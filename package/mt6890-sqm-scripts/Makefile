#
# mt6890 port: sqm-scripts WITHOUT the cake scheduler kmod.
#
# The D-Link DWR-2000M vendor kernel (4.19.205) has no NET_SCH_CAKE and it
# cannot be built (the kernel is a vendor blob), so the feed package's
# DEPENDS (the cake scheduler kmod) can never be satisfied (build #7 failed on it).
# The vendor kernel does have fq_codel/htb/ingress/mirred built in and ships
# ifb.ko, which is all simple.qos needs. This package builds the SAME upstream
# source as feeds/packages/net/sqm-scripts (identical PKG_SOURCE_*/HASH/VERSION),
# drops the cake dependency and ships /etc/config/sqm defaulting to
# simple.qos + fq_codel (piece_of_cake.qos/layer_cake.qos still need cake).
#
# It must REPLACE the feed package (same PKG_NAME): see NOTES-v3.2.3.md K2,
# `rm -f package/feeds/packages/sqm-scripts` after every `feeds install`.
#
# Copyright (C) 2014 OpenWrt.org
#
# This is free software, licensed under the GNU General Public License v2.
# See /LICENSE for more information.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=sqm-scripts
PKG_SOURCE_VERSION:=33a89d8e7f6c82acc0adced84cf5cd95447e6bb5
PKG_VERSION:=1.6.0
PKG_RELEASE:=2-mt6890

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/tohojo/sqm-scripts
PKG_MIRROR_HASH:=abe04270207177fb3ba4df103ffce3db4037d52d601ce1ce4e75206ad4b21377

PKG_MAINTAINER:=Toke Høiland-Jørgensen <toke@toke.dk>
PKG_LICENSE:=GPL-2.0-only

include $(INCLUDE_DIR)/package.mk

define Package/sqm-scripts
  SECTION:=net
  CATEGORY:=Base system
  DEPENDS:=+tc +kmod-ifb +iptables +iptables-mod-ipopt
  TITLE:=SQM Scripts (QoS, fq_codel/simple.qos; no cake)
  PKGARCH:=all
endef

define Package/sqm-scripts/description
 A set of scripts that does simple SQM configuration.
 mt6890 build: no cake kmod dependency, default script simple.qos.
endef

define Package/sqm-scripts/conffiles
/etc/config/sqm
/etc/sqm/sqm.conf
endef

define Package/sqm-scripts/install
	make -C $(PKG_BUILD_DIR) DESTDIR=$(1) PLATFORM=openwrt install
	test -f $(1)/etc/config/sqm
	sed -i -f $(CURDIR)/files/simple-qos.sed $(1)/etc/config/sqm
	sed -i -f $(CURDIR)/files/sqm-defaults.sed $(1)/etc/config/sqm
	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_DATA) $(CURDIR)/files/sqm-wan-iface $(1)/etc/hotplug.d/iface/20-sqm-wan-iface
endef

$(eval $(call BuildPackage,sqm-scripts))
