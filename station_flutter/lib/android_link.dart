import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'firmware_image.dart';
import 'link.dart';
import 'mcumgr.dart';

/// Android and iOS companion transport. The phone joins the board's WPA2 hotspot and
/// talks directly to the ESP32-S3 over UDP; no desktop helper is involved.
class AndroidLink extends Link {
  AndroidLink({
    InternetAddress? host,
    this.debugPort = 8833,
    this.upgradePort = 1337,
    this.timeout = const Duration(milliseconds: 900),
    this.attempts = 2,
  }) : host = host ?? InternetAddress('192.168.47.1');

  final InternetAddress host;
  final int debugPort;
  final int upgradePort;
  final Duration timeout;
  final int attempts;
  bool _admin = false;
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
      await _ask('stop');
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
      final client = McumgrClient(host, port: upgradePort);
      if (op == 'info') return {'message': await client.status()};
      final image = _image;
      if (_selectedName == null) {
        throw const FormatException('请重新选择升级镜像');
      }
      return {
        'message': op == 'test'
            ? await client.trial(image, progress)
            : await client.confirm(image),
      };
    }
    if ((op == 'pair' || op == 'radio') && !_admin) {
      throw Exception('此操作只能通过 USB 桌面服务站完成');
    }
    if (op == 'connect') {
      if (arg != 'Wi-Fi') throw Exception('移动服务站仅支持 Wi-Fi 连接');
      final state = await _ask('status');
      _admin = state['admin'] == true;
      return {'state': state, 'legacy': state['version'] == '1.0.9+6'};
    }
    String cmd;
    if (op == 'pair' && RegExp(r'^[ -~]{8,63}$').hasMatch(arg)) {
      cmd =
          'pairhex ${arg.codeUnits.map((c) => c.toRadixString(16).padLeft(2, '0')).join()}';
    } else if (op == 'radio' && arg == 'off') {
      cmd = 'radio off';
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
    final state = await _ask(cmd);
    return {
      'state': state,
      'key': op == 'pair' && state['rc'] == 0 ? arg : null,
    };
  }

  Future<Json> _ask(String cmd) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final reply = Completer<Json>();
    late final StreamSubscription<RawSocketEvent> subscription;
    subscription = socket.listen((event) {
      if (event != RawSocketEvent.read || reply.isCompleted) return;
      while (true) {
        final datagram = socket.receive();
        if (datagram == null) break;
        if (datagram.address != host || datagram.port != debugPort) continue;
        final state = parseStateDatagram(datagram.data);
        if (state != null && !reply.isCompleted) reply.complete(state);
      }
    });
    try {
      final single = cmd.startsWith('start ') ||
          cmd.startsWith('replay ') || cmd.startsWith('renew ') ||
          cmd == 'tone' ||
          cmd.startsWith('pairhex ') ||
          cmd == 'radio off';
      final payload = utf8.encode(cmd);
      for (var attempt = 0;
          attempt < (single ? 1 : attempts) && !reply.isCompleted;
          attempt++) {
        final sent = socket.send(payload, host, debugPort);
        if (sent != payload.length) {
          throw const SocketException('无法发送设备调试数据包');
        }
        try {
          return await reply.future.timeout(timeout);
        } on TimeoutException {
          if (attempt + 1 == attempts || single) rethrow;
        }
      }
      return await reply.future;
    } finally {
      await subscription.cancel();
      socket.close();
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
  'wifi',
  'ap_error',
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
