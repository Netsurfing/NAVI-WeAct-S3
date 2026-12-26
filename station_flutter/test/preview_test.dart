import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navi_s3/main.dart';
import 'package:navi_s3/desk.dart';

import 'ui_test.dart' show Mock;

void main() {
  testWidgets('Windows design preview with simulated samples', (t) async {
    t.view.physicalSize = const Size(1200, 865);
    t.view.devicePixelRatio = 1;
    await t.runAsync(() async {
      for (final pair in [
        ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
        (
          'MaterialIcons',
          'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
        ),
      ]) {
        final font = FontLoader(pair.$1);
        font.addFont(
          File(pair.$2)
              .readAsBytes()
              .then((bytes) => ByteData.view(bytes.buffer)),
        );
        await font.load();
      }
    });
    final d = Desk(client: Mock());
    await d.request('connect', 'Wi-Fi');
    d.note = '界面预览  ·  模拟数据';
    d.state.addAll({
      'duty': 35,
      'target': 35,
      'wifi': 1,
      'admin': true,
      'debug': false,
      'version': '1.0.9+16',
      'shunt': 100
    });
    d.speed = 35;
    d.history.clear();
    for (var i = 0; i < 80; i++) {
      final v = 7200 +
          (37 * math.sin(i / 6) + 9 * math.sin(i / 1.7) - i * 1.2).round();
      final a = 830 +
          (73 * math.sin(i / 5) + 38 * math.cos(i / 2) + 22 * math.sin(i))
              .round();
      d.state.addAll({'mv': v, 'ma': a, 'mw': v * a ~/ 1000});
      d.history.add({...d.state});
    }
    final key = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Navi(model: d),
      ),
    );
    await t.pumpAndSettle();
    await t.runAsync(() async {
      final layer =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await layer.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('preview.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  },
      skip: !Platform.isWindows ||
          !File('C:/Windows/Fonts/msyh.ttc').existsSync());
}
