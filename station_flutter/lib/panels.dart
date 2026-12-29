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
    final startMv = d.state['start_mv'] as int?;
    final split = startMv != null;
    var startText = !split || startMv == 0 ? '' : (startMv / 1000).toStringAsFixed(3);
    var volts = mv == 0 ? '' : (mv / 1000).toStringAsFixed(3);
    var seconds = ms == 0 ? '' : (ms / 1000).toStringAsFixed(1);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (context, refresh) {
        final v = double.tryParse(volts) ?? 0;
        final start = double.tryParse(startText) ?? 0;
        final startOk = RegExp(r'^[0-9]{1,2}(\.[0-9]{1,3})?$').hasMatch(startText) &&
            start > v && start <= 10.8;
        final t = double.tryParse(seconds) ?? 0;
        final valid = RegExp(r'^[0-9]{1,2}(\.[0-9]{1,3})?$').hasMatch(volts) &&
            RegExp(r'^[0-9]{1,2}(\.[0-9])?$').hasMatch(seconds) &&
            v >= 2.7 &&
            v <= 10.8 && (!split || startOk) &&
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
              decoration: InputDecoration(
                  labelText: split ? '保护电压' : '电压门槛',
                  suffixText: 'V',
                  helperText: split ? '2.700 – 10.799 V，达到或低于此值停机' : '2.700 – 10.800 V'),
              onChanged: (s) => refresh(() => volts = s.trim()),
            ),
            gap(12),
            if (split) ...[
              TextFormField(
                initialValue: startText,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '启动电压', suffixText: 'V',
                  helperText: '高于保护电压，最高 10.800 V',
                  errorText: startText.isNotEmpty && !startOk ? '请填更高的启动电压，最多三位小数' : null,
                ),
                onChanged: (s) => refresh(() => startText = s.trim()),
              ),
              gap(12),
            ],
            TextFormField(
              initialValue: seconds,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: split ? '启动稳定时间' : '连续高于门槛',
                  suffixText: '秒',
                  helperText: '0.1 – 60.0 秒，步长 0.1 秒'),
              onChanged: (s) => refresh(() => seconds = s.trim()),
            ),
            gap(16),
            Text(split ? '达到启动电压时绿灯常亮。常规启动还需连续达标，重启续行跳过计时。运行中低于启动电压仍可运行，降到保护电压即停。' : '旧固件使用同一门槛。升级至 1.1.7 可分别设置启动和保护电压。'),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            btn(
                '保存保护设置',
                Icons.save_outlined,
                valid
                    ? () {
                        final low = (v * 1000).round();
                        final ticks = (t * 10).round();
                        Navigator.pop(ctx, split
                            ? low.toString().padLeft(5, '0') +
                                (start * 1000).round().toString().padLeft(5, '0') +
                                ticks.toString().padLeft(3, '0')
                            : (low * 1000 + ticks).toString());
                      }
                    : null),
          ],
        );
      }),
    );
    if (result != null && d.ready && !d.active) {
      await d.request(split ? 'levels' : 'guard', result);
    }
  }

  Widget motor() {
    final duty = d.state['duty'] as int?;
    final dir = d.state['dir'] as int?;
    final direction = dir == 1 ? '反转' : '正转';
    final debug = d.state['debug'] == true;
    final waiting = d.state['resume_wait'] == true;
    final idle = d.ready && !d.active && !debug && !waiting;
    final guard = d.state['guard'] as int?;
    final stable = d.state['stable_ms'] as int? ?? 0;
    final elapsed = d.state['elapsed_ms'] as int? ?? 0;
    final qualified = guard == null || guard == 4;
    final volts = d.state['volts'] as int? ?? 0;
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
      if (d.online && !d.legacy && d.port == 'BLE' && !d.supportsReplay)
        txt('BLE 原样反转需固件 1.1.3 或更新版本', color: muted, size: 12),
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
        if (d.state.containsKey('start_mv') && stable > 0) ...[
          gap(6),
          txt('保护 '+(d.state['limit_mv']/1000).toStringAsFixed(3)+' V   ·   启动 '+(d.state['start_mv']/1000).toStringAsFixed(3)+' V',size:12),
        ],
        if (waiting) ...[
          gap(8),
          txt('续行等待中 · 满足启动电压条件后将自动缓启动',color:orange,weight:FontWeight.w600),
          txt('松开 RUN、按 KEY 或点停止可取消本次续行。',size:12,color:muted),
        ] else if (stable > 0 && !d.active) ...[
          gap(8),
          LinearProgressIndicator(value: (elapsed / stable).clamp(0.0, 1.0)),
          gap(6),
          txt(d.state.containsKey('start_mv') ? '启动稳定时间  '+(elapsed/1000).toStringAsFixed(1)+' / '+(stable/1000).toStringAsFixed(1)+' 秒' : '门槛 ${(d.state["limit_mv"] / 1000).toStringAsFixed(3)} V   ·   ${(elapsed / 1000).toStringAsFixed(1)} / ${(stable / 1000).toStringAsFixed(1)} 秒',
              size: 12),
        ],
        gap(8),
        btn('设置电压和时间', Icons.tune, idle ? editGuard : null),
        gap(6),
        txt('服务站测试按占空比上限运行，接近保护门槛时降速。', size: 12, color: muted),
        if (d.state.containsKey('volts')) ...[
          gap(12),
          txt(volts==0?'物理开关 · 原占空比模式':'物理开关 · ${((volts~/10)/1000).toStringAsFixed(2)} V · 续行${volts.isOdd?"开":"关"}'),
          if(volts!=0) txt('估算平均电压  ${(d.state["mv"]*d.state["duty"]/100000).toStringAsFixed(2)} V',size:12,color:muted),
          gap(8),
          btn('设置目标电压和续行',Icons.electric_bolt, idle && (d.state['limit_mv']??0)>0 ? editVoltage:null),
        ],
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
        if(volts>0) ...[
          txt('默认方向  ${d.state["default_dir"] == 1 ? "反转" : "正转"} · GPIO4 接地运行，松开停机'),
          btn('保存默认$direction',Icons.save_outlined,idle ? ()=>d.request('preset','${dir*128+preset}') : null),
        ] else ...[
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
        ],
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
    final on = d.state['ble']==1;
    final usb = d.port != 'BLE';
    final supported = d.state.containsKey('volts');
    final policy = d.state.containsKey('ble_auto');
    final auto = d.state['ble_auto'] == 1;
    final ok = (usb || policy) && supported && d.ready && !d.active && d.state['debug'] != true;
    final error = d.state['ble_error'] ?? 0;
    return card([
      heading(Icons.bluetooth,'低功耗蓝牙',tag(!d.online ? '未连接' : !supported ? '需升级' : on ? '已开启' : '已关闭',on?teal:muted)),
      gap(10),
      txt(!supported ? '固件 1.1.4 默认上电开启蓝牙，默认码 000000。旧 Wi-Fi 固件请先通过 USB 升级。' :
        error!=0 ? radioErrorText(error) : usb ? '关闭蓝牙后可设置配对码。长按 KEY 2 秒开关蓝牙。' :
        '已连接 NAVI-S3。断开后可长按 KEY 2 秒关闭蓝牙。', size:13,color:muted),
      if ((usb && supported) || policy) ...[
        if (policy) ...[
          gap(8),
          txt(auto ? '上电自动开启 · 临时关闭仅本次有效' : '持续关闭中 · 长按 KEY 可临时开启',size:13,color:muted),
        ],
        gap(12),
        Wrap(spacing:8,runSpacing:8,children:[
          if (on || usb)
            btn(!on ? (policy && !auto ? '临时开启' : '开启蓝牙') :
                (policy && auto ? '临时关闭' : '关闭蓝牙'),
              on?Icons.bluetooth_disabled:Icons.bluetooth,
              ok ? ()=> d.request('radio',on?'off':'on') : null),
          if (policy)
            btn(auto?'持续关闭':'恢复上电开启',Icons.settings_power,
              ok ? () async {
                if (auto && !await confirm('持续关闭蓝牙','本次蓝牙连接会断开，重启也不会自动开启。可长按 KEY 2 秒临时开启，再恢复上电开启。','确认关闭')) return;
                if (mounted && d.ready && d.state['ble_auto'] == (auto ? 1 : 0)) {
                  await d.request('radio',auto?'disable':'auto');
                }
              } : null,light:true),
          if (usb) btn('设置配对码',Icons.key_rounded,ok && !on ? pair : null,light:true),
        ])
      ]
    ],pad:16);
  }

  Future<void> editVoltage() async {
    final packed = d.state['volts'] as int;
    bool resume = packed.isOdd;
    String text = packed<10 ? '' : ((packed~/10)/1000).toStringAsFixed(2);
    final result = await showDialog<int>(context:context,builder:(ctx)=>StatefulBuilder(
      builder:(ctx,refresh){
        final value = double.tryParse(text.replaceAll(',','.'))??0;
        final valid = value>=0.1 && value<=10.8 &&
          RegExp(r'^[0-9]{1,2}([.,][0-9]{1,2})?$').hasMatch(text);
        return AlertDialog(scrollable:true,title:const Text('物理开关目标电压'),
          content:SizedBox(width:360,child:Column(mainAxisSize:MainAxisSize.min,children:[
            TextFormField(initialValue:text,keyboardType:const TextInputType.numberWithOptions(decimal:true),
              decoration:const InputDecoration(labelText:'目标电压（V）',helperText:'0.10–10.80 V，最多两位小数'),
              onChanged:(v)=>refresh(()=>text=v.trim())),
            gap(12),
            txt('目标占空比为目标电压 ÷ 母线电压，最高 100%。固件 1.1.4 起，启动和重启续行从 0% 缓升，每 20 ms 最多增加 1 个百分点。达到欠压门槛立即停机。请勿超过电机额定电压。',size:13),
            SwitchListTile.adaptive(contentPadding:EdgeInsets.zero,title:const Text('重启自动续行'),
              value:resume,onChanged:(v)=>refresh(()=>resume=v)),
            if(resume) txt('固件 1.1.5 起，上电时 GPIO4 持续接地将一直等待有效电压，满足启动电压条件即缓启动，跳过稳定计时。维护前断开动力。',color:red,size:13),
          ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('取消')),
            if(packed>0) TextButton(onPressed:()=>Navigator.pop(ctx,0),child:const Text('恢复原占空比设置')),
            FilledButton(onPressed:valid?()=>Navigator.pop(ctx,(value*100).round()*100+(resume?1:0)):null,
              child:const Text('保存目标电压')),
          ]);
      }));
    if(result==null || !mounted || !d.ready || d.active) return;
    if(result.isOdd && !await confirm('启用重启自动续行','确认上电或复位时 RUN 持续接地，即使等待很久，电压恢复后仍允许自动缓启动？','确认启用')) return;
    if(mounted && d.ready && !d.active) await d.request('volts','$result');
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
                  ? '通过 BLE 升级。持续关闭时，重启后长按 KEY 2 秒再重连。'
                  : '支持 USB 和 BLE 升级。查询或升级后需重新连接。',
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
              ('普通长按 2 秒', '切换蓝牙。蓝灯短亮表示已开，红灯短亮表示已关，约 1.8 秒后恢复电机指示。'),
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
                tag('绿闪渐快  接近启动电压',
                    dark ? const Color(0xff63e4b2) : const Color(0xff087b53)),
                tag('绿常亮  达到启动电压', teal),
                tag('蓝短亮  蓝牙已开',
                    dark ? const Color(0xff82b2ff) : const Color(0xff2563dc)),
                tag('橙灯  正转', orange),
                tag('白灯  反转', muted),
                tag('紫闪  写入', Colors.deepPurple),
                tag('红短亮  蓝牙已关', red),
                tag('红闪  故障', red),
              ],
            ),
          ]),
          gap(16),
          card([
            heading(Icons.bluetooth, '首次无线连接'),
            gap(14),
            txt(
              '1    默认上电开启蓝牙。临时关闭在重启后失效，持续关闭需手动恢复。长按 KEY 2 秒可临时切换。\n\n2    仅开启目标板蓝牙，选择 BLE 并连接。在系统提示中输入 000000 或已保存的自定义码。\n\n3    默认码公开，建议停机后关闭蓝牙，通过 Windows USB 设置自己的 6 位配对码。',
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
