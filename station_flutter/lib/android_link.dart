import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'firmware_image.dart';
import 'navi_gatt.dart';
import 'link.dart';
import 'mcumgr.dart';

class StationLink extends Link {
  final ble = BleLink();
  bool wireless = false;

  @override
  Future<Json> call(String op, String arg, ValueChanged<int> progress, {Uint8List? bytes}) async {
    if (op == 'connect') wireless = arg == 'BLE';
    if (op == 'ports' && Platform.isAndroid) return {'ports': <String>[]};
    if (op == 'verify' && !Platform.isAndroid) {
      final result = await super.call(op,arg,progress);
      await ble.call(op,arg,progress,bytes: await File(arg).readAsBytes());
      return result;
    }
    if ((wireless || Platform.isAndroid) && op != 'ports') {
      return ble.call(op,arg,progress,bytes:bytes);
    }
    return super.call(op,arg,progress,bytes:bytes);
  }

  @override
  void dispose() {
    ble.dispose();
    super.dispose();
  }
}

class BleLink extends Link {
  BleLink({NaviGatt? transport}) : transport = transport ?? NaviGatt();
  final NaviGatt transport;
  @override
  void dispose() => unawaited(transport.close());

  bool _supportsRadio = false;
  VerifiedImage? _selected;
  String? _selectedName;

  VerifiedImage get _image {
    final image = _selected;
    if (image == null) {
      throw const FormatException('请先选择并校验升级镜像');
    }
    return image;
  }

  @override
  Future<Json> call(
    String op,
    String arg,
    ValueChanged<int> progress, {
    Uint8List? bytes,
  }) async {
    if (op == 'ports') return {'ports': <String>[]};
    if (op == 'close') {
      try { await _ask('stop'); } finally { await transport.close(); }
      return {};
    }
    if (op == 'verify') {
      if (bytes == null) throw const FormatException('未读取到升级镜像内容');
      final image = verifySignedImage(bytes);
      _selected = image;
      _selectedName = arg;
      return {'hash': image.hash, 'size': image.size, 'version': image.version};
    }
    if (op == 'info' || op == 'test' || op == 'confirm') {
      try {
        final client = McumgrClient(transport.exchange);
        if (op == 'info') return {'message':await client.status()};
        if (_selectedName == null) throw const FormatException('请重新选择升级镜像');
        return {'message': op == 'test' ? await client.trial(_image,progress) : await client.confirm(_image)};
      } finally {
        await transport.close();
      }
    }
    if (op == 'connect') {
      if (arg != 'BLE') throw Exception('请选择 BLE');
      await transport.open();
      try {
        final state = await _ask('status');
        _supportsRadio = state.containsKey('ble_auto');
        return {'state':state,'legacy':false};
      } catch (_) {
        await transport.close();
        rethrow;
      }
    }
    if (op == 'radio' && _supportsRadio && ['off','disable','auto'].contains(arg)) {
      final state = await _ask('radio $arg');
      if (state['rc'] == 0 && arg != 'auto') await transport.close();
      return {'state': state};
    }
    String cmd;
    if (op == 'volts' && RegExp(r'^[0-9]{1,6}$').hasMatch(arg)) {
      cmd = 'volts $arg';
    } else if ((op == 'replay' || op == 'renew') &&
        RegExp(r'^[0-9a-fA-F]{1,8}$').hasMatch(arg) &&
        int.parse(arg, radix: 16) != 0) {
      cmd = '$op $arg';
    } else if (['status', 'stop', 'tone'].contains(op)) {
      cmd = op;
    } else if (op == 'led' &&
        (arg == 'off' || arg == 'test' ||
            (RegExp(r'^[0-9]{1,5},(100|[0-9]{1,2})$').hasMatch(arg) &&
                int.parse(arg.split(',').first) <= 36001))) {
      cmd = 'led $arg';
    } else if (op == 'levels' && RegExp(r'^[0-9]{13}$').hasMatch(arg)) {
      final low = int.parse(arg.substring(0,5));
      final high = int.parse(arg.substring(5,10));
      final ticks = int.parse(arg.substring(10));
      if (low < 2700 || high <= low || high > 10800 || ticks < 1 || ticks > 600) {
        throw const FormatException('启动电压须高于保护电压，稳定时间须为 0.1–60 秒');
      }
      cmd = 'levels $arg';
    } else if (op == 'guard' && RegExp(r'^[0-9]{7,8}$').hasMatch(arg)) {
      cmd = 'guard $arg';
    } else if (op == 'start' ||
        op == 'keep' ||
        op == 'preset' ||
        op == 'dir' ||
        op == 'volume' ||
        op == 'shunt') {
      if (!RegExp(r'^[0-9]{1,4}$').hasMatch(arg)) {
        throw Exception('不支持的操作或参数');
      }
      if (op == 'start') {
        final nonce = (await _ask('status'))['nonce'];
        cmd = 'start $arg,$nonce';
      } else {
        cmd = '$op $arg';
      }
    } else {
      throw Exception('不支持的操作');
    }
    return {'state': await _ask(cmd)};
  }

  Future<Json> _ask(String cmd) async {
    try {
      final state = parseStateDatagram(await transport.command(cmd));
      if (state == null) throw const FormatException('蓝牙状态不完整');
      return state;
    } catch (_) {
      await transport.close();
      rethrow;
    }
  }
}

const _stateKeys = [
  'rc',
  'target',
  'duty',
  'fault',
  'ina',
  'mv',
  'ma',
  'mw',
  'alert',
  'shunt',
  'volume',
  'ble',
  'ble_error',
];

Json? parseStateDatagram(List<int> data) {
  final text = latin1.decode(data);
  final start = text.indexOf('S3 ');
  final end = text.indexOf(' END', start < 0 ? 0 : start);
  if (start < 0 || end < 0) return null;
  final fields = text.substring(start + 3, end).trim().split(RegExp(r'\s+'));
  if (fields.length != _stateKeys.length + 2) return null;
  final result = <String, dynamic>{'version': fields.first};
  for (var i = 0; i < _stateKeys.length; i++) {
    final value = int.tryParse(fields[i + 1]);
    if (value == null) return null;
    result[_stateKeys[i]] = value;
  }
  final nonce = fields.last;
  if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(nonce)) return null;
  result['admin'] = text.contains('P 1 V ');
  if (text.contains('D 0 P ') || text.contains('D 1 P ')) {
    result['debug'] = text.contains('D 1 P ');
  }
  final threshold = RegExp(r'T ([0-9]{1,5}) R ').firstMatch(text);
  if (threshold != null) result['start_mv'] = int.parse(threshold[1]!);
  result['resume_wait'] = text.contains('R 1 B ');
  final policy = RegExp(r'B ([01]) E ').firstMatch(text);
  if (policy != null) result['ble_auto'] = int.parse(policy.group(1)!);
  final volts = RegExp(r'E ([0-9]{1,6}) L ').firstMatch(text);
  if (volts != null) result['volts'] = int.parse(volts.group(1)!);
  final led = RegExp(r'L ([0-9]{1,5}) (100|[0-9]{1,2}) ([01]) (-?[0-9]{1,5}) D ').firstMatch(text);
  if (led != null && int.parse(led.group(1)!) <= 36001) {
    const keys = ['led_ticks', 'led_brightness', 'led_on', 'led_error'];
    for (var i = 0; i < keys.length; i++) {
      result[keys[i]] = int.parse(led.group(i + 1)!);
    }
  }
  final guard =
      RegExp(r'V ([0-9]+) ([0-9]+) ([0-9]+) ([0-6]) M ').firstMatch(text);
  if (guard != null) {
    const keys = ['limit_mv', 'stable_ms', 'elapsed_ms', 'guard'];
    for (int i = 0; i < keys.length; i++) {
      result[keys[i]] = int.parse(guard.group(i + 1)!);
    }
  }
  final motor =
      RegExp(r'M ([01]) ([01]) (100|[0-9]{1,2}) ([01]) S3 ').firstMatch(text);
  if (motor != null) {
    const keys = ['dir', 'default_dir', 'preset', 'physical'];
    for (int i = 0; i < keys.length; i++) {
      result[keys[i]] = int.parse(motor.group(i + 1)!);
    }
  }
  result['nonce'] = nonce.toLowerCase();
  return result;
}
