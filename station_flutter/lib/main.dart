import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desk.dart';

part 'panels.dart';

const ink = Color(0xff19273e),
    muted = Color(0xff62728a),
    blue = Color(0xff345ce6),
    teal = Color(0xff008877),
    orange = Color(0xffcd6419),
    red = Color(0xffd9354b),
    border = Color(0xffe1e7f0),
    fog = Color(0xfff3f6fb);
const names = ['控制台', '实时曲线', '固件升级', '使用指南'];
const icons = [
  Icons.space_dashboard_outlined,
  Icons.show_chart_rounded,
  Icons.system_update_alt_rounded,
  Icons.menu_book_outlined,
];
const channels = ['mv', 'ma', 'mw'],
    units = ['V', 'A', 'W'],
    titles = ['母线电压', '总电流', '实时功率'],
    colors = [blue, teal, orange];
void main() => runApp(const Navi());

class Navi extends StatelessWidget {
  final Desk? model;
  const Navi({super.key, this.model});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'NAVI S3',
    theme: ThemeData(
      fontFamily: io.Platform.isAndroid ? null : 'Microsoft YaHei UI',
      useMaterial3: true,
      scaffoldBackgroundColor: fog,
      colorScheme: ColorScheme.fromSeed(
        seedColor: blue,
        primary: blue,
        surface: Colors.white,
      ),
      sliderTheme: const SliderThemeData(
        trackHeight: 5,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: RoundSliderOverlayShape(overlayRadius: 15),
        inactiveTrackColor: border,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
      tooltipTheme: const TooltipThemeData(
        waitDuration: Duration(milliseconds: 350),
      ),
    ),
    home: Screen(model: model),
  );
}

Widget txt(
  String text, {
  double size = 13,
  Color color = ink,
  FontWeight weight = FontWeight.w500,
  int? lines,
}) => Text(
  text,
  maxLines: lines,
  overflow: lines == null ? null : TextOverflow.ellipsis,
  style: TextStyle(
    color: color,
    fontSize: size,
    fontWeight: weight,
    height: 1.42,
    fontFeatures: const [FontFeature.tabularFigures()],
  ),
);
Widget gap(double x) => SizedBox(height: x, width: x);
Widget tag(String s, Color c) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
  decoration: BoxDecoration(
    color: c.withValues(alpha: .09),
    borderRadius: BorderRadius.circular(7),
  ),
  child: txt(s, size: 11, color: c, weight: FontWeight.w600),
);
Widget card(List<Widget> body, {double pad = 19}) => Container(
  padding: EdgeInsets.all(pad),
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(17),
    border: Border.all(color: border),
    boxShadow: const [
      BoxShadow(color: Color(0x050d2645), offset: Offset(0, 4), blurRadius: 14),
    ],
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: body,
  ),
);
Widget heading(IconData icon, String label, [Widget? end]) => Row(
  children: [
    Icon(icon, color: blue, size: 20),
    gap(9),
    Expanded(child: txt(label, size: 16, weight: FontWeight.w700)),
    if (end != null) end,
  ],
);
Widget btn(
  String label,
  IconData icon,
  VoidCallback? action, {
  Color color = blue,
  bool light = false,
}) => FilledButton.icon(
  onPressed: action,
  icon: Icon(icon, size: 18),
  label: Text(
    label,
    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  ),
  style: FilledButton.styleFrom(
    minimumSize: const Size(0, 40),
    padding: const EdgeInsets.symmetric(horizontal: 15),
    backgroundColor: light ? color.withValues(alpha: .09) : color,
    foregroundColor: light ? color : Colors.white,
    disabledBackgroundColor: const Color(0xffedf1f7),
    disabledForegroundColor: const Color(0xff8593aa),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  ),
);

class Screen extends StatefulWidget {
  final Desk? model;
  const Screen({super.key, this.model});
  @override
  State<Screen> createState() => _ScreenState();
}

class _ScreenState extends State<Screen> {
  late final Desk d;
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    d = widget.model ?? Desk();
    if (widget.model == null) d.begin();
    lifecycle = AppLifecycleListener(
      onInactive: () {
        if (io.Platform.isAndroid && (d.active || d.job == 'start')) d.stop();
      },
      onExitRequested: () async {
        if (d.upgrading) {
          d.info('升级期间请保持窗口打开');
          return AppExitResponse.cancel;
        }
        d.timer?.cancel();
        if (d.online) d.stop(disconnect: true);
        for (int i = 0; i < 40 && d.online; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await d.link.shutdown();
        return AppExitResponse.exit;
      },
    );
    HardwareKeyboard.instance.addHandler(key);
  }

  bool key(KeyEvent e) {
    if (e is KeyDownEvent &&
        e.logicalKey == LogicalKeyboardKey.escape &&
        d.online &&
        !d.legacy &&
        !d.upgrading) {
      d.stop();
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    lifecycle.dispose();
    HardwareKeyboard.instance.removeHandler(key);
    d.dispose();
    super.dispose();
  }

  Future<bool> confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: txt(body, size: 15),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            btn(action, Icons.check_rounded, () => Navigator.pop(ctx, true)),
          ],
        ),
      ) ??
      false;
  Future<void> pair() async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const _PasswordDialog(),
    );
    if (!mounted || password == null) return;
    final saved = await d.request('pair', password);
    if (!mounted || saved == null) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('NAVI-S3 热点密码'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              txt('新密码已写入开发板，请立即记录。连接 Wi-Fi 时输入下面这串密码。', color: muted),
              gap(14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: fog,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: SelectableText(
                  saved,
                  style: const TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .5,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          btn('复制密码', Icons.copy_rounded, () {
            Clipboard.setData(ClipboardData(text: saved));
            Navigator.pop(ctx);
          }),
        ],
      ),
    );
  }

  Widget menu(bool slim) => Container(
    width: slim ? 76 : 212,
    color: const Color(0xff121f36),
    padding: EdgeInsets.symmetric(vertical: 25, horizontal: slim ? 10 : 14),
    child: Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 39,
              height: 39,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: const LinearGradient(
                  colors: [Color(0xff638aff), blue],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: const Icon(
                Icons.navigation_rounded,
                color: Colors.white,
                size: 26,
              ),
            ),
            if (!slim) ...[
              gap(11),
              txt(
                'NAVI',
                size: 22,
                color: Colors.white,
                weight: FontWeight.w800,
              ),
              gap(7),
              txt(
                'S3',
                color: const Color(0xff93baff),
                size: 17,
                weight: FontWeight.w700,
              ),
            ],
          ],
        ),
        gap(38),
        for (int i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Tooltip(
              message: slim ? names[i] : '',
              child: Material(
                borderRadius: BorderRadius.circular(11),
                color: i == d.page ? blue : Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(11),
                  onTap: () => d.change(() => d.page = i),
                  child: Container(
                    height: 47,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Icon(
                          icons[i],
                          size: 21,
                          color: i == d.page
                              ? Colors.white
                              : const Color(0xffadbeda),
                        ),
                        if (!slim) ...[
                          gap(14),
                          txt(
                            names[i],
                            size: 14,
                            color: i == d.page
                                ? Colors.white
                                : const Color(0xffbdcbe2),
                            weight: FontWeight.w600,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        const Spacer(),
        if (!slim)
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xff1e304d),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.memory_rounded, color: Color(0xff9db8ff)),
                gap(12),
                txt(
                  'WeAct ESP32-S3-B',
                  color: Colors.white,
                  weight: FontWeight.w600,
                ),
                gap(5),
                txt(
                  d.online
                      ? '固件  ${d.legacy ? "1.0.9+6" : d.state["version"]}'
                      : '设备未连接',
                  size: 12,
                  color: const Color(0xffb4c5e2),
                ),
              ],
            ),
          ),
        gap(18),
        txt(
          slim ? '1.4' : 'S3 服务站    v1.4.0',
          color: const Color(0xff91a5c5),
          size: 11,
        ),
      ],
    ),
  );
  Widget header() => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    runSpacing: 10,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          txt(names[d.page], size: 23, weight: FontWeight.w700),
          gap(14),
          tag(d.online ? '●  已连接' : '●  离线', d.online ? teal : muted),
        ],
      ),
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            height: 41,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: d.port,
                borderRadius: BorderRadius.circular(12),
                items: d.ports
                    .map(
                      (p) => DropdownMenuItem(
                        value: p,
                        child: Row(
                          children: [
                            Icon(
                              p == 'Wi-Fi' ? Icons.wifi : Icons.usb_rounded,
                              size: 18,
                              color: muted,
                            ),
                            gap(9),
                            txt(p == 'Wi-Fi' ? 'Wi-Fi   NAVI-S3' : p),
                            gap(10),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                onChanged: d.online || d.locked
                    ? null
                    : (v) => d.change(() => d.port = v!),
              ),
            ),
          ),
          if (!d.online)
            IconButton(
              tooltip: io.Platform.isAndroid ? '刷新接口' : '刷新串口',
              onPressed: d.locked ? null : () => d.request('ports'),
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          btn(
            d.online
                ? '断开'
                : d.job == 'connect'
                ? '连接中'
                : '连接设备',
            d.online ? Icons.link_off : Icons.link_rounded,
            d.locked
                ? null
                : () => d.online
                      ? d.stop(disconnect: true)
                      : d.request('connect', d.port),
            light: d.online,
          ),
          if (d.active)
            btn(io.Platform.isAndroid ? '停止' : '停止  Esc', Icons.stop_rounded, () => d.stop(), color: red),
        ],
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: d,
    builder: (context, _) => Scaffold(
      body: SafeArea(child: LayoutBuilder(
        builder: (context, box) {
          final slim = box.maxWidth < 1090 || box.maxHeight < 550;
          return Row(
            children: [
              if (box.maxWidth > 680 && box.maxHeight > 355) menu(slim),
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        key: ValueKey(d.page),
                        padding: EdgeInsets.all(box.maxWidth < 850 ? 14 : 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (box.maxWidth <= 680 || box.maxHeight <= 355)
                              Wrap(
                                children: [
                                  for (int i = 0; i < 4; i++)
                                    TextButton(
                                      onPressed: () =>
                                          d.change(() => d.page = i),
                                      child: Text(names[i]),
                                    ),
                                ],
                              ),
                            header(),
                            gap(20),
                            if (d.page == 0)
                              dashboard()
                            else if (d.page == 1)
                              charts()
                            else if (d.page == 2)
                              firmware()
                            else
                              guide(),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      color: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 20,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            d.failed ? Icons.error_outline : Icons.info_outline,
                            size: 17,
                            color: d.failed ? red : muted,
                          ),
                          gap(9),
                          Expanded(
                            child: SelectableText(
                              d.note,
                              style: TextStyle(
                                color: d.failed ? red : muted,
                                fontSize: 12,
                              ),
                              maxLines: 2,
                            ),
                          ),
                          if (box.maxWidth > 860) ...[
                            gap(16),
                            txt('Esc   停止电机', size: 12, color: muted),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      )),
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final input = TextEditingController();
  bool hidden = true;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void generate() {
    final random = math.Random.secure();
    final value = List.generate(
      12,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() => hidden = false);
  }

  @override
  Widget build(BuildContext context) {
    final value = input.text;
    final issue = passphraseIssue(value);
    return AlertDialog(
      title: const Text('设置热点密码'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              txt(
                '输入自己的 WPA2 密码，将替换板上原密码。密码区分大小写，NAVI-S3 热点下次开启时生效。',
                size: 14,
                color: muted,
              ),
              gap(16),
              TextField(
                controller: input,
                autofocus: true,
                obscureText: hidden,
                enableSuggestions: false,
                autocorrect: false,
                maxLines: 1,
                inputFormatters: [LengthLimitingTextInputFormatter(63)],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: '新热点密码',
                  prefixIcon: const Icon(Icons.key_rounded, size: 20),
                  suffixIcon: IconButton(
                    tooltip: hidden ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(() => hidden = !hidden),
                    icon: Icon(
                      hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 20,
                    ),
                  ),
                  helperText: '8–63 位 ASCII 可见字符，可含英文、数字、符号和空格',
                  errorText: value.isEmpty ? null : issue,
                  counterText: '${value.length}/63',
                ),
              ),
              gap(6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: generate,
                  icon: const Icon(Icons.casino_outlined, size: 18),
                  label: const Text('随机生成 24 位密码'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        btn(
          '写入密码',
          Icons.key_rounded,
          issue == null ? () => Navigator.pop(context, value) : null,
        ),
      ],
    );
  }
}
