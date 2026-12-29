# LEDE 固件构建

在已安装 LEDE 编译依赖的 Linux 环境中进入 `openwrt_script`，按设备选择一条命令。各入口共用 `common.sh`。树莓派 4 的构建资源集中在 [rpi4/](rpi4/) 下。

三种固件的默认 LAN 地址均为 **`192.168.105.1`**，由 `common.sh` 中的 `LAN_IP` 统一设置。

| 设备 | 编译命令 | QModem 和短信 | 镜像目录 |
| --- | --- | --- | --- |
| H29K | `bash build_h29k.sh` | 启用 | `lede-h29k/bin/targets/rockchip/armv8/` |
| 树莓派 4 | `bash build_rpi4.sh` | 启用 | `lede-rpi4/bin/targets/bcm27xx/bcm2711/` |
| x86-64 | `bash build_x86op.sh` | 关闭 | `lede-x86/bin/targets/x86/64/` |

三个脚本支持相同的选项。以树莓派 4 为例，默认使用全部可用的 CPU 线程编译。

```bash
bash build_rpi4.sh --print-seed    # 离线查看配置
bash build_rpi4.sh --config-only   # 联网更新源码和 feeds，生成并检查 .config
JOBS=8 bash build_rpi4.sh          # 用 8 个并行任务编译
```

各设备独立保存源码、配置、工具链和编译结果。新建工作目录通过软链接共用 `openwrt_script/dl/` 下载缓存，已有的本地 `dl/` 保持原样。

脚本根据设备和软件包选项生成 `.config`。公共软件包在 `common.sh` 的 `ADD` 和 `DROP` 中维护。设备专属配置写在对应的入口脚本里。完整构建 H29K 时，`build_h29k.sh` 设置无线模板，并在 AIC8800 解包、打完上游补丁后调用 [h29k/h29k-sdio.sh](h29k/h29k-sdio.sh) 检查 SDIO 驱动。仓库脚本使用 Bash 和 awk，LEDE 自身的编译依赖仍需安装。

H29K 和树莓派 4 暂用 [im-zhou/QModem](https://github.com/im-zhou/QModem)。要切回上游，在 `common.sh` 中注释当前的 `QMODEM_URL`，再取消上一行的注释。换源时脚本将旧仓库连同本地改动移到对应 LEDE 目录的 `.git/qmodem-backup.*/qmodem/`，并打印实际路径。同一来源的后续构建继续增量更新。

H29K 和树莓派 4 使用 QModem 提供的移远、广和通和 SIMCom USB QMI 驱动，覆盖 LEDE 同名包。完整构建和 `--config-only` 都会检查这三个驱动是否启用，以及 LEDE 是否选中了 QModem 的源码。x86-64、PCIe MHI 和 NSS 的选择保持不变。

三种固件都启用独立的 `dmesg` 并关闭 BusyBox 同名命令。刷机后运行 `dmesg --version` 应看到 `util-linux`。

## 树莓派 4 构建资源

| 目录 | 用途 |
| --- | --- |
| [rpi4/packages/](rpi4/packages/) | 独立软件包，如 [AIC8800 USB MCU1 驱动](rpi4/packages/aic8800-usb-mcu1/)。包内补丁随包维护。 |
| [rpi4/patches/](rpi4/patches/) | 应用于 LEDE 内核和外部蓝牙软件包的补丁。 |
| [rpi4/rootfs/](rpi4/rootfs/) | 按固件内的路径组织文件，由 `build_rpi4.sh` 指定安装文件和权限。 |

复用旧的 `lede-rpi4` 构建目录时，脚本会自动更新指向旧版 MCU1 目录的失效软链接。指向其他位置的链接和手动复制的包会保留，脚本会提示检查。

### 板载 Wi-Fi

完整构建时，`build_rpi4.sh` 将[板载 Wi-Fi 热插拔规则](rpi4/rootfs/etc/hotplug.d/ieee80211/20-brcmfmac-radio0)安装到固件的 `/etc/hotplug.d/ieee80211/20-brcmfmac-radio0`。如果板载网卡在 netifd 首次启动失败后才注册，规则会按硬件路径匹配 `radio0` 并重试一次。已连接、正在启动或手动关闭的无线设备都会跳过。可用 `logread -e brcmfmac-hotplug` 查看重试记录。

### USB 蓝牙

`bash build_rpi4.sh` 会将 [LuCI 蓝牙管理页](https://github.com/sbwml/luci-app-bluetooth)和简体中文翻译编入固件。刷机后，插入支持的 USB 蓝牙适配器，在 **服务 → 蓝牙** 中扫描、配对和连接设备。若页面找不到适配器，可在路由器上运行 `bluetoothctl list`，检查 BlueZ 是否识别到控制器。板载蓝牙和 GPIO 串口沿用 LEDE 默认设置。

首次配置会将插件、[Expect](https://github.com/sbwml/package_new_expect) 和 [BlueALSA](https://github.com/sbwml/package_new_bluez-alsa) 的固定版本下载到 `lede-rpi4/package/`，后续构建复用这些目录。脚本会为 BlueALSA 补上构建工具依赖，并将蓝牙音量参数限制为 0 到 127 的整数。

### 设备树补丁

树莓派 4 的内核构建也会编译 BCM2712 设备树。完整构建 Linux 6.18 时，`build_rpi4.sh` 在 LEDE 准备好内核源码后检查定时器中误放的 `iommus` 和重复的 `v3d` 标签。发现问题时，脚本会在当前内核构建目录应用 [设备树补丁](rpi4/patches/999-z-bcm2712-hvs-v3d.patch)。上游已修复或本地已应用时会跳过。如果仍有冲突但补丁不匹配，脚本会停止并打印源码目录。

直接运行 `bash build_rpi4.sh` 即可。如果之前手动把同名补丁复制到了 `lede-rpi4/target/linux/bcm27xx/patches-6.18/`，建议移走自己复制的那份，否则上游修复后 LEDE 仍会在脚本检查前尝试应用它。

## 保留配置升级固件

升级前先将重要配置备份到电脑，确认当前系统有 `/rom` 目录，再将与设备匹配的升级镜像上传到路由器。以 `/tmp/firmware.img.gz` 为例，在路由器上执行以下命令，镜像检查通过后才会开始升级。

```sh
sysupgrade -T /tmp/firmware.img.gz && sysupgrade -u -k /tmp/firmware.img.gz
```

保留配置升级时请同时使用 **`-u -k`**，不要加 `-n`。

- `-u` 跳过与当前 `/rom` 中同路径文件内容相同的备份项。已修改的配置仍会按备份规则保留。没有 `/rom` 的系统无法使用此参数。
- `-k` 将已安装软件包清单保存到备份中的 `/etc/backup/installed_packages.txt`，不会自动重装这些软件包。

如保留了原有网络配置，升级后请继续使用原 LAN 地址访问设备。

## H29K 首次写入 eMMC

确认目标设备为 `/dev/mmcblk0` 并备份数据后再写入。此操作会覆盖该设备上的数据。

```bash
dd if=openwrt-rockchip-armv8-hinlink_opc-h29k-squashfs-sysupgrade.img of=/dev/mmcblk0 bs=4M conv=fsync
sync
```
