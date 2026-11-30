# SPDX-License-Identifier: GPL-2.0-only
#
# LOCAL-ONLY skeleton (package/vendor/ is git-ignored). OpenWrt 19.07-era
# shared libraries whose SONAMEs the vendor ELFs need but 24.10 does not
# ship. PORTING-ANALYSIS.md §6.2-2. Found so far: libjson-c.so.2
# (24.10 has libjson-c.so.5). Others (e.g. libasound.so.2) to be confirmed
# with `readelf -d` on every vendor ELF in P3.
#
# Expected files/ layout:
#   files/usr/lib/libjson-c.so.2*

include $(TOPDIR)/rules.mk

PKG_NAME:=vendor-compat-libs
PKG_VERSION:=19.07
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_FLAGS:=nonshared

VENDOR_FILES:=$(CURDIR)/files

include $(INCLUDE_DIR)/package.mk

define Package/vendor-compat-libs
  SECTION:=libs
  CATEGORY:=Vendor
  TITLE:=19.07 compat SONAMEs for stock vendor binaries (local import)
  DEPENDS:=@TARGET_mt6890_vk419
endef

define Package/vendor-compat-libs/description
  Old-SONAME libraries (libjson-c.so.2, ...) taken from the stock rootfs so
  that the vendor modem binaries run on 24.10 userspace.
endef

RSTRIP:=:

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
	@ls $(VENDOR_FILES)/usr/lib/libjson-c.so.2* >/dev/null 2>&1 || { \
		echo "vendor-compat-libs: files/ not populated" >&2; false; }
endef

define Package/vendor-compat-libs/install
	$(INSTALL_DIR) $(1)/usr/lib
	$(CP) $(VENDOR_FILES)/usr/lib/* $(1)/usr/lib/
endef

$(eval $(call BuildPackage,vendor-compat-libs))
