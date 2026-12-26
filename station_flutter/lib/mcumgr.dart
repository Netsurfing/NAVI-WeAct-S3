import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'cbor.dart';
import 'firmware_image.dart';

class SmpException implements Exception {
  const SmpException(this.message, {this.group, this.rc});
  final String message;
  final int? group;
  final int? rc;

  @override
  String toString() => message;
}

class ImageSlotState {
  const ImageSlotState({
    required this.slot,
    required this.version,
    required this.hash,
    required this.bootable,
    required this.pending,
    required this.confirmed,
    required this.active,
    required this.permanent,
  });

  final int slot;
  final String version;
  final Uint8List? hash;
  final bool bootable;
  final bool pending;
  final bool confirmed;
  final bool active;
  final bool permanent;
}

class ImageStates {
  const ImageStates(this.images);
  final List<ImageSlotState> images;

  ImageSlotState? get active {
    for (final image in images) {
      if (image.active && image.slot == 0) return image;
    }
    return null;
  }

  bool hasHash(int slot, List<int> digest, {bool? pending}) {
    for (final image in images) {
      final hash = image.hash;
      if (image.slot == slot &&
          hash != null &&
          _bytesEqual(hash, digest) &&
          (pending == null || image.pending == pending)) {
        return true;
      }
    }
    return false;
  }
}

class McumgrClient {
  McumgrClient(
    this.host, {
    this.port = 1337,
    this.timeout = const Duration(seconds: 10),
    this.mtu = 1024,
  });

  final InternetAddress host;
  final int port;
  final Duration timeout;
  final int mtu;
  int _sequence = 255;
  int _maxPayload = 996;

  int get maxPayload => _maxPayload;

  Future<void> initialize() async {
    try {
      final response = await _request(
        op: _read,
        group: _osGroup,
        command: 6,
        body: const <String, Object?>{},
        timeout: const Duration(seconds: 3),
      );
      final bufferSize = response['buf_size'];
      if (bufferSize is int && bufferSize > 0) {
        _maxPayload = math.min(mtu - 28, bufferSize);
      }
    } on TimeoutException {
      // Parameters are an optimization. Older MCUmgr servers can still use
      // the conservative IPv4/UDP payload cap.
    } on SmpException {
      // Treat an unsupported parameter command the same way as smpclient.
    }
  }

  Future<ImageStates> readStates() async {
    final response = await _request(
      op: _read,
      group: _imageGroup,
      command: _imageStateCommand,
      body: const <String, Object?>{},
    );
    return _parseStates(response);
  }

  Future<String> status() async {
    await initialize();
    final states = await readStates();
    final active = states.active;
    if (active == null) {
      throw const SmpException('设备没有活动的启动槽');
    }
    final hash = active.hash == null ? '' : _hex(active.hash!);
    return 'Active ${active.version}, confirmed='
        '${active.confirmed ? 'True' : 'False'}, hash=$hash';
  }

  Future<String> trial(VerifiedImage image, void Function(int) progress) async {
    await initialize();
    var states = await readStates();
    final active = states.active;
    if (active == null) {
      throw const SmpException('设备没有活动的启动槽');
    }
    if (_hashEquals(active.hash, image.digest)) {
      return 'Already running the selected image.';
    }
    if (!active.confirmed || states.images.any((image) => image.pending)) {
      throw const SmpException('请先确认或回退上一次试运行，再发起新的升级');
    }

    var offset = 0;
    var first = true;
    while (offset < image.bytes.length) {
      final packet = _uploadPacket(image, offset, first: first);
      final response = first
          ? await _requestBytes(packet, timeout: const Duration(seconds: 60))
          : await _requestBytes(packet);
      final next = response['off'];
      if (next is! int || next <= offset || next > image.bytes.length) {
        throw SmpException('固件上传返回了无效偏移：$next');
      }
      if (response['match'] == false) {
        throw const SmpException('设备报告固件 SHA-256 不匹配');
      }
      offset = next;
      first = false;
      progress(offset * 100 ~/ image.bytes.length);
    }

    states = await readStates();
    if (!states.hasHash(1, image.digest)) {
      throw const SmpException('备用槽哈希不匹配，已取消重启');
    }
    states = await writeState(hash: image.digest, confirm: false);
    if (!states.hasHash(1, image.digest, pending: true)) {
      throw const SmpException('设备没有安排试运行启动');
    }
    await reset();
    return '\nReboot requested. Reconnect, check status, then confirm after testing.';
  }

  Future<String> confirm(VerifiedImage image) async {
    await initialize();
    var states = await readStates();
    final active = states.active;
    if (active == null) {
      throw const SmpException('设备没有活动的启动槽');
    }
    if (!_hashEquals(active.hash, image.digest)) {
      throw const SmpException('当前运行固件与所选镜像不一致，无法确认');
    }
    if (!active.confirmed) {
      states = await writeState(confirm: true);
      final confirmed = states.active;
      if (confirmed == null ||
          !confirmed.confirmed ||
          !_hashEquals(confirmed.hash, image.digest)) {
        throw const SmpException('设备没有确认所选版本');
      }
    }
    return 'Confirmed.';
  }

  Future<ImageStates> writeState({
    Uint8List? hash,
    required bool confirm,
  }) async {
    final body = <String, Object?>{'confirm': confirm};
    if (hash != null) body['hash'] = hash;
    final response = await _request(
      op: _write,
      group: _imageGroup,
      command: _imageStateCommand,
      body: body,
    );
    return _parseStates(response);
  }

  Future<void> reset() async {
    await _request(
      op: _write,
      group: _osGroup,
      command: 5,
      body: const <String, Object?>{},
    );
  }

  _UploadPacket _uploadPacket(
    VerifiedImage image,
    int offset, {
    required bool first,
  }) {
    final empty = <String, Object?>{
      'off': offset,
      'data': Uint8List(0),
      if (first) 'image': 0,
      if (first) 'len': image.bytes.length,
      if (first) 'sha': Uint8List.fromList(sha256.convert(image.bytes).bytes),
    };
    final emptyLength = Cbor.encode(empty).length;
    final available = _maxPayload - _smpHeaderLength - emptyLength;
    if (available <= 0) {
      throw SmpException('MCUmgr 缓冲区过小：$_maxPayload');
    }
    var dataSize = available - _cborIntegerSize(available);
    final remaining = image.bytes.length - offset;
    if (dataSize > remaining) dataSize = remaining;
    if (dataSize <= 0) {
      throw SmpException('MCUmgr 无法容纳更多数据：$_maxPayload');
    }
    final data = Uint8List.sublistView(image.bytes, offset, offset + dataSize);
    final body = <String, Object?>{...empty, 'data': data};
    final encoded = Cbor.encode(body);
    if (encoded.length != emptyLength + dataSize + _cborIntegerSize(dataSize) ||
        encoded.length > _maxPayload - _smpHeaderLength) {
      throw StateError('MCUmgr 分块长度计算错误');
    }
    final sequence = _nextSequence();
    return _UploadPacket(
      _frame(_write, _imageGroup, _imageUploadCommand, sequence, encoded),
    );
  }

  Future<Map<String, dynamic>> _request({
    required int op,
    required int group,
    required int command,
    required Map<String, Object?> body,
    Duration? timeout,
  }) {
    final sequence = _nextSequence();
    final encoded = Cbor.encode(body);
    final frame = _frame(op, group, command, sequence, encoded);
    return _exchange(frame, timeout: timeout);
  }

  Future<Map<String, dynamic>> _requestBytes(
    _UploadPacket packet, {
    Duration? timeout,
  }) => _exchange(packet.frame, timeout: timeout);

  Future<Map<String, dynamic>> _exchange(
    Uint8List frame, {
    Duration? timeout,
  }) async {
    final deadline = timeout ?? this.timeout;
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final response = Completer<Uint8List>();
    final received = BytesBuilder(copy: false);
    late final StreamSubscription<RawSocketEvent> subscription;
    subscription = socket.listen((event) {
      if (event != RawSocketEvent.read || response.isCompleted) return;
      while (true) {
        final datagram = socket.receive();
        if (datagram == null) break;
        if (datagram.address != host || datagram.port != port) continue;
        received.add(datagram.data);
        final bytes = received.toBytes();
        if (bytes.length < _smpHeaderLength) {
          // Keep accumulating. BytesBuilder cannot be reset from toBytes(),
          // so a second small datagram is rebuilt below when needed.
          continue;
        }
        final total = _smpHeaderLength + ((bytes[2] << 8) | bytes[3]);
        if (bytes.length >= total) {
          if (!response.isCompleted) {
            response.complete(Uint8List.sublistView(bytes, 0, total));
          }
          return;
        }
      }
    });
    try {
      final sent = socket.send(frame, host, port);
      if (sent != frame.length) {
        throw const SmpException('无法发送 MCUmgr UDP 数据包');
      }
      final packet = await response.future.timeout(deadline);
      final responseSequence = packet[6];
      final expectedSequence = frame[6];
      if (responseSequence != expectedSequence) {
        throw SmpException(
          'MCUmgr 响应序号错误：$responseSequence，应为 $expectedSequence',
        );
      }
      final responseOp = packet[0] & 0x07;
      final requestOp = frame[0] & 0x07;
      if (responseOp != requestOp + 1 ||
          packet[4] != frame[4] ||
          packet[5] != frame[5] ||
          packet[7] != frame[7]) {
        throw const SmpException('MCUmgr 响应头与请求不匹配');
      }
      final decoded = Cbor.decode(
        Uint8List.sublistView(packet, _smpHeaderLength),
      );
      if (decoded is! Map) {
        throw const SmpException('MCUmgr 响应不是 CBOR 映射');
      }
      final map = <String, dynamic>{};
      for (final entry in decoded.entries) {
        if (entry.key is! String) {
          throw const SmpException('MCUmgr 响应包含未知键');
        }
        map[entry.key as String] = entry.value;
      }
      final error = map['err'];
      if (error is Map) {
        final rc = error['rc'];
        final group = error['group'];
        throw SmpException(
          'MCUmgr 拒绝请求（group=$group，rc=$rc）',
          group: group is int ? group : null,
          rc: rc is int ? rc : null,
        );
      }
      if (map['rc'] is int) {
        final rc = map['rc'] as int;
        if (rc != 0) {
          throw SmpException('MCUmgr 拒绝请求（rc=$rc）', rc: rc);
        }
      }
      return map;
    } on TimeoutException {
      throw TimeoutException('等待 MCUmgr 响应超时', deadline);
    } finally {
      await subscription.cancel();
      socket.close();
    }
  }

  int _nextSequence() {
    _sequence = _sequence >= 254 ? 0 : _sequence + 1;
    return _sequence;
  }
}

class _UploadPacket {
  const _UploadPacket(this.frame);
  final Uint8List frame;
}

const _smpHeaderLength = 8;
const _read = 0;
const _write = 2;
const _osGroup = 0;
const _imageGroup = 1;
const _imageStateCommand = 0;
const _imageUploadCommand = 1;

Uint8List _frame(int op, int group, int command, int sequence, Uint8List body) {
  if (body.length > 0xffff) {
    throw const SmpException('SMP 请求超过长度上限');
  }
  final output = Uint8List(_smpHeaderLength + body.length);
  final view = ByteData.sublistView(output);
  output[0] = (1 << 3) | op;
  output[1] = 0;
  view.setUint16(2, body.length, Endian.big);
  view.setUint16(4, group, Endian.big);
  output[6] = sequence;
  output[7] = command;
  output.setRange(_smpHeaderLength, output.length, body);
  return output;
}

ImageStates _parseStates(Map<String, dynamic> response) {
  final raw = response['images'];
  if (raw is! List) {
    throw const SmpException('MCUmgr 响应缺少镜像列表');
  }
  final images = <ImageSlotState>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final slot = item['slot'];
    final version = item['version'];
    if (slot is! int || version is! String) {
      throw const SmpException('MCUmgr 镜像状态格式无效');
    }
    final rawHash = item['hash'];
    Uint8List? hash;
    if (rawHash is Uint8List) {
      hash = rawHash;
    } else if (rawHash is List) {
      hash = Uint8List.fromList(rawHash.cast<int>());
    }
    images.add(
      ImageSlotState(
        slot: slot,
        version: version,
        hash: hash,
        bootable: item['bootable'] == true,
        pending: item['pending'] == true,
        confirmed: item['confirmed'] == true,
        active: item['active'] == true,
        permanent: item['permanent'] == true,
      ),
    );
  }
  return ImageStates(images);
}

int _cborIntegerSize(int value) => value < 24
    ? 0
    : value <= 0xff
    ? 1
    : value <= 0xffff
    ? 2
    : 4;

bool _hashEquals(List<int>? a, List<int> b) => a != null && _bytesEqual(a, b);

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
