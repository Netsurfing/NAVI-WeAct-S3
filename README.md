# NAVI S3 · WeAct ESP32-S3-B

[![Android APK](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/android.yml/badge.svg)](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/android.yml)

Zephyr 固件 **1.0.9+14** 与 Flutter 服务站 **1.4.0+6**。支持 U13T 读卡、MAX98357A 地名播报、INA226 母线监测和 DRV8833 双向电机控制。Windows 支持 USB 和 Wi-Fi，Android 通过开发板热点调试与升级。

[接线和使用说明](S3-使用说明.md) · [在线升级 BIN](firmware/navi-weact-update-1.0.9+14.bin) · [固件校验值](firmware/SHA256SUMS) · [旧版移植记录](docs/history.md)

## 下载服务站

在 [版本下载页](https://github.com/Netsurfing/NAVI-WeAct-S3/releases) 获取已发布的 Windows x64 压缩包、Android ARM64 安装包和升级固件。Windows 解压后保留整个目录，运行 `NAVI-S3.exe`。首次配对与写入热点密码需要 Windows 服务站通过 USB 连接开发板。

如需最新一次 Android 构建，按以下步骤操作。

1. 登录有仓库权限的 GitHub 账号，打开 [Android APK 构建](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/android.yml)，选择最近一次成功的运行。
2. 在 **Artifacts** 下载 `NAVI-S3-Android-1.4.0-arm64`，解压得到 APK 和 SHA-256 文件。`internal-build` 仅供签名任务使用。
3. 在 ARM64 手机上安装。首次配对先在 Windows 服务站用原生 USB 设置密码并开启热点，再用手机加入 `NAVI-S3`，在应用中点「连接设备」。

工作流在 main 上的 Flutter 代码、测试固件或工作流变动时自动执行，也支持手动 Run workflow 和 `android-v*` 标签。手动构建请选 main。安装包保留 30 天。

构建使用 Flutter 3.47.6、JDK 17、Gradle 8.14.3 和锁定的 Dart 依赖。Linux 运行静态分析、界面与协议测试，跳过依赖 Windows 字体的截图测试。独立签名任务从仓库 Secret `ANDROID_DEBUG_KEYSTORE_BASE64` 读取与 Android 1.2.0 相同的调试证书，校验包名 `cn.navi.s3`、签名指纹、版本和 ARM64 架构。此证书供内部侧载使用。

## 固件与电机

已有设备使用上方的在线升级 BIN，先断开电机动力，试运行并核实状态后再确认。仅空板或恢复出厂时用 [16 MiB 首装镜像](firmware/navi-weact-first-install-1.0.9+14.bin)，整片写入会覆盖设置与语音。

首次运行须在服务站保存电压门槛和稳定时间。GPIO4 开关与服务站测试共用电压保护，按电压余量在设定的 PWM 上限内调速。欠压停机后松开开关再按。请先核对 INA226 读数，采样和执行延迟可能造成瞬时电压跌落。+14 尚未在带载实机上验证。

![Windows 服务站界面，模拟数据](docs/windows-preview.png)

## 源码和构建

| 路径 | 用途 |
| --- | --- |
| [apps/navi-weact](apps/navi-weact) | 固件、板级引脚、分区和 MCUboot 配置 |
| [apps/u13t-zephyr](apps/u13t-zephyr) · [modules/max98357a](modules/max98357a) | 读卡和音频驱动 |
| [station_flutter](station_flutter) | Android 与 Windows 客户端、协议和界面测试 |
| [tools](tools) | 桌面通信桥、固件打包和离线测试 |
| [firmware](firmware) | 当前镜像、语音包、验签公钥和 +10 协议测试样本 |

固件使用 [west.yml](west.yml) 固定的 Zephyr 修订和 Espressif HAL，需执行 `west blobs fetch hal_espressif`。Windows 构建脚本 [build.ps1](build.ps1) 默认使用本机的 west 工作区和独立构建目录，可通过参数调整。升级已部署板卡需要与 MCUboot 匹配的私钥，固件私钥不进仓库，也不提供给 Android 构建。检查镜像和电机逻辑用 `tools/selftest.py`，通信测试用 `tools/test_station.py`。

Windows 服务站依次运行 `tools/build_link.ps1` 和 `station_flutter/build.ps1`。Windows 发布包通过 Releases 提供，历史固件和编译缓存保留在开发机。Android 以 [GitHub Actions 工作流](.github/workflows/android.yml) 为准。
