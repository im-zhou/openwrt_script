# AIC8800 USB MCU1 独立软件包

适用于 chip_mcu_id=1 的 AIC8800D80 USB 设备。原版 PCIe 和 SDIO 驱动仍由 LEDE 提供。

## 问题原因

部分 AIC8800D80 USB 设备使用旧版 MCU，驱动启动时可看到类似信息：

```text
Aic high speed USB device detected
chip_id=7, chip_mcu_id = 1
aic_load_firmware :firmware path = /lib/firmware/aic8800/usb/fw_patch_table_8800d80_u02.bin
### Upload fw_patch_table_8800d80_u02.bin fw_patch_table, size=1384
addr_adid 0x201940, addr_patch 0x1e0000
aic_load_firmware :firmware path = /lib/firmware/aic8800/usb/fw_adid_8800d80_u02.bin
### Upload fw_adid_8800d80_u02.bin firmware, @ = 201940 size=1708
aic_load_firmware :firmware path = /lib/firmware/aic8800/usb/fw_patch_8800d80_u02.bin
### Upload fw_patch_8800d80_u02.bin firmware, @ = 1e0000 size=32700
aic_load_firmware :firmware path = /lib/firmware/aic8800/usb/fw_patch_8800d80_u02_ext0.bin
### Upload fw_patch_8800d80_u02_ext0.bin firmware, @ = 20b43c size=16136
patch version - Aug 01 2025 11:05:26 - git a26f071
aic_load_firmware :firmware path = /lib/firmware/aic8800/usb/fmacfw_8800d80_u02.bin
### Upload fmacfw_8800d80_u02.bin firmware, @ = 120000 size=358072
cmd timed-out
tkn[511] flags:0012 result: -4 cmd:1035 - reqcfm(1036)
cmd queue crashed
bin upload fail: 170400, err:-32
aicwf_bus_deinit
usb_err:<aicwf_usb_rx_submit_all_urb,234>: bus is not up=0
q_sz/max: 0 / 8 - next tkn: 512
```

LEDE 原包使用的 Radxa 源码主要用于现有 PCIe、SDIO 和较新的 USB 方案；legacy MCU1 设备需要 `shenmintao/aic8800d80` 的 [`legacy-mcu1`](https://github.com/shenmintao/aic8800d80/tree/legacy-mcu1) 分支及配套固件，否则可能出现固件不匹配、设备复位后驱动不能正常启动等问题。

## 文件说明

- `Makefile`
  - PCIe、SDIO 继续使用 `radxa-pkg/aic8800`。
  - USB 使用 `shenmintao/aic8800d80` 的 legacy MCU1 固定提交：
    `4b717f40489f94988713474eb3bd7d75ba83b292`。
  - USB 固件统一安装到 `/lib/firmware/aic8800/usb/`，不再按芯片建立子目录。
  - USB 模块编译为 `aic8800_usb_fdrv.ko`，并隔离与 SDIO 驱动重复的导出符号。

- `patches/100-openwrt-compat.patch`
  - 增加 OpenWrt/Linux 内核兼容修改。
  - 在原有条件上兼容 OpenWrt 的 cfg80211 接口，避免重复声明 radio_idx 和 link_id。
  - 将 USB 驱动默认固件路径改为 `/lib/firmware/aic8800/usb`。
  - 删除驱动读取固件时自动追加芯片子目录的逻辑。
  - 关闭大量不影响运行的启动信息日志。

## AIC MSC 模式切换

部分网卡插入后先枚举为 `a69c:5721`。如果 `usbmode` 在 SCSI 扫描完成前执行 `StandardEject`，`usb-storage` 会提前解绑，可能只看到 `scsi host`，看不到磁盘容量，设备也停在 `5721`。

从 r3 起，驱动包保留 `usb-modeswitch` 依赖，由目标固件提供 USB 存储支持。树莓派 4、H29K 和 x86-64 的 LEDE 6.18 默认内核已内置该功能。移植到未内置 USB 存储支持的平台时，请在固件配置中选中 `kmod-usb-storage`。

包内的 `procd/aic8800-usb-mcu1` 安装为 `/etc/init.d/aic8800-usb-mcu1`，并通过软链接复用同一份脚本。

- 热插拔时，`/etc/hotplug.d/usb/19-aic8800-usb-mcu1` 只在 `a69c:5721` 的 USB 设备添加事件上等待。脚本从该设备的 sysfs 目录检查磁盘扇区数，容量大于零后返回，由原来的 `20-usb_mode` 继续切换。
- 开机时，`S19aic8800-usb-mcu1` 在 `S20usbmode` 前同步检查已插入的设备。每只设备最多等待 5 秒，拔出、切换或超时都会放行。超时不会强制复位设备。
- 原有的延迟无线检查仅对绑定 `aic8800_usb_fdrv` 且已启用、未就绪、没有正在执行配置的无线设备尝试一次 down/up。

本包保留系统的 `/etc/usb-mode.json` 和 `usbmode` 服务。目标固件需包含 `a69c:5721` 的 `StandardEject` 规则。手工执行 `usbmode -s` 会绕过等待。

## 已关闭的日志

这些输出只是正常启动过程中的状态或配置表 dump，关闭后不会跳过配置解析、功率设置或固件命令发送：

- `get_txpwr_max:txpwr_max:18`
- `usb_busrx_thread`、`usb_bustx_thread` 的 CPU、绑核结果、调度策略、实时优先级和 PID 输出
- `rwnx_plat_nvram_set_value` 对每个 userconfig 项目的打印
- `get_userconfig_txpwr_lvl_v3_in_fdrv` 的完整功率等级表
- `rwnx_send_txpwr_lvl_v3_req` 发送前的完整功率等级表
- `get_userconfig_txpwr_lvl_adj_in_fdrv` 和 `rwnx_send_txpwr_lvl_adj_req` 的功率调整表
- `get_userconfig_txpwr_ofst2x_in_fdrv` 和 `rwnx_send_txpwr_ofst2x_req` 的功率偏移矩阵
- `get_userconfig_xtal_cap` 的晶振电容参数输出
- `rwnx_send_rf_calib_req` 的普通入口信息

固件打开失败、USB 异常、内存分配失败、命令超时以及其他 `LOGERROR` 仍然保留。USB 线程绑核成功时不再打印，绑核失败时仍会输出一条错误信息。

## 配置和单独编译

如果已用本仓库编译过树莓派 4 固件，请在编译机的 `openwrt_script` 根目录执行以下命令。只更新外层脚本仓库，复用原有的 LEDE 源码、feeds、工具链和内核构建目录。

```bash
(
    set -e
    git pull --ff-only origin master
    cd lede-rpi4
    pkg=package/kernel/aic8800-usb-mcu1
    test -s .config
    src="$PWD/../rpi4/packages/aic8800-usb-mcu1"
    test -s "$src/Makefile"
    if [[ -L $pkg && ! -e $pkg && $(readlink -m "$pkg") == "$(readlink -m ../aic8800-usb-mcu1)" ]]; then
        ln -sfnT "$src" "$pkg"
    elif [[ ! -e $pkg && ! -L $pkg ]]; then
        ln -s "$src" "$pkg"
    fi
    test "$pkg" -ef "$src"
    make defconfig
    grep -E '^CONFIG_PACKAGE_kmod-aic8800-usb-mcu1=[ym]$' .config
    make "$pkg/clean"
    make "$pkg/compile" -j1 V=s
    find bin -type f \( -name '*aic8800-usb-mcu1*.apk' -o -name '*aic8800-usb-mcu1*.ipk' \)
)
```

`make defconfig` 会根据现有 `.config` 补齐包依赖。以上命令会创建缺失的包链接，或更新指向旧版目录的失效链接。若目录已经存在但指向其他位置，先核对本地修改。若配置检查未通过，请用 `make menuconfig` 检查包选择。

给现有系统升级内核模块时，请使用编译当前固件的同一份 LEDE 源码和内核配置，确认内核 ABI 匹配。首次配置可在仓库根目录运行 `bash build_rpi4.sh --config-only`，该命令会更新 LEDE 和 feeds 并重新生成 `.config`。完整构建使用 `bash build_rpi4.sh`。

手动接入其他 LEDE 树时，将整个 aic8800-usb-mcu1 目录复制或链接到 package/kernel/ 下。通过 make menuconfig 取消原版 kmod-aic8800-usb 和 aic8800-usb-firmware，再选择 kmod-aic8800-usb-mcu1。配套的 aic8800-usb-mcu1-firmware 会自动选中。两套 USB 包不能同时安装。

## 验证

安装后可检查模块、网卡和固件路径：

```bash
ls -l /etc/hotplug.d/usb/19-aic8800-usb-mcu1 /etc/rc.d/S19aic8800-usb-mcu1
logread | grep -E 'aic8800-usb-mcu1:|idVendor=a69c'
lsmod | grep aic8800
iw dev
dmesg | grep -Ei 'aic|firmware|usb'
```

这款 MCU1 设备的预期顺序为 `a69c:5721` → `MSC ready` → `a69c:8d80` → `a69c:8d81`。切换完成后虚拟磁盘消失，`iw dev` 应出现新的无线接口。

正常情况下，USB 固件应从以下目录读取：

```text
/lib/firmware/aic8800/usb/
```

不应再出现从 `/lib/firmware/aic8800D80/` 读取固件的日志，也不应再连续输出功率配置表。
