import 'dart:convert';
import 'dart:typed_data';

/// Small, deterministic CBOR codec for the subset used by MCUmgr.
///
/// MCUboot's SMP responses only contain maps with text keys, integers,
/// booleans, byte strings, text strings, and arrays. Keeping this local avoids
/// a runtime dependency on a general-purpose reflection package.
class Cbor {
  const Cbor._();

  static Uint8List encode(Object? value) {
    final writer = _CborWriter();
    writer.write(value);
    return writer.takeBytes();
  }

  static Object? decode(List<int> bytes) {
    final reader = _CborReader(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    );
    final value = reader.read();
    if (!reader.atEnd) {
      throw const FormatException('CBOR 数据末尾包含多余字节');
    }
    return value;
  }
}

class _CborWriter {
  final BytesBuilder _out = BytesBuilder(copy: false);

  Uint8List takeBytes() => _out.takeBytes();

  void write(Object? value) {
    if (value == null) {
      _out.addByte(0xf6);
    } else if (value is bool) {
      _out.addByte(value ? 0xf5 : 0xf4);
    } else if (value is int) {
      _writeInteger(value);
    } else if (value is Uint8List) {
      _writeHeader(2, value.length);
      _out.add(value);
    } else if (value is String) {
      final data = utf8.encode(value);
      _writeHeader(3, data.length);
      _out.add(data);
    } else if (value is List) {
      _writeHeader(4, value.length);
      for (final item in value) {
        write(item);
      }
    } else if (value is Map) {
      final entries = value.entries
          .map((entry) => (Cbor.encode(entry.key), entry.value))
          .toList();
      entries.sort((a, b) {
        final length = a.$1.length.compareTo(b.$1.length);
        if (length != 0) return length;
        for (var i = 0; i < a.$1.length; i++) {
          final order = a.$1[i].compareTo(b.$1[i]);
          if (order != 0) return order;
        }
        return 0;
      });
      _writeHeader(5, entries.length);
      for (final entry in entries) {
        _out.add(entry.$1);
        write(entry.$2);
      }
    } else {
      throw FormatException('不支持的 CBOR 类型：${value.runtimeType}');
    }
  }

  void _writeInteger(int value) {
    if (value >= 0) {
      _writeHeader(0, value);
    } else {
      _writeHeader(1, -1 - value);
    }
  }

  void _writeHeader(int major, int value) {
    if (value < 0) throw const FormatException('CBOR 长度不能为负数');
    final prefix = major << 5;
    if (value < 24) {
      _out.addByte(prefix | value);
    } else if (value <= 0xff) {
      _out.addByte(prefix | 24);
      _out.addByte(value);
    } else if (value <= 0xffff) {
      _out.addByte(prefix | 25);
      _out
        ..addByte((value >> 8) & 0xff)
        ..addByte(value & 0xff);
    } else if (value <= 0xffffffff) {
      _out.addByte(prefix | 26);
      _writeUint32(value);
    } else {
      // Dart integers are signed 64-bit on native targets. Masking keeps the
      // encoder well-defined for values up to 2^64-1 on the VM.
      _out.addByte(prefix | 27);
      for (var shift = 56; shift >= 0; shift -= 8) {
        _out.addByte((value >> shift) & 0xff);
      }
    }
  }

  void _writeUint32(int value) {
    _out
      ..addByte((value >> 24) & 0xff)
      ..addByte((value >> 16) & 0xff)
      ..addByte((value >> 8) & 0xff)
      ..addByte(value & 0xff);
  }
}

class _CborReader {
  final Uint8List _bytes;
  int _offset = 0;

  _CborReader(this._bytes);

  bool get atEnd => _offset == _bytes.length;

  Object? read([int depth = 0]) {
    if (depth > 24) throw const FormatException('CBOR 嵌套过深');
    if (_offset >= _bytes.length) {
      throw const FormatException('CBOR 数据不完整');
    }
    final initial = _bytes[_offset++];
    final major = initial >> 5;
    final additional = initial & 0x1f;
    // Zephyr zcbor can emit indefinite-length maps and arrays.
    if (additional == 31 && (major == 4 || major == 5)) {
      final items = <Object?>[];
      final entries = <Object?, Object?>{};
      while (!atEnd && _bytes[_offset] != 0xff) {
        final item = read(depth + 1);
        if (major == 4) {
          items.add(item);
        } else {
          entries[item] = read(depth + 1);
        }
      }
      if (atEnd) throw const FormatException('CBOR 容器未结束');
      _offset++;
      return major == 4 ? items : entries;
    }
    switch (major) {
      case 0:
        return _argument(additional);
      case 1:
        return -1 - _argument(additional);
      case 2:
        final length = _length(additional);
        final value = Uint8List.fromList(
          _bytes.sublist(_offset, _offset + length),
        );
        _offset += length;
        return value;
      case 3:
        final length = _length(additional);
        final value = utf8.decode(
          Uint8List.sublistView(_bytes, _offset, _offset + length),
        );
        _offset += length;
        return value;
      case 4:
        final length = _length(additional);
        return List<Object?>.generate(length, (_) => read(depth + 1));
      case 5:
        final length = _length(additional);
        final value = <Object?, Object?>{};
        for (var i = 0; i < length; i++) {
          value[read(depth + 1)] = read(depth + 1);
        }
        return value;
      case 6:
        _argument(additional);
        return read(depth + 1);
      case 7:
        return _simple(additional);
      default:
        throw const FormatException('无效的 CBOR 类型');
    }
  }

  int _length(int additional) {
    final value = _argument(additional);
    if (value < 0 || value > _bytes.length - _offset) {
      throw const FormatException('CBOR 长度超出数据范围');
    }
    return value;
  }

  int _argument(int additional) {
    if (additional < 24) return additional;
    final count = switch (additional) {
      24 => 1,
      25 => 2,
      26 => 4,
      27 => 8,
      _ => throw const FormatException('CBOR 使用了不支持的长度字段'),
    };
    if (_bytes.length - _offset < count) {
      throw const FormatException('CBOR 数据不完整');
    }
    var value = 0;
    for (var i = 0; i < count; i++) {
      value = (value << 8) | _bytes[_offset++];
    }
    return value;
  }

  Object? _simple(int additional) {
    return switch (additional) {
      20 => false,
      21 => true,
      22 || 23 => null,
      _ => throw FormatException('不支持的 CBOR 简单值：$additional'),
    };
  }
}
