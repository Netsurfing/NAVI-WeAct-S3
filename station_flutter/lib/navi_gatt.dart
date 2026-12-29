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

  Future<void> open() async {
    await close();
    if (Platform.isAndroid) await UniversalBle.requestPermissions();
    final devices = <String>{};
    final scan = UniversalBle.scanStream.listen((device) {
      if (device.services.contains(service)) devices.add(device.deviceId);
    });
    try {
      await UniversalBle.startScan(scanFilter:ScanFilter(withServices:[service]));
      await Future<void>.delayed(const Duration(seconds:4));
    } finally {
      await scan.cancel();
      await UniversalBle.stopScan();
    }
    if (devices.isEmpty) throw Exception('未发现 NAVI-S3，请检查蓝牙权限并长按 KEY 2 秒开启蓝牙');
    if (devices.length != 1) throw Exception('发现多块 NAVI-S3，请只开启目标板的蓝牙');
    _id = devices.single;
    try {
      await UniversalBle.connect(id,timeout:const Duration(seconds:12));
      await UniversalBle.discoverServices(id);
      if (Platform.isAndroid || Platform.isWindows) {
        try {
          final mtu = await UniversalBle.requestMtu(id,247);
          _payload = (mtu-3).clamp(20,244);
        } catch (_) { _payload = 20; }
      }
      // Some hosts report insufficient authentication while the OS dialog is open.
      final watch = Stopwatch()..start();
      const window = Duration(seconds:45);
      while (true) {
        final remaining = window-watch.elapsed;
        if (remaining <= Duration.zero) throw TimeoutException('蓝牙配对超时');
        try {
          await UniversalBle.read(id,service,control,timeout:remaining);
          break;
        } catch (_) {
          if (watch.elapsed>=window || await UniversalBle.getConnectionState(id) != BleConnectionState.connected) rethrow;
          await Future<void>.delayed(const Duration(milliseconds:750));
        }
      }
    } catch (_) {
      await close();
      rethrow;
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
