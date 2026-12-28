import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navi_s3/updates.dart';

void main() {
  test('numeric station and firmware versions', () {
    expect(newer('1.1.0', '1.0.9+18'), isTrue);
    expect(newer('1.0.9+18', '1.1.0'), isFalse);
    expect(newer('1.1.0', '1.1.0+0'), isFalse);
    expect(newer('1.1.1', '1.1.0'), isTrue);
    expect(newer('1.10.0', '1.9.8'), isTrue);
    expect(newer('1.0.9+16', '1.0.9+9'), isTrue);
    expect(newer('1.0.9+15', '1.0.9+16'), isFalse);
    expect(newer('1.5.0', '1.5.0'), isFalse);
    expect(newer('2.0.0-beta', '1.0.0'), isFalse);
  });
  test('stable official assets only, verify bytes on disk', () async {
    Map asset(String name) => {
          'name': name,
          'size': 3,
          'digest': 'sha256:${sha256.convert([1, 2, 3])}',
          'browser_download_url':
              'https://github.com/$repository/releases/download/v1.5.0/${Uri.encodeComponent(name)}'
        };
    final fw = asset('navi-weact-update-1.0.9+16.bin');
    final data = <String, dynamic>{
      'tag_name': 'v1.5.0',
      'draft': false,
      'prerelease': false,
      'assets': [
        fw,
        asset('NAVI-S3-iOS-1.5.0-unsigned.ipa'),
        asset('NAVI-S3-Flutter-1.5.0-Windows-x64.zip'),
        asset('NAVI-S3-Android-1.5.0-arm64.apk'),
        asset('navi-weact-first-install-1.0.9+16.bin')
      ]
    };
    for (final platform in ['ios', 'windows', 'android']) {
      final release = Release.parse(data, platform);
      expect(release.app?.version, '1.5.0');
      expect(release.firmware?.version, '1.0.9+16');
    }
    final plain = {...data, 'assets': [
      asset('navi-weact-update-1.1.0.bin'),
      asset('navi-weact-first-install-1.1.0.bin'),
    ]};
    for (final platform in ['ios', 'windows', 'android']) {
      final firmware = Release.parse(plain, platform).firmware!;
      expect(firmware.version, '1.1.0');
      expect(firmware.name, 'navi-weact-update-1.1.0.bin');
    }
    final dir = await Directory.systemTemp.createTemp('navi-test');
    final file = File('${dir.path}/test.bin');
    final item = Release.parse(data, 'ios').firmware!;
    await file.writeAsBytes([1, 2, 3]);
    expect(await item.matches(file), isTrue);
    await file.writeAsBytes([1, 2, 4]);
    expect(await item.matches(file), isFalse);
    await file.delete();
    await dir.delete();
    for (final flag in ['draft', 'prerelease']) {
      expect(() => Release.parse({...data, flag: true}, 'android'),
          throwsFormatException);
    }
    fw['browser_download_url'] = 'https://example.org/a.bin';
    expect(() => Release.parse(data, 'windows'), throwsFormatException);
  });
}
