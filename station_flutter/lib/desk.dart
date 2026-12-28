import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_link.dart';
import 'link.dart';
import 'updates.dart' show newer;

export 'link.dart' show Json, Link;

bool get mobile => Platform.isAndroid || Platform.isIOS;

String? passphraseIssue(String value) {
  final units = value.codeUnits;
  if (units.length < 8 || units.length > 63) {
    return '密码长度需为 8–63 个字符';
  }
  if (units.any((c) => c < 0x20 || c > 0x7e)) {
    return '仅支持 ASCII 可见字符，可使用英文、数字、英文符号和空格';
  }
  return null;
}

String radioErrorText(Object? raw) {
  final code = raw is int ? raw : -1;
  return switch (code) {
    -2 => '尚未设置热点密码，请先通过 USB 设置密码',
    -5 => '热点密钥损坏或网络地址配置失败',
    -11 => 'Wi-Fi 驱动暂时忙碌，请稍后重试',
    -12 => '可用内存不足，Wi-Fi 启动失败',
    -13 => '请停机后短按 KEY 一次，等 1 秒，在 15 秒内重试',
    -16 => '电机正在运行或固件正在升级',
    -19 => '未找到 Wi-Fi 网络接口',
    -22 => 'Wi-Fi 驱动拒绝了热点参数',
    -34 => '传感器或网络参数超出范围',
    -95 || -134 => '设备不支持热点模式',
    -100 => '网络接口尚未就绪',
    -116 => '热点启停超时，请重试',
    _ => '热点错误码 $code',
  };
}

class Desk extends ChangeNotifier {
  final Link link;
  Desk({Link? client}) : link = client ?? (mobile ? AndroidLink() : Link());
  String port = 'Wi-Fi', note = '请选择连接方式。首次升级请使用 USB 串口。', path = '', job = '';
  List<String> ports = ['Wi-Fi'];
  Json state = {}, image = {};
  final List<Json> history = [];
  bool online = false, legacy = false, driving = false, failed = false;
  int speed = 15, volume = 50, progress = 0, page = 0;
  bool replaying = false;
  String _replayToken = '';
  bool get supportsReplay {
    final version = state['version'] as String? ?? '';
    final minimum = port == 'Wi-Fi' ? '1.1.2' : '1.1.1';
    return online && !legacy &&
        (version == minimum || version == '$minimum+0' || newer(version, minimum));
  }
  bool get canReplay => supportsReplay && ready && !active &&
      state['debug'] != true && state['guard'] == 4 && urgent.isEmpty;
  bool get active => replaying || driving || (state['target'] ?? 0) > 0;
  bool get ready => online && !legacy && !locked;
  bool get locked => job.isNotEmpty && !['status', 'keep', 'renew'].contains(job);
  bool get upgrading => ['test', 'confirm', 'info'].contains(job);
  Timer? timer;
  String urgent = '';
  bool dead = false;
  int cancelEpoch = 0;
  void change(VoidCallback action) {
    action();
    notifyListeners();
  }

  void info(String message, {bool error = false}) {
    note = message;
    failed = error;
    if (!dead) notifyListeners();
  }

  void clear() {
    _replayToken = '';
    online = legacy = driving = replaying = false;
    state = {};
    urgent = '';
    history.clear();
  }

  void stop({bool disconnect = false}) {
    cancelEpoch++;
    _replayToken = '';
    driving = replaying = false;
    if (!online || upgrading) return;
    if (urgent != 'close') urgent = disconnect ? 'close' : 'stop';
    if (job.isEmpty) {
      request(urgent);
    } else {
      notifyListeners();
    }
  }

  void begin() {
    request('ports');
    timer = Timer.periodic(const Duration(milliseconds: 320), (_) {
      if (ready && job.isEmpty)
        request(replaying ? 'renew' : driving ? 'keep' : 'status',
            driving ? '$speed' : '');
    });
  }

  Future<String?> request(
    String op, [
    String arg = '',
    Uint8List? bytes,
  ]) async {
    if (dead || locked) return null;
    final epoch = cancelEpoch;
    if (job.isNotEmpty) {
      if (['keep', 'status', 'renew'].contains(op)) return null;
      while (job.isNotEmpty && !dead) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      if (dead ||
          epoch != cancelEpoch ||
          urgent.isNotEmpty ||
          (!online && !['ports', 'connect', 'verify'].contains(op)))
        return null;
    }
    if ([
          'test',
          'info',
          'confirm',
          'pair',
          'volume',
          'shunt',
          'dir',
          'preset',
          'guard',
          'start',
          'verify',
          'radio',
        ].contains(op) &&
        active) return null;
    if (op == 'led' && (!ready || !state.containsKey('led_ticks') ||
        (arg != 'off' && (active || state['debug'] == true)))) return null;
    if (op == 'replay' && !canReplay) return null;
    if (op == 'renew' && !replaying) return null;
    if (replaying && !['renew', 'stop', 'close'].contains(op)) return null;
    if (op == 'start' && !ready) return null;
    if (op == 'stop' || op == 'close') {
      urgent = _replayToken = '';
      driving = replaying = false;
    }
    job = op;
    if (upgrading) progress = 0;
    if (op == 'verify') {
      path = '';
      image = {};
    }
    if (locked) notifyListeners();
    try {
      if ((op == 'replay' || op == 'renew') && port == 'Wi-Fi') {
        if (op == 'replay') {
          // A stop or disconnect during the challenge must cancel the launch.
          final response = await link.call('status', '', (_) {});
          if (dead || epoch != cancelEpoch || urgent.isNotEmpty) return null;
          final fresh = response['state'] as Json;
          final token = fresh['nonce'] as String? ?? '';
          if (fresh['rc'] != 0 || fresh['version'] != state['version'] ||
              fresh['wifi'] != 1 || fresh['target'] != 0 ||
              fresh['guard'] != 4 || fresh['debug'] == true ||
              !RegExp(r'^[0-9a-fA-F]{1,8}$').hasMatch(token) ||
              int.parse(token, radix: 16) == 0) {
            info('无法反转，请检查固件、电压和热点连接', error: true);
            return null;
          }
          _replayToken = token;
        }
        arg = _replayToken;
      }
      final result = await link.call(op, arg, (value) {
        progress = value;
        if (!dead) notifyListeners();
      }, bytes: bytes);
      if (dead) return null;
      if (op == 'ports') {
        ports = [...List<String>.from(result['ports']), 'Wi-Fi'];
        if (!online) port = ports.first;
        info(
          mobile
              ? '请在手机 Wi-Fi 设置中加入 NAVI-S3，再点连接设备。'
              : ports.length == 1
                  ? '未检测到 NAVI USB 串口。可连接 NAVI-S3 热点后选择 Wi-Fi。'
                  : '已发现 ${ports.length - 1} 个 NAVI 串口',
        );
      } else if (op == 'close') {
        clear();
        info('已断开连接');
      } else if (op == 'verify') {
        image = result;
        path = arg;
        info('板型、哈希及签名验证通过');
      } else if (upgrading) {
        clear();
        final msg = result['message'] as String;
        info(
          msg.startsWith('Active')
              ? msg
                  .replaceFirst('Active', '当前版本')
                  .replaceFirst('confirmed=True', '已确认')
                  .replaceFirst('confirmed=False', '试运行中')
              : msg.startsWith('Already')
                  ? '设备已运行所选版本'
                  : op == 'confirm'
                      ? '版本已确认，请重新连接'
                      : '已请求试运行重启，请重连检查后再确认版本',
        );
      } else {
        if (op == 'connect') {
          if (!ports.contains(arg)) ports = [arg, ...ports];
          port = arg;
          online = true;
          legacy = result['legacy'] == true;
          if (legacy) {
            page = 2;
            info('检测到 1.0.9+6，仅支持 USB 升级');
            return null;
          }
          info('已连接 $port');
        }
        state = result['state'] as Json;
        if (op == 'connect') volume = state['volume'];
        history.add({...state, 'time': DateTime.now()});
        if (history.length > 180) history.removeAt(0);
        if (op == 'replay' || op == 'renew') {
          final running = state['target'] > 0;
          replaying = running && state['rc'] == 0 &&
              epoch == cancelEpoch && urgent.isEmpty;
          if (!replaying) _replayToken = '';
          if (replaying) {
            info('原样反转中 · 设定 ${state["target"]}% · 点停止或按 KEY 停机');
          } else if (urgent.isEmpty) {
            if (op == 'renew' && running) stop();
            if (op == 'replay' && state['rc'] == -61) {
              info('没有有效运行记录，请先完成一次正常运行', error: true);
            } else if (state['fault'] != 0) {
              info('反转保护停机 (${state["fault"]})', error: true);
            } else if (op == 'renew' && !running) {
              info('原样反转已停止');
            } else {
              info('无法反转 (${state["rc"]})，请确认有有效记录、已停车 800 ms 且电压就绪',
                  error: true);
            }
          }
        } else if (state['rc'] != 0) {
          driving = false;
          info(
            (op == 'radio' || op == 'pair')
                ? '无线设置失败，请重试。${radioErrorText(state["rc"])}'
                : '指令被拒绝 (${state['rc']})，请检查按键、驱动和运行状态',
            error: true,
          );
        } else if (op == 'start' || op == 'keep') {
          driving = urgent.isEmpty && state['target'] > 0;
          if (op == 'start' && driving)
            info(mobile ? '电机测试中，点停止或按板载 KEY 停机' : '电机测试中，按 Esc 或板载 KEY 停止');
        } else if (op == 'radio') {
          if (arg == 'off' && port == 'Wi-Fi') {
            clear();
            info('已请求关闭热点，长按 KEY 可重新开启');
            return null;
          }
          final on = arg == 'on' && state['wifi'] == 1;
          final off = arg == 'off' && state['wifi'] == 0;
          info(
            on
                ? '热点已开启，使用已保存的密码连接 NAVI-S3'
                : off
                    ? '热点已关闭'
                    : '热点状态未改变，请重试',
            error: !(on || off),
          );
        } else if (op != 'status' && op != 'connect') {
          info(
            {
                  'dir': '当前方向已切换，重启后恢复默认方向',
                  'led': switch (arg) {
                    'off' => '地名指示灯已熄灭',
                    'test' => '已按保存的参数试灯',
                    _ => '地名指示灯设置已保存到设备',
                  },
                  'guard': '电压门槛和稳定时间已保存，重新计时',
                  'preset': '默认方向和启动键设置已保存到设备',
                  'stop': '已发送停机指令',
                  'pair': '密码已保存，下次开启热点时生效',
                  'volume': '音量已保存',
                  'tone': '已切换测试音',
                  'shunt': '分流阻值已应用，本次开机有效',
                }[op] ??
                '操作完成',
          );
        }
        return result['key'];
      }
    } catch (e) {
      if (replaying || op == 'replay' || op == 'renew') {
        try {
          await link.call('close', '', (_) {}).timeout(const Duration(seconds: 1));
        } catch (_) {
          link.dispose(); // The independent firmware watchdog remains active.
        }
      }
      clear();
      info('操作失败，请检查连接或文件。$e', error: true);
    } finally {
      job = '';
      if (!dead) {
        if (urgent.isNotEmpty && online) {
          request(urgent);
        }
        notifyListeners();
      }
    }
    return null;
  }

  @override
  void dispose() {
    dead = true;
    timer?.cancel();
    link.dispose();
    super.dispose();
  }
}
