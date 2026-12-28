### WeAct 固件 1.1.1 与 Flutter 服务站 1.6.2

新增 USB 原样反转。小车记录上一程的时间、速度设定和分段 PWM，倒序反向运行后自动停车。保留急停、电压保护和通信超时。PWM 不代表实测转速，回程距离未做实车验证。

停车至少 800 ms 并等电压就绪，在 Windows 服务站通过 USB 连接，进入电机面板点“原样反转”并确认。按 Esc、停止按钮或板载 KEY 停机。[回放说明](https://github.com/Netsurfing/NAVI-WeAct-S3/blob/v1.6.2/docs/replay-1.1.1.md)。旧固件和 Wi-Fi 连接不显示该按钮。

已有开发板请先断开电机动力，使用 navi-weact-update-1.1.1.bin 试运行并确认。first-install 整片镜像会覆盖设置和语音。iOS 真机 IPA 需另行签名。
