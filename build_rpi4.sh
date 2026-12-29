#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/common.sh"

MODEL=rpi4
RPI4_DIR="$ROOT/$MODEL"
BOARD=bcm27xx SUBTARGET=bcm2711 PROFILE=rpi-4
ARCH=aarch64 NAME=RPi4
OPTIONS+=(CONFIG_TARGET_ROOTFS_PARTSIZE=512 CONFIG_LUCI_LANG_zh_Hans=y "${DISK_IMAGES[@]}")
ADD+=(kmod-aic8800-usb-mcu1 kmod-usb-net-rtl8152 usb-modeswitch
      kmod-bluetooth kmod-btusb bluez-daemon bluez-utils bluez-utils-extra
      luci-app-bluetooth luci-i18n-bluetooth-zh-cn expect bluez-alsa bluez-alsa-utils
      luci-app-gost luci-app-vnstat2 luci-proto-wireguard htop "${QMODEM[@]}")
DROP+=(kmod-aic8800-usb aic8800-usb-firmware)

# 仅迁移旧脚本管理的文件，保留手动修改。
restore_legacy_mcu1(){
    local driver=package/kernel/aic8800 installed=.git/rpi4-legacy-mcu1
    if [[ -f $installed ]]; then
        sha256sum -c --status "$installed" || fail "$driver 的适配文件已修改，请先检查"
        make package/kernel/aic8800/clean
        git restore -- "$driver/Makefile"
        rm -f -- "$driver/100-legacy-mcu1-openwrt-compat.patch" "$installed"
    fi
    rm -f -- .git/rpi4-legacy-mcu1-cleaned
}

install_mcu1(){
    local src="$RPI4_DIR/packages/aic8800-usb-mcu1" dst=package/kernel/aic8800-usb-mcu1
    [[ -s $src/Makefile && -s $src/patches/100-openwrt-compat.patch ]] ||
        fail "MCU1 软件包不完整，请检查 $src"
    # 只迁移旧目录布局留下的失效链接。
    if [[ -L $dst && ! -e $dst && $(readlink -m -- "$dst") == "$ROOT/aic8800-usb-mcu1" ]]; then
        ln -sfnT "$src" "$dst"
    elif [[ -e $dst || -L $dst ]]; then
        [[ $dst -ef $src ]] || fail "$dst 已存在并指向其他位置，未覆盖"
    else
        ln -s "$src" "$dst"
    fi
}

# 这三个包不在 LEDE 默认 feeds 中。固定版本，重复构建时复用本地源码。
install_bluetooth_pkg(){
    local dst=package/$1 url=https://github.com/sbwml/$2.git rev=$3 fix=${4:-}
    if [[ ! -e $dst && ! -L $dst ]]; then
        git clone --depth 1 "$url" "$dst"
    fi
    [[ ! -L $dst && -d $dst/.git && $(git -C "$dst" remote get-url origin) == "$url" ]] ||
        fail "$dst 已存在且来源不符，未覆盖"
    if [[ $(git -C "$dst" rev-parse HEAD) != "$rev" ]]; then
        [[ -z $(git -C "$dst" status --porcelain) ]] || fail "$dst 有本地修改，未切换版本"
        git -C "$dst" fetch --depth 1 origin "$rev"
        git -C "$dst" checkout --detach "$rev"
    fi
    if [[ -n $fix ]]; then
        fix="$RPI4_DIR/patches/$fix"
        git -C "$dst" apply --reverse --check "$fix" 2>/dev/null ||
            git -C "$dst" apply "$fix" || fail "$dst 无法应用 $fix"
    fi
}

prepare_rpi4_packages(){
    install_mcu1
    install_bluetooth_pkg expect package_new_expect afe85e918f5054b6b325f01c94a750170d7027cf
    install_bluetooth_pkg bluez-alsa package_new_bluez-alsa bcbd8aec17c5823a6afeba86267fb23f94e7f979 \
        bluez-alsa-build.patch
    install_bluetooth_pkg luci-app-bluetooth luci-app-bluetooth 75c09ba33a6544304cb3119e7d18ad5c239cbad0 \
        luci-app-bluetooth-volume.patch
}

open_tree "$@"
restore_legacy_mcu1
configure prepare_rpi4_packages
# 板载 Wi-Fi 可能晚于 netifd 就绪，注册 PHY 后再恢复启动失败的 radio0。
hotplug=etc/hotplug.d/ieee80211/20-brcmfmac-radio0
install -Dm755 "$RPI4_DIR/rootfs/$hotplug" "files/$hotplug"
compile
