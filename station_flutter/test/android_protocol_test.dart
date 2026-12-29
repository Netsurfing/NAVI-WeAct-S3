import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart' show BleDevice, BleService, BleCharacteristic;
import 'package:navi_s3/android_link.dart';
import 'package:navi_s3/navi_gatt.dart';
import 'package:navi_s3/cbor.dart';
import 'package:navi_s3/desk.dart';
import 'package:navi_s3/firmware_image.dart';
import 'package:navi_s3/mcumgr.dart';

Uint8List _hex(String value) => Uint8List.fromList([
      for (var i = 0; i < value.length; i += 2)
        int.parse(value.substring(i, i + 2), radix: 16),
    ]);

void main() {
  test('accept connected or advertising NAVI, verify control before pairing', () {
    expect(NaviGatt.matches(BleDevice(deviceId:'1',name:'NAVI-S3',isSystemDevice:true)),isTrue);
    expect(NaviGatt.matches(BleDevice(deviceId:'2',name:null,services:[NaviGatt.service])),isTrue);
    expect(NaviGatt.matches(BleDevice(deviceId:'3',name:'NAVI-S3-other')),isFalse);
    expect(NaviGatt.hasControl([BleService(NaviGatt.service,[])]),isFalse);
    expect(NaviGatt.hasControl([BleService(NaviGatt.service,[BleCharacteristic(NaviGatt.control,[],[])])]),isTrue);
  });
  test('three-part firmware and legacy build numbers', () {
    expect(firmwareVersion(1, 1, 0, 0), '1.1.0');
    expect(firmwareVersion(1, 0, 9, 18), '1.0.9+18');
    final state = parseStateDatagram(
      'S3 1.1.0 0 0 0 0 0 0 0 0 0 100 55 1 0 ab END'.codeUnits,
    );
    expect(state!['version'], '1.1.0');
  });
  test('BLE policy is remembered and both off commands disconnect', () async {
    final server = await _DebugServer.start();
    server.version = '1.1.4';
    final d = Desk(client:BleLink(transport:server));
    addTearDown(d.dispose);
    server.prefix = 'B 1 E 0 L ';
    await d.request('connect','BLE');
    expect(d.state['ble_auto'],1);
    await d.request('radio','off');
    expect(d.online,false);
    await d.request('connect','BLE');
    server.prefix = 'R 1 B 0 E 0 L ';
    await d.request('radio','disable');
    expect(d.online,false);
    await d.request('connect','BLE');
    expect(d.state['ble_auto'],0);
    expect(d.state['resume_wait'],true);
    server.prefix = 'B 1 E 0 L ';
    await d.request('radio','auto');
    expect(d.online,true);
    expect(d.state['ble_auto'],1);
    expect(server.commands, ['status','radio off','status','radio disable','status','radio auto']);
  });
  test('BLE transmits both thresholds in one 20 byte command', () async {
    final server = await _DebugServer.start();
    server.prefix = 'T 4000 R 0 B 1 E 0 L ';
    final link = BleLink(transport:server);
    final state = (await link.call('levels','0300004000010',(_){}))['state'];
    expect(state['start_mv'],4000);
    expect(server.commands.single,'levels 0300004000010');
    expect(server.commands.single.length,20);
    await expectLater(link.call('levels','0300003000010',(_){}),throwsFormatException);
    expect(server.commands.length,1);
  });
  test('place LED status and commands over BLE', () async {
    final server = await _DebugServer.start();
    addTearDown(server.close);
    server.prefix = 'L 36001 90 1 0 D 0 P 1 V 7200 1000 1000 4 M 0 0 50 0 ';
    final link = BleLink(transport:server);
    final state = (await link.call('connect', 'BLE', (_) {}))['state'];
    expect(state['led_ticks'], 36001);
    expect(state['led_brightness'], 90);
    expect(state['led_on'], 1);
    expect(state['led_error'], 0);
    expect(state['guard'], 4);
    for (final arg in ['0,0', '36001,100', 'test', 'off']) {
      await link.call('led', arg, (_) {});
      expect(server.commands.last, 'led $arg');
    }
    for (final arg in ['0,101', '36002,0', 'test start']) {
      await expectLater(link.call('led', arg, (_) {}), throwsException);
    }
  });
  test('wireless admin capability and KEY mode', () async {
    final server = await _DebugServer.start();
    addTearDown(server.close);
    server.prefix = 'D 1 P 1 V 7200 1000 1000 4 M 0 0 50 0 ';
    final link =
        BleLink(transport:server);
    final connection = await link.call('connect', 'BLE', (_) {});
    expect(connection['state']['debug'], isTrue);
    await expectLater(link.call('pair','123456',(_){}),throwsException);
    await expectLater(link.call('radio','off',(_){}),throwsException);
    await link.call('volts','40001',(_){});
    expect(server.commands.last,'volts 40001');
  });
  test('Zephyr CBOR containers', () {
    expect(Cbor.decode(_hex('bf66696d616765739fbf64736c6f7400ffffff')), {
      'images': [
        {'slot': 0}
      ]
    });
    expect(() => Cbor.decode(_hex('bf6161')), throwsFormatException);
  });
  test('CBOR uses deterministic maps and decodes MCUmgr responses', () {
    final hash = Uint8List(32);
    final encoded = Cbor.encode({'hash': hash, 'confirm': false});
    expect(encoded, _hex('a264686173685820${'00' * 32}67636f6e6669726df4'));
    final decoded = Cbor.decode(
      _hex(
        'a166696d6167657382a664686173685820'
        '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f'
        '64736c6f740066616374697665f56776657273696f6e68312e302e392b3130'
        '68626f6f7461626c65f569636f6e6669726d6564f5a364686173685820'
        '202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f'
        '64736c6f74016776657273696f6e67312e302e392b39',
      ),
    ) as Map;
    final images = decoded['images'] as List;
    expect(images, hasLength(2));
    expect((images.first as Map)['version'], '1.0.9+10');
    expect((images.first as Map)['hash'], isA<Uint8List>());
  });

  test('physical run reports direction independently of stored defaults', () {
    final state = parseStateDatagram(
      'V 7000 2000 2000 5 M 1 0 25 1 S3 1.0.9+13 0 25 13 0 0 7100 -122 -866 0 100 55 1 0 CAFE END'
          .codeUnits,
    );
    expect(state!['dir'], 1);
    expect(state['default_dir'], 0);
    expect(state['preset'], 25);
    expect(state['physical'], 1);
    expect(state['guard'], 5);
    expect(state['limit_mv'], 7000);
    expect(state['elapsed_ms'], 2000);
  });

  test('debug status parser validates all fields and nonce', () {
    final state = parseStateDatagram(
      'S3 1.0.9+11 0 15 13 0 0 7100 -122 -866 0 100 55 1 0 CAFE END'.codeUnits,
    );
    expect(state, isNotNull);
    expect(state!['version'], '1.0.9+11');
    expect(state['rc'], 0);
    expect(state['duty'], 13);
    expect(state['mv'], 7100);
    expect(state['ma'], -122);
    expect(state['shunt'], 100);
    expect(state['ble_error'], 0);
    expect(state['nonce'], 'cafe');
    expect(parseStateDatagram('noise S3 1 END'.codeUnits), isNull);
    expect(
      parseStateDatagram(
        'S3 1.0.9+11 0 0 0 0 0 0 0 0 0 100 55 1 0 not-hex END'.codeUnits,
      ),
      isNull,
    );
  });

  test('signed update passes local hash and ECDSA P-256 verification', () {
    final bytes =
        File('testdata/navi-weact-update-1.0.9+10.bin').readAsBytesSync();
    final image = verifySignedImage(bytes);
    expect(image.version, '1.0.9+10');
    expect(image.size, 777852);
    expect(
      image.hash,
      '76f04f5fadf228112e454632e8d9c9d4a52e1d6491e5784cbef2821ce16fe143',
    );

    final badSignature = Uint8List.fromList(bytes);
    badSignature[badSignature.length - 1] ^= 1;
    expect(
      () => verifySignedImage(badSignature),
      throwsA(predicate((e) => '$e'.contains('签名'))),
    );

    final badPayload = Uint8List.fromList(bytes);
    badPayload[100] ^= 1;
    expect(
      () => verifySignedImage(badPayload),
      throwsA(predicate((e) => '$e'.contains('SHA-256'))),
    );

    final wrongKeyBytes =
        File('testdata/navi-weact-update-1.0.9+10.bin').readAsBytesSync();
    final view = ByteData.sublistView(wrongKeyBytes);
    final header = view.getUint16(8, Endian.little);
    final payload = view.getUint32(12, Endian.little);
    final protected = view.getUint16(10, Endian.little);
    final tlv = header + payload + protected;
    // First TLV is the 32-byte digest; the next is the 32-byte key hash.
    wrongKeyBytes[tlv + 4 + 4 + 32 + 4] ^= 1;
    expect(
      () => verifySignedImage(wrongKeyBytes),
      throwsA(predicate((e) => '$e'.contains('公钥'))),
    );
  });

  test('Android BLE replay uses a fresh challenge, renews and stops', () async {
    final server = await _DebugServer.start();
    server.version = '1.1.3';
    server.prefix = 'D 0 P 1 V 7000 2000 2000 4 M 0 0 25 0 ';
    final link = BleLink(transport:server);
    final d = Desk(client: link);
    addTearDown(server.close);
    addTearDown(d.dispose);
    await d.request('connect', 'BLE');
    expect(d.canReplay, true);
    await d.request('replay');
    expect(d.replaying, true);
    await d.request('keep', '99');
    await d.request('renew');
    await d.request('stop');
    expect(server.commands, ['status', 'status', 'replay cafe', 'renew cafe', 'stop']);
    expect(d.active, false);
    for (final arg in ['', '0', '123456789', 'cafe stop']) {
      await expectLater(link.call('replay', arg, (_) {}), throwsException);
    }
    server.dropReplay = true;
    await d.request('replay');
    expect(server.commands.where((s) => s == 'replay cafe'), hasLength(2));
    expect(server.commands.last, 'stop');
    expect(d.online, false);
  });

  test('BleLink answers GATT debug protocol and challenges start', () async {
    final server = await _DebugServer.start();
    final link = BleLink(transport:server);
    addTearDown(() async {
      link.dispose();
      await server.close();
    });
    expect(await link.call('ports', '', (_) {}), {'ports': <String>[]});
    final connected = await link.call('connect', 'BLE', (_) {});
    expect(connected['legacy'], false);
    final initial = connected['state'] as Map;
    expect(initial['version'], '1.0.9+11');
    expect(initial['ble'], 1);

    final started = await link.call('start', '15', (_) {});
    expect((started['state'] as Map)['duty'], 13);
    expect(server.commands, ['status', 'status', 'start 15,cafe']);

    await link.call('close', '', (_) {});
    expect(server.commands.last, 'stop');
    await expectLater(
      link.call('pair', '12345678', (_) {}),
      throwsException,
    );
  });

  test('Mcumgr client uploads, schedules trial boot, and confirms', () async {
    final digest = Uint8List.fromList(List.generate(32, (i) => 0xa0 + i));
    final imageBytes = Uint8List.fromList(
      List.generate(1800, (i) => (i * 37) & 0xff),
    );
    final image = VerifiedImage(
      bytes: imageBytes,
      digest: digest,
      version: '1.0.9+11',
    );
    final server = await _FakeSmpServer.start(bufSize: 512);
    addTearDown(server.close);
    final client = McumgrClient(
      server.exchange,
      timeout: const Duration(seconds: 3),
    );
    final progress = <int>[];
    final message = await client.trial(image, progress.add);
    expect(message, contains('Reboot requested'));
    expect(server.received, imageBytes);
    expect(server.resetRequested, true);
    expect(server.slot1Pending, true);
    expect(server.frameLengths, isNotEmpty);
    expect(server.frameLengths.every((n) => n <= 512), true);
    expect(progress.first, greaterThan(0));
    expect(progress.last, 100);
    expect(progress, orderedEquals([...progress]..sort()));

    final confirmServer = await _FakeSmpServer.start(
      bufSize: 1024,
      activeDigest: digest,
      activeConfirmed: false,
    );
    addTearDown(confirmServer.close);
    final confirmClient = McumgrClient(
      confirmServer.exchange,
      timeout: const Duration(seconds: 3),
    );
    expect(await confirmClient.confirm(image), 'Confirmed.');
    expect(confirmServer.activeConfirmed, true);
  });
}

class _DebugServer extends NaviGatt {
  final commands = <String>[];
  String prefix = '', version = '1.0.9+11';
  bool dropReplay = false;
  static Future<_DebugServer> start() async => _DebugServer();
  @override
  Future<void> open() async {}
  @override
  Future<void> close() async {}
  @override
  Future<Uint8List> command(String value) async {
    commands.add(value);
    if(dropReplay && value.startsWith('replay ')) throw TimeoutException('dropped');
    final target = ['replay','renew','start'].contains(value.split(' ').first) ? 15 : 0;
    return Uint8List.fromList(('${prefix}S3 $version 0 $target 13 0 0 7100 -122 -866 0 100 55 1 0 cafe END').codeUnits);
  }
}

class _FakeSmpServer {
  _FakeSmpServer._(
    this.socket,
    this.bufSize, {
    required this.activeDigest,
    required this.activeConfirmed,
  });

  final RawDatagramSocket socket;
  StreamSubscription<RawSocketEvent>? _subscription;
  final int bufSize;
  Uint8List activeDigest;
  bool activeConfirmed;
  bool slot1Present = false;
  bool slot1Pending = false;
  Uint8List? slot1Digest;
  final received = <int>[];
  final frameLengths = <int>[];
  bool resetRequested = false;

  Future<Uint8List> exchange(Uint8List data,Duration timeout) async {
    final client=await RawDatagramSocket.bind(InternetAddress.loopbackIPv4,0);
    final received=BytesBuilder();
    try {
      client.send(data,InternetAddress.loopbackIPv4,socket.port);
      await for(final event in client.timeout(timeout)) {
        if(event!=RawSocketEvent.read) continue;
        final part=client.receive();
        if(part==null) continue;
        received.add(part.data);
        final bytes=received.toBytes();
        if(bytes.length>=8 && bytes.length>=8+(bytes[2]<<8)+bytes[3]) return bytes;
      }
      throw StateError('closed');
    } finally { client.close(); }
  }

  static Future<_FakeSmpServer> start({
    required int bufSize,
    List<int>? activeDigest,
    bool activeConfirmed = true,
  }) async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final server = _FakeSmpServer._(
      socket,
      bufSize,
      activeDigest: Uint8List.fromList(
        activeDigest ?? List.generate(32, (i) => i + 1),
      ),
      activeConfirmed: activeConfirmed,
    );
    server._subscription = socket.listen(server._handle);
    return server;
  }

  Map<String, dynamic> _states() => {
        'images': [
          {
            'slot': 0,
            'version': '1.0.9+10',
            'hash': activeDigest,
            'bootable': true,
            'confirmed': activeConfirmed,
            'active': true,
          },
          if (slot1Present)
            {
              'slot': 1,
              'version': '1.0.9+11',
              'hash': slot1Digest ?? Uint8List(32),
              'bootable': true,
              if (slot1Pending) 'pending': true,
            },
        ],
      };

  void _handle(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    while (true) {
      final datagram = socket.receive();
      if (datagram == null) break;
      frameLengths.add(datagram.data.length);
      final request = datagram.data;
      final op = request[0] & 7;
      if (frameLengths.length == 1) {
        expect(request, _hex('0800000100000006a0'));
      }
      final group = request[4] * 256 + request[5];
      final sequence = request[6];
      final command = request[7];
      final decoded = Cbor.decode(
        Uint8List.sublistView(request, 8),
      ) as Map;
      final body = <String, dynamic>{
        for (final entry in decoded.entries) entry.key as String: entry.value,
      };
      Map<String, dynamic> response;
      if (group == 0 && command == 6) {
        response = {'buf_size': bufSize, 'buf_count': 8};
      } else if (group == 0 && command == 5) {
        resetRequested = true;
        response = {};
      } else if (group == 1 && command == 0 && op == 0) {
        response = _states();
      } else if (group == 1 && command == 0 && op == 2) {
        if (body['confirm'] == true) {
          activeConfirmed = true;
        } else {
          slot1Pending = true;
        }
        response = _states();
      } else if (group == 1 && command == 1 && op == 2) {
        final off = body['off'] as int;
        final chunk = body['data'] as Uint8List;
        expect(off, received.length);
        if (body.containsKey('len')) {
          expect(body['image'], 0);
          expect(body['len'], 1800);
          expect(body['sha'], isA<Uint8List>());
          expect(
              body['sha'],
              _hex(
                  '000b9676cbeea821ae9be758c441e5d6ed818af855a00897243a24b057c813f2'));
          slot1Digest = Uint8List.fromList(List.generate(32, (i) => 0xa0 + i));
        }
        received.addAll(chunk);
        response = {'off': received.length};
        if (received.length == 1800) {
          slot1Present = true;
          response['match'] = true;
        }
      } else {
        response = {'rc': 2};
      }
      _send(
        datagram.address,
        datagram.port,
        op + 1,
        group,
        sequence,
        command,
        response,
      );
    }
  }

  void _send(
    InternetAddress address,
    int port,
    int responseOp,
    int group,
    int sequence,
    int command,
    Map<String, dynamic> body,
  ) {
    final encoded = Cbor.encode(body);
    final frame = Uint8List(8 + encoded.length);
    final view = ByteData.sublistView(frame);
    frame[0] = 8 | responseOp;
    view.setUint16(2, encoded.length, Endian.big);
    frame[5] = group;
    frame[6] = sequence;
    frame[7] = command;
    frame.setRange(8, frame.length, encoded);
    socket.send(frame, address, port);
  }

  Future<void> close() async {
    await _subscription?.cancel();
    socket.close();
  }
}
