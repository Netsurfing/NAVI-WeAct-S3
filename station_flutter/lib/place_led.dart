part of 'main.dart';

const _latched = 36001;

extension PlaceLedPanel on _ScreenState {
  Widget placeLed() {
    final ticks = d.state['led_ticks'] as int?;
    final level = d.state['led_brightness'] as int? ?? 0;
    final on = d.state['led_on'] == 1;
    final error = d.state['led_error'] as int? ?? 0;
    final idle = d.ready && !d.active && d.state['debug'] != true;
    final disabled = ticks == 0 || level == 0;
    final duration = ticks == _latched
        ? '常亮'
        : '${((ticks ?? 0) / 10).toStringAsFixed(1)} 秒';
    return card([
      heading(Icons.lightbulb_outline_rounded, '地名指示灯',
          _ledBadge(ticks, error, on, disabled)),
      gap(10),
      if (ticks == null)
        txt(
            d.online
                ? '请升级至固件 1.0.9+18 或更新版本。'
                : '连接设备后可设置 GPIO16 的点亮时间和 PWM 亮度。',
            color: muted,
            size: 13)
      else ...[
        txt('GPIO16   ·   读卡后$duration   ·   PWM $level%', size: 13),
        gap(6),
        ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
                value: level / 100, color: blue, backgroundColor: border)),
        gap(9),
        txt(
            error != 0
                ? 'PWM 输出错误 $error，请检查设备。'
                : !idle
                    ? '停机并退出 KEY 调试后可设置和试灯。'
                    : disabled
                        ? '时间或亮度为 0 时不点亮。'
                        : ticks == _latched
                            ? '识别地名后保持点亮，直到手动熄灭或重启。'
                            : '识别地名后点亮，再次识别时重新计时。',
            color: error != 0 ? red : muted,
            size: 12),
        gap(12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          btn('设置指示灯', Icons.tune,
              idle ? () => editPlaceLed(ticks, level) : null),
          btn('试灯', Icons.lightbulb_outline,
              idle && !disabled ? () => d.request('led', 'test') : null,
              light: true),
          btn(
              '熄灭',
              Icons.power_settings_new,
              d.ready && (on || error != 0)
                  ? () => d.request('led', 'off')
                  : null,
              light: true),
        ]),
      ],
    ]);
  }

  Widget? _ledBadge(int? ticks, int error, bool on, bool disabled) {
    if (ticks == null) return null;
    if (error != 0) return tag('异常', red);
    if (on) return tag('已点亮', blue);
    return tag(disabled ? '已关闭' : '待刷卡', muted);
  }

  Future<void> editPlaceLed(int ticks, int level) async {
    var latched = ticks == _latched;
    var seconds = latched ? '1.0' : (ticks / 10).toStringAsFixed(1);
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
                scrollable: true,
                insetPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                title: const Text('地名指示灯'),
                content: SizedBox(
                    width: 340,
                    child: Form(
                        key: form,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('读卡后常亮'),
                              value: latched,
                              onChanged: (v) => refresh(() => latched = v),
                            ),
                            if (!latched)
                              TextFormField(
                                initialValue: seconds,
                                decoration: const InputDecoration(
                                    labelText: '点亮时间（秒）',
                                    helperText: '0 关闭，0.1–3600 秒，最多一位小数'),
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        decimal: true),
                                onChanged: (v) =>
                                    seconds = v.trim().replaceAll(',', '.'),
                                validator: (_) =>
                                    RegExp(r'^[0-9]{1,4}(\.[0-9])?$')
                                                .hasMatch(seconds) &&
                                            double.parse(seconds) <= 3600
                                        ? null
                                        : '请填写 0–3600 秒，最多一位小数',
                              ),
                            gap(18),
                            txt('PWM 亮度   $level%', weight: FontWeight.w600),
                            Slider(
                                value: level.toDouble(),
                                max: 100,
                                divisions: 100,
                                label: '$level%',
                                onChanged: (v) =>
                                    refresh(() => level = v.round())),
                            txt(
                                level == 0
                                    ? '亮度为 0，指示灯关闭。'
                                    : '修改后先熄灯，下次识别地名时生效。设置断电保留。',
                                color: muted,
                                size: 12),
                          ],
                        ))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () {
                        if (!form.currentState!.validate()) return;
                        final value = latched
                            ? _latched
                            : (double.parse(seconds) * 10).round();
                        Navigator.pop(ctx, '$value,$level');
                      },
                      child: const Text('保存指示灯设置')),
                ],
              )),
    );
    if (result != null && mounted) await d.request('led', result);
  }
}
