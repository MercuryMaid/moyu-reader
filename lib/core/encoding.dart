import 'dart:convert';
import 'dart:typed_data';

import 'gbk_table.g.dart';

/// Encodings this reader can decode without any platform or network help.
enum TextEncoding {
  utf8('UTF-8'),
  gbk('GBK'),
  utf16le('UTF-16 LE'),
  utf16be('UTF-16 BE');

  const TextEncoding(this.label);

  final String label;

  static TextEncoding byName(String? name) => TextEncoding.values.firstWhere(
        (e) => e.name == name,
        orElse: () => TextEncoding.utf8,
      );

  static const List<TextEncoding> manualChoices = [utf8, gbk, utf16le, utf16be];
}

/// Result of sniffing a file's encoding.
class EncodingGuess {
  const EncodingGuess(this.encoding, {this.bom = false, this.note});

  final TextEncoding encoding;

  /// Whether a byte order mark was present (and should be stripped).
  final bool bom;

  /// Human readable hint shown in the reader when the guess may be wrong.
  final String? note;

  @override
  String toString() => '${encoding.label}${bom ? ' (BOM)' : ''}${note != null ? ' - $note' : ''}';
}

const int _sampleLimit = 512 * 1024;

/// Guards against a two-byte code point being cut in half at the sample edge.
const int _sampleTailGuard = 4;

/// Sniff the encoding of [bytes].
///
/// Order matters: BOM first (definitive), then UTF-16 without BOM (zero-byte
/// profile, rather distinctive), then strict UTF-8, then GBK. We never trust a
/// statistical charset detector alone: the caller always offers a manual
/// override in the reader menu.
EncodingGuess detectEncoding(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return const EncodingGuess(TextEncoding.utf8, bom: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return const EncodingGuess(TextEncoding.utf16le, bom: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return const EncodingGuess(TextEncoding.utf16be, bom: true);
  }

  final sample = bytes.length > _sampleLimit
      ? Uint8List.sublistView(bytes, 0, _sampleLimit)
      : bytes;

  final zero = _zeroByteProfile(sample);
  if (zero.ratio > 0.12 && zero.count > 16) {
    // CJK text stored as UTF-16 is roughly one zero byte per character, and
    // the zeros all land on the same parity.
    final littleEndian = zero.oddZeros >= zero.evenZeros;
    return EncodingGuess(
      littleEndian ? TextEncoding.utf16le : TextEncoding.utf16be,
      note: '没有 BOM 的 UTF-16，根据零字节分布推断',
    );
  }

  if (_isStrictUtf8(sample)) {
    return const EncodingGuess(TextEncoding.utf8);
  }

  final gbk = _gbkSanity(sample);
  if (gbk.invalidRatio <= 0.005) {
    return const EncodingGuess(TextEncoding.gbk);
  }

  return const EncodingGuess(
    TextEncoding.gbk,
    note: '有较多字节无法用 GBK 解释，可能是 GB18030 生僻字或 Big5，可在菜单里手动切换编码',
  );
}

class _ZeroProfile {
  const _ZeroProfile(this.count, this.ratio, this.evenZeros, this.oddZeros);
  final int count;
  final double ratio;
  final int evenZeros;
  final int oddZeros;
}

_ZeroProfile _zeroByteProfile(Uint8List b) {
  var count = 0;
  var even = 0;
  var odd = 0;
  for (var i = 0; i < b.length; i++) {
    if (b[i] == 0) {
      count++;
      if (i.isEven) {
        even++;
      } else {
        odd++;
      }
    }
  }
  return _ZeroProfile(count, b.isEmpty ? 0 : count / b.length, even, odd);
}

/// True when the sample decodes as UTF-8 with no replacement characters.
///
/// A file truncated mid-character is the only legitimate source of a single
/// trailing replacement char, so the last few bytes are dropped first.
bool _isStrictUtf8(Uint8List sample) {
  if (sample.isEmpty) return true;
  // Trimming the tail keeps most truncation artifacts away, but a cut through a
  // multi-byte character can still happen (the lead byte survives, the
  // continuation bytes do not). Those artifacts are always at the very end, so
  // only a trailing replacement character is tolerated - anywhere earlier means
  // the bytes really are not UTF-8.
  final usableLength = sample.length > _sampleTailGuard
      ? sample.length - _sampleTailGuard
      : sample.length;
  if (usableLength <= 0) return true;
  final viewed = Uint8List.sublistView(sample, 0, usableLength);
  final decoded = utf8.decode(viewed, allowMalformed: true);
  final firstBad = decoded.indexOf('\uFFFD');
  if (firstBad < 0) return true;
  return firstBad >= decoded.length - 2;
}

class _GbkSanity {
  const _GbkSanity(this.invalidBytes, this.totalBytes);
  final int invalidBytes;
  final int totalBytes;
  double get invalidRatio => totalBytes == 0 ? 0 : invalidBytes / totalBytes;
}

_GbkSanity _gbkSanity(Uint8List b) {
  var invalid = 0;
  var total = 0;
  var i = 0;
  while (i < b.length) {
    final c = b[i];
    total++;
    if (c < 0x80) {
      i++;
      continue;
    }
    if (c >= 0x81 && c <= 0xFE && i + 1 < b.length) {
      final t = b[i + 1];
      if (t >= 0x40 && t <= 0xFE && t != 0x7F) {
        if (_gbkValue(c, t) == 0) invalid += 2;
        i += 2;
        continue;
      }
      if (t >= 0x30 && t <= 0x39 && i + 3 < b.length) {
        // GB18030 four-byte form; the compact table cannot map it.
        invalid += 4;
        i += 4;
        continue;
      }
    }
    invalid++;
    i++;
  }
  return _GbkSanity(invalid, total);
}

// ---------------------------------------------------------------------------
// Decoding
// ---------------------------------------------------------------------------

/// Decode [bytes] using [encoding], replacing undecodable bytes with U+FFFD.
String decodeBytes(
  Uint8List bytes,
  TextEncoding encoding, {
  bool stripBom = true,
  int start = 0,
  int? end,
}) {
  final stop = end ?? bytes.length;
  switch (encoding) {
    case TextEncoding.utf8:
      var from = start;
      if (stripBom &&
          stop - from >= 3 &&
          bytes[from] == 0xEF &&
          bytes[from + 1] == 0xBB &&
          bytes[from + 2] == 0xBF) {
        from += 3;
      }
      return utf8.decode(
        Uint8List.sublistView(bytes, from, stop),
        allowMalformed: true,
      );
    case TextEncoding.gbk:
      return _decodeGbk(bytes, start, stop);
    case TextEncoding.utf16le:
      var from = start;
      if (stripBom && stop - from >= 2 && bytes[from] == 0xFF && bytes[from + 1] == 0xFE) {
        from += 2;
      }
      return _decodeUtf16(bytes, from, stop, littleEndian: true);
    case TextEncoding.utf16be:
      var from = start;
      if (stripBom && stop - from >= 2 && bytes[from] == 0xFE && bytes[from + 1] == 0xFF) {
        from += 2;
      }
      return _decodeUtf16(bytes, from, stop, littleEndian: false);
  }
}

String _decodeUtf16(Uint8List b, int start, int end, {required bool littleEndian}) {
  final count = (end - start) ~/ 2;
  if (count <= 0) return '';
  final codes = Uint16List(count);
  for (var i = 0; i < count; i++) {
    final p = start + i * 2;
    codes[i] = littleEndian
        ? (b[p] | (b[p + 1] << 8))
        : ((b[p] << 8) | b[p + 1]);
  }
  // String.fromCharCodes combines surrogate pairs correctly.
  return String.fromCharCodes(codes);
}

String _decodeGbk(Uint8List b, int start, int end) {
  final out = StringBuffer();
  var bad = 0;
  var i = start;
  while (i < end) {
    final c = b[i];
    if (c < 0x80) {
      out.writeCharCode(c);
      i++;
      continue;
    }
    if (c >= 0x81 && c <= 0xFE && i + 1 < end) {
      final t = b[i + 1];
      if (t >= 0x40 && t <= 0xFE && t != 0x7F) {
        final v = _gbkValue(c, t);
        if (v != 0) {
          out.writeCharCode(v);
        } else {
          out.writeCharCode(0xFFFD);
          bad++;
        }
        i += 2;
        continue;
      }
      if (t >= 0x30 && t <= 0x39 && i + 3 < end) {
        // GB18030 supplementary plane: not representable with the compact table.
        out.writeCharCode(0xFFFD);
        bad++;
        i += 4;
        continue;
      }
    }
    out.writeCharCode(0xFFFD);
    bad++;
    i++;
  }
  if (bad > 0) {
    // Keep the string as-is; the caller can surface `bad` through diagnostics
    // if it wants. Nothing else to do here.
  }
  return out.toString();
}

/// Number of undecodable bytes in [bytes] for [encoding], used to warn the user.
int countUndecodable(Uint8List bytes, TextEncoding encoding, {int limit = 64 * 1024}) {
  final end = bytes.length > limit ? limit : bytes.length;
  switch (encoding) {
    case TextEncoding.utf8:
      final s = utf8.decode(Uint8List.sublistView(bytes, 0, end), allowMalformed: true);
      var n = 0;
      for (var i = 0; i < s.length; i++) {
        if (s.codeUnitAt(i) == 0xFFFD) n++;
      }
      return n;
    case TextEncoding.gbk:
      return _gbkSanity(Uint8List.sublistView(bytes, 0, end)).invalidBytes;
    case TextEncoding.utf16le:
    case TextEncoding.utf16be:
      return 0;
  }
}

// ---------------------------------------------------------------------------
// GBK table access
// ---------------------------------------------------------------------------

const int _gbkLeads = 126; // 0x81..0xFE
const int _gbkTrails = 190; // 0x40..0xFE minus 0x7F
const int _gbkSlots = _gbkLeads * _gbkTrails; // 23940

Uint16List? _gbkTableCache;

Uint16List get _gbkTable {
  final cached = _gbkTableCache;
  if (cached != null) return cached;
  final raw = base64Decode(kGbkTableB64);
  final table = Uint16List(_gbkSlots);
  for (var i = 0; i < _gbkSlots; i++) {
    // Explicit little-endian read keeps this correct on any host.
    table[i] = raw[i * 2] | (raw[i * 2 + 1] << 8);
  }
  _gbkTableCache = table;
  return table;
}

int _gbkValue(int lead, int trail) {
  final trailIndex = trail < 0x7F ? trail - 0x40 : trail - 0x41;
  if (trailIndex < 0 || trailIndex >= _gbkTrails) return 0;
  final slot = (lead - 0x81) * _gbkTrails + trailIndex;
  if (slot < 0 || slot >= _gbkSlots) return 0;
  return _gbkTable[slot];
}
