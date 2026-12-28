import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

String firmwareVersion(int major, int minor, int revision, int build) {
  final base = '$major.$minor.$revision';
  return build == 0 ? base : '$base+$build';
}

/// A signed Espressif MCUboot update image that passed local verification.
class VerifiedImage {
  const VerifiedImage({
    required this.bytes,
    required this.digest,
    required this.version,
  });

  final Uint8List bytes;
  final Uint8List digest;
  final String version;

  int get size => bytes.length;
  String get hash => _hex(digest);
}

/// Verify the same fields as the desktop bridge before writing an update.
///
/// The digest, key hash, and ECDSA P-256 signature are checked locally. The
/// running MCUboot still performs its own verification before a trial boot.
VerifiedImage verifySignedImage(Uint8List bytes) {
  if (bytes.length <= 128 || bytes.length >= 0x17f000) {
    throw const FormatException('请选择 WeAct 签名升级 BIN，不要选择整片首装镜像');
  }
  final view = ByteData.sublistView(bytes);
  final header = view.getUint16(8, Endian.little);
  final protected = view.getUint16(10, Endian.little);
  final payloadSize = view.getUint32(12, Endian.little);
  final signedEnd = header + payloadSize + protected;
  if (header != 32 ||
      view.getUint32(32, Endian.little) != 0xace637d3 ||
      signedEnd + 4 > bytes.length) {
    throw const FormatException('Espressif MCUboot 镜像元数据无效');
  }
  if (!_contains(bytes, signedEnd, _board)) {
    throw const FormatException('镜像板型不是 WeAct ESP32-S3-B');
  }
  final tlvTotal = view.getUint16(signedEnd + 2, Endian.little);
  if (view.getUint16(signedEnd, Endian.little) != 0x6907 ||
      signedEnd + tlvTotal != bytes.length) {
    throw const FormatException('WeAct 镜像大小或 TLV 区域无效');
  }

  Uint8List? digest;
  Uint8List? keyHash;
  Uint8List? signature;
  var cursor = signedEnd + 4;
  final tlvEnd = signedEnd + tlvTotal;
  while (cursor < tlvEnd) {
    if (tlvEnd - cursor < 4) {
      throw const FormatException('MCUboot TLV 数据不完整');
    }
    final type = view.getUint16(cursor, Endian.little);
    final length = view.getUint16(cursor + 2, Endian.little);
    cursor += 4;
    if (length > tlvEnd - cursor) {
      throw const FormatException('MCUboot TLV 长度越界');
    }
    final value = Uint8List.sublistView(bytes, cursor, cursor + length);
    if (type == 0x10) digest = value;
    if (type == 0x01) keyHash = value;
    if (type == 0x22) signature = value;
    cursor += length;
  }
  final computed = Uint8List.fromList(
    sha256.convert(Uint8List.sublistView(bytes, 0, signedEnd)).bytes,
  );
  if (digest == null || !_equal(digest, computed)) {
    throw const FormatException('镜像 SHA-256 摘要不匹配');
  }
  final expectedKeyHash = sha256.convert(_publicKeyDer).bytes;
  if (keyHash == null || !_equal(keyHash, expectedKeyHash)) {
    throw const FormatException('镜像签名公钥与本机 NAVI 密钥不匹配');
  }
  if (signature == null || !_verifyEcdsaP256(computed, signature)) {
    throw const FormatException('WeAct ECDSA P-256 签名验证失败');
  }
  final major = bytes[20];
  final minor = bytes[21];
  final revision = view.getUint16(22, Endian.little);
  final build = view.getUint32(24, Endian.little);
  return VerifiedImage(
    bytes: bytes,
    digest: computed,
    version: firmwareVersion(major, minor, revision, build),
  );
}

const _board = 'weact_esp32s3_b/esp32s3/procpu';

// SubjectPublicKeyInfo for the NAVI WeAct update signing key.
final Uint8List _publicKeyDer = base64Decode(
  'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE94UoFEWzPwAR9FxTNpLOZTq4vTTt'
  'OfCtyJZidDtRH/8snsUVGqEg//vg0lYa9OAe6x8sMULGIQIswPmCw2kIFQ==',
);

bool _contains(Uint8List haystack, int end, String text) {
  final needle = ascii.encode(text);
  outer:
  for (var i = 0; i <= end - needle.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

final BigInt _p = BigInt.parse(
  'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
  radix: 16,
);
final BigInt _n = BigInt.parse(
  'ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551',
  radix: 16,
);
final BigInt _gx = BigInt.parse(
  '6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296',
  radix: 16,
);
final BigInt _gy = BigInt.parse(
  '4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5',
  radix: 16,
);
final BigInt _qx = BigInt.parse(
  'f785281445b33f0011f45c533692ce653ab8bd34ed39f0adc89662743b511fff',
  radix: 16,
);
final BigInt _qy = BigInt.parse(
  '2c9ec5151aa120fffbe0d2561af4e01eeb1f2c3142c621022cc0f982c3690815',
  radix: 16,
);

bool _verifyEcdsaP256(Uint8List digest, Uint8List signature) {
  bigintFromBytes(Uint8List bytes) {
    var value = BigInt.zero;
    for (final byte in bytes) {
      value = (value << 8) | BigInt.from(byte);
    }
    return value;
  }

  // MCUboot may zero-pad a DER signature to 72 bytes. The sequence length
  // identifies the useful prefix.
  if (signature.length < 8 || signature[0] != 0x30) return false;
  final sequenceLength = signature[1];
  if (sequenceLength + 2 > signature.length || sequenceLength < 6) {
    return false;
  }
  var pos = 2;
  if (signature[pos++] != 0x02) return false;
  final rLength = signature[pos++];
  if (rLength == 0 || pos + rLength >= sequenceLength + 2) return false;
  final r = bigintFromBytes(
    Uint8List.sublistView(signature, pos, pos + rLength),
  );
  pos += rLength;
  if (signature[pos++] != 0x02) return false;
  final sLength = signature[pos++];
  if (sLength == 0 || pos + sLength != sequenceLength + 2) return false;
  final s = bigintFromBytes(
    Uint8List.sublistView(signature, pos, pos + sLength),
  );
  if (r <= BigInt.zero || r >= _n || s <= BigInt.zero || s >= _n) {
    return false;
  }
  final z = bigintFromBytes(digest);
  final w = s.modInverse(_n);
  final u1 = (z * w) % _n;
  final u2 = (r * w) % _n;
  final point = _jacobianAdd(
    _scalarMultiply(_gx, _gy, u1),
    _scalarMultiply(_qx, _qy, u2),
  );
  if (point.z == BigInt.zero) return false;
  final zInverse = point.z.modInverse(_p);
  final zInverse2 = (zInverse * zInverse) % _p;
  final x = (point.x * zInverse2) % _p;
  return x % _n == r;
}

class _JacobianPoint {
  const _JacobianPoint(this.x, this.y, this.z);
  final BigInt x, y, z;
}

final _infinity = _JacobianPoint(BigInt.one, BigInt.one, BigInt.zero);

_JacobianPoint _double(_JacobianPoint p) {
  if (p.z == BigInt.zero || p.y == BigInt.zero) return _infinity;
  final delta = (p.z * p.z) % _p;
  final gamma = (p.y * p.y) % _p;
  final beta = (p.x * gamma) % _p;
  final alpha = (BigInt.from(3) * (p.x - delta) * (p.x + delta)) % _p;
  final beta8 = (BigInt.from(8) * beta) % _p;
  final x = (alpha * alpha - beta8) % _p;
  final y =
      (alpha * ((BigInt.from(4) * beta % _p) - x) -
          BigInt.from(8) * ((gamma * gamma) % _p)) %
      _p;
  final yz = (p.y + p.z) % _p;
  final z = (yz * yz - gamma - delta) % _p;
  return _JacobianPoint(x, y, z);
}

_JacobianPoint _add(_JacobianPoint p, _JacobianPoint q) {
  if (p.z == BigInt.zero) return q;
  if (q.z == BigInt.zero) return p;
  final z1z1 = (p.z * p.z) % _p;
  final z2z2 = (q.z * q.z) % _p;
  final u1 = (p.x * z2z2) % _p;
  final u2 = (q.x * z1z1) % _p;
  final s1 = (p.y * q.z % _p * z2z2) % _p;
  final s2 = (q.y * p.z % _p * z1z1) % _p;
  if (u1 == u2) {
    return s1 == s2 ? _double(p) : _infinity;
  }
  final h = (u2 - u1) % _p;
  final i = (BigInt.from(2) * h);
  final ii = (i * i) % _p;
  final j = (h * ii) % _p;
  final r = (BigInt.from(2) * (s2 - s1)) % _p;
  final v = (u1 * ii) % _p;
  final x = (r * r - j - BigInt.from(2) * v) % _p;
  final y = (r * (v - x) - BigInt.from(2) * s1 * j) % _p;
  final zsum = (p.z + q.z) % _p;
  final z = ((zsum * zsum - z1z1 - z2z2) * h) % _p;
  return _JacobianPoint(x, y, z);
}

_JacobianPoint _scalarMultiply(BigInt x, BigInt y, BigInt scalar) {
  var result = _infinity;
  var addend = _JacobianPoint(x, y, BigInt.one);
  var k = scalar;
  while (k > BigInt.zero) {
    if (k.isOdd) result = _add(result, addend);
    addend = _double(addend);
    k = k >> 1;
  }
  return result;
}

_JacobianPoint _jacobianAdd(_JacobianPoint a, _JacobianPoint b) => _add(a, b);
