import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:universal_ble/universal_ble.dart';

class NaviGatt {
  static const service = '60ef0001-c367-4aba-9241-12777ab9d301';
  static const control = '60ef0002-c367-4aba-9241-12777ab9d301';
  static const smp = '8d53dc1d-1db7-4cd3-868b-8a527460aa84';
  static const image = 'da2e7828-fbce-4e01-ae9e-261174997c48';
  String? _id;
  int _payload = 20;
  bool _subscribed = false;
  String get id => _id ?? (throw StateError('蓝牙已断开'));

  void Function(String)? onStage;

  static bool matches(BleDevice device) =>
      device.services.any((uuid) => uuid.toLowerCase() == service) ||
      device.name?.trim().toUpperCase() == 'NAVI-S3' ||
      device.rawName?.trim().toUpperCase() == 'NAVI-S3';

  static bool hasControl(List<BleService> services) => services.any(
      (s) => s.uuid == service && s.characteristics.any((c) => c.uuid == control));

  Future<void> open() async {
    await close();
    if (Platform.isAndroid) await UniversalBle.requestPermissions();
    final devices = <String>{};
    void collect(BleDevice device) {
      if (matches(device)) devices.add(device.deviceId.toLowerCase());
    }
    // A connected peripheral may no longer advertise. Check both sources.
    Future<void> connected() async {
      try {
        final list = await UniversalBle.getSystemDevices(
            timeout: const Duration(seconds: 3));
        list.forEach(collect);
      } catch (_) {
        // Some adapters only support discovery by advertisement.
      }
    }
    onStage?.call('正在查找 NAVI-S3 和系统已连接的蓝牙设备');
    await connected();
    final scan = UniversalBle.scanStream.listen(collect);
    try {
      await UniversalBle.startScan();
      for (int i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (i >= 3 && devices.isNotEmpty) break;
      }
    } finally {
      await scan.cancel();
      await UniversalBle.stopScan();
    }
    if (devices.isEmpty) await connected();
    if (devices.isEmpty) throw Exception('未发现 NAVI-S3。请断开另一端连接，检查附近设备权限和板上蓝牙开关');
    if (devices.length != 1) throw Exception('发现多块 NAVI-S3，请只开启目标板的蓝牙');
    _id = devices.single;
    var stage = '连接蓝牙';
    try {
      onStage?.call('已找到 NAVI-S3，正在建立连接');
      await UniversalBle.connect(id, timeout: const Duration(seconds: 30));
      stage = '查找控制服务';
      onStage?.call('正在核对 NAVI-S3 控制服务');
      final services = await UniversalBle.discoverServices(id,
          timeout: const Duration(seconds: 20));
      if (!hasControl(services)) throw const FormatException('缺少 NAVI-S3 控制特征');
      stage = '系统配对';
      onStage?.call('请在系统窗口输入配对码，已有绑定则自动验证');
      await UniversalBle.pair(id, timeout: const Duration(seconds: 45));
      stage = '验证加密连接';
      onStage?.call('正在验证加密连接');
      // Re-discover if the OS replaced the GATT link during pairing.
      if (await UniversalBle.getConnectionState(id) != BleConnectionState.connected) {
        await UniversalBle.connect(id, timeout: const Duration(seconds: 15));
        if (!hasControl(await UniversalBle.discoverServices(id))) {
          throw const FormatException('配对后未找到控制服务');
        }
      }
      try {
        final mtu = await UniversalBle.requestMtu(id, 247,
            timeout: const Duration(seconds: 5));
        _payload = (mtu - 3).clamp(20, 244);
      } catch (_) {
        _payload = 20;
      }
      // Only retry a read. Never resend a motor command after a timeout.
      for (int attempt = 0; attempt < 3; attempt++) {
        try {
          await UniversalBle.read(id, service, control,
              timeout: const Duration(seconds: 4));
          break;
        } catch (_) {
          if (attempt == 2) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
      }
    } catch (e) {
      await close();
      throw Exception('${stage}失败。旧固件请先用 USB 升级到 1.1.6，再移除系统中旧的 NAVI-S3 配对并重连。$e');
    }
  }

  Future<void> close() async {
    final device = _id;
    _id = null;
    _subscribed = false;
    _payload = 20;
    if (device != null) {
      try { await UniversalBle.disconnect(device,timeout:const Duration(seconds:3)); } catch (_) {}
    }
  }

  Future<Uint8List> command(String value) async {
    final device = id;
    final bytes = ascii.encode(value);
    if (bytes.length > 20) throw const FormatException('命令超长');
    const timeout = Duration(seconds:3);
    await UniversalBle.write(device,service,control,bytes,timeout:timeout);
    return UniversalBle.read(device,service,control,timeout:timeout);
  }

  Future<Uint8List> exchange(Uint8List frame,Duration timeout) async {
    final device = id;
    if (!_subscribed) {
      await UniversalBle.subscribeNotifications(device,smp,image);
      _subscribed=true;
    }
    final reply = Completer<Uint8List>();
    final buffer = BytesBuilder();
    final subscription=UniversalBle.characteristicValueStream(device,image,serviceId:smp).listen((chunk){
      if(reply.isCompleted) return;
      buffer.add(chunk);
      if(buffer.length<8) return;
      final data=buffer.toBytes();
      final size=8+(data[2]<<8)+data[3];
      if(data.length>=size || size>1024) reply.complete(data);
    });
    try {
      for(int offset=0;offset<frame.length;offset+=_payload) {
        if(device!=_id) throw StateError('蓝牙已断开');
        await UniversalBle.write(device,smp,image,
          Uint8List.sublistView(frame,offset,math.min(frame.length,offset+_payload)),
          withoutResponse:true,timeout:timeout);
      }
      return await reply.future.timeout(timeout);
    } finally {
      await subscription.cancel();
    }
  }
}
