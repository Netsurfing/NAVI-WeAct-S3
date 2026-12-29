import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navi_s3/main.dart';
import 'package:navi_s3/desk.dart';

class Mock extends Link {
  final calls = <String>[];
  final args = <String>[];
  String version = '1.1.0';
  bool completed = false, disconnected = false;
  int ble = 0, direction = 0;
  @override
  Future<Json> call(
    String op,
    String arg,
    ValueChanged<int> progress, {
    Uint8List? bytes,
  }) async {
    calls.add(op);
    if (disconnected && op == 'renew') throw Exception('USB disconnected');
    args.add(arg);
    if (op == 'ports')
      return {
        'ports': ['COM19'],
      };
    if (op == 'dir') direction = int.parse(arg);
    final on = ['keep', 'start', 'replay'].contains(op) ||
        (op == 'renew' && !completed);
    if (op == 'radio') ble = arg == 'on' ? 1 : 0;
    return {
      'state': <String, dynamic>{
        'version': version, 'volts':0,
        'led_ticks': 10, 'led_brightness': 50, 'led_on': 1, 'led_error': 0,
        'guard': 4, 'limit_mv': 7000, 'stable_ms': 2000, 'elapsed_ms': 2000,
        'dir': direction, 'default_dir': 0, 'physical': 0, 'preset': 25,
        'rc': op == 'renew' && completed ? -13 : 0,
        'duty': on ? 13 : 0,
        'target': on ? 15 : 0,
        'fault': 0,
        'volume': 55,
        'ina': 0,
        'mv': 7100,
        'ma': -122,
        'mw': -866,
        'alert': 0,
        'shunt': 10,
        'ble': ble, 'nonce': 'beef',
        'ble_error': 0,
      },
      'key': arg,
    };
  }
}

void main() {
  testWidgets('phone BLE replay button, version gate, consent and stop', (t) async {
    t.view.physicalSize = const Size(360, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock()..ble = 1..version = '1.1.1';
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    await d.request('connect', 'BLE');
    await t.pumpAndSettle();
    expect(find.textContaining('BLE 原样反转需固件'), findsOneWidget);
    expect(d.canReplay, false);
    link.version = '1.1.3';
    await d.request('status');
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      final button = find.text(label).last;
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
    }
    await tap('原样反转');
    expect(link.calls, isNot(contains('replay')));
    await tap('确认反转');
    expect(d.replaying, true);
    await d.request('renew');
    expect(link.args.last, 'beef');
    await tap('停止');
    expect(link.calls.last, 'stop');
    expect(d.active, false);
    final pending = d.request('replay');
    d.stop();
    await pending;
    await t.pumpAndSettle();
    expect(link.calls.where((c) => c == 'replay'), hasLength(1));
  });

  testWidgets('USB replay requires consent, renews and stops with Esc', (t) async {
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    d.begin();
    await t.pumpAndSettle();
    await d.request('connect', 'COM19');
    await t.pumpAndSettle();
    expect(find.text('原样反转'), findsNothing);
    await d.request('replay');
    expect(link.calls, isNot(contains('replay')));
    link.version = '1.1.1';
    await t.pump(const Duration(milliseconds: 350));
    await t.pump();
    final button = find.text('原样反转');
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(link.calls, isNot(contains('replay')));
    await t.tap(find.text('确认反转'));
    await t.pumpAndSettle();
    expect(d.replaying, true);
    expect(t.widget<Slider>(find.byType(Slider).first).onChanged, isNull);
    for (final op in ['dir', 'keep', 'start', 'replay']) {
      await d.request(op, '1');
    }
    await t.pump(const Duration(milliseconds: 350));
    expect(link.calls.last, 'renew');
    expect(link.calls.where((op) => op == 'replay'), hasLength(1));
    expect(link.calls.where(['start','dir','keep'].contains), isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(link.calls, contains('stop'));
    expect(d.replaying, false);
    d.timer?.cancel();
    await d.request('replay');
    link.completed = true;
    await d.request('renew');
    expect(d.active, false);
    expect(d.failed, false);
    link.completed = false;
    await d.request('replay');
    link.disconnected = true;
    await d.request('renew');
    expect(d.online, false);
    expect(d.active, false);
    expect(d.failed, true);
    await d.request('connect', 'BLE');
    expect(d.supportsReplay, false);
    await t.pumpAndSettle();
  });

  testWidgets('place LED time, brightness, latch, test and off', (t) async {
    t.view.physicalSize = const Size(360, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    await d.request('connect', 'BLE');
    await t.pumpAndSettle();
    Future<void> tap(String text) async {
      final button = find.text(text);
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
    }
    await tap('设置指示灯');
    await t.enterText(find.byType(TextFormField), '3600.1');
    await tap('保存指示灯设置');
    expect(link.calls, ['connect']);
    await t.enterText(find.byType(TextFormField), '2.5');
    t.widget<Slider>(find.byType(Slider).last).onChanged!(76);
    await t.pumpAndSettle();
    await tap('保存指示灯设置');
    expect(link.args.last, '25,76');
    await tap('设置指示灯');
    await tap('读卡后常亮');
    await tap('保存指示灯设置');
    expect(link.args.last, '36001,50');
    await tap('试灯');
    await tap('熄灭');
    expect(link.calls, ['connect', 'led', 'led', 'led', 'led']);
    expect(link.args.sublist(3), ['test','off']);
  });
  testWidgets('appearance changes retain the current device session', (t) async {
    t.view.physicalSize = const Size(1200, 865);
    t.view.devicePixelRatio = 1;
    final mock = Mock();
    final d = Desk(client:mock);
    await t.pumpWidget(Navi(model:d));
    await d.request('connect','BLE');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('外观'));
    await t.pumpAndSettle();
    expect(find.text('72%'), findsOneWidget);
    await t.tap(find.text('鸢尾紫'));
    await t.pumpAndSettle();
    await t.tap(find.text('深色模式'));
    await t.pumpAndSettle();
    expect(appearance.dark, isTrue);
    expect(appearance.index,2);
    await t.tap(find.text('恢复默认'));
    await t.pumpAndSettle();
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(appearance.dark,isFalse);
    expect(mock.calls,['connect']);
    expect(d.online, isTrue);
  });
  test('PIN validation', () {
    expect(passphraseIssue('012345'),isNull);
    for(final value in ['11111','0000000','abc123','12345 ']) {
      expect(passphraseIssue(value),isNotNull);
    }
  });
  testWidgets('physical voltage and restart consent', (t) async {
    t.view.physicalSize=const Size(360,790);
    t.view.devicePixelRatio=1;
    final link=Mock();
    final d=Desk(client:link);
    await t.pumpWidget(Navi(model:d));
    await d.request('connect','COM19');
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.ensureVisible(find.text(label));
      await t.pumpAndSettle();
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }
    await tap('设置目标电压和续行');
    await t.enterText(find.byType(TextFormField),'4.00');
    await tap('重启自动续行');
    await tap('保存目标电压');
    expect(link.calls,['connect']);
    await tap('确认启用');
    expect(link.calls.last,'volts');
    expect(link.args.last,'40001');
  });
  for (final w in [1200, 1024, 850, 720, 480, 360]) {
    testWidgets('dashboard and pages $w', (t) async {
      t.view.physicalSize = Size(w.toDouble(), 790);
      t.view.devicePixelRatio = 1;
      final d = Desk(client: Mock());
      await t.pumpWidget(Navi(model: d));
      expect(find.text('连接设备'), findsOneWidget);
      await d.request('connect', 'BLE');
      await t.pumpAndSettle();
      expect(find.text('7.100'), findsOneWidget);
      expect(find.text('-0.122'), findsOneWidget);
      for (final i in [1, 2, 3, 0]) {
        d.change(() => d.page = i);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
    });
  }
  testWidgets('pending resume is visible and can be stopped', (t) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    await d.request('connect','COM19');
    d.change(() => d.state.addAll({'guard':2,'resume_wait':true}));
    await t.pumpAndSettle();
    expect(find.textContaining('续行等待中'), findsOneWidget);
    await t.ensureVisible(find.text('停止').first);
    await t.pumpAndSettle();
    await t.tap(find.text('停止').first);
    await t.pumpAndSettle();
    expect(link.calls.last,'stop');
    expect(find.textContaining('续行等待中'), findsNothing);
  });
  testWidgets('save voltage threshold and duration without starting', (t) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    await d.request('connect', 'COM19');
    d.change(() => d.state.addAll({'guard': 0, 'limit_mv': 0, 'stable_ms': 0}));
    await t.pumpAndSettle();
    expect(find.text('未设置，禁止启动'), findsOneWidget);
    final button = find.text('设置电压和时间');
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await t.enterText(fields.first, '7.125');
    await t.enterText(fields.last, '2.5');
    await t.pumpAndSettle();
    await t.tap(find.text('保存保护设置'));
    await t.pumpAndSettle();
    expect(link.calls.last, 'guard');
    expect(link.args.last, '7125025');
    expect(link.calls, isNot(contains('start')));
  });

  testWidgets('separate protection and startup thresholds on phone', (t) async {
    t.view.physicalSize = const Size(360,740);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client:link);
    await t.pumpWidget(Navi(model:d));
    await d.request('connect','BLE');
    d.change(() => d.state.addAll({'start_mv':3001,'limit_mv':3000}));
    await t.pumpAndSettle();
    final button = find.text('设置电压和时间');
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    final fields = find.byType(TextFormField);
    expect(fields,findsNWidgets(3));
    await t.enterText(fields.at(1),'2.999');
    await t.pumpAndSettle();
    expect(find.textContaining('请填更高'),findsOneWidget);
    await t.enterText(fields.at(1),'4.000');
    await t.pumpAndSettle();
    await t.tap(find.text('保存保护设置'));
    await t.pumpAndSettle();
    expect(link.calls.last,'levels');
    expect(link.args.last,'0300004000020');
    expect(link.calls, isNot(contains('start')));
  });
  testWidgets('reverse then save physical duty without starting', (t) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    await d.request('connect', 'COM19');
    await t.pumpAndSettle();
    final reverse = find.text('反转 · 白灯');
    await t.ensureVisible(reverse);
    await t.pumpAndSettle();
    await t.tap(reverse);
    await t.pumpAndSettle();
    expect(link.calls.last, 'dir');
    expect(link.args.last, '1');
    final save = find.text('保存反转 · 15% 到设备');
    await t.ensureVisible(save);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pumpAndSettle();
    await t.tap(find.text('确认保存'));
    await t.pumpAndSettle();
    expect(link.calls.last, 'preset');
    expect(link.args.last, '143');
    expect(link.calls, isNot(contains('start')));
  });

  testWidgets('drive requires consent and Esc stops', (t) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    await t.pumpWidget(Navi(model: d));
    await t.tap(find.text('连接设备'));
    await t.pumpAndSettle();
    await t.tap(find.text('启动测试'));
    await t.pumpAndSettle();
    expect(link.calls, ['connect']);
    await t.tap(find.text('确认启动'));
    await t.pumpAndSettle();
    expect(d.driving, true);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(link.calls.last, 'stop');
    expect(d.driving, false);
  });
  testWidgets('wireless BLE can be started and stopped over USB', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    d.ports = ['COM19', 'BLE'];
    d.port = 'COM19';
    await t.pumpWidget(Navi(model: d));
    await t.tap(find.text('连接设备'));
    await t.pumpAndSettle();
    expect(find.text('开启蓝牙'), findsOneWidget);
    await t.tap(find.text('开启蓝牙'));
    await t.pumpAndSettle();
    expect(link.calls.last, 'radio');
    expect(d.state['ble'], 1);
    expect(find.text('关闭蓝牙'), findsOneWidget);
    await t.tap(find.text('关闭蓝牙'));
    await t.pumpAndSettle();
    expect(link.calls.last, 'radio');
    expect(d.state['ble'], 0);
    expect(find.text('开启蓝牙'), findsOneWidget);
    expect(radioErrorText(-2), contains('配对码'));
    expect(d.port, 'COM19');
  });
  testWidgets('custom BLE password is validated and written over USB', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    d.ports = ['COM19', 'BLE'];
    d.port = 'COM19';
    await t.pumpWidget(Navi(model: d));
    await t.pumpAndSettle();
    await t.tap(find.text('连接设备'));
    await t.pumpAndSettle();
    await t.tap(find.text('设置配对码'));
    await t.pumpAndSettle();
    expect(find.text('新蓝牙配对码'), findsOneWidget);
    final field = find.byType(TextField);
    await t.enterText(field, '12345');
    await t.pump();
    expect(find.text('请输入 6 位数字'), findsOneWidget);
    var submit = t.widget<FilledButton>(
      find.widgetWithText(FilledButton, '写入配对码'),
    );
    expect(submit.onPressed, isNull);
    await t.enterText(field, '012345');
    await t.pump();
    submit = t.widget<FilledButton>(find.widgetWithText(FilledButton, '写入配对码'));
    expect(submit.onPressed, isNotNull);
    await t.tap(find.text('写入配对码'));
    await t.pumpAndSettle();
    expect(link.calls.last, 'pair');
    expect(link.args.last, '012345');
    expect(find.text('NAVI-S3 蓝牙配对码'), findsOneWidget);
    expect(find.text('012345'), findsOneWidget);
  });
  testWidgets('random six digit PIN remains available', (t) async {
    t.view.physicalSize = const Size(1200, 790);
    t.view.devicePixelRatio = 1;
    final link = Mock();
    final d = Desk(client: link);
    d.ports = ['COM19', 'BLE'];
    d.port = 'COM19';
    await t.pumpWidget(Navi(model: d));
    await t.pumpAndSettle();
    await t.tap(find.text('连接设备'));
    await t.pumpAndSettle();
    await t.tap(find.text('设置配对码'));
    await t.pumpAndSettle();
    await t.tap(find.text('随机生成 6 位配对码'));
    await t.pump();
    final value = t.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(value, matches(RegExp(r'^[0-9]{6}$')));
    expect(passphraseIssue(value), isNull);
    expect(find.text('6/6'), findsOneWidget);
  });
}
