# 旧版移植记录

本文保留历史版本的接线与命令。当前 DRV8833、INA226 和 GPIO4 的操作请查阅[使用说明](../S3-使用说明.md)。旧版二进制文件保留在原开发机。

## 历史固件 1.0.9+13

使用 Windows 服务站 1.3.0 和 签名升级包。停机三击 KEY 切换正反转，运行时正转橙灯、反转白灯。GPIO4 与 GND 之间接常开启动键，在服务站保存方向与占空比后按住运行、松开停止。旧 APK 不显示方向，请用新版桌面端核对转向。

## 历史固件 1.0.9+12

指示灯修复请使用 1.0.9+12 签名升级包。Windows 1.2.0 压缩包附带的 +11 为旧版。

- 控制板为 WeAct ESP32-S3-B 16 MB，电机驱动为 DRV8833，电压、电流和功率采样为 INA226。启动默认分流阻值 100 mΩ，对应板载 R100。仅 +13 及更早版本允许 INA226 离线启动，端口 `GPIO9/10/11` 与驱动 `GPIO12/13/14/15` 见使用说明。
- 从 `1.0.9+11` 起可用 USB 桌面服务站写入自定义 WPA2 密码。密码为 8–63 位 ASCII 可见字符，即英文大小写字母、数字、英文符号和空格，区分大小写。随机按钮使用安全随机源生成 24 位小写十六进制密码。旧的 24 位十六进制配对命令仍兼容。
- 写密码只允许原生 USB。密码先写临时文件再重命名，保存在 LittleFS，关闭热点后写入，下次开启热点时使用。无线连接只开放调试和 MCUboot 升级，不开放改密、启停热点或通用终端。
- 已通过 USB 实机核验 `1.0.9+11` 活动槽和确认状态。板上报告的 MCUboot 镜像哈希为 `8ab525c3f5b9120c9a1b54da58e08a1fed875d50c90c756940b91610ef8bde0d`。原始发布文件的 SHA-256 见 [firmware/SHA256SUMS](../firmware/SHA256SUMS)。

## 桌面与 Android 服务站

- 两端共享 Flutter 界面，都能无线查询状态、停止电机、播放测试音、调音量、改分流、调速、查询启动槽及执行签名升级。Windows 版另可经 USB 使用全部功能，包括设置密码和启停热点。Android 版直接使用 Dart UDP 8833 与 MCUmgr UDP 1337，不需要电脑或辅助进程。
- Android 首次使用由电脑 USB 设置密码并开启热点，手机在系统 Wi-Fi 中手动加入 `NAVI-S3`。回到应用点“连接设备”。热点没有互联网是正常现象，Android 版不包含 USB 串口、热点启停或密码写入。
- Android 在内存中读取所选 BIN，先校验板型、MCUboot 元数据、SHA-256 和 ECDSA P-256 签名，再分块上传。试运行重启后需重连，确认界面运行版本后再点确认。手机上必须保留所选 BIN 直到确认完成。
- 发布文件位于 release，包括 Windows x64 压缩包、Android arm64 APK 和各自的 SHA-256。APK 使用 Android debug 证书签名，适合直接侧载，不是应用商店发布证书。

## 构建与测试

固件构建前确保 west 工作区中的 `modules/hal/espressif` 为清单指定版本，并执行 `west blobs fetch hal_espressif`。运行 `build.ps1` 编译签名并更新 `firmware`，运行 `tools/selftest.py` 检查驱动与控制逻辑。通信组件由 `tools/build_link.ps1` 使用 PyInstaller 打包到 `D:/NAVI-S3/link-dist/S3-Link`。桌面构建运行 `station_flutter/build.ps1`，Android 构建运行 `station_flutter/build_android.ps1`，两者均先执行离线依赖解析、静态分析与测试。`build_android.ps1` 可传 `-TestOnly` 只跑检查。旧版 Tk 服务站源码仍在 `tools/station.py`。

---

# NAVI 1.0.9+6 · WeAct Studio ESP32-S3-B

本移植基于本机天空星工程的 NAVI 1.0.9 工作副本和 Zephyr 4.5.0，目标为 `weact_esp32s3_b/esp32s3/procpu`。采用 [Zephyr 的 WeAct 板级定义](https://docs.zephyrproject.org/latest/boards/weact/esp32s3_b/doc/index.html)，适用于 [WeAct ESP32S3-B](https://github.com/WeActStudio/WeActStudio.ESP32S3-AorB/tree/main/ESP32S3-B) 的 ESP32-S3R8、16 MB Flash 版本。应用运行在 PROCPU，不需要启用 PSRAM、无线电或第二个核。

**已通过配套 tools/update.py 升级并确认 1.0.9+6。** 实机读回启动版本、签名镜像哈希、1000 µs 默认中位、停机状态和 31 条语音。未实测电调波形。服务站 0.3.7 起可识别本工程签名升级包。

## 单向电调与中位校准

使用服务站 0.3.8 和 WeAct NAVI 1.0.9+6。固件只输出正向油门，GPIO8 为 50 Hz，默认停机 1000 µs，满油门 2000 µs。默认设置下每增加 1% 油门，脉宽增加 10 µs。使用前确认电调已设置为单向。回退到旧双向固件会恢复 1500 µs，升级和回退时请断开电机动力。

1. 连接后核对「单向 · 正转」及 1000 µs 停机指令。单向固件没有反转命令。服务站会依据板端回读切换界面，旧双向固件仍显示原来的方向选择和 1500 µs 默认中位。
2. 中位需要微调时，先断开动力。在「中位校准」输入脉宽，点「输出并设为中位」，也可用 ±1、±10 µs 即时微调。关闭窗口后继续输出。点「恢复 1000 µs」或重启开发板恢复默认。界面指令值不能替代示波器实测。
3. 调速从当前中位线性增加到 2000 µs。停机、回中、保护及测试模式失联时均回到当前中位。校准允许输出 1–19999 µs，实际允许范围请按电调规格确认。中位在 1000–1999 µs 时才允许启动，修改后保持中位 0.5 秒。

## 免检电压直接启动

连接原生 USB，在「电机控制」打开「免检电压」。开关本身不会启动电机。可以跳过电压参数和「应用参数」。

- 核对电源和电调中位，固定车体并架空驱动轮。免检运行期间没有欠压、过压、ADC 故障停机和按额定电压限幅。没有接电压采样时可用此模式。
- 设置「启动油门及上限」，默认 5%，已配置更低上限时采用较低值。点「直接启动」后无需等待电压检查，约 0.8 秒缓升到所选油门。也可点「测试调速」从 0% 开始。运行时可在所选上限内调节。
- 「回中 0%」保留免检会话。点「停止电机」、按板载 KEY 停机、切换页面或断开连接会结束会话。通信中断约 1.5 秒后自动停机。停机后恢复电压检查，原有配置不变。板载 KEY 不会发起免检启动。

板端命令包括 motor neutral <微秒>、motor start、motor test 和 motor direct <上限> <初始值>。免检与测试模式需持续发送 motor hold。非零正向油门和自定义脉宽通过模拟验证，实际电调响应需另行核对。

## 默认电压检查下的测试调速

原生 USB 连接后打开「电机控制」。确认电调中位、母线采样和实测电压相符，固定车体并架空车轮。填写停机阈值、额定电压和油门上限，点击「应用参数」。点「测试调速」进入零油门测试。电压检查通过后，滑块松开下发，加减键每次调 1%。「回中 0%」保留测试，「停止电机」退出。界面显示指令油门，无转速传感器反馈。

板端 `motor test` 与常规 `motor start` 分开。测试期间 `motor speed N` 限定在 0 到已配置上限之间。服务站每约 400 ms 发送 `motor hold` 续期并读回状态。测试与免检模式会在 1500 ms 未续期或调速时自动回中。单独查询 `motor status` 不续期。断联或保护停机后不会自动恢复。普通模式拔线不停机。

1.0.9+2 已通过 USB 状态和停机回读。非零调速、断联、限幅和欠压保护由离线 C 测试使用模拟输入验证。未实测电机带载或电调波形。

## 语音修正与实测（1.0.9+1）

原版播放时长约为文件时长的一半。新版在 I2S 启动前准备好整句的 DMA 描述符，避免播放途中追加音频块时丢失数据。保留 16 kHz 采样率。以下为固件记录的 I2S 启动到发送结束的时长，不含文件读取时间。

| 地名 | 文件时长（毫秒） | 板上播放（毫秒） |
| --- | ---: | ---: |
| 哈密 | 670.4 | 671 |
| 西安 | 749.5 | 751 |
| 伊斯坦布尔 | 1358.4 | 1359 |
| 阿德里安堡 | 1387.2 | 1389 |

- 地名语音在音量调节前放大并对峰值做软限幅。用实际 C 函数核对 31 条语音，数字信号均方根增益为 9.46 至 10.10 dB。1 kHz 测试音保持原幅度。可用 `media volume 80` 调到 80%，下一句生效。
- 单块可放 1.5 秒语音，覆盖当前最长的地名。自定义长音频会分段发送，段间可能有短暂停顿。

## 首次烧录

1. 断开电机动力电源及电调信号。若用原 A 版电源板配合 USB 调试，先断开 J3 供电，避免 USB 与外部 5 V 同时供核心板。用数据线接板载 USB 转串口口，查看实际 COM 号。可以只接开发板完成首装。
2. **首装会覆盖整片 16 MB Flash，包括旧程序、配置和数据。** 先备份需要保留的内容。首装文件为 navi-weact-first-install-1.0.9+6.bin，包含 MCUboot、签名应用和 31 条地名语音。写入地址 `0x0`。已有设备日常升级请用下文的试运行流程。
3. 在本机 PowerShell 执行下面命令。将 COM7 换成转串口口的实际端口。第一条脚本命令只校验文件，第二条会写入。脚本先校验 SHA-256，再通过 [esptool](https://docs.espressif.com/projects/esptool/en/latest/esp32s3/esptool/basic-commands.html) 检查芯片和容量。连接不上时，按住 BOOT，点按 RESET，松开 BOOT，再执行烧录命令。传输不稳可附加 `-Baud 115200`。

~~~powershell
Set-Location 'S:\工创赛\NAVI-WeAct-S3'
.\flash.ps1
.\flash.ps1 -Port COM7 -FactoryInstall
~~~

4. 烧录成功后松开 BOOT，移到芯片原生 USB 口，必要时点按 RESET。此时原生口提供 Zephyr USB CDC ACM，产品名为 `NAVI WeAct ESP32-S3-B`。选它新出现的 COM 口，以 115200、8N1 打开终端，按回车。两只 USB 口对应的 COM 号可能不同。

## 接线

以下是本移植选用的 GPIO，详见 [app.overlay](../apps/navi-weact/app.overlay)。所有信号共地，UART 为 3.3 V 电平。板载 USB 使用 GPIO19、20，转串口保留 GPIO43、44。GPIO0 保持 BOOT 功能。

| 功能 | WeAct 端 | 外设端 | 原 NAVI 电源板 A 版 |
| --- | --- | --- | --- |
| 读卡器 TX 输出 | GPIO17 | U13T 第 3 脚 RXD | J7-3 |
| 读卡器 RX 输入 | GPIO18 | U13T 第 4 脚 TXD | J7-4 |
| 音频 BCLK | GPIO6 | MAX98357A BCLK | J7-5 |
| 音频 LRCLK | GPIO5 | MAX98357A LRC / WS | J7-6 |
| 音频数据 | GPIO7 | MAX98357A DIN | J7-7 |
| 电调信号 | GPIO8 | 外置 50 Hz 电调信号输入 | 直连电调，J7-1 悬空 |
| 母线电压 | GPIO1，ADC1_CH0 | VIN 经 100 kΩ / 20 kΩ 六分之一分压 | J7-2 VIN_SENSE |
| 逻辑地 | GND | 信号地 | J7-8 |
| 采样开关供电 | 3V3 | U2 控制电源 | J7-9 |
| 调试键 / 运行停机 | GPIO45 | 板载 KEY@USER，按下接 3.3 V，10 kΩ 下拉，高有效 | 无需外接 |
| 心跳灯 | GPIO48 | 板载 WS2812，绿色每秒切换 | 无需外接 |

U13T 第 1 脚接 3.3 V，第 2 脚接 GND，设为自动读卡号模式，115200、8N1。使用 A 版电源板时，U13T 由 J4 供电，J7-9 单独给采样开关供电。MAX98357A 由符合模块规格的电源供电，扬声器跨接 SPK+、SPK−。板载 RGB 灯和功放分别使用 I2S0、I2S1，采用独立的 DMA 发送通道。

**GPIO1 只接分压后的采样信号，不能接原始母线。** 参阅[乐鑫 GPIO 对照表](https://docs.espressif.com/projects/esp-idf/en/stable/esp32s3/api-reference/peripherals/gpio.html)。电机接外置电调输出，旧 A 版电源板 J6 留空，原 Q1 直驱支路禁用。上电固定输出 1000 µs，非标准中位电调须断开动力后再校准。

## 上板验收

保持电机断电，先在原生 USB CDC 终端逐条执行。

~~~text
navi
places status
media volume 20
media tone
media status
places play e8a5bfe5ae89
motor status
~~~

- `navi` 应输出 `NAVI 1.0.9+6 weact_esp32s3_b/esp32s3/procpu`。语音库应显示 `mounted` 和 `clips: 31`。测试音为 1 kHz，地名测试播放“西安”。停止播放用 `media stop`。重启后检查 `media volume` 是否保留设置。初始音量 50，范围 0 至 100。
- S50 卡从 0 编号的物理块 4 保存完整 GBK 地名，例如“西安”为 `CE F7 B0 B2`，余下字节补 `00` 或 `FF`。卡片靠近后，固件双读块 4 并比对 UID 与内容。相邻同 UID 上报小于 500 ms 时合并。用 `u13t uid`、`u13t read 4`、`u13t text` 排查。手动播放命令接收 UTF-8 十六进制。
- 确认 `motor status` 显示 `off`、`ready=1`、`configured=0`。核对母线读数与万用表。用示波器检查 GPIO8，目标周期 20 ms、中位高电平 1000 µs，开机至少 500 ms 禁止启动。状态值仅为指令，不能替代波形测量。
- 先断开动力做启停和欠压测试。每次开机都要用 `motor config <停机阈值mV> <额定电压mV> <油门上限百分比>` 配置本次参数。根据硬件实测选择参数。按 KEY 或执行 `motor start` 开始资格检查，连续 300 ms 达到阈值加 300 mV 后，在 800 ms 内升至受限油门。欠压、超过 16000 mV 或采样失败回中，需手动重新启动。用 `motor stop` 或 KEY 停机。**拔掉串口不会停机。**
- Zephyr 4.5 的 ESP32 MCPWM 通用设置会把占空比取整到百分之一。本移植使用驱动完成时钟和引脚初始化，独占 MCPWM0 定时器 0 和输出 0A，按 1 MHz 计数写比较寄存器，在周期边界更新脉宽。运行时限制 Flash 写操作。运行中调整音量会在下一次准备音频块时生效，停机后再设置一次可保存。

## 后续升级和语音

服务站 0.3.7 起可在「固件更新」选择 签名升级 BIN，也可使用 [tools/update.py](../tools/update.py)。升级 BIN 不能直接从地址 0 烧录。停止播放和电机，断开动力，关闭占用 USB CDC 的终端。以下示例中 COM9 为原生 USB 口，改成实测端口。传入新版本时，把 `$bin` 改为相应文件。

~~~powershell
$python = 'D:/skystar-zephyr-vgt6/.venv/Scripts/python.exe'
$bin = '.\firmware\navi-weact-update-1.0.9+6.bin'
& $python -B tools/update.py verify --image $bin
& $python -B tools/update.py status --port COM9
& $python -B tools/update.py test --port COM9 --image $bin
~~~

试运行会校验签名、上传到备用槽、核对哈希，然后请求重启。相同镜像会直接跳过。重新连接后执行 `status` 核实运行版本与哈希，检查各项功能。未确认时再复位可回退，确认后保留当前镜像。

~~~powershell
& $python -B tools/update.py confirm --port COM9 --image $bin
~~~

语音包沿用 [places.bin](../firmware/places.bin)，格式为 NAVIPCM1，16 kHz 单声道 PCM。首装已预置，签名升级保留 LittleFS。需要单独替换时，可用本机原有的 MCUmgr 上传脚本，传入实际的原生 USB 串口号。

~~~powershell
& $python -B 'D:/skystar-zephyr-vgt6/tools/skystar-terminal/places_pack.py' 'S:/工创赛/地名语音' '.\firmware\places.bin' --upload-only --port COM9
~~~

## 构建及验证

本机安装了独立的 ESP32-S3 工具链与打包环境，复用天空星工程的 Zephyr 及其 Python 环境。工程源文件在本目录，构建脚本将其复制到 D 盘短路径。构建会重新签名并更新 firmware 目录。

~~~powershell
Set-Location 'S:\工创赛\NAVI-WeAct-S3'
pwsh -File .\build.ps1
& 'D:/NAVI-S3/tools/Scripts/python.exe' -B tools/selftest.py
& 'D:/skystar-zephyr-vgt6/.venv/Scripts/python.exe' -B tools/update.py verify
~~~

- 本机 Zephyr 根工作区为 `D:/skystar-zephyr-vgt6`，源码修订固定在 [west.yml](../west.yml)。独立构建区为 `D:/NAVI-S3`，包含 Zephyr SDK 1.0.1 的 Xtensa ESP32-S3 工具链和配套 hal_espressif。应用 ELF、MCUboot ELF 分别在 `build/navi-weact/zephyr`、`build/mcuboot/zephyr`。
- **保管好外部签名私钥** `D:/NAVI-S3/keys/navi-weact-p256.pem`。该密钥为本次 WeAct 移植单独生成，工程只包含公钥。升级须使用与板上引导程序匹配的密钥。更换密钥后需要重装相应 MCUboot。签名由 MCUboot 验证，此流程不烧写 eFuse。
- 在其他机器上，先在独立 West 工作区用本目录的清单执行 `west init -l .` 和 `west update`。安装 Zephyr 4.5.0 的 Python 依赖、MCUboot 的 imgtool、esptool 5.7.0、littlefs-python 0.19.2、smpclient 7.4.0 及 Zephyr SDK 1.0.1 的 ESP32-S3 工具链。为 `build.ps1` 指定绝对路径参数 `-WestRoot`、`-Work`、`-Python`、`-Sdk`、`-Key`。仅建立全新签名体系时使用 `-CreateKey`。离线 C 测试需要 MSVC 或 cc。
- [分区定义](../apps/navi-weact/partitions.dtsi) 由引导程序和应用共享。引导程序位于 `0x0`，系统区位于 `0x10000`，主槽位于 `0x20000`，备用槽位于 `0x1A0000`，额外预留一个 4 KiB 擦除扇区用于偏移交换。语音和音量使用 `0x800000` 至 `0xFFFFFF`。
- 离线验证检查引导程序与签名公钥匹配、镜像入口与版本、两个构建的分区布局、语音 CRC、LittleFS 回读和升级槽初始状态。主机测试编译实际的 C 读卡协议和 GBK 解码器，覆盖 31 个地名及两种填充、无效 GBK、帧头转义和校验失败。文件校验见 [SHA256SUMS](../firmware/SHA256SUMS)。

