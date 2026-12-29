# SPDX-License-Identifier: GPL-2.0+
#
# Copyright (c) 2023-2025 AnYun
#

include $(TOPDIR)/rules.mk

PKG_NAME:=aic8800-usb-mcu1
PKG_RELEASE:=3

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/shenmintao/aic8800d80.git
PKG_SOURCE_DATE:=2026-08-17
PKG_SOURCE_VERSION:=4b717f40489f94988713474eb3bd7d75ba83b292
# Keep the original archive root and hash for existing download caches.
PKG_SOURCE_SUBDIR:=aic8800d80-$(PKG_SOURCE_DATE)-4b717f40
PKG_MIRROR_HASH:=e5e9ba665bed6f4f81a102b7f9bab0dc80283610c261a38304bb708766c64b33
PKG_BUILD_DIR=$(KERNEL_BUILD_DIR)/$(PKG_SOURCE_SUBDIR)
PKG_FLAGS:=nonshared

include $(INCLUDE_DIR)/kernel.mk
include $(INCLUDE_DIR)/package.mk

define Package/aic8800-usb-mcu1-firmware
  SECTION:=firmware
  CATEGORY:=Firmware
  TITLE:=AIC8800 USB MCU1 firmware
  CONFLICTS:=aic8800-usb-firmware
endef

define KernelPackage/aic8800-usb-mcu1
  SUBMENU:=Wireless Drivers
  TITLE:=AIC8800 USB Wi-Fi support for legacy MCU1
  DEPENDS:=@USB_SUPPORT +kmod-cfg80211 +kmod-usb-core +kmod-btusb +aic8800-usb-mcu1-firmware \
    +usb-modeswitch \
    +@DRIVER_11N_SUPPORT +@DRIVER_11AC_SUPPORT +@DRIVER_11AX_SUPPORT
  CONFLICTS:=kmod-aic8800-usb aic8800-usb-firmware
  FILES:= \
	$(PKG_BUILD_DIR)/drivers/aic8800/aic_load_fw/aic_load_fw.ko \
	$(PKG_BUILD_DIR)/drivers/aic8800/aic8800_fdrv/aic8800_usb_fdrv.ko
  AUTOLOAD:=$(call AutoProbe,aic_load_fw aic8800_usb_fdrv)
endef

define KernelPackage/aic8800-usb-mcu1/install
	$(INSTALL_DIR) $(1)/etc/init.d $(1)/etc/hotplug.d/usb
	$(INSTALL_BIN) ./procd/$(PKG_NAME) $(1)/etc/init.d/$(PKG_NAME)
	$(LN) ../../init.d/$(PKG_NAME) $(1)/etc/hotplug.d/usb/19-$(PKG_NAME)
endef

# Rename four USB exports shared with the upstream SDIO BSP.
NOSTDINC_FLAGS:= \
	$(KERNEL_NOSTDINC_FLAGS) \
	-I$(PKG_BUILD_DIR) \
	-I$(PKG_BUILD_DIR)/include \
	-I$(STAGING_DIR)/usr/include/mac80211-backport \
	-I$(STAGING_DIR)/usr/include/mac80211-backport/uapi \
	-I$(STAGING_DIR)/usr/include/mac80211 \
	-I$(STAGING_DIR)/usr/include/mac80211/uapi \
	-include backport/autoconf.h \
	-include backport/backport.h \
	-DBUILD_OPENWRT \
	-Daicwf_prealloc_txq_alloc=aicusb_prealloc_txq_alloc \
	-Dget_adap_test=aicusb_get_adap_test \
	-Dget_fw_path=aicusb_get_fw_path \
	-Dget_testmode=aicusb_get_testmode

Build/Compile:=
ifneq ($(CONFIG_PACKAGE_kmod-aic8800-usb-mcu1),)
define Build/Compile
	+$(KERNEL_MAKE) $(PKG_JOBS) \
		M="$(PKG_BUILD_DIR)/drivers/aic8800" \
		NOSTDINC_FLAGS="$(NOSTDINC_FLAGS)" \
		CONFIG_AIC_LOADFW_SUPPORT=m \
		CONFIG_AIC8800_WLAN_SUPPORT=m \
		CONFIG_AIC_ZLP_QUIRK=n \
		CONFIG_PLATFORM_UBUNTU=y \
		CONFIG_PLATFORM_ROCKCHIP=n \
		CONFIG_PLATFORM_ALLWINNER=n \
		CONFIG_PLATFORM_AMLOGIC=n \
		CONFIG_PLATFORM_HI=n \
		CONFIG_AIC_FW_PATH="/lib/firmware/aic8800/usb" \
		modules
endef
endif

define Package/aic8800-usb-mcu1-firmware/install
	$(INSTALL_DIR) $(1)/lib/firmware/aic8800/usb
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fw/aic8800/* \
		$(1)/lib/firmware/aic8800/usb/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fw/aic8800D80/* \
		$(1)/lib/firmware/aic8800/usb/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fw/aic8800D80N/* \
		$(1)/lib/firmware/aic8800/usb/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fw/aic8800D80X2/* \
		$(1)/lib/firmware/aic8800/usb/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fw/aic8800DC/* \
		$(1)/lib/firmware/aic8800/usb/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/fw/aic8800DLN/* \
		$(1)/lib/firmware/aic8800/usb/
endef

$(eval $(call BuildPackage,aic8800-usb-mcu1-firmware))
$(eval $(call KernelPackage,aic8800-usb-mcu1))
