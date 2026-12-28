### WeAct 固件 1.1.0 与 Flutter 服务站 1.6.1

固件改用三段式版本号。开发板上报、服务站验签结果和固件文件名统一显示 1.1.0。读卡、指示灯和电机功能保持不变。

请先将服务站更新至 1.6.1，再点顶栏云朵下载固件。旧服务站无法自动识别新文件名。新版仍支持历史升级包。

已有开发板请断开电机动力，使用 `navi-weact-update-1.1.0.bin` 试运行，确认正常后再确认版本。整片镜像 `first-install` 会覆盖设置和语音。

- Windows x64 解压运行 NAVI-S3.exe，Android ARM64 使用原证书签名的 APK。iPhone／iPad 的 unsigned.ipa 需另行签名，simulator.zip 仅适用于 Apple Silicon 的 iOS 模拟器。
