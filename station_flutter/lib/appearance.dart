part of 'main.dart';

const schemes = [
  ('深海蓝', Color(0xff2563dc), Color(0xff82b2ff), Color(0xff20beb9)),
  ('松石青', Color(0xff007f77), Color(0xff47dbbd), Color(0xff6292fb)),
  ('鸢尾紫', Color(0xff7147d2), Color(0xffba9aff), Color(0xffea82be)),
  ('晚霞橙', Color(0xffbb4f15), Color(0xffffab71), Color(0xffe6ba4b)),
  ('玫瑰红', Color(0xffbd365f), Color(0xffff8faf), Color(0xfffb9475)),
  ('青竹绿', Color(0xff307949), Color(0xff80d89c), Color(0xffb7cf53)),
];

class Appearance extends ChangeNotifier {
  int index = 0, opacity = 72;
  bool dark = false, glass = true;

  void set({int? scheme, int? alpha, bool? night, bool? blur}) {
    index = (scheme ?? index).clamp(0, schemes.length - 1);
    opacity = (alpha ?? opacity).clamp(35, 95);
    dark = night ?? dark;
    glass = blur ?? glass;
    notifyListeners();
  }

  Future<io.File> get _file async {
    final dir = io.Platform.isAndroid
        ? await const MethodChannel('cn.navi.s3/update')
            .invokeMethod<String>('preferences')
        : (await updateDirectory()).parent.path;
    if (dir == null) throw const io.FileSystemException();
    return io.File('$dir/navi-appearance.json');
  }

  Future<void> load() async {
    try {
      final map = jsonDecode(await (await _file).readAsString()) as Json;
      set(
          scheme: map['scheme'],
          alpha: map['opacity'],
          night: map['dark'],
          blur: map['glass']);
    } catch (_) {
      /* Use defaults on first start or if preferences are corrupt. */
    }
  }

  Future<void> save() async {
    await (await _file).writeAsString(
        jsonEncode({
          'scheme': index,
          'opacity': opacity,
          'dark': dark,
          'glass': glass,
        }),
        flush: true);
  }
}

final appearance = Appearance();
bool get dark => appearance.dark;
Color get ink => Color(dark ? 0xffedf3ff : 0xff152640);
Color get muted => Color(dark ? 0xffa7b9d1 : 0xff546c85);
Color get actionColor => schemes[appearance.index].$2;
Color get blue => dark ? schemes[appearance.index].$3 : actionColor;
Color get teal => appearance.index == 0
    ? Color(dark ? 0xff63ddd1 : 0xff008b91)
    : Color(dark ? 0xff7cb4ff : 0xff3973c5);
Color get orange => Color(dark ? 0xffffb366 : 0xffa85115);
Color get red => Color(dark ? 0xffff897c : 0xffc33f37);
Color get border => Color(dark ? 0xff35435a : 0xffdce5f1);
Color get fog => Color(dark ? 0xff111d2e : 0xfff6f9fe);
Color get panel => Color(dark ? 0xff192438 : 0xffffffff);
Color get base => Color(dark ? 0xff0f182a : 0xffedf3fc);
Color get edge => Color(dark ? 0x2bb4c6e5 : 0xdaffffff);
Color get nav =>
    panel.withValues(alpha: appearance.glass ? appearance.opacity / 100 : 1);
List<Color> get colors => [blue, teal, orange];

Widget frosted(Widget child, {bool bar = false}) => ClipRRect(
      borderRadius: BorderRadius.circular(bar ? 0 : 15),
      child: BackdropFilter(
          enabled: appearance.glass,
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
              decoration: BoxDecoration(
                color: bar
                    ? nav
                    : panel.withValues(
                        alpha: appearance.glass
                            ? .45 + appearance.opacity * .0055
                            : 1),
                borderRadius: BorderRadius.circular(bar ? 0 : 15),
                border: Border.all(color: appearance.glass ? edge : border),
              ),
              child: child)),
    );

class SilkBackground extends CustomPainter {
  final Color accent = blue,
      companion = schemes[appearance.index].$4,
      background = base;
  final bool night = dark;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(background, accent, .19)!,
              background,
              Color.lerp(background, companion, .13)!
            ],
          ).createShader(rect));
    for (final (x, y, r, c) in [
      (.67, -.09, .51, companion),
      (-.04, .88, .34, accent),
      (.98, .53, .28, accent)
    ]) {
      final center = Offset(size.width * x, size.height * y);
      final radius = math.max(size.width, size.height * .72) * r;
      canvas.drawRect(
          rect,
          Paint()
            ..shader = RadialGradient(colors: [
              c.withValues(alpha: night ? .16 : .22),
              c.withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(center: center, radius: radius)));
    }
  }

  @override
  bool shouldRepaint(SilkBackground old) =>
      old.accent != accent || old.night != night;
}

extension AppearanceDialog on _ScreenState {
  Future<void> chooseAppearance() async {
    final a = appearance;
    await showDialog<void>(
        context: context,
        builder: (ctx) => ListenableBuilder(
            listenable: a,
            builder: (_, child) => AlertDialog(
                  backgroundColor: panel.withValues(alpha: .96),
                  title: Row(children: [
                    Icon(Icons.palette_outlined, color: blue),
                    gap(10),
                    txt('外观', size: 19, weight: FontWeight.bold)
                  ]),
                  scrollable: true,
                  content: SizedBox(
                      width: 352,
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            txt('主题配色', color: muted),
                            gap(10),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              for (int i = 0; i < schemes.length; i++)
                                InkWell(
                                    onTap: () => a.set(scheme: i),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                        width: 110,
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 10, horizontal: 8),
                                        decoration: BoxDecoration(
                                            color: i == a.index
                                                ? blue.withValues(alpha: .12)
                                                : fog,
                                            border: Border.all(
                                                color: i == a.index
                                                    ? blue
                                                    : border),
                                            borderRadius:
                                                BorderRadius.circular(10)),
                                        child: Row(children: [
                                          Container(
                                              width: 24,
                                              height: 24,
                                              decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  gradient: LinearGradient(
                                                      colors: [
                                                        schemes[i].$2,
                                                        schemes[i].$4
                                                      ])),
                                              child: i == a.index
                                                  ? const Icon(
                                                      Icons.check_rounded,
                                                      size: 16,
                                                      color: Colors.white)
                                                  : null),
                                          gap(7),
                                          txt(schemes[i].$1),
                                        ]))),
                            ]),
                            gap(10),
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: txt('深色模式', size: 14),
                                value: dark,
                                onChanged: (v) => a.set(night: v)),
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: txt('亚克力磨砂', size: 14),
                                value: a.glass,
                                onChanged: (v) => a.set(blur: v)),
                            Row(children: [
                              txt('面板不透明度'),
                              const Spacer(),
                              txt('${a.opacity}%', color: blue)
                            ]),
                            Slider(
                                value: a.opacity.toDouble(),
                                min: 35,
                                max: 95,
                                divisions: 60,
                                onChanged: a.glass
                                    ? (v) => a.set(alpha: v.round())
                                    : null),
                          ])),
                  actions: [
                    TextButton(
                        onPressed: () => a.set(
                            scheme: 0, alpha: 72, night: false, blur: true),
                        child: const Text('恢复默认')),
                    btn('完成', Icons.check, () => Navigator.pop(ctx)),
                  ],
                )));
    if (widget.model == null) {
      try {
        await a.save();
      } catch (_) {
        if (mounted) d.info('无法保存外观设置', error: true);
      }
    }
  }
}
