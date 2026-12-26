### Flutter 服务站和 WeAct ESP32-S3-B

服务站外观参考丝路凸轮直行半径版 V1.2。支持六种主题色、明暗切换和可调的半透明磨砂面板。

- Windows x64 解压运行 NAVI-S3.exe，Android ARM64 使用原证书签名的 APK。iPhone／iPad 的 unsigned.ipa 需另行签名，simulator.zip 仅适用于 Apple Silicon 的 iOS 模拟器。
- 顶栏云朵检查 GitHub 正式版。可先下载并校验固件，再连 NAVI-S3 热点试运行。手机和电脑共用调试界面。无线改密码或关热点需短按 KEY 授权。
- 固件 1.0.9+16 改变 KEY 手势。停机三击进入调试，橙闪正转、白闪反转。双击换向，长按 0.6 秒按电压余量缓升至最高 50%，松手制动 300 毫秒。再次三击退出。首次须先在服务站保存保护参数。
- 已有板请断开电机动力，仅选 navi-weact-update 升级包。核实功能后再确认版本。first-install 整片镜像会覆盖设置与语音。此次新增手势及刹车未在实车上测量。
