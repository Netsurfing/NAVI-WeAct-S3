import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse, ImageFilter;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desk.dart';
import 'updates.dart';

part 'update_panel.dart';

part 'panels.dart';

const ink = Color(0xff142f45),
    muted = Color(0xff62728a),
    blue = Color(0xff007f78),
    teal = Color(0xff2174a3),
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
          fontFamily: mobile ? null : 'Microsoft YaHei UI',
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
}) =>
    Text(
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
Widget card(List<Widget> body, {double pad = 19}) => ClipRRect(
    borderRadius: BorderRadius.circular(15),
    child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: EdgeInsets.all(pad),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xe6ffffff), Color(0xadffffff)]),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: const Color(0xf5ffffff), width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: body,
          ),
        )));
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
}) =>
    FilledButton.icon(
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
  final updates = Updates();
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    d = widget.model ?? Desk();
    if (widget.model == null) {
      d.begin();
      updates.check();
    }
    lifecycle = AppLifecycleListener(
      onInactive: () {
        if (mobile && (d.active || d.job == 'start')) d.stop();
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
    updates.dispose();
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
    if (d.port == 'Wi-Fi' &&
        !await confirm(
            '授权修改密码', '请短按板载 KEY 一次，等 1 秒后，在 15 秒内确认。新密码在下次开启热点时生效。', '确认写入'))
      return;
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

  Widget navigation(bool bottom) => Row(
        children: [
          for (var i = 0; i < names.length; i++)
            Expanded(
                child: InkWell(
              onTap: () => d.change(() => d.page = i),
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  color: i == d.page
                      ? const Color(0xff68e2ca)
                      : Colors.transparent,
                ),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Flex(
                      direction: bottom ? Axis.vertical : Axis.horizontal,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icons[i],
                            size: bottom ? 18 : 17,
                            color: i == d.page ? ink : Colors.white70),
                        gap(bottom ? 2 : 6),
                        txt(names[i],
                            size: bottom ? 11 : 13,
                            weight: FontWeight.w600,
                            color: i == d.page ? ink : Colors.white),
                      ],
                    )),
              ),
            )),
        ],
      );

  Widget top(double width) {
    final compact = width < 880;
    final hasUpdate = updates.available(d.state['version']);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 20, vertical: 8),
      decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [
        Color(0xf5102c45),
        Color(0xf515354d),
        Color(0xee12505c)
      ])),
      child: Row(children: [
        const Icon(Icons.explore_outlined, color: Color(0xff68e2ca), size: 32),
        gap(9),
        Flexible(
            child: FittedBox(
                fit: BoxFit.scaleDown,
                child: txt('NAVI S3',
                    size: 20, color: Colors.white, weight: FontWeight.w800))),
        if (width >= 490) ...[
          gap(10),
          txt('v$stationVersion', size: 12, color: const Color(0xffb0ced7))
        ],
        if (width >= 1050) ...[
          gap(16),
          txt('WeAct ESP32-S3-B', size: 12, color: Colors.white70)
        ],
        if (!compact) const Spacer(),
        if (compact) gap(2),
        if (!compact) SizedBox(width: 420, child: navigation(false)),
        gap(8),
        IconButton(
            tooltip: '检查更新',
            onPressed: d.active || d.locked ? null : showUpdates,
            icon: Badge(
                isLabelVisible: hasUpdate,
                backgroundColor: const Color(0xffffb14a),
                child: const Icon(Icons.cloud_download_outlined,
                    color: Colors.white, size: 22))),
        if (d.active || d.job == 'start') ...[
          gap(4),
          btn('停止', Icons.stop_rounded, () => d.stop(), color: red)
        ],
      ]),
    );
  }

  Widget header() => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              txt(names[d.page], size: 20, weight: FontWeight.w700),
              gap(14),
              tag(d.online ? '●  已连接  ${d.state["version"] ?? ""}' : '●  离线',
                  d.online ? blue : muted),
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
                  tooltip: mobile ? '刷新接口' : '刷新串口',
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
            ],
          ),
        ],
      );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([d, updates]),
        builder: (context, _) => Scaffold(
          body: DecoratedBox(
            decoration: const BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                  Color(0xffb8e5df),
                  Color(0xffedf4f9),
                  Color(0xffd3e5f4),
                  Color(0xffc9e9e5)
                ])),
            child: SafeArea(child: LayoutBuilder(builder: (context, box) {
              final compact = box.maxWidth < 880;
              return Column(children: [
                top(box.maxWidth),
                Expanded(
                    child: SingleChildScrollView(
                  key: ValueKey(d.page),
                  padding: EdgeInsets.all(compact ? 12 : 18),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header(),
                        gap(14),
                        if (d.page == 0)
                          dashboard()
                        else if (d.page == 1)
                          charts()
                        else if (d.page == 2)
                          firmware()
                        else
                          guide(),
                      ]),
                )),
                Container(
                    color: const Color(0xadffffff),
                    padding: EdgeInsets.symmetric(
                        horizontal: compact ? 12 : 20, vertical: 8),
                    child: Row(children: [
                      Icon(d.failed ? Icons.error_outline : Icons.info_outline,
                          size: 17, color: d.failed ? red : teal),
                      gap(8),
                      Expanded(
                          child: SelectableText(d.note,
                              style: TextStyle(
                                  color: d.failed ? red : muted, fontSize: 12),
                              maxLines: 2)),
                      if (updates.available(d.state['version']) && !d.active)
                        TextButton(
                            onPressed: d.locked ? null : showUpdates,
                            child: const Text('有新版本'))
                      else if (!compact)
                        txt('Esc   停止电机', size: 12, color: muted),
                    ])),
                if (compact)
                  Container(
                      color: ink,
                      padding: const EdgeInsets.all(5),
                      child: navigation(true)),
              ]);
            })),
          ),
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
