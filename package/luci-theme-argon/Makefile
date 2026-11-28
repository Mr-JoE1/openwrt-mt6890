#
# Copyright (C) 2008-2019 Jerrykuku
#
# This is free software, licensed under the Apache License, Version 2.0 .
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=Argon Theme
# Older SDKs require the coreutils parent menu to enable coreutils-timeout.
# Virtual wget providers include wget-nossl, but every wallpaper API uses HTTPS.
LUCI_DEPENDS:=+luci-base +wget-ssl +ca-bundle +jsonfilter +ucode-mod-math +flock +coreutils +coreutils-timeout
# Keep existing translation package names and the argon-config message domain.
LUCI_BASENAME:=argon-config
PKG_VERSION:=3.2.0
PKG_RELEASE:=20261124
PKG_LICENSE:=Apache-2.0 MIT

# LuCI derives translations independently of the theme version. Keep release
# builds deterministic even when the package directory has no Git history.
ifneq ($(CONFIG_USE_APK),)
PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)
else
# The v3.0.0 IPKs shipped as "unknown", which sorts above numeric versions.
# Keep this prefix for future IPK translations so a normal install upgrades it.
PKG_PO_VERSION:=v$(PKG_VERSION)
endif

CONFIG_LUCI_CSSTIDY:=
# Ship template source across stable and snapshot runtimes. Precompiled
# bytecode would require the SDK's ucode format (see issue #715).
# Disable this package's build step as well, avoiding LuCI's opt-out warning.
CONFIG_LUCI_UTMIN:=
LUCI_MINIFY_UT:=0

define Package/luci-theme-argon/conffiles
/etc/config/argon
endef

# Some firmware builds bundle translations into the theme instead of separate
# language packages. Preserve them even when an older updater installs us alone.
define Package/luci-theme-argon/preinst
#!/bin/sh
root="$${IPKG_INSTROOT}"
for catalog in "$$root"/usr/lib/lua/luci/i18n/argon-config.*.lmo "$$root"/usr/lib/lua/luci/i18n/argon.*.lmo; do
	[ -f "$$catalog" ] && [ ! -L "$$catalog" ] || continue
	umask 077
	mkdir -p "$$root/etc/argon-config-migration/i18n" || exit 1
	cp -p "$$catalog" "$$root/etc/argon-config-migration/i18n/$${catalog##*/}" || exit 1
done
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# v3.2.0 E5 — the port footer package (mt6890-luci-footer) installs themes/argon/footer.ut
# as the single owner; shipping the same path in both packages trips opkg check_data_file_clashes
# during image install. Source tree itself stays upstream-identical (only the build-dir copy is trimmed).
define Build/Compile
	rm -f $(PKG_BUILD_DIR)/ucode/template/themes/argon/footer.ut
endef

# call BuildPackage - OpenWrt buildroot signature (must stay AFTER the
# E5 Build/Compile override: the STAMP_BUILT recipe freezes $(Build/Compile)
# at eval time; the luci.mk eval already ran before this define was parsed.
# include/package.mk's Build/DefaultTargets self-empties after the first
# BuildPackage eval, so re-evaling BuildPackage cannot re-freeze the recipe
# (a trailing BuildPackage eval is inert here and dumps the package stanza
# twice in metadata mode); re-eval the stamp rules directly instead)
$(eval $(Build/CoreTargets))
