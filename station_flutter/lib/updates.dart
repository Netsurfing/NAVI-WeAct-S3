import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const stationVersion = '1.6.2';
const repository = 'Netsurfing/NAVI-WeAct-S3';
const _platform = MethodChannel('cn.navi.s3/update');

bool newer(String candidate, String current) {
  final pattern = RegExp(r'^\d+\.\d+\.\d+(?:\+\d+)?$');
  if (!pattern.hasMatch(candidate) || !pattern.hasMatch(current)) return false;
  List<int> parts(String s) => [...s.split(RegExp('[.+]')).map(int.parse), 0];
  final a = parts(candidate), b = parts(current);
  for (var i = 0; i < 4; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

class Asset {
  final String name, hash, version;
  final Uri uri;
  final int size;
  const Asset(this.name, this.hash, this.version, this.uri, this.size);

  Future<bool> matches(File file) async =>
      await file.exists() &&
      await file.length() == size &&
      (await sha256.bind(file.openRead()).first).toString() == hash;
}

class Release {
  final String version;
  final Asset? app, firmware;
  const Release(this.version, this.app, this.firmware);

  factory Release.parse(Map data, String platform) {
    final tag = data['tag_name'] as String;
    if (data['draft'] != false ||
        data['prerelease'] != false ||
        !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) {
      throw const FormatException('无可用的正式版本');
    }
    final version = tag.substring(1);
    final expected = switch (platform) {
      'windows' => 'NAVI-S3-Flutter-$version-Windows-x64.zip',
      'android' => 'NAVI-S3-Android-$version-arm64.apk',
      'ios' => 'NAVI-S3-iOS-$version-unsigned.ipa',
      _ => throw UnsupportedError(platform),
    };
    Asset? app, firmware;
    for (final item in data['assets'] as List) {
      final name = item['name'] as String;
      final fw = RegExp(r'^navi-weact-update-(\d+\.\d+\.\d+(?:\+\d+)?)\.bin$')
          .firstMatch(name);
      if (name != expected && fw == null) continue;
      final hash = item['digest'] as String? ?? '';
      final size = item['size'] as int;
      final url = Uri.parse(item['browser_download_url'] as String);
      if (!RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(hash) ||
          size <= 0 ||
          size > (fw == null ? 256 << 20 : 0x17efff) ||
          url.origin != 'https://github.com' ||
          url.userInfo.isNotEmpty ||
          url.hasQuery ||
          url.hasFragment ||
          Uri.decodeComponent(url.path) !=
              '/$repository/releases/download/$tag/$name') {
        throw const FormatException('发布文件的来源、长度或摘要异常');
      }
      final asset =
          Asset(name, hash.substring(7), fw?.group(1) ?? version, url, size);
      if (fw == null) {
        app = asset;
      } else {
        firmware = asset;
      }
    }
    return Release(version, app, firmware);
  }
}

Future<Directory> updateDirectory() async {
  final env = Platform.environment;
  final path = (Platform.isAndroid || Platform.isIOS)
      ? (await _platform.invokeMethod<String>('directory'))!
      : '${env["LOCALAPPDATA"]!}/NAVI-S3/updates';
  return Directory(path).create(recursive: true);
}

class Updates extends ChangeNotifier {
  Release? release;
  String message = '';
  bool busy = false, closed = false;
  double? progress;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  bool available(String? board) =>
      (release?.app != null && newer(release!.version, stationVersion)) ||
      (board != null &&
          release?.firmware != null &&
          newer(release!.firmware!.version, board));

  void _emit() {
    if (!closed) notifyListeners();
  }

  Future<HttpClientResponse> _get(Uri uri) async {
    for (var redirects = 0; redirects < 4; redirects++) {
      if (uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty ||
          !const [
            'api.github.com',
            'github.com',
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com'
          ].contains(uri.host)) {
        throw const FormatException('更新来源无效');
      }
      final request = await _client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set('User-Agent', 'NAVI-S3/$stationVersion');
      final response =
          await request.close().timeout(const Duration(seconds: 18));
      if (response.statusCode == 200) return response;
      final location = response.headers.value('location');
      await response.drain<void>().timeout(const Duration(seconds: 8));
      if (!response.isRedirect || location == null)
        throw const HttpException('GitHub');
      uri = uri.resolve(location);
    }
    throw const HttpException('GitHub redirects');
  }

  Future<void> check() async {
    if (busy || closed) return;
    busy = true;
    message = '正在检查 GitHub 正式版…';
    _emit();
    try {
      HttpClientResponse response;
      try {
        response = await _get(Uri.https('github.com',
            '/$repository/releases/latest/download/navi-release.json'));
      } on IOException {
        response = await _get(Uri.https(
            'api.github.com', '/repos/$repository/releases/latest'));
      } on TimeoutException {
        response = await _get(Uri.https(
            'api.github.com', '/repos/$repository/releases/latest'));
      }
      final bytes = BytesBuilder();
      await for (final chunk in response.timeout(const Duration(seconds: 12))) {
        if (bytes.length + chunk.length > 1024 * 1024)
          throw const FormatException('发布信息过大');
        bytes.add(chunk);
      }
      release = Release.parse(
          jsonDecode(utf8.decode(bytes.takeBytes())), Platform.operatingSystem);
      message = 'GitHub 正式版  v${release!.version}';
    } catch (_) {
      message = '检查失败，请连接互联网后重试。设备热点通常无法访问 GitHub。';
    } finally {
      busy = false;
      _emit();
    }
  }

  Future<File?> fetch(Asset asset, {required bool firmware}) async {
    if (busy || closed) return null;
    busy = true;
    message = '正在校验本地文件…';
    _emit();
    File? part;
    try {
      final dir = await updateDirectory();
      final name = firmware
          ? 'update.bin'
          : Platform.isAndroid
              ? 'station.apk'
              : asset.name;
      final file = File('${dir.path}/$name');
      if (!await asset.matches(file)) {
        final response = await _get(asset.uri);
        part =
            File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.part');
        final sink = part.openWrite();
        var count = 0;
        message = '正在从 GitHub 下载…';
        try {
          await for (final bytes
              in response.timeout(const Duration(seconds: 25))) {
            count += bytes.length;
            if (count > asset.size) throw const FormatException('下载超出预期大小');
            sink.add(bytes);
            if (count / asset.size - (progress ?? 0) >= .01) {
              progress = count / asset.size;
              _emit();
            }
          }
        } finally {
          await sink.close();
        }
        if (!await asset.matches(part))
          throw const FormatException('文件长度或 SHA-256 不符');
        await part.rename(file.path);
      }
      message = 'SHA-256 校验通过';
      return file;
    } catch (e) {
      message = e is FormatException ? e.message : '无法下载，请检查网络和存储空间后重试。';
      return null;
    } finally {
      try {
        if (part != null && await part.exists()) await part.delete();
      } on FileSystemException {/* Never install a partial file. */}
      progress = null;
      busy = false;
      _emit();
    }
  }

  Future<void> install(File file, Asset asset) async {
    if (busy || closed) return;
    busy = true;
    _emit();
    try {
      if (!await asset.matches(file)) throw const FormatException('文件已更改');
      if (Platform.isAndroid) {
        final started = await _platform.invokeMethod<bool>('install');
        message = started == true ? '请在系统安装器中确认更新' : '授权后返回，再点一次更新即可安装';
      } else if (Platform.isIOS) {
        message = '已存入“文件 → 我的 iPhone/iPad → NAVI S3 → NAVI”。未签名 IPA 需自行签名安装。';
      } else {
        final folder = await file.parent.createTemp('v${asset.version}-');
        final result = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'Expand-Archive -LiteralPath $env:NAVI_ZIP -DestinationPath $env:NAVI_DIR -ErrorAction Stop'
        ], environment: {
          'NAVI_ZIP': file.path,
          'NAVI_DIR': folder.path
        });
        final exe = File('${folder.path}/NAVI-S3.exe');
        if (result.exitCode != 0 || !await exe.exists())
          throw const FileSystemException();
        await Process.start(exe.path, [],
            workingDirectory: folder.path, mode: ProcessStartMode.detached);
        message = '新版已单独启动，可关闭旧版。新版位置  ${folder.path}';
      }
    } catch (_) {
      message = '无法打开安装包，请重新下载或检查系统权限';
    } finally {
      busy = false;
      _emit();
    }
  }

  @override
  void dispose() {
    closed = true;
    _client.close(force: true);
    super.dispose();
  }
}
