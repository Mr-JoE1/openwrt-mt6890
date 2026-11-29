# mt6890 hooks into package/base-files (included from its Makefile, after
# include/feeds.mk and before BuildPackage).
#
# v3.2.2 #10: /etc/opkg/distfeeds.conf is shipped as a file in
# target/linux/mt6890/base-files/etc/opkg/. package/base-files/Makefile copies
# the target base-files tree first, then calls Package/base-files/install-target
# (below), and only then appends FeedSourcesAppendOPKG output (">>") to
# distfeeds.conf. That append would add the stock (404) lines to our file, so
# FeedSourcesAppendOPKG is redefined to a no-op here; this is deterministic
# (no dependence on CONFIG_VERSION_REPO / CONFIG_PER_FEED_REPO / CONFIG_CLEAN_IPKG
# values in .config). The port version is read from the same stamp the device
# reports (etc/mt6890_release) so it is never hardcoded in the shipped file.
# (No '#' in the $(shell) line: make would treat it as a comment.)

MT6890_PORT_VERSION:=$(strip $(shell sed -n 's/^MT6890_PORT_VERSION=//p' $(PLATFORM_DIR)/base-files/etc/mt6890_release | head -n 1))
ifeq ($(MT6890_PORT_VERSION),)
  $(error mt6890: MT6890_PORT_VERSION not found in $(PLATFORM_DIR)/base-files/etc/mt6890_release)
endif

define FeedSourcesAppendOPKG
:
endef

define Package/base-files/install-target
	$(if $(CONFIG_CLEAN_IPKG),, \
		$(SED) "s#@MT6890_PORT_VERSION@#$(MT6890_PORT_VERSION)#g" $(1)/etc/opkg/distfeeds.conf)
endef
