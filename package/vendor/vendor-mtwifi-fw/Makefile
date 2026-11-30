# SPDX-License-Identifier: GPL-2.0-only
#
# LOCAL-ONLY skeleton (package/vendor/ is git-ignored). MT7915 firmware and
# mt_wifi profile templates from the owner's own stock rootfs.
# PORTING-ANALYSIS.md §6.2-2. Exact firmware file list: P4.
#
# Expected files/ layout (filled by scripts/import-stock.sh, P4 extension):
#   files/lib/firmware/mt7915_patch_e2_hdr.bin
#   files/lib/firmware/WIFI_RAM_CODE_MT7915*.bin   (paths TBD in P4)
#   files/lib/firmware/7915_WACPU_RAM_CODE_release.bin (TBD in P4)
#   files/etc/wireless/l1profile.dat
#   files/etc/wireless/mediatek/mt7915.dbdc.b0.dat
#   files/etc/wireless/mediatek/mt7915.dbdc.b1.dat

include $(TOPDIR)/rules.mk

PKG_NAME:=vendor-mtwifi-fw
PKG_VERSION:=stock
PKG_RELEASE:=1
PKG_LICENSE:=Proprietary
PKG_FLAGS:=nonshared

VENDOR_FILES:=$(CURDIR)/files

include $(INCLUDE_DIR)/package.mk

define Package/vendor-mtwifi-fw
  SECTION:=firmware
  CATEGORY:=Vendor
  TITLE:=Stock MT7915 firmware + mt_wifi profiles (local import)
  DEPENDS:=@TARGET_mt6890_vk419 +vendor-kernel-4.19.205 +lua +liblua +luci-lib-nixio +wireless-tools
endef

define Package/vendor-mtwifi-fw/description
  MT7915 firmware blobs and l1profile/.dat templates for the stock
  proprietary mt_wifi driver. Local-only, from your own backup.
endef

define Package/vendor-mtwifi-fw/conffiles
/etc/wireless/l1profile.dat
/etc/wireless/mediatek/
endef

# Stock binaries (P4 Lua stack ELFs): do not strip/patchelf them.
RSTRIP:=:

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
	@[ -d $(VENDOR_FILES)/lib/firmware ] || { \
		echo "vendor-mtwifi-fw: files/ not populated" >&2; false; }
endef

# P4: stock X28-lineage Lua wifi stack (sbin/wifi, mtkwifi.lua,
# l1dat_parser.lua, wps_action.lua, lib/wifi/*.lua, datconf + libkvcutil).
# Installed .so modules: only the vendor-only ones (datconf, ioctl_helper).
# nixio.so comes from 24.10 luci-lib-nixio (API superset of what the stock
# mtkwifi.lua uses; the stock copy clashed with it, luci-compat pulls it).
# iwinfo/lucihttp/map_helper/ubus.so are imported+pinned but NOT
# installed: unused by /sbin/wifi and their NEEDED libs (libiwinfo.so,
# liblucihttp.so.0, libmapd_interface_client.so) are not in the image.
# liblua.so.5.1.5 comes from 24.10 liblua (ABI_VERSION 5.1.5, same SONAME).
# The interpreter also comes from 24.10 `lua` (same 5.1.5 / liblua ABI): the
# stock /usr/bin/lua stays in files/ but is NOT installed. It used to be, with
# a package conflict on lua, which broke when luci-app-openvpn -> luci-compat ->
# luci-lua-runtime pulled `lua` (build #10, check_conflicts_for).
define Package/vendor-mtwifi-fw/install
	$(INSTALL_DIR) $(1)/lib/firmware
	$(CP) $(VENDOR_FILES)/lib/firmware/* $(1)/lib/firmware/
	$(INSTALL_DIR) $(1)/etc/wireless/mediatek
	-$(CP) $(VENDOR_FILES)/etc/wireless/* $(1)/etc/wireless/
	$(INSTALL_DIR) $(1)/sbin $(1)/usr/bin $(1)/lib/wifi $(1)/usr/lib/lua
	$(INSTALL_BIN) $(VENDOR_FILES)/sbin/wifi $(1)/sbin/wifi
	$(INSTALL_BIN) $(VENDOR_FILES)/usr/bin/datconf $(1)/usr/bin/datconf
	$(INSTALL_BIN) $(VENDOR_FILES)/lib/libkvcutil.so.1.0.0.0 $(1)/lib/
	$(LN) libkvcutil.so.1.0.0.0 $(1)/lib/libkvcutil.so.1
	$(LN) libkvcutil.so.1 $(1)/lib/libkvcutil.so
	$(INSTALL_DATA) $(VENDOR_FILES)/lib/wifi/*.lua $(1)/lib/wifi/
	$(INSTALL_DATA) $(VENDOR_FILES)/usr/lib/lua/*.lua $(1)/usr/lib/lua/
	$(INSTALL_BIN) $(VENDOR_FILES)/usr/lib/lua/datconf.so \
		$(VENDOR_FILES)/usr/lib/lua/ioctl_helper.so $(1)/usr/lib/lua/
endef

$(eval $(call BuildPackage,vendor-mtwifi-fw))
