# SPDX-License-Identifier: GPL-2.0-only
#
# LOCAL-ONLY skeleton (package/vendor/ is git-ignored). Stock modem/MIPC
# userspace binaries WITHOUT their stock init scripts (our init lives in
# package/mt6890-modem, P3). PORTING-ANALYSIS.md §6.2-2.
#
# Expected files/ layout:
#   files/usr/bin/{mipc_wan_cli,ccci_fsd,ccci_mdinit,nvram_daemon,
#                  ql_ril_service,ql_netd,mipc_submonitor,atcid,cpe_sim,dd-nand}
#   files/usr/sbin/            (any stock sbin daemons, if found in P3)
#   files/usr/lib/{libmipc_msg.so,libql_at.so,libdtmf_detect.so,libnandapi.so}
#   files/etc/conf/apns-conf_8.xml
# Exact bin vs sbin placement is taken from the stock rootfs in P3.

include $(TOPDIR)/rules.mk

PKG_NAME:=vendor-modem-stack
PKG_VERSION:=stock
PKG_RELEASE:=1
PKG_LICENSE:=Proprietary
PKG_FLAGS:=nonshared

VENDOR_FILES:=$(CURDIR)/files

include $(INCLUDE_DIR)/package.mk

define Package/vendor-modem-stack
  SECTION:=net
  CATEGORY:=Vendor
  TITLE:=Stock MT6890 modem/MIPC userspace (local import)
  DEPENDS:=@TARGET_mt6890_vk419 +vendor-kernel-4.19.205 +vendor-compat-libs \
	+libubox +libuci +libgcc +libstdcpp +alsa-lib
  # Vendor ELFs NEED libjson-c.so.2/libasound.so.2/... : provided by
  # vendor-compat-libs. Stock .so files are listed here so CheckDependencies
  # can resolve them inside this package.
endef

define Package/vendor-modem-stack/description
  MediaTek/Quectel modem stack binaries (mipc_wan_cli, ccci_*, nvram_daemon,
  ql_ril_service, ...) and their private libraries. No init scripts.
  Local-only, from your own backup.
endef

define Package/vendor-modem-stack/conffiles
/etc/conf/
endef

# Stock binaries: do not strip/patchelf them.
RSTRIP:=:

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
	@[ -x $(VENDOR_FILES)/usr/bin/mipc_wan_cli ] || { \
		echo "vendor-modem-stack: files/ not populated" >&2; false; }
endef

# libstdc++ comes from 24.10 libstdcpp (GCC 13, libstdc++.so.6.0.32,
# GLIBCXX_3.4.32), not from the stock files: the vendor copy is 6.0.24
# (GLIBCXX_3.4.24) and mtk_netagent needs only GLIBCXX_3.4.20, so the newer
# one is a superset. Shipping both clashed with libstdcpp6 (nmap) in build #10
# (check_data_file_clashes). The stock copy stays in files/ but is not installed.
VENDOR_SKIP_LIBS:=libstdc++.so.6*

define Package/vendor-modem-stack/install
	$(INSTALL_DIR) $(1)/usr/bin $(1)/usr/sbin $(1)/usr/lib $(1)/etc/conf
	$(CP) $(VENDOR_FILES)/usr/bin/* $(1)/usr/bin/
	-$(CP) $(VENDOR_FILES)/usr/sbin/* $(1)/usr/sbin/
	$(CP) $(VENDOR_FILES)/usr/lib/* $(1)/usr/lib/
	-$(CP) $(VENDOR_FILES)/etc/conf/* $(1)/etc/conf/
	-$(CP) $(VENDOR_FILES)/etc/* $(1)/etc/
	rm -f $(addprefix $(1)/usr/lib/,$(VENDOR_SKIP_LIBS))
	# guard: never ship stock init/upgrade scripts from this package
	rm -rf $(1)/etc/init.d $(1)/etc/rc.d $(1)/lib/upgrade
endef

$(eval $(call BuildPackage,vendor-modem-stack))
