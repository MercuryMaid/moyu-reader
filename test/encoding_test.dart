import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/encoding.dart';

Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

/// "第一章 风起\n" in GBK.
final Uint8List gbkSample = _bytes([
  0xB5, 0xDA, // 第
  0xD2, 0xBB, // 一
  0xD5, 0xC2, // 章
  0x20,
  0xB7, 0xE7, // 风
  0xC6, 0xF0, // 起
  0x0A,
]);

void main() {
  group('detectEncoding', () {
    test('UTF-8 with BOM is detected and BOM is stripped on decode', () {
      final bytes = Uint8List.fromList([
        0xEF, 0xBB, 0xBF,
        ...utf8.encode('你好，世界\n'),
      ]);
      final guess = detectEncoding(bytes);
      expect(guess.encoding, TextEncoding.utf8);
      expect(guess.bom, isTrue);
      expect(decodeBytes(bytes, guess.encoding), '你好，世界\n');
    });

    test('plain UTF-8 without BOM', () {
      final bytes = Uint8List.fromList(utf8.encode('第一章 风起\n'));
      final guess = detectEncoding(bytes);
      expect(guess.encoding, TextEncoding.utf8);
      expect(guess.bom, isFalse);
      expect(decodeBytes(bytes, guess.encoding), '第一章 风起\n');
    });

    test('GBK sample is not mistaken for UTF-8', () {
      final guess = detectEncoding(gbkSample);
      expect(guess.encoding, TextEncoding.gbk);
      expect(decodeBytes(gbkSample, TextEncoding.gbk), '第一章 风起\n');
    });

    test('UTF-16LE with BOM', () {
      final text = '第一章 风起';
      final units = text.codeUnits;
      final bytes = BytesBuilder();
      bytes.add([0xFF, 0xFE]);
      for (final unit in units) {
        bytes.add([unit & 0xFF, (unit >> 8) & 0xFF]);
      }
      final data = bytes.toBytes();
      final guess = detectEncoding(data);
      expect(guess.encoding, TextEncoding.utf16le);
      expect(decodeBytes(data, TextEncoding.utf16le), text);
    });

    test('ASCII only defaults to UTF-8', () {
      final bytes = Uint8List.fromList(utf8.encode('hello world\n'));
      expect(detectEncoding(bytes).encoding, TextEncoding.utf8);
    });
  });

  group('GBK decoding', () {
    test('common characters map correctly', () {
      // 你好 = C4E3 BAC3
      expect(decodeBytes(_bytes([0xC4, 0xE3, 0xBA, 0xC3]), TextEncoding.gbk), '你好');
    });

    test('full-width space U+3000 is preserved', () {
      expect(decodeBytes(_bytes([0xA1, 0xA1]), TextEncoding.gbk), '\u3000');
    });

    test('undecodable bytes become replacement characters instead of throwing', () {
      final decoded = decodeBytes(_bytes([0x81, 0x20, 0xFF]), TextEncoding.gbk);
      expect(decoded.contains('\uFFFD'), isTrue);
    });

    test('mixing ASCII and GBK keeps both', () {
      final decoded = decodeBytes(
        _bytes([0x41, 0xB5, 0xDA, 0x42]),
        TextEncoding.gbk,
      );
      expect(decoded, 'A第B');
    });
  });

  test('countUndecodable reports GB18030 four-byte sequences', () {
    // 81 30 81 30 is a GB18030 four-byte form; the compact table cannot map it.
    final bad = countUndecodable(_bytes([0x81, 0x30, 0x81, 0x30]), TextEncoding.gbk);
    expect(bad, greaterThan(0));
  });
}
