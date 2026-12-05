import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/chapter.dart';
import 'package:moyu_reader/core/encoding.dart';

/// Scans a real file from `samples/` the same way the app does on import.
List<Chapter> scanFile(String path, TextEncoding encoding) {
  final bytes = File(path).readAsBytesSync();
  final scanner = ChapterScanner(encoding: encoding);
  scanner.addBytes(bytes, 0);
  return scanner.finish(bytes.length);
}

void main() {
  test('a real GBK file is detected and split into chapters', () {
    final file = File('samples/示例小说-雾中山-无目录.txt');
    expect(file.existsSync(), isTrue, reason: 'sample file must be present');

    final bytes = file.readAsBytesSync();
    final guess = detectEncoding(bytes);
    expect(guess.encoding, TextEncoding.gbk);
    expect(guess.note, isNull);

    final chapters = scanFile(file.path, guess.encoding);
    expect(chapters.length, 13, reason: '卷首 + 12 章');
    expect(chapters.first.title, '卷首');
    expect(chapters[1].title, '第一章 山雨欲来');
    expect(chapters.last.title, '第十二章 尾声');

    // Every chapter body must be readable Chinese, never mojibake.
    for (final chapter in chapters.skip(1)) {
      final body = decodeBytes(
        bytes.sublist(chapter.byteStart, chapter.byteEnd),
        guess.encoding,
      );
      expect(body.contains('\uFFFD'), isFalse);
      expect(body.trim(), isNotEmpty);
    }
  });

  test('a table-of-contents block does not duplicate chapters', () {
    final file = File('samples/示例小说-雾中山-带目录.txt');
    final bytes = file.readAsBytesSync();
    final guess = detectEncoding(bytes);
    final chapters = scanFile(file.path, guess.encoding);

    expect(chapters.length, 13);
    expect(chapters.where((c) => c.title.startsWith('第一章')).length, 1);
    expect(chapters.where((c) => c.title == '第十二章 尾声').length, 1);
  });

  test('UTF-8 sample decodes with full-width punctuation intact', () {
    final file = File('samples/示例小说-雾中山-UTF8.txt');
    final bytes = file.readAsBytesSync();
    final guess = detectEncoding(bytes);
    expect(guess.encoding, TextEncoding.utf8);

    final chapters = scanFile(file.path, guess.encoding);
    expect(chapters.length, 13);
    final body = decodeBytes(
      bytes.sublist(chapters[1].byteStart, chapters[1].byteEnd),
      TextEncoding.utf8,
    );
    expect(body.contains('“再走半个时辰就到了。”'), isTrue);
    expect(body.contains('　　天还没有亮'), isTrue);
  });
}
