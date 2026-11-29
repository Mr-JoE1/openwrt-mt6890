# SPDX-License-Identifier: GPL-2.0-only
#
# DWR-2000M A3 LuCI footer credit: overrides the bootstrap AND argon
# theme ucode footer templates (D4 credit + port version), and pins
# Argon as the default theme (uci-defaults 97, v3.2.0 E2). Must be a
# device package, listed after the themes (DEFAULT_PACKAGES, E3):
# base-files is installed before the themes, so an override there
# would be clobbered by luci-theme-bootstrap / luci-theme-argon.

include $(TOPDIR)/rules.mk

PKG_NAME:=mt6890-luci-footer
PKG_VERSION:=2
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only

include $(INCLUDE_DIR)/package.mk

define Package/mt6890-luci-footer
  SECTION:=luci
  CATEGORY:=LuCI
  TITLE:=DWR-2000M A3 LuCI footer credit
  DEPENDS:=+luci-theme-argon +luci-theme-bootstrap
  PKGARCH:=all
endef

PKG_ARCH:=all

define Package/mt6890-luci-footer/description
  DWR-2000M A3 LuCI footer credit (device package)
endef

define Build/Compile
endef

define Package/mt6890-luci-footer/install
	$(INSTALL_DIR) $(1)/usr/share/ucode/luci/template/themes/bootstrap
	$(INSTALL_DATA) ./files/usr/share/ucode/template/themes/bootstrap/footer.ut \
		$(1)/usr/share/ucode/luci/template/themes/bootstrap/
	$(INSTALL_DIR) $(1)/usr/share/ucode/luci/template/themes/argon
	$(INSTALL_DATA) ./files/usr/share/ucode/template/themes/argon/footer.ut \
		$(1)/usr/share/ucode/luci/template/themes/argon/
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/95-mt6890-uhttpd-https $(1)/etc/uci-defaults/
	$(INSTALL_BIN) ./files/etc/uci-defaults/96-mt6890-luci-redirect $(1)/etc/uci-defaults/
	$(INSTALL_BIN) ./files/etc/uci-defaults/97-mt6890-luci-theme $(1)/etc/uci-defaults/
endef

$(eval $(call BuildPackage,mt6890-luci-footer))
