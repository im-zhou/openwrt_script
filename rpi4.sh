#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/common.sh"

MODEL=rpi4
BOARD=bcm27xx SUBTARGET=bcm2711 PROFILE=rpi-4
ARCH=aarch64 NAME=RPi4
OPTIONS+=(CONFIG_TARGET_ROOTFS_PARTSIZE=256 "${DISK_IMAGES[@]}")
ADD+=(kmod-aic8800-usb kmod-usb-net-rtl8152 usb-modeswitch
      kmod-btusb bluez-daemon bluez-utils bluez-utils-extra
      luci-app-gost luci-app-vnstat2 luci-proto-wireguard htop "${QMODEM[@]}")
if has kmod-aic8800-usb; then ADD+=(aic8800-usb-firmware); fi

driver=package/kernel/aic8800
compat=100-legacy-mcu1-openwrt-compat.patch
installed=.git/rpi4-legacy-mcu1
cleaned=.git/rpi4-legacy-mcu1-cleaned

install_legacy_mcu1(){
    has kmod-aic8800-usb || return 0
    local src="$ROOT/aic8800-legacy-mcu1" file
    [[ -s $src/Makefile && -s $src/$compat ]] || fail "缺少 $src 下的 Makefile 或 $compat"
    [[ -f $driver/Makefile && ! -L $driver/Makefile ]] || fail "找不到 AIC8800 软件包"
    git diff --quiet HEAD -- "$driver/Makefile" || fail "请先检查本地修改的 $driver/Makefile"
    [[ ! -e $driver/$compat && ! -L $driver/$compat ]] || fail "已存在 $driver/$compat，未覆盖"

    # 补丁由本地 Makefile 的 Build/Prepare 在 USB 源码解包后应用。
    for file in Makefile "$compat"; do
        sed 's/\r$//' "$src/$file" > "$driver/$file"
    done
    sha256sum "$driver/Makefile" "$driver/$compat" > "$installed"
    echo "[RPi4 AIC8800] 已选用 legacy MCU1 USB 驱动和配套固件"
}

fix_bcm2712_dts(){
    local fix="$ROOT/patches/rpi4/999-z-bcm2712-hvs-v3d.patch"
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

# 更新上游前撤销上次的替换，保留用户手动改过的文件。
if [[ -f $installed ]]; then
    sha256sum -c --status "$installed" || fail "$driver 的适配文件已修改，请先检查"
    git restore -- "$driver/Makefile"
    rm -f -- "$driver/$compat" "$installed"
fi
configure install_legacy_mcu1

# 首次切换驱动或更新补丁时，仅清理 AIC8800 包。--config-only 不消耗这次清理。
if [[ -f $installed ]] && ! cmp -s "$installed" "$cleaned"; then
    make package/kernel/aic8800/clean
    cp "$installed" "$cleaned"
elif [[ ! -f $installed && -f $cleaned ]]; then
    make package/kernel/aic8800/clean
    rm -f -- "$cleaned"
fi
disable_vendor_driver
fix_bcm2712_dts
compile
