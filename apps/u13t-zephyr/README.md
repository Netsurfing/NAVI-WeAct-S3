# U13T 读卡器 Zephyr 驱动

驱动通过 UART 读取 UID、读取单块或批量读取 S50 的 64 个块。写入普通数据块时会核对目标 UID，收到写入应答后再读回并比较全部 16 字节。示例在识别到新 S50 卡时默认读取物理块 0–8。两遍读回一致且属于同一张卡时，从第 1、2、4、5、6、8 块提取内容，去除块尾的 00 / FF 填充以及重复的有效内容，按块顺序拼接，然后将 GBK 解码为 UTF‑8 输出。第 0 块是厂商数据，第 3、7 块是扇区尾块。无效 GBK、换卡和校验失败会报告错误。

## STM32F407 接线

天空星 STM32F407VGT6 的读卡器使用 USART3，串口参数为 115200、8N1，无流控。

| STM32F407 | U13T |
| --- | --- |
| PB10 / USART3_TX | 第 3 脚 RXD |
| PB11 / USART3_RX | 第 4 脚 TXD |
| GND | 第 2 脚 GND |
| 3.3 V | 第 1 脚 VCC |

天空星独立读卡示例使用 USART1 Shell。用 3.3 V USB 转串口时，转接器 RX 接 PA9，TX 接 PA10，另接共地，终端设为 115200、8N1，并使用 UTF‑8。整合正式版通过板载 USB‑C 提供 Shell。

## 构建示例

在已经初始化并装好依赖的 Zephyr 工作区执行。下面的路径对应当前项目。

```powershell
Set-Location 'D:\skystar-zephyr-vgt6'
$env:TEMP = 'D:\skystar-zephyr-vgt6\.tmp'
$env:TMP = $env:TEMP
$py = 'D:/skystar-zephyr-vgt6/.venv/Scripts/python.exe'
& $py -m west build -b skystar_stm32f407vgt6 -p auto -d build-vgt6-u13t apps/u13t-zephyr/samples/stm32f407 -- '-DBOARD_ROOT=D:/skystar-zephyr-vgt6' "-DPython3_EXECUTABLE=$py"
```

使用其他 STM32F407 板型时，将板型改为对应 Zephyr board，并把示例的 [overlay](samples/stm32f407/boards/stm32f4_disco.overlay) 放到应用的 DTS overlay 中。按实际接线设置 UART 和 pinctrl，给读卡器使用独立串口。

## Shell 操作

| 命令 | 用途 |
| --- | --- |
| `u13t uid` | 读取当前卡号和类型 |
| `u13t read 4` | 读取第 4 块的 16 字节 |
| `u13t dump` | 读取当前 S50 卡的第 0–63 块 |
| `u13t text` | 校验块 0–8并输出 GBK 文本 |
| `u13t write 0CEAADCA 4 C2DEC2ED` | 向指定 UID 的第 4 块写入「罗马」的 GBK 字节，并回读校验 |
| `u13t keys_default` | 将模块保存的 A/B 密钥都设为 `FFFFFFFFFFFF` |

写入命令接受连续的 2–32 个十六进制数字，短数据补 `00`。第 0 块和各扇区尾块只用于读取。应用可根据写入时的编码，将返回的块数据按 GBK 或 UTF-8 解码。

## 接入现有应用

在 `find_package(Zephyr ...)` 之前把本目录加入 `EXTRA_ZEPHYR_MODULES`，或把该路径作为同名 CMake 参数传入。启用 `CONFIG_SERIAL=y` 和 `CONFIG_U13T=y`，在 UART 节点下增加兼容项为 `qiaoyouling,u13t` 的设备。可参考示例的 [CMakeLists.txt](samples/stm32f407/CMakeLists.txt) 和 [overlay](samples/stm32f407/boards/stm32f4_disco.overlay)。

```c
#include <zephyr/devicetree.h>
#include <u13t.h>

const struct device *reader = DEVICE_DT_GET(DT_ALIAS(u13t));
struct u13t_card card;
uint8_t data[U13T_BLOCK_SIZE];

int err = u13t_read_card(reader, &card);
if (err == 0) {
	err = u13t_read_block(reader, 4, data, &card);
}
```

[公开 API](include/u13t.h) 是同步接口，从线程上下文调用。批量读取时换卡或应答超时会返回错误，并在结果中保留已读取的块。已完成的扫描应检查每块的 `status`。写入返回超时或回读错误时，可再读目标块确认实际内容。

NAVI 整合版使用 U13T 的「自动读卡号」模式，通过 `u13t_wait_card_event()` 等待主动上报。收到 S50 卡号后用 `u13t_read_block_verified()` 双读物理块 4。接收中断分别投递读卡事件和命令应答，Shell 仍可手动查询。
