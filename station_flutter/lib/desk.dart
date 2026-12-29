import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_link.dart';
import 'link.dart';
import 'updates.dart' show newer;

export 'link.dart' show Json, Link;

bool get mobile => Platform.isAndroid;

String? passphraseIssue(String text) =>
    RegExp(r'^[0-9]{6}$').hasMatch(text) ? null : '请输入 6 位数字';

String radioErrorText(Object? raw) => switch (raw) {
  -2 => '请通过 USB 设置 6 位蓝牙配对码',
  -16 => '请先停机并退出调试模式',
  -22 => '配对码无效，请关闭蓝牙后重新设置',
  _ => '蓝牙错误 $raw',
};

class Desk extends ChangeNotifier {
  final Link link;
  Desk({Link? client}) : link = client ?? StationLink() {
    final current = link;
    if (current is StationLink) {
      current.ble.transport.onStage = (message) {
        if (!dead && job == 'connect') info(message);
      };
    }
  }
  String port = 'BLE', note = '请选择连接方式。首次升级请使用 USB 串口。', path = '', job = '';
  List<String> ports = ['BLE'];
  Json state = {}, image = {};
  final List<Json> history = [];
  bool online = false, legacy = false, driving = false, failed = false;
  int speed = 15, volume = 50, progress = 0, page = 0;
  bool replaying = false;
  String _replayToken = '';
  bool get supportsReplay {
    final version = state['version'] as String? ?? '';
    final minimum = port == 'BLE' ? '1.1.3' : '1.1.1';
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
          'volts',
          'guard',
          'levels',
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
    if (op == 'connect' && arg == 'BLE') info('扫描 NAVI-S3，请在系统配对窗口输入 6 位配对码');
    job = op;
    if (upgrading) progress = 0;
    if (op == 'verify') {
      path = '';
      image = {};
    }
    if (locked) notifyListeners();
    try {
      if ((op == 'replay' || op == 'renew') && port == 'BLE') {
        if (op == 'replay') {
          // A stop or disconnect during the challenge must cancel the launch.
          final response = await link.call('status', '', (_) {});
          if (dead || epoch != cancelEpoch || urgent.isNotEmpty) return null;
          final fresh = response['state'] as Json;
          final token = fresh['nonce'] as String? ?? '';
          if (fresh['rc'] != 0 || fresh['version'] != state['version'] ||
              fresh['ble'] != 1 || fresh['target'] != 0 ||
              fresh['guard'] != 4 || fresh['debug'] == true ||
              !RegExp(r'^[0-9a-fA-F]{1,8}$').hasMatch(token) ||
              int.parse(token, radix: 16) == 0) {
            info('无法反转，请检查固件、电压和蓝牙连接', error: true);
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
        ports = [...List<String>.from(result['ports']), 'BLE'];
        if (!online) port = ports.first;
        info(
          mobile
              ? '固件 1.1.4 默认上电开启蓝牙，默认码 000000，已改码请用自定义码。'
              : ports.length == 1
                  ? '未检测到 NAVI USB 串口。可选择 BLE 后点击连接设备。'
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
          if (arg == 'auto') {
            info('已恢复上电自动开启蓝牙');
            return null;
          }
          if (arg == 'disable' || (arg == 'off' && port == 'BLE')) {
            if (port == 'BLE') clear();
            info(arg == 'disable' ? '蓝牙将持续关闭，长按 KEY 可临时开启' : '蓝牙临时关闭，下次上电自动开启');
            return null;
          }
          final on = arg == 'on' && state['ble'] == 1;
          final off = arg == 'off' && state['ble'] == 0;
          info(
            on
                ? '蓝牙已开启，连接 NAVI-S3 时输入配对码'
                : off
                    ? '蓝牙已关闭'
                    : '蓝牙状态未改变，请重试',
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
                  'volts': '目标电压与重启续行设置已保存',
                  'levels': '保护电压、启动电压和稳定时间已保存，重新计时',
                  'guard': '电压门槛和稳定时间已保存，重新计时',
                  'preset': '默认方向和启动键设置已保存到设备',
                  'stop': '已发送停机指令',
                  'pair': '蓝牙配对码已保存',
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
