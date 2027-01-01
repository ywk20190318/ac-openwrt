include $(TOPDIR)/rules.mk

PKG_NAME:=concord
PKG_VERSION:=0.1.1
PKG_RELEASE:=3
PKG_SOURCE:=concord-v$(PKG_VERSION).$(PKG_RELEASE)-aarch64-unknown-linux-musl
PKG_SOURCE_URL:=https://github.com/concord-net/concord/releases/download/v$(PKG_VERSION)%2B$(PKG_RELEASE)
PKG_HASH:=05bb3193f2be25218bdc68857bb457c1333444fcf826c213e30964d8f2698a12
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)

include $(INCLUDE_DIR)/package.mk

define Package/concord
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=Routing and Redirection
  TITLE:=Concord proxy core
  URL:=https://github.com/concord-net/concord
  DEPENDS:=+ca-bundle
endef

define Package/concord/description
  Concord is a Clash-compatible proxy core. This package uses the pinned
  upstream AArch64 musl release binary and keeps traffic interception disabled
  in the factory profile.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	cp $(DL_DIR)/$(PKG_SOURCE) $(PKG_BUILD_DIR)/concord
	chmod 0755 $(PKG_BUILD_DIR)/concord
endef

define Build/Compile
endef

define Package/concord/conffiles
/etc/config/concord
/etc/concord/config.yaml
endef

define Package/concord/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/concord $(1)/usr/bin/concord
	$(INSTALL_DIR) $(1)/etc/init.d $(1)/etc/rc.d
	$(INSTALL_BIN) ./files/etc/init.d/concord $(1)/etc/init.d/concord
	$(LN) ../init.d/concord $(1)/etc/rc.d/S95concord
	$(LN) ../init.d/concord $(1)/etc/rc.d/K10concord
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/concord $(1)/etc/config/concord
	$(INSTALL_DIR) $(1)/etc/concord
	$(INSTALL_CONF) ./files/etc/concord/config.yaml $(1)/etc/concord/config.yaml
endef

$(eval $(call BuildPackage,concord))
