# SPDX-License-Identifier: GPL-2.0-only
#
# LOCAL-ONLY package (package/vendor/ is git-ignored). Repackages the stock
# 4.19.205 module set from the owner's own backup. Nothing in files/ may be
# committed or published. Populate with ../../../scripts/import-stock.sh
# (project repo) - it sha256-pins every .ko and writes files/SHA256SUMS.
#
# PORTING-ANALYSIS.md §2 (module table) and §6.2-2.

include $(TOPDIR)/rules.mk

PKG_NAME:=vendor-kernel-4.19.205
PKG_VERSION:=4.19.205
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only Proprietary
PKG_FLAGS:=nonshared

VENDOR_KVER:=4.19.205
VENDOR_FILES:=$(CURDIR)/files

include $(INCLUDE_DIR)/package.mk

# kmod-* names the stock kernel already satisfies. GENERATED, evidence-based:
# target/linux/mt6890/kmod-provides.txt comes from scripts/kmod-provides.py
# (device /proc/config.gz + the shipped .ko set + package/kernel/linux/modules/
# *.mk KCONFIG/FILES). Regenerate, never hand-edit. Only the kmod-* lines are
# taken: '^kmod-' instead of "grep -v '^#'" because a literal # on a make
# assignment line starts a make comment and would truncate the $(shell) call.
# $(shell) turns the newlines into spaces; $(strip) in PROVIDES squeezes them.
VENDOR_KMOD_GENERATED:=$(shell grep '^kmod-' $(TOPDIR)/target/linux/mt6890/kmod-provides.txt)

# Names the OLD hand-typed lists provided that the generator does NOT emit
# (checked with: kmod-provides.py --explain <name>). Kept explicitly so nothing
# is silently dropped; each reason is the generator's verdict + why it is kept.
#  kmod-bluetooth              BT=m, bluetooth.ko + btmtk_uart.ko shipped; generator wants
#                              BT_RFCOMM/BNEP/HCIBTUSB (absent): vendor BT is the MTK stack
#  kmod-crypto-sha1            CRYPTO_SHA1=y; only CONFIG_CRYPTO_SHA1_ARM64_CE (an optional
#                              accel symbol) is absent
#  kmod-crypto-user            USER_API_HASH/SKCIPHER=m (af_alg, algif_*.ko shipped);
#                              AEAD/RNG variants absent
#  kmod-cryptodev              vendor cryptodev.ko shipped; no KernelPackage in 24.10 .mk
#  kmod-ebtables-watchers      ebt_log/nflog shipped; BRIDGE_EBT_NFQUEUE absent
#  kmod-fs-ext4                EXT4_FS=y; generator guard CONFIG_EXT4_ENCRYPTION=n fails
#                              (stock has y - harmless for users of ext4)
#  kmod-ipt-ipset              ip_set + 17 of 18 set types shipped; ip_set_hash_ipmac.ko
#                              is missing (IP_SET_HASH_IPMAC=m, no .ko shipped)
#  kmod-ipt-nat                iptable_nat/xt_nat/ipt_MASQUERADE.ko shipped; 24.10 symbol
#                              NETFILTER_XT_TARGET_MASQUERADE does not exist in 4.19
#  kmod-l2tp-ip                l2tp_ip/l2tp_ip6.ko shipped; FILES uses $(if), unresolved
#  kmod-libphy                 PHYLIB=y; generator guard PHYLIB_LEDS=y absent in 4.19
#  kmod-mppe                   PPP_MPPE=y; generator wants PPP_MPPE_MPPC (24.10 patch)
#  kmod-nat46                  vendor nat46.ko shipped; no KernelPackage in 24.10 .mk
#  kmod-nf-conntrack-netlink   NF_CT_NETLINK=m, nf_conntrack_netlink.ko shipped; 24.10
#                              guard NETFILTER_NETLINK_GLUE_CT absent in 4.19
#  kmod-nf-conntrack6          nf_defrag_ipv6.ko shipped; KCONFIG is a macro, unresolved
#  kmod-pppox                  PPPOE=m, pppoe.ko shipped; pppox.ko is not a separate .ko
#                              on this kernel (PPPOX built in), so generator finds it missing
#  kmod-sched                  HTB/HFSC/TBF/FQ_CODEL/INGRESS/MIRRED present; 24.10 bundle
#                              also wants SFQ/CODEL/GRED/... (absent): PARTIAL, kept for
#                              sqm/mwan3 deps (tc features beyond stock fail at run time)
#  kmod-sched-core             as kmod-sched; NET_ACT_GACT absent: PARTIAL
#  kmod-sound-core             SND=y; FILES uses $(if), unresolved
#  kmod-swconfig               SWCONFIG=y; generator guard SWCONFIG_LEDS absent in 4.19
VENDOR_KMOD_MANUAL:= \
	kmod-bluetooth \
	kmod-crypto-sha1 \
	kmod-crypto-user \
	kmod-cryptodev \
	kmod-ebtables-watchers \
	kmod-fs-ext4 \
	kmod-ipt-ipset \
	kmod-ipt-nat \
	kmod-l2tp-ip \
	kmod-libphy \
	kmod-mppe \
	kmod-nat46 \
	kmod-nf-conntrack-netlink \
	kmod-nf-conntrack6 \
	kmod-pppox \
	kmod-sched \
	kmod-sched-core \
	kmod-sound-core \
	kmod-swconfig

define Package/vendor-kernel-4.19.205
  SECTION:=kernel
  CATEGORY:=Vendor
  TITLE:=Stock MT6890 kernel 4.19.205 modules (local import)
  DEPENDS:=@TARGET_mt6890_vk419
  PROVIDES:=kernel $(strip $(VENDOR_KMOD_GENERATED) $(VENDOR_KMOD_MANUAL))
endef

define Package/vendor-kernel-4.19.205/description
  The 136 stock .ko files for the stock vendor kernel 4.19.205
  (vermagic "4.19.205 SMP mod_unload modversions aarch64") plus
  /etc/modules.d autoload lists. Provides "kernel (=4.19.205-1)" and the
  kmod-* names whose functionality the stock kernel already has.
  Local-only: populated by scripts/import-stock.sh from your own backup.
endef

# opkg control: make the kernel provide versioned (PROVIDES is a word list,
# so the version is patched in after package-pack.mk writes CONTROL/control).
# TODO(P2b): apk (CONFIG_USE_APK) path uses provides "name=ver" instead.
vendor-kernel-4.19.205_COMMANDS = \
	sed -i -e 's/^Provides: kernel,/Provides: kernel (=$(VENDOR_KVER)-1),/' \
		-e 's/^Provides: kernel$$$$/Provides: kernel (=$(VENDOR_KVER)-1)/' control;

# Stock modules must stay byte-identical (sha256-pinned, modversions CRCs):
# disable rstrip.sh/strip-kmod.sh for this package.
RSTRIP:=:

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

# Refuse to build unless import-stock.sh populated files/ and every pinned
# file still matches.
define Build/Compile
	@[ -s $(VENDOR_FILES)/SHA256SUMS ] || { \
		echo "vendor-kernel-4.19.205: files/ not populated - run scripts/import-stock.sh" >&2; \
		false; }
	cd $(VENDOR_FILES) && sha256sum -c --quiet SHA256SUMS
	@n=$$$$(ls $(VENDOR_FILES)/lib/modules/$(VENDOR_KVER)/*.ko | wc -l); \
	[ "$$$$n" -eq 136 ] || { echo "expected 136 .ko, found $$$$n" >&2; false; }
endef

define Package/vendor-kernel-4.19.205/install
	$(INSTALL_DIR) $(1)/lib/modules/$(VENDOR_KVER)
	$(CP) $(VENDOR_FILES)/lib/modules/$(VENDOR_KVER)/*.ko \
		$(1)/lib/modules/$(VENDOR_KVER)/
	$(INSTALL_DIR) $(1)/etc/modules.d
	$(INSTALL_DATA) $(VENDOR_FILES)/etc/modules.d/* $(1)/etc/modules.d/
endef

$(eval $(call BuildPackage,vendor-kernel-4.19.205))
