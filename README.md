# NAVI S3 · WeAct ESP32-S3-B

[![固件与服务站构建发布](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/release.yml/badge.svg)](https://github.com/Netsurfing/NAVI-WeAct-S3/actions/workflows/release.yml)

Zephyr **1.1.7** 与 Flutter 服务站 **1.7.4**。配套 U13T、MAX98357A、INA226 和 DRV8833。

GPIO16 为外接地名指示灯，高电平有效，1 kHz PWM。普通低电流 LED 正极经 1 kΩ 电阻接 GPIO16，负极接 GND。控制台的「地名指示灯」可设置亮度、定时或读卡后常亮，也可试灯和熄灭。默认亮 1 秒，亮度 50%。详见 [接线及使用说明](S3-使用说明.md)。

[下载正式版及校验值](https://github.com/Netsurfing/NAVI-WeAct-S3/releases/latest) · [接线与使用说明](S3-使用说明.md) · [移植记录](docs/history.md)

## 安装与更新

- 首次切换请断开电机动力，松开 RUN，用 Windows 服务站通过 USB 试运行并确认 `navi-weact-update-1.1.7.bin`。整片 first-install 镜像会覆盖数据。新版移除了 Wi-Fi，旧热点密码不再使用。
- **蓝牙默认上电或复位后自动开启，默认配对码为 000000。** 已保存的自定义码优先。Windows 或 Android 选择 BLE，点击连接设备，在系统提示中输入配对码。仅开启目标板蓝牙。停机后可在控制台选择「临时关闭」（下次上电自启）或「持续关闭」（重启后仍关闭）。长按 KEY 约 2 秒可临时切换，不改变上电设置。持续关闭后，可用 KEY 临时开启并连接，或直接通过 USB 选择「恢复上电开启」。默认码公开，附近的人也可能连接并控制电机，建议停机后关闭蓝牙，通过 Windows USB 设置自己的六位数字码。
- 旧版需手动安装一次。服务站启动时优先读取 GitHub Releases 的 navi-release.json，无法下载时回退到 GitHub API。顶栏云朵可重查、下载并校验 SHA-256。Windows 单独解压启动新版本，Android 交由系统确认。
- 请先更新服务站到 1.7.4 或更新版本，以便自动识别三段式固件版本。下载固件后可离线点“读取缓存固件”。现有板只用 `navi-weact-update`，断开电机动力，试运行并确认。整片 `first-install` 会覆盖设置和语音。
## 物理启动与续行

在「电机控制 → 设置电压和时间」分别保存保护电压和启动电压。运行中降到保护电压或更低即停机。旧设置自动沿用原保护值，启动值为原值加 0.001 V，保持原先严格大于门槛的条件和稳定时间。

**目标电压模式缓启动**　物理开关启动和重启续行均从 0% 开始，每 20 ms 最多增加 1 个百分点。目标为 50% 时约需 1 秒，100% 时约需 2 秒。母线变化使目标占空比上升时也逐步增加，下降时按最新采样立即下调。松开开关或触发保护时立即撤销驱动。原样反转仍按已记录的 PWM 倒序回放。

先设置保护电压、启动电压和稳定时间，再在电机面板设置目标电压。GPIO4 接地启动时，占空比按目标电压除以 INA226 母线电压计算，四舍五入至整数百分比，最大 100%。例如目标 4 V，母线 8 V 时缓升至 50%，母线 3.5 V 且高于保护门槛时缓升至 100%。达到或低于保护门槛、采样失效或驱动故障仍会停车。该值是 PWM 平均电压估算，未补偿驱动压降。服务站测试与 KEY 点动维持原控制方式。

**重启续行默认关闭。** 已保存目标电压、保护电压、启动电压及稳定时间并启用续行时，若上电或复位时 GPIO4 已接地并保持，电机会在完成约 40 ms 消抖后持续等待。INA226 暂时无有效读数或电压低于启动电压时保持停机，没有等待时限。首次取得达到启动电压的新鲜有效读数后，跳过普通启动的稳定计时，从 0% 自动缓启动。Windows 和 Android 服务站会显示「续行等待中」。

等待期间松开 RUN、按 KEY、点停止、触发驱动故障或进入升级等互锁操作都会取消本次续行。已启动后若欠压或采样失效，仍需松开再按，不会因电压恢复而反复尝试。若电源波动导致整板再次复位，且 RUN 仍接地，则会重新进入续行判断。检修或升级前请松开 RUN 并断开动力。

固件现在保存最多 4 台设备的蓝牙绑定。首次从旧版升级或更改配对码后，请在 Windows 和 Android 系统中移除旧的 NAVI-S3 配对，只用一端在服务站连接，按系统提示输入配对码。首次配对请保持电机停止。重设配对码会清除板上旧绑定。服务站同时查找广播和系统已连接的设备，连接时验证控制服务。

板载 RGB 输出值减半，外接地名灯不变。普通待机时，电压越接近启动电压，绿灯闪得越快，达到启动电压即常亮。常亮只表示电压达标，普通启动还需完成稳定计时。普通模式长按 KEY 约 2 秒切换蓝牙，开启蓝灯短亮，关闭红灯短亮，约 1.8 秒后恢复电机状态指示。蓝牙开启不再常亮蓝灯。持续红闪表示异常。

## 外观

顶栏调色板或 Windows 的 Ctrl+, 可切换深海蓝、松石青、鸢尾紫、晚霞橙、玫瑰红、青竹绿。明暗模式、磨砂与不透明度会保存在本机。默认深海蓝、72%，采用 Flutter 窗口内渐变和模糊。桌面点击读数切换曲线，手机点击紧凑读数进入曲线页。

## KEY 调试

停机三击进出，双击换向，长按 0.6 秒点动，松手制动。正转橙闪、反转白闪。调试期间外部开关和服务站启动被锁定，停止指令仍有效。首次必须保存电压门槛与稳定时间。调试上限 50%，实际占空比受电压调节。测量及控制存在延迟，无法阻止瞬时跌落。请架空车轮测试，1.1.7 尚未做带载实测。

[原样反转使用说明](docs/replay-1.1.1.md) · Android 和 Windows 通过 BLE、Windows 也可通过 USB 回放上一程的设定值与 PWM，按时间倒序运行后自动停车。

![模拟数据预览](docs/windows-preview.png)

## 自动发布

主分支的源代码和工作流变更触发 [release.yml](.github/workflows/release.yml)，也可在 main 手动运行。发布新版本时同步提高 pubspec.yaml 的版本与构建号、lib/updates.dart 的 stationVersion、固件 VERSION，并更新 docs/release.md。固件使用主版本、次版本、修订号三段格式，VERSION_TWEAK 固定为 0。三项构建全部成功后，发布任务汇总四个安装和升级包和校验清单，已有标签不会覆盖。仓库 firmware 目录中的 +14 为历史测试基线，最新镜像见 Releases。

Flutter 3.47.6 使用锁定依赖。独立签名任务分别使用仓库 Actions Secrets 中的 ANDROID_DEBUG_KEYSTORE_BASE64 和 MCUBOOT_KEY_BASE64。编译阶段不读取私钥。安卓包校验证书指纹、包名及 ARM64 架构，MCUboot 镜像校验签名、分区与语音文件系统。

## 源码和构建

| 路径 | 用途 |
| --- | --- |
| [apps/navi-weact](apps/navi-weact) | 固件、板级引脚、分区和 MCUboot 配置 |
| [apps/u13t-zephyr](apps/u13t-zephyr) · [modules/max98357a](modules/max98357a) | 读卡和音频驱动 |
| [station_flutter](station_flutter) | Android 与 Windows 客户端、协议和界面测试 |
| [tools](tools) | 桌面通信桥、固件打包和离线测试 |
| [firmware](firmware) | 历史镜像、语音包、验签公钥和 +10 协议测试样本 |

固件使用 [west.yml](west.yml) 固定的 Zephyr 修订和 Espressif HAL，需执行 `west blobs fetch hal_espressif`。Windows 构建脚本 [build.ps1](build.ps1) 默认使用本机的 west 工作区和独立构建目录，可通过参数调整。升级已部署板卡需要与 MCUboot 匹配的私钥，固件私钥不进仓库，也不提供给 Android 构建。检查镜像和电机逻辑用 `tools/selftest.py`，通信测试用 `tools/test_station.py`。

Windows 服务站依次运行 `tools/build_link.ps1` 和 `station_flutter/build.ps1`。Windows 发布包通过 Releases 提供，历史固件和编译缓存保留在开发机。Android 以 [GitHub Actions 工作流](.github/workflows/android.yml) 为准。
