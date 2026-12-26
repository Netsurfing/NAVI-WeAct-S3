part of 'main.dart';

extension UpdatePanel on _ScreenState {
  Future<void> loadCached() async {
    try {
      final file = io.File('${(await updateDirectory()).path}/update.bin');
      if (!await file.exists() || await file.length() >= 0x17f000) {
        if (mounted) d.info('没有已缓存的固件，请联网下载升级包。', error: true);
        return;
      }
      final data = mobile ? await file.readAsBytes() : null;
      if (mounted && !d.active && !d.locked) {
        await d.request('verify', file.path, data);
        if (mounted && d.image.isNotEmpty) d.change(() => d.page = 2);
      }
    } catch (_) {
      if (mounted) d.info('无法读取已缓存的固件', error: true);
    }
  }

  Future<void> showUpdates() async {
    if (updates.release == null && !updates.busy) updates.check();
    await showDialog<void>(
        context: context,
        builder: (ctx) => ListenableBuilder(
              listenable: Listenable.merge([updates, d]),
              builder: (_, child) {
                final release = updates.release,
                    app = release?.app,
                    fw = release?.firmware;
                final blocked = updates.busy || d.active || d.locked;
                final board = d.state['version'] as String?;
                return AlertDialog(
                  title: const Text('GitHub 更新'),
                  scrollable: true,
                  content: SizedBox(
                      width: 390,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            txt('服务站   v$stationVersion',
                                size: 16, weight: FontWeight.bold),
                            gap(6),
                            if (app != null &&
                                newer(app.version, stationVersion))
                              btn(
                                  io.Platform.isIOS
                                      ? '下载未签名 IPA  v${app.version}'
                                      : '更新至 v${app.version}',
                                  Icons.download_rounded,
                                  blocked || d.online
                                      ? null
                                      : () async {
                                          final file = await updates.fetch(app,
                                              firmware: false);
                                          if (file != null &&
                                              ctx.mounted &&
                                              !d.online &&
                                              !d.locked) {
                                            await updates.install(file, app);
                                          }
                                        })
                            else if (app != null)
                              txt('当前服务站已是最新版本', color: teal),
                            if (d.online) txt('更新服务站前请先断开设备连接。', color: muted),
                            if (io.Platform.isIOS)
                              txt('iPhone 和 iPad 的真机包需另行签名。', color: muted),
                            const Divider(height: 28),
                            txt('开发板   ${board ?? "未连接"}',
                                size: 16, weight: FontWeight.bold),
                            gap(6),
                            if (fw != null) ...[
                              if (board != null && !newer(fw.version, board))
                                txt('当前固件无需更新', color: teal)
                              else
                                btn(
                                    '下载并校验固件  ${fw.version}',
                                    Icons.memory,
                                    blocked
                                        ? null
                                        : () async {
                                            final file = await updates.fetch(fw,
                                                firmware: true);
                                            if (file == null ||
                                                !ctx.mounted ||
                                                d.active ||
                                                d.locked) return;
                                            Navigator.pop(ctx);
                                            await loadCached();
                                          }),
                              gap(8),
                            ],
                            txt('可联网下载后切换到 NAVI-S3 热点。下载不会写入开发板，试运行和确认版本需手动操作。',
                                color: muted),
                            gap(16),
                            if (updates.busy)
                              LinearProgressIndicator(value: updates.progress),
                            gap(8),
                            SelectableText(updates.message,
                                style: const TextStyle(fontSize: 13)),
                          ])),
                  actions: [
                    TextButton(
                        onPressed: blocked ? null : updates.check,
                        child: const Text('重新检查')),
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('关闭')),
                  ],
                );
              },
            ));
  }
}
