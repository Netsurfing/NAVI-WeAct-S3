part of 'main.dart';

extension Panels on _ScreenState {
  String reading(int i, [Json? sample]) {
    final data = sample ?? d.state;
    return data['ina'] == 0
        ? (data[channels[i]] / 1000).toStringAsFixed(3)
        : '—';
  }

  Widget metric(int i, {bool big = false}) {
    final c = colors[i];
    final values = d.history
        .map<double?>((row) => row['ina'] == 0 ? row[channels[i]] / 1000 : null)
        .toList();
    final valid = values.whereType<double>();
    return card([
      Row(
        children: [
          Container(
            width: 31,
            height: 31,
            decoration: BoxDecoration(
              color: c.withValues(alpha: .09),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              [
                Icons.bolt_rounded,
                Icons.waves_rounded,
                Icons.electric_meter_outlined,
              ][i],
              size: 20,
              color: c,
            ),
          ),
          gap(9),
          Expanded(child: txt(titles[i], weight: FontWeight.w600)),
          if (!big) Icon(Icons.north_east_rounded, size: 15, color: muted),
        ],
      ),
      gap(8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: txt(reading(i), size: 31, weight: FontWeight.w700),
            ),
          ),
          gap(7),
          txt(units[i], color: muted, size: 15),
        ],
      ),
      gap(6),
      SizedBox(
        height: big ? 132 : 31,
        child: CustomPaint(
          painter: Trace(values, c, big),
          child: valid.isEmpty
              ? Align(
                  alignment: big ? Alignment.center : Alignment.centerLeft,
                  child: txt(
                    d.state.isEmpty ? '等待设备连接' : '传感器无数据',
                    size: 11,
                    color: muted,
                  ),
                )
              : null,
        ),
      ),
      if (big) ...[
        gap(10),
        Wrap(
          spacing: 20,
          children: [
            txt(
              '最低  ${valid.isEmpty ? "—" : valid.reduce(math.min).toStringAsFixed(3)} ${units[i]}',
              color: muted,
            ),
            txt(
              '最高  ${valid.isEmpty ? "—" : valid.reduce(math.max).toStringAsFixed(3)} ${units[i]}',
              color: muted,
            ),
            txt('最近 ${valid.length} 次有效采样', color: muted),
          ],
        ),
      ],
    ], pad: 16);
  }

  Widget desktopPanel() {
    final index = chartChannel;
    final values = d.history
        .map<double?>((r) => r['ina'] == 0 ? r[channels[index]] / 1000 : null)
        .toList();
    final valid = values.whereType<double>();
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 364, child: motor()),
      gap(14),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        card([
          IntrinsicHeight(
              child: Row(children: [
            for (var i = 0; i < 3; i++) ...[
              if (i != 0) VerticalDivider(color: border, width: 24),
              Expanded(
                  child: InkWell(
                      onTap: () => d.change(() => chartChannel = i),
                      borderRadius: BorderRadius.circular(9),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                txt(titles[i], size: 12, color: muted),
                                gap(4),
                                FittedBox(
                                    child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.baseline,
                                        textBaseline: TextBaseline.alphabetic,
                                        children: [
                                      txt(reading(i),
                                          size: 25,
                                          color: index == i ? blue : ink,
                                          weight: FontWeight.w600),
                                      gap(6),
                                      txt(units[i], size: 13, color: muted),
                                    ])),
                              ])))),
            ]
          ]))
        ], pad: 13),
        gap(14),
        card([
          Row(children: [
            Icon(Icons.show_chart_rounded, color: blue, size: 20),
            gap(8),
            txt('实时监测', size: 16, weight: FontWeight.bold),
            gap(10),
            tag('${valid.length} 次采样', blue),
            const Spacer(),
            for (var i = 0; i < 3; i++)
              TextButton(
                  onPressed: () => d.change(() => chartChannel = i),
                  style: TextButton.styleFrom(
                      backgroundColor:
                          index == i ? blue.withValues(alpha: .12) : null,
                      foregroundColor: index == i ? blue : muted,
                      minimumSize: const Size(48, 32),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8))),
                  child: Text(['电压', '电流', '功率'][i])),
            IconButton(
                tooltip: '展开曲线',
                onPressed: () => d.change(() => d.page = 1),
                icon: Icon(Icons.open_in_full_rounded, color: muted, size: 17)),
          ]),
          gap(8),
          Container(
              height:
                  (MediaQuery.sizeOf(context).height - 715).clamp(82.0, 235.0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: Color.lerp(panel, blue, .04),
                  border: Border.all(color: border),
                  borderRadius: BorderRadius.circular(9)),
              child: CustomPaint(
                  painter: Trace(values, colors[index], true),
                  child: valid.isEmpty
                      ? Center(child: txt('等待设备数据', color: muted))
                      : null)),
          gap(10),
          Row(children: [
            txt('最低  ${valid.isEmpty ? "—" : valid.reduce(math.min).toStringAsFixed(3)} ${units[index]}',
                color: muted, size: 12),
            gap(20),
            txt('最高  ${valid.isEmpty ? "—" : valid.reduce(math.max).toStringAsFixed(3)} ${units[index]}',
                color: muted, size: 12),
            const Spacer(),
            txt('最近 180 次读数', color: muted, size: 12),
          ]),
        ], pad: 14),
        gap(14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: sound()),
          gap(14),
          Expanded(child: sensor()),
        ]),
        gap(14),
        wireless(),
        gap(14),
        placeLed(),
      ])),
    ]);
  }

  Widget dashboard() => LayoutBuilder(
        builder: (ctx, b) {
          if (b.maxWidth >= 940) return desktopPanel();
          final narrow = b.maxWidth < 745;
          final right = Column(
            children: [sound(), gap(14), sensor(), gap(14), wireless(), gap(14), placeLed()],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (b.maxWidth < 560)
                InkWell(
                    onTap: () => d.change(() => d.page = 1),
                    child: card([
                      Row(children: [
                        for (int i = 0; i < 3; i++)
                          Expanded(
                              child: Column(children: [
                            txt(titles[i], size: 12, color: muted),
                            gap(4),
                            FittedBox(
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  txt(reading(i),
                                      size: 17,
                                      color: colors[i],
                                      weight: FontWeight.bold),
                                  txt(' ${units[i]}', size: 12, color: muted)
                                ])),
                            gap(6),
                            SizedBox(
                                height: 24,
                                width: 84,
                                child: CustomPaint(
                                    painter: Trace(
                                        d.history
                                            .map<double?>((r) => r['ina'] == 0
                                                ? r[channels[i]] / 1000
                                                : null)
                                            .toList(),
                                        colors[i],
                                        false))),
                          ])),
                      ]),
                    ], pad: 12))
              else
                Row(
                  children: [
                    for (int i = 0; i < 3; i++) ...[
                      if (i != 0) gap(14),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(17),
                          onTap: () => d.change(() => d.page = 1),
                          child: metric(i),
                        ),
                      ),
                    ],
                  ],
                ),
              gap(16),
              if (narrow) ...[
                motor(),
                gap(16),
                right,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 56, child: motor()),
                    gap(16),
                    Expanded(flex: 44, child: right),
                  ],
                ),
            ],
          );
        },
      );
  Future<void> editGuard() async {
    final mv = d.state['limit_mv'] as int;
    final ms = d.state['stable_ms'] as int;
    var volts = mv == 0 ? '' : (mv / 1000).toStringAsFixed(3);
    var seconds = ms == 0 ? '' : (ms / 1000).toStringAsFixed(1);
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (context, refresh) {
        final v = double.tryParse(volts) ?? 0;
        final t = double.tryParse(seconds) ?? 0;
        final valid = RegExp(r'^[0-9]{1,2}(\.[0-9]{1,3})?$').hasMatch(volts) &&
            RegExp(r'^[0-9]{1,2}(\.[0-9])?$').hasMatch(seconds) &&
            v >= 2.7 &&
            v <= 10.8 &&
            t >= 0.1 &&
            t <= 60;
        return AlertDialog(
          title: const Text('电压保护与自动调速'),
          scrollable: true,
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              initialValue: volts,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: '电压门槛',
                  suffixText: 'V',
                  helperText: '2.700 – 10.800 V'),
              onChanged: (s) => refresh(() => volts = s.trim()),
            ),
            gap(12),
            TextFormField(
              initialValue: seconds,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: '连续高于门槛',
                  suffixText: '秒',
                  helperText: '0.1 – 60.0 秒，步长 0.1 秒'),
              onChanged: (s) => refresh(() => seconds = s.trim()),
            ),
            gap(16),
            const Text('适用于开关和测试。接近门槛自动减速，达到或低于门槛停机。请预留压降和测量误差。'),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            btn(
                '保存保护设置',
                Icons.save_outlined,
                valid
                    ? () => Navigator.pop(
                        ctx, (v * 1000).round() * 1000 + (t * 10).round())
                    : null),
          ],
        );
      }),
    );
    if (result != null && d.ready && !d.active) {
      await d.request('guard', '$result');
    }
  }

  Widget motor() {
    final duty = d.state['duty'] as int?;
    final dir = d.state['dir'] as int?;
    final direction = dir == 1 ? '反转' : '正转';
    final debug = d.state['debug'] == true;
    final idle = d.ready && !d.active && !debug;
    final guard = d.state['guard'] as int?;
    final stable = d.state['stable_ms'] as int? ?? 0;
    final elapsed = d.state['elapsed_ms'] as int? ?? 0;
    final qualified = guard == null || guard == 4;
    final preset = d.state['preset'];
    final local = d.state['physical'] == 1;
    final fault = (d.state['fault'] ?? 0) != 0;
    return card([
      heading(
        Icons.settings_input_component_rounded,
        '电机控制',
        tag(
          fault
              ? '故障  ${d.state["fault"]}'
              : d.active
                  ? (local ? '按键运行' : '运行中')
                  : duty == null
                      ? '未连接'
                      : '已停机',
          fault
              ? red
              : d.active
                  ? teal
                  : muted,
        ),
      ),
      gap(9),
      if (debug) ...[
        tag('KEY 调试中 · 长按 0.6 秒点动，松手刹车', blue),
        txt('双击换向，三击退出。自动调速上限 50%。', color: muted),
      ],
      txt('DRV8833    /    20 kHz    /    ${dir == null ? "PWM" : direction}',
          size: 12, color: muted),
      gap(10),
      SizedBox(
        height: 146,
        child: CustomPaint(
          painter: Gauge(
              duty ?? 0,
              debug
                  ? 50
                  : local || d.replaying
                      ? d.state['target'] as int
                      : d.speed),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                gap(28),
                txt(
                  duty == null ? '—' : '$duty%',
                  size: 35,
                  weight: FontWeight.w700,
                ),
                txt('实际占空比', color: muted, size: 12),
              ],
            ),
          ),
        ),
      ),
      Row(
        children: [
          Expanded(
              child: txt(guard == null ? '测试目标占空比' : '测试占空比上限',
                  weight: FontWeight.w600)),
          txt('${d.speed}%', size: 20, color: blue, weight: FontWeight.w700),
        ],
      ),
      Slider(
        value: d.speed.toDouble(),
        min: 1,
        max: 100,
        onChanged: d.replaying || d.job == 'replay'
            ? null : (v) => d.change(() => d.speed = v.round()),
      ),
      Row(
        children: [
          for (final n in [10, 25, 50, 75, 100])
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: d.speed == n ? actionColor : fog,
                    foregroundColor: d.speed == n ? Colors.white : muted,
                    minimumSize: const Size(0, 30),
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: d.replaying || d.job == 'replay'
                      ? null : () => d.change(() => d.speed = n),
                  child: Text('$n%', style: const TextStyle(fontSize: 12)),
                ),
              ),
            ),
        ],
      ),
      gap(14),
      Row(
        children: [
          Expanded(
            child: btn(
              '启动测试',
              Icons.play_arrow_rounded,
              idle && qualified
                  ? () async {
                      final speed = d.speed;
                      if (await confirm(
                            '启动电机测试',
                            '请架空车轮并确认接线。电机将$direction，最高占空比 $speed%。',
                            '确认启动',
                          ) &&
                          d.ready &&
                          dir == d.state['dir']) {
                        d.request('start', '$speed');
                      }
                    }
                  : null,
            ),
          ),
          gap(12),
          Expanded(
            child: btn(
              '停止',
              Icons.stop_rounded,
              d.online && !d.legacy && !d.upgrading ? () => d.stop() : null,
              color: red,
              light: !d.active,
            ),
          ),
        ],
      ),
      if (d.online && !d.legacy && d.port == 'Wi-Fi' && !d.supportsReplay)
        txt('Wi-Fi 原样反转需固件 1.1.2 或更新版本', color: muted, size: 12),
      if (d.supportsReplay) ...[
        gap(10),
        btn(
          d.replaying ? '原样反转中' : '原样反转',
          Icons.replay_rounded,
          d.canReplay
              ? () async {
                  final epoch = d.cancelEpoch;
                  final port = d.port;
                  if (await confirm(
                        '确认原样反转',
                        '请架空车轮。将按上一程相反方向倒序回放 PWM，可能立即以高占空比启动。到时自动停车，可点停止或按 KEY 停机。',
                        '确认反转',
                      ) &&
                      !d.dead && epoch == d.cancelEpoch &&
                      port == d.port && d.canReplay) {
                    d.request('replay');
                  }
                }
              : null,
        ),
      ],
      gap(14),
      txt(
        debug
            ? '松开 KEY 立即请求制动 · 停止按钮仍有效'
            : guard == null
                ? '软启动 800 ms · 测试失联 1.5 s 停机 · KEY 按下停机'
                : '自动缓启动 · 测试失联 1.5 s 停机 · KEY 按下停机',
        size: 12,
        color: muted,
      ),
      if (guard != null) ...[
        const Divider(height: 26),
        txt('电压保护与自动调速', weight: FontWeight.w600),
        gap(8),
        txt(
            [
              '未设置，禁止启动',
              'INA226 数据不可用',
              '电压不足，等待恢复',
              '电压稳定计时中',
              d.active ? '自动调速中' : '电压已达标',
              '接近门槛，限制输出',
              '开关已按下，等待达标'
            ][guard],
            color: guard < 3
                ? red
                : guard == 4
                    ? teal
                    : orange),
        if (stable > 0) ...[
          gap(8),
          LinearProgressIndicator(value: (elapsed / stable).clamp(0.0, 1.0)),
          gap(6),
          txt('门槛 ${(d.state["limit_mv"] / 1000).toStringAsFixed(3)} V   ·   ${(elapsed / 1000).toStringAsFixed(1)} / ${(stable / 1000).toStringAsFixed(1)} 秒',
              size: 12),
        ],
        gap(8),
        btn('设置电压和时间', Icons.tune, idle ? editGuard : null),
        gap(6),
        txt('在上限内自动提速，电压接近门槛时降速。设为 100% 可用全范围。', size: 12, color: muted),
      ],
      if (dir != null) ...[
        const Divider(height: 28),
        txt(
            d.state.containsKey('debug')
                ? '当前方向 · KEY 调试中双击切换'
                : '当前方向 · 停机时三击 KEY 切换',
            weight: FontWeight.w600),
        gap(8),
        Wrap(spacing: 10, children: [
          for (int i = 0; i < 2; i++)
            ChoiceChip(
              label: Text(i == 0 ? '正转 · 橙灯' : '反转 · 白灯'),
              selected: dir == i,
              onSelected:
                  idle && dir != i ? (_) => d.request('dir', '$i') : null,
            ),
        ]),
        gap(12),
        txt('默认方向  ${d.state["default_dir"] == 1 ? "反转" : "正转"}    /    启动键  ${preset == 0 ? "未启用" : "$preset%"}'),
        gap(6),
        txt('GPIO4 接地并满足启动条件时运行，松开停机。保存后使用当前方向和测试占空比上限。',
            size: 12, color: muted),
        gap(8),
        btn(
            '保存$direction · ${d.speed}% 到设备',
            Icons.save_outlined,
            idle
                ? () async {
                    final speed = d.speed;
                    if (await confirm(
                            '保存启动设置',
                            '重启后默认$direction。按住启动键，最高占空比为 $speed%，松开停机。',
                            '确认保存') &&
                        d.ready &&
                        !d.active &&
                        d.state['dir'] == dir) {
                      d.request('preset', '${dir * 128 + speed}');
                    }
                  }
                : null),
        TextButton(
            onPressed: idle ? () => d.request('preset', '${dir * 128}') : null,
            child: const Text('仅保存方向并禁用启动键')),
      ] else if (d.online)
        txt('升级至 1.1.0 可设置转向和启动键', color: muted, size: 12),
    ]);
  }

  Widget sound() => card([
        heading(
          Icons.volume_up_outlined,
          '语音播报',
          tag(d.state.isEmpty ? 'MAX98357A' : '当前 ${d.state["volume"]}%',
              muted),
        ),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: d.volume.toDouble(),
                min: 0,
                max: 100,
                onChanged: (v) => d.change(() => d.volume = v.round()),
              ),
            ),
            txt('${d.volume}%', color: blue, weight: FontWeight.w700),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            btn(
              '测试音 / 停止',
              Icons.graphic_eq,
              d.ready && !d.active ? () => d.request('tone') : null,
              light: true,
            ),
            btn(
              '保存音量',
              Icons.check_rounded,
              d.ready && !d.active
                  ? () => d.request('volume', '${d.volume}')
                  : null,
              light: true,
            ),
          ],
        ),
      ], pad: 16);
  Widget sensor() {
    final s = d.state;
    final status = s.isEmpty
        ? '未连接'
        : s['ina'] == -34
            ? '量程溢出'
            : s['ina'] != 0
                ? '离线'
                : s['alert'] != 0
                    ? 'ALERT'
                    : '在线';
    return card([
      heading(
        Icons.sensors_rounded,
        'INA226',
        tag(
          status,
          s.isEmpty
              ? muted
              : status == '在线'
                  ? teal
                  : red,
        ),
      ),
      gap(12),
      Row(
        children: [
          Expanded(child: txt('分流电阻   ${s["shunt"] ?? "—"} mΩ', color: muted)),
          btn(
            '调整',
            Icons.tune_rounded,
            d.ready && !d.active ? editRes : null,
            light: true,
          ),
        ],
      ),
    ], pad: 16);
  }

  Future<void> editRes() async {
    int? n = d.state['shunt'];
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: const Text('分流电阻'),
          content: TextFormField(
            initialValue: '$n',
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            decoration: const InputDecoration(
              suffixText: 'mΩ',
              helperText: '1 – 1000 mΩ，当前 R100 填 100。本次开机有效。',
            ),
            onChanged: (s) => refresh(() => n = int.tryParse(s)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            btn(
              '应用',
              Icons.done,
              n != null && n! > 0 && n! <= 1000
                  ? () => Navigator.pop(ctx, n)
                  : null,
            ),
          ],
        ),
      ),
    );
    if (result != null && d.ready) d.request('shunt', '$result');
  }

  Widget wireless() {
    final on = d.state['wifi'] == 1;
    final usb = d.port != 'Wi-Fi';
    final remote = !usb && d.state['admin'] == true;
    final canControl = d.ready &&
        d.state['debug'] != true &&
        !d.active &&
        (usb || remote && on);
    final error = d.state['ap_error'] ?? 0;
    return card([
      heading(
        Icons.wifi_rounded,
        '无线调试',
        tag(
          d.state.isEmpty
              ? 'NAVI-S3'
              : on
                  ? '热点已开'
                  : '热点已关',
          on ? teal : muted,
        ),
      ),
      gap(12),
      txt(
        remote
            ? '改密或关热点前，先短按 KEY 一次，等 1 秒后在 15 秒内完成操作。新密码下次开启生效。'
            : !usb
                ? d.online
                    ? '此固件需通过 USB 管理热点。升级到 +16 后支持无线改密和关闭。'
                    : '长按 KEY 2 秒开启热点，在系统设置中加入 NAVI-S3。'
                : d.state.isEmpty
                    ? '通过 USB 控制热点启停，也可长按 KEY 2 秒'
                    : on
                        ? 'USB 仍可直接调试；无线连接时请先断开服务站的 USB'
                        : error != 0
                            ? radioErrorText(error)
                            : '点“开启热点”，或长按板载 KEY 约 2 秒',
        size: 12,
        color: error != 0 && !on ? red : muted,
      ),
      ...[
        gap(11),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            btn(
              on ? '关闭热点' : '开启热点',
              on ? Icons.wifi_off_rounded : Icons.wifi_rounded,
              canControl
                  ? () async {
                      if (!remote ||
                          await confirm('关闭热点',
                              '短按 KEY 一次，等待 1 秒后确认。关闭后将断开无线连接。', '关闭热点')) {
                        d.request('radio', on ? 'off' : 'on');
                      }
                    }
                  : null,
            ),
            btn(
              '设置密码',
              Icons.key_rounded,
              canControl && (remote || !on) ? pair : null,
              light: true,
            ),
          ],
        ),
      ],
    ], pad: 16);
  }

  Widget charts() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: txt('按采样顺序显示最近 180 次读数', color: muted)),
              btn(
                '清空曲线',
                Icons.delete_outline,
                d.history.isEmpty ? null : () => d.change(d.history.clear),
                light: true,
              ),
            ],
          ),
          gap(14),
          for (int i = 0; i < 3; i++) ...[metric(i, big: true), gap(14)],
        ],
      );
  Future<void> selectImage() async {
    final file = await openFile(
      acceptedTypeGroups: [
        if (!mobile) const XTypeGroup(label: 'MCUboot', extensions: ['bin']),
      ],
    );
    if (file == null || !mounted) return;
    if (mobile) {
      try {
        if (await file.length() >= 0x17f000)
          throw const FormatException('请选择签名升级 BIN');
        final bytes = await file.readAsBytes();
        if (mounted) await d.request('verify', file.name, bytes);
      } catch (e) {
        d.info('读取升级镜像失败：$e', error: true);
      }
    } else {
      await d.request('verify', file.path);
    }
  }

  Future<void> upgrade(String op) async {
    if (await confirm(
          op == 'test' ? '试运行升级' : '确认保留版本',
          op == 'test'
              ? '请断开电机动力。将镜像写入备用槽并重启，升级期间请保持供电。'
              : '请先验证新固件的电机停机、语音和监测功能。确认后将保留当前版本。',
          '继续',
        ) &&
        d.online) {
      d.request(op, d.path);
    }
  }

  Widget firmware() {
    final ok = d.online && d.state['debug'] != true && !d.active && !d.locked,
        has = d.path.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card([
          heading(Icons.developer_board, 'WeAct ESP32-S3-B'),
          gap(12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            btn('GitHub 更新', Icons.cloud_download_outlined,
                d.active || d.locked ? null : showUpdates),
            btn('读取缓存固件', Icons.offline_pin_outlined,
                d.active || d.locked ? null : loadCached,
                light: true),
          ]),
          gap(16),
          Wrap(
            spacing: 20,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              txt(
                '当前固件    ${d.legacy ? "1.0.9+6" : d.state["version"] ?? "—"}',
              ),
              btn(
                '查询启动槽',
                Icons.search,
                ok ? () => d.request('info') : null,
                light: true,
              ),
            ],
          ),
          gap(12),
          txt(
              mobile
                  ? '通过 Wi-Fi 升级。重启后长按 KEY 开启热点并重连。'
                  : '支持 USB 和 Wi-Fi 升级。查询或升级后需重新连接。',
              color: muted),
        ]),
        gap(16),
        card([
          heading(Icons.verified_user_outlined, '签名镜像', ifVerified(has)),
          gap(16),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              btn(
                '选择 BIN 文件',
                Icons.folder_open,
                d.locked || d.active ? null : selectImage,
                light: true,
              ),
              txt(
                has
                    ? d.path.split(RegExp(r'[\\/]')).last
                    : '请选择 navi-weact-update 升级镜像',
                color: muted,
              ),
            ],
          ),
          if (has) ...[
            gap(14),
            txt('版本  ${d.image["version"]}      ·      ${d.image["size"]} 字节'),
            gap(8),
            SelectableText(
              'SHA-256   ${d.image["hash"]}',
              style: TextStyle(color: muted, fontSize: 12),
            ),
          ],
          gap(24),
          LinearProgressIndicator(
            value: d.upgrading && d.progress == 0 ? null : d.progress / 100,
            minHeight: 7,
            borderRadius: BorderRadius.circular(7),
          ),
          gap(14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              btn(
                '试运行升级',
                Icons.upload_rounded,
                ok && has ? () => upgrade('test') : null,
              ),
              btn(
                '确认版本',
                Icons.check_circle_outline,
                ok && has ? () => upgrade('confirm') : null,
                light: true,
              ),
              txt('${d.progress}%'),
            ],
          ),
          gap(16),
          txt(
            '断开电机动力后升级。试运行重启后请重新连接，验证功能后选择同一镜像并确认。未确认时再次重启会回退。',
            color: muted,
          ),
        ]),
      ],
    );
  }

  Widget ifVerified(bool verified) =>
      tag(verified ? '签名通过' : 'MCUboot', verified ? teal : muted);
  Widget guide() => Column(
        children: [
          card([
            heading(Icons.touch_app_outlined, '板载 KEY'),
            gap(12),
            for (final row in [
              ('短按', '检查 INA226，青色表示在线，红色表示异常。'),
              ('普通双击', '播放或停止测试音。'),
              ('三击', '固件 +16 起，停机后三击进入或退出调试，正转橙闪、反转白闪。'),
              ('调试中', '双击换向。电压达标后长按 0.6 秒，最高 50%，松手刹车。调试时不能用外部开关或服务站启动。'),
              ('普通长按 2 秒', '开启或关闭 NAVI-S3 热点，也可在控制台通过 USB 操作。'),
              ('运行时按下', '优先停机，不触发其他动作。'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    SizedBox(
                      width: 112,
                      child: txt(row.$1, weight: FontWeight.w700),
                    ),
                    Expanded(child: txt(row.$2, color: muted)),
                  ],
                ),
              ),
          ]),
          gap(16),
          card([
            heading(Icons.lightbulb_outline, 'RGB 状态灯'),
            gap(15),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                tag('绿闪  待机',
                    dark ? const Color(0xff63e4b2) : const Color(0xff087b53)),
                tag('蓝灯  热点开启',
                    dark ? const Color(0xff82b2ff) : const Color(0xff2563dc)),
                tag('橙灯  正转', orange),
                tag('白灯  反转', muted),
                tag('紫闪  写入', Colors.deepPurple),
                tag('红闪  故障', red),
              ],
            ),
          ]),
          gap(16),
          card([
            heading(Icons.wifi, '首次无线连接'),
            gap(14),
            txt(
              mobile
                  ? '1    首次使用先在电脑 USB 服务站为 1.1.0 或更新固件设置 8–63 位自定义密码，并开启热点。\n\n2    在手机 Wi-Fi 设置中选择 NAVI-S3，输入刚设置的密码。此热点没有互联网，系统提示可保持连接。\n\n3    回到本应用点“连接设备”。手机会自动使用 192.168.47.1 进行调试和签名升级；热点重启后默认关闭。'
                  : '1    通过 USB 连接 1.1.0 或更新版本，在控制台设置 8–63 位自定义热点密码，也可随机生成 24 位密码。\n\n2    点控制台的“开启热点”，或长按板载 KEY 约 2 秒，待蓝灯亮。\n\n3    电脑或手机连接 NAVI-S3，输入自定义密码。热点重启后默认关闭，请妥善保存密码。',
              color: muted,
            ),
          ]),
        ],
      );
}

class Gauge extends CustomPainter {
  final int duty, target;
  Gauge(this.duty, this.target);
  @override
  void paint(Canvas canvas, Size size) {
    final o = Offset(size.width / 2, 108),
        radius = math.min(94.0, size.width * .4);
    const start = math.pi * .88, sweep = math.pi * 1.24;
    final r = Rect.fromCircle(center: o, radius: radius);
    Offset point(double pos, double len) =>
        o + Offset.fromDirection(start + sweep * pos, len);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round
      ..color = border;
    canvas.drawArc(r, start, sweep, false, p);
    if (duty > 0) {
      p.shader = LinearGradient(colors: [blue, schemes[appearance.index].$4])
          .createShader(r);
      canvas.drawArc(r, start, sweep * duty / 100, false, p);
    }
    p
      ..shader = null
      ..strokeWidth = 1.6
      ..color = const Color(0xffb3c2d6);
    for (int i = 0; i <= 40; i++) {
      canvas.drawLine(
        point(i / 40, radius - 14),
        point(i / 40, radius - (i % 5 == 0 ? 21 : 17)),
        p,
      );
    }
    canvas.drawCircle(point(target / 100, radius), 7, Paint()..color = blue);
    canvas.drawCircle(
      point(target / 100, radius),
      3,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(Gauge old) => true;
}

class Trace extends CustomPainter {
  final List<double?> data;
  final Color color;
  final bool grid;
  Trace(this.data, this.color, this.grid);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = border
      ..strokeWidth = 1;
    if (grid) {
      for (int i = 1; i < 12; i++) {
        canvas.drawLine(Offset(size.width * i / 12, 0),
            Offset(size.width * i / 12, size.height), p);
      }
      for (int i = 0; i < 5; i++) {
        canvas.drawLine(
          Offset(0, size.height * i / 4),
          Offset(size.width, size.height * i / 4),
          p,
        );
      }
    }
    final valid = data.whereType<double>();
    if (valid.isEmpty) return;
    final lo = valid.reduce(math.min), hi = valid.reduce(math.max);
    Offset? last;
    for (int i = 0; i < data.length; i++) {
      final value = data[i];
      if (value == null) {
        last = null;
        continue;
      }
      final pt = Offset(
        (size.width - 6) * i / math.max(1, data.length - 1) + 3,
        hi == lo
            ? size.height / 2
            : 4 + (size.height - 8) * (hi - value) / (hi - lo),
      );
      if (last != null) {
        canvas.drawPath(
          Path()
            ..moveTo(last.dx, last.dy)
            ..lineTo(pt.dx, pt.dy)
            ..lineTo(pt.dx, size.height)
            ..lineTo(last.dx, size.height)
            ..close(),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: .14),
                color.withValues(alpha: .01),
              ],
            ).createShader(Offset.zero & size),
        );
        canvas.drawLine(
          last,
          pt,
          Paint()
            ..color = color
            ..strokeWidth = 2
            ..strokeCap = StrokeCap.round,
        );
      }
      last = pt;
    }
    if (last != null) canvas.drawCircle(last, 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(Trace old) => true;
}
