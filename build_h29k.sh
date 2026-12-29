#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/common.sh"

MODEL=h29k
BOARD=rockchip SUBTARGET=armv8 PROFILE=hinlink_opc-h29k
ARCH=aarch64 NAME=H29K
OPTIONS+=(CONFIG_TARGET_ROOTFS_PARTSIZE=512)
ADD+=(kmod-mt7601u kmod-mt7921u "${QMODEM[@]}")
driver=package/kernel/aic8800
wifi=package/kernel/mac80211/files/lib/wifi/mac80211.sh

# 更新前清理上次生成的钩子，兼容旧构建目录。保留同名自定义文件。
restore_h29k(){
    local file
    git restore -- "$wifi"
    if [[ -f $driver/Makefile ]] && grep -Fxq '# H29K managed SDIO hook' "$driver/Makefile"; then
        git restore -- "$driver/Makefile"
    fi
    for file in "$driver"/h29k-sdio.{py,sh}; do
        [[ -e $file || -L $file ]] || continue
        if [[ -L $file || ! -f $file ]] || ! grep -Fxq '# H29K managed SDIO fix' "$file"; then
            fail "$file 已存在且不是脚本生成的文件，未覆盖"
        fi
        rm -f -- "$file"
    done
}

apply_h29k_sdio(){
    # 让 LEDE 解包并应用自己的补丁后，再检查实际参与编译的 SDIO 代码。
    grep -Eq '^CONFIG_PACKAGE_kmod-aic8800-sdio=[ym]$' .config || return 0
    [[ -f $driver/Makefile ]] || fail "找不到 AIC8800 软件包"
    [[ -s $ROOT/h29k/h29k-sdio.sh ]] || fail "缺少 h29k/h29k-sdio.sh"
    grep -Fq '$(Hooks/Prepare/Post)' include/package.mk || fail "LEDE 的 Prepare 钩子接口已改变"
    [[ ! -e $driver/h29k-sdio.sh && ! -L $driver/h29k-sdio.sh ]] || fail "上游存在同名文件"
    edit_template "$driver/Makefile" '
        /H29K\/CheckSDIO/ { exit 1 }
        !added && /^\$\(eval[ \t]+\$\(call[ \t]+(BuildPackage|KernelPackage),/ {
            print "# H29K managed SDIO hook"
            print "define H29K/CheckSDIO"
            print "\tbash \"$(CURDIR)/h29k-sdio.sh\" \"$(PKG_BUILD_DIR)\""
            print "endef"
            print "Hooks/Prepare/Post += H29K/CheckSDIO\n"
            added = 1
        }
        { print }
        END { if (!added) exit 1 }
    ' || return 1
    install -m644 "$ROOT/h29k/h29k-sdio.sh" "$driver/h29k-sdio.sh" || fail "无法安装 SDIO 检查脚本"
    echo "[H29K AIC8800] 已注册源码检查，驱动重新解包时执行"
}

configure_h29k_wifi(){
    edit_template "$wifi" '
        {
            names += gsub(/ssid="LEDE"/, "ssid=\"H29K\"")
            defaults += gsub(/\[ -n "\$encryption" \] \|\| encryption="none"/,
                             "[ -n \"$encryption\" ] || { encryption=\"psk2\"; key=\"12345678\"; }")
            if (index($0, "set wireless.${iface}.key=")) key = 1
            print
        }
        END { if (names != 1 || defaults != 1 || !key) exit 1 }
    '
}

open_tree "$@"
restore_h29k
configure
apply_h29k_sdio
configure_h29k_wifi
compile
