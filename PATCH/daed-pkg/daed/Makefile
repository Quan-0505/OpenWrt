include $(TOPDIR)/rules.mk

PKG_NAME:=daed
PKG_VERSION:=3.2.4
PKG_RELEASE:=1
PKG_LICENSE:=AGPL-3.0-only MIT
PKG_MAINTAINER:=Quan-0505

include $(INCLUDE_DIR)/package.mk

# build_daenext.sh strips the ELF and records its hash before packaging.
RSTRIP:=:

define Package/daed
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Rust daed with DaedNext Web UI
  URL:=https://github.com/Quan-0505/rust-daed
  DEPENDS:=+ca-bundle +kmod-veth +kmod-sched-bpf +kmod-sched-core
endef

define Package/daed/description
  Rust daed built from the pinned v3.2.4 source and patches for OpenWrt musl, with the
  matching DaedNext frontend. Native eBPF and BoringSSL enabled.
endef

define Package/daed/conffiles
/etc/config/daed
/etc/daed/
endef

define Build/Prepare
endef
define Build/Configure
endef
define Build/Compile
	test -s $(CURDIR)/source-built/usr/bin/daed
	test -s $(CURDIR)/source-built/usr/share/daed/web/index.html
endef

define Package/daed/install
	$(CP) $(CURDIR)/source-built/. $(1)/
endef

$(eval $(call BuildPackage,daed))
