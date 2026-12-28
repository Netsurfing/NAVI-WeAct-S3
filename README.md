# NAVI S3 · WeAct ESP32-S3-B

[![四端构建与发布](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/release.yml/badge.svg)](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/release.yml)

Zephyr **1.1.1** 与 Flutter 服务站 **1.6.2**。配套 U13T、MAX98357A、INA226 和 DRV8833。

GPIO16 为外接地名指示灯，高电平有效，1 kHz PWM。普通低电流 LED 正极经 1 kΩ 电阻接 GPIO16，负极接 GND。控制台的「地名指示灯」可设置亮度、定时或读卡后常亮，也可试灯和熄灭。默认亮 1 秒，亮度 50%。详见 [接线及使用说明](S3-使用说明.md)。

[下载正式版及校验值](https://github.com/Netsurfing/NAVI-WeAct-S3/releases/latest) · [接线与使用说明](S3-使用说明.md) · [移植记录](docs/history.md)

## 安装与更新

- Windows x64 解压后运行 `NAVI-S3.exe`。支持原生 USB 和 Wi-Fi。Android ARM64 安装 APK，沿用旧调试证书。iPhone 和 iPad 提供待签名 IPA 和 Apple Silicon 模拟器包。
- 手机使用 Wi-Fi。首次配置热点密码仍需电脑 USB，之后长按 KEY 2 秒开热点。已连接时，可短按 KEY 授权手机修改密码或关闭热点。
- 旧版需手动安装一次。服务站启动时优先读取 GitHub Releases 的 navi-release.json，无法下载时回退到 GitHub API。顶栏云朵可重查、下载并校验 SHA-256。Windows 单独解压启动新版本，Android 交由系统确认，iOS 将 IPA 存到“文件”供签名。
- 请先更新服务站到 1.6.1 或更新版本，以便自动识别三段式固件版本。下载固件后可离线点“读取缓存固件”。现有板只用 `navi-weact-update`，断开电机动力，试运行并确认。整片 `first-install` 会覆盖设置和语音。

## 外观

顶栏调色板或 Windows 的 Ctrl+, 可切换深海蓝、松石青、鸢尾紫、晚霞橙、玫瑰红、青竹绿。明暗模式、磨砂与不透明度会保存在本机。默认深海蓝、72%，采用 Flutter 窗口内渐变和模糊。桌面点击读数切换曲线，手机点击紧凑读数进入曲线页。

## KEY 调试

停机三击进出，双击换向，长按 0.6 秒点动，松手制动。正转橙闪、反转白闪。调试期间外部开关和服务站启动被锁定，停止指令仍有效。首次必须保存电压门槛与稳定时间。调试上限 50%，实际占空比受电压调节。测量及控制存在延迟，无法阻止瞬时跌落。请架空车轮测试，1.1.1 尚未做带载实测。

[原样反转使用说明](docs/replay-1.1.1.md) · USB 回放上一程的设定值与 PWM，按时间倒序运行后自动停车。

![模拟数据预览](docs/windows-preview.png)

## 自动发布

主分支的源代码和工作流变更触发 [release.yml](.github/workflows/release.yml)，也可在 main 手动运行。发布新版本时同步提高 pubspec.yaml 的版本与构建号、lib/updates.dart 的 stationVersion、固件 VERSION，并更新 docs/release.md。固件使用主版本、次版本、修订号三段格式，VERSION_TWEAK 固定为 0。四项构建全部成功后，发布任务汇总六个文件和校验清单，已有标签不会覆盖。仓库 firmware 目录中的 +14 为历史测试基线，最新镜像见 Releases。

Flutter 3.47.6 使用锁定依赖。独立签名任务分别使用仓库 Actions Secrets 中的 ANDROID_DEBUG_KEYSTORE_BASE64 和 MCUBOOT_KEY_BASE64。编译阶段不读取私钥。安卓包校验证书指纹、包名及 ARM64 架构，MCUboot 镜像校验签名、分区与语音文件系统。

## 源码和构建

| 路径 | 用途 |
| --- | --- |
| [apps/navi-weact](apps/navi-weact) | 固件、板级引脚、分区和 MCUboot 配置 |
| [apps/u13t-zephyr](apps/u13t-zephyr) · [modules/max98357a](modules/max98357a) | 读卡和音频驱动 |
| [station_flutter](station_flutter) | Android、iOS 与 Windows 客户端、协议和界面测试 |
| [tools](tools) | 桌面通信桥、固件打包和离线测试 |
| [firmware](firmware) | 历史镜像、语音包、验签公钥和 +10 协议测试样本 |

固件使用 [west.yml](west.yml) 固定的 Zephyr 修订和 Espressif HAL，需执行 `west blobs fetch hal_espressif`。Windows 构建脚本 [build.ps1](build.ps1) 默认使用本机的 west 工作区和独立构建目录，可通过参数调整。升级已部署板卡需要与 MCUboot 匹配的私钥，固件私钥不进仓库，也不提供给 Android 构建。检查镜像和电机逻辑用 `tools/selftest.py`，通信测试用 `tools/test_station.py`。

Windows 服务站依次运行 `tools/build_link.ps1` 和 `station_flutter/build.ps1`。Windows 发布包通过 Releases 提供，历史固件和编译缓存保留在开发机。Android 以 [GitHub Actions 工作流](.github/workflows/android.yml) 为准。
