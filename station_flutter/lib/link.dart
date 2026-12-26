import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;

/// Desktop transport backed by the bundled S3-Link helper process.
class Link {
  Process? process;
  Completer<Json>? waiting;

  Future<void> shutdown() async {
    final p = process;
    if (p == null) return;
    try {
      await p.stdin.close();
      await p.exitCode.timeout(const Duration(seconds: 2));
    } catch (_) {
      p.kill();
    }
    process = null;
  }

  void dispose() {
    unawaited(shutdown());
  }

  Future<Json> call(
    String op,
    String arg,
    ValueChanged<int> progress, {
    Uint8List? bytes,
  }) async {
    if (process == null) {
      final p = await Process.start(
        '${File(Platform.resolvedExecutable).parent.path}/S3-Link/S3-Link.exe',
        [],
      );
      process = p;
      p.stderr.drain();
      p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (s) {
              try {
                final data = jsonDecode(s) as Json;
                if (data.containsKey('progress')) {
                  progress(data['progress']);
                } else if (waiting?.isCompleted == false) {
                  waiting!.complete(data);
                }
              } catch (e) {
                if (waiting?.isCompleted == false) {
                  waiting!.completeError(e);
                }
              }
            },
            onDone: () {
              if (process != p) return;
              process = null;
              if (waiting?.isCompleted == false) {
                waiting!.completeError(Exception('通信组件已退出'));
              }
            },
          );
    }
    waiting = Completer<Json>();
    process!.stdin.writeln(jsonEncode({'op': op, 'arg': arg}));
    final data = await waiting!.future;
    if (data['error'] != null) throw Exception(data['error']);
    return data;
  }
}
