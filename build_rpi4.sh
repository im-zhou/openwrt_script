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

fix_bcm2712_dts(){
    local fix="$RPI4_DIR/patches/999-z-bcm2712-hvs-v3d.patch"
    local linux dts problems
    linux=$(make -s --no-print-directory -C "target/linux/$BOARD" \
        TOPDIR="$PWD" TARGET_BUILD=1 val.LINUX_DIR)
    [[ $linux == "$PWD"/build_dir/*/linux-"${BOARD}_${SUBTARGET}"/linux-* ]] ||
        fail "无法确定 RPi4 内核目录 $linux"
    [[ ${linux##*/} == linux-6.18.* ]] || return 0

    # RPi4 的 dtbs 目标也编译 BCM2712。检查 LEDE 打完补丁后的实际源码。
    make target/linux/prepare
    dts="$linux/arch/arm64/boot/dts/broadcom"
    local -a files=("$dts/bcm2712.dtsi")
    if [[ -f $dts/bcm2712-ds.dtsi ]]; then files+=("$dts/bcm2712-ds.dtsi"); fi
    problems=$(awk '
        /^[[:space:]]*timer[[:space:]]*\{/ { timer = 1 }
        timer && /^[[:space:]]*iommus[[:space:]]*=/ { bad_timer = 1 }
        /^[[:space:]]*\};/ { timer = 0 }
        /^[[:space:]]*v3d:/ { v3d++ }
        END {
            if (bad_timer) printf "定时器中误放 iommus"
            if (v3d > 1) printf "%s重复的 v3d 标签", (bad_timer ? "、" : "")
        }
    ' "${files[@]}")
    if [[ -z $problems ]]; then
        echo "[RPi4 BCM2712] 未发现定时器或 V3D 冲突，跳过补丁"
        return 0
    fi

    # git apply 会先检查整个补丁，避免上下文变化时只改了一半。
    [[ -s $fix ]] || fail "缺少 $fix"
    git apply --directory="${linux#"$PWD"/}" "$fix" ||
        fail "BCM2712 仍有问题 ($problems)，补丁与当前源码不匹配，请检查 $dts"
    echo "[RPi4 BCM2712] 已修复 HVS IOMMU 和重复的 V3D 节点"
}

open_tree "$@"
restore_legacy_mcu1
configure prepare_rpi4_packages
disable_vendor_driver
fix_bcm2712_dts
# 板载 Wi-Fi 可能晚于 netifd 就绪，注册 PHY 后再恢复启动失败的 radio0。
hotplug=etc/hotplug.d/ieee80211/20-brcmfmac-radio0
install -Dm755 "$RPI4_DIR/rootfs/$hotplug" "files/$hotplug"
compile
