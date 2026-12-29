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

在脚本仓库根目录运行以下命令。第一条会按 RPi4 的配置更新 LEDE 和 feeds 并重新生成 .config。

    bash rpi4.sh --config-only
    cd lede-rpi4
    make package/kernel/aic8800-usb-mcu1/clean
    make package/kernel/aic8800-usb-mcu1/compile -j1 V=s

完整构建在仓库根目录运行 bash rpi4.sh。脚本在 package/kernel 下创建同名软链接。旧版本覆盖过的文件通过校验后会自动恢复。若校验失败，请先检查旧包目录中的本地修改。

手动接入其他 LEDE 树时，将整个 aic8800-usb-mcu1 目录复制或链接到 package/kernel/ 下。通过 make menuconfig 取消原版 kmod-aic8800-usb 和 aic8800-usb-firmware，再选择 kmod-aic8800-usb-mcu1。配套的 aic8800-usb-mcu1-firmware 会自动选中。两套 USB 包不能同时安装。

补丁由 LEDE 自动应用。procd/aic8800 保留为可选示例，不随驱动自动安装。

## 验证

安装后可检查模块、网卡和固件路径：

```bash
lsmod | grep aic8800
iw dev
dmesg | grep -Ei 'aic|firmware|usb'
```

正常情况下，USB 固件应从以下目录读取：

```text
/lib/firmware/aic8800/usb/
```

不应再出现从 `/lib/firmware/aic8800D80/` 读取固件的日志，也不应再连续输出功率配置表。
