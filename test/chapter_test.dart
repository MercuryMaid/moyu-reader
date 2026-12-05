import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/chapter.dart';
import 'package:moyu_reader/core/encoding.dart';

List<Chapter> scan(String text, {int chunk = 1024}) {
  final bytes = Uint8List.fromList(utf8.encode(text));
  final scanner = ChapterScanner(encoding: TextEncoding.utf8);
  var offset = 0;
  while (offset < bytes.length) {
    final end = (offset + chunk).clamp(0, bytes.length);
    scanner.addBytes(Uint8List.sublistView(bytes, offset, end), offset);
    offset = end;
  }
  return scanner.finish(bytes.length);
}

String bodyOf(String text, Chapter chapter, {int chunk = 1024}) {
  final bytes = utf8.encode(text);
  return utf8.decode(bytes.sublist(chapter.byteStart, chapter.byteEnd));
}

void main() {
  group('ChapterScanner', () {
    test('splits on Chinese chapter headings and keeps the bodies', () {
      const text = '《测试书》\n作者：张三\n\n'
          '第一章 风起\n　　正文一。\n　　第二段。\n\n'
          '第二章 云涌\n　　正文二。\n'
          '第3章 雨落\n正文三。\n'
          '番外\n番外内容。\n';

      final chapters = scan(text);
      expect(chapters.map((c) => c.title).toList(), [
        '卷首',
        '第一章 风起',
        '第二章 云涌',
        '第3章 雨落',
        '番外',
      ]);
      expect(bodyOf(text, chapters[1]), '　　正文一。\n　　第二段。\n\n');
      expect(bodyOf(text, chapters[2]), '　　正文二。\n');
      expect(bodyOf(text, chapters[4]), '番外内容。\n');
    });

    test('drops table-of-contents style consecutive headings', () {
      const text = '第一章 甲\n第二章 乙\n第三章 丙\n\n'
          '第一章 甲\n　　真正的第一章正文。\n'
          '第二章 乙\n　　真正的第二章正文。\n';
      final chapters = scan(text);
      final titles = chapters.map((c) => c.title).toList();
      expect(titles.where((t) => t == '第一章 甲').length, 1);
      expect(titles.where((t) => t == '第二章 乙').length, 1);
      expect(titles, isNot(contains('第三章 丙')));
    });

    test('falls back to a single chapter when nothing matches', () {
      const text = '这是一段没有章节标题的文本。\n第二行。\n';
      final chapters = scan(text);
      expect(chapters.length, 1);
      expect(chapters.single.title, '正文');
      expect(chapters.single.byteStart, 0);
      expect(chapters.single.byteEnd, utf8.encode(text).length);
    });

    test('handles CRLF line endings', () {
      const text = '第一章 风起\r\n　　正文一。\r\n第二章 云涌\r\n　　正文二。\r\n';
      final chapters = scan(text);
      expect(chapters.map((c) => c.title).toList(), ['第一章 风起', '第二章 云涌']);
      // The \r is part of the previous body and must not break offsets.
      expect(
        chapters.first.byteEnd,
        utf8.encode(text.substring(0, text.indexOf('第二章'))).length,
      );
    });

    test('works when chunks split headings in half', () {
      final text = '第一章 风起\n${'正文内容。' * 200}\n第二章 云涌\n${'内容。' * 50}\n';
      final single = scan(text, chunk: utf8.encode(text).length);
      final split = scan(text, chunk: 7);
      expect(split.map((c) => c.title).toList(), single.map((c) => c.title).toList());
      for (var i = 0; i < single.length; i++) {
        expect(split[i].byteStart, single[i].byteStart);
        expect(split[i].byteEnd, single[i].byteEnd);
      }
    });

    test('a final line without a trailing newline is still scanned', () {
      const text = '第一章 甲\n内容甲。\n第二章 乙\n结尾内容。';
      final chapters = scan(text);
      expect(chapters.map((c) => c.title).toList(), ['第一章 甲', '第二章 乙']);
      expect(chapters.last.byteEnd, utf8.encode(text).length);
    });

    test('prose that starts with a section keyword is not a heading', () {
      const text = '第一章 甲\n番外内容很精彩，主角终于回来了。\n前记也一样，都是正文。\n';
      final chapters = scan(text);
      expect(chapters.map((c) => c.title).toList(), ['第一章 甲']);
    });

    test('indented prose is never treated as a heading', () {
      const text = '第一章 甲\n　　第一章在这里只是一句话的开头，不是标题。\n';
      final chapters = scan(text);
      expect(chapters.map((c) => c.title).toList(), ['第一章 甲']);
      expect(bodyOf(text, chapters.single), '　　第一章在这里只是一句话的开头，不是标题。\n');
    });
  });

  test('GBK chapter titles are recognised through the byte scanner', () {
    // "第一章 风起\n正文\n" in GBK
    final bytes = Uint8List.fromList([
      0xB5, 0xDA, 0xD2, 0xBB, 0xD5, 0xC2, 0x20, 0xB7, 0xE7, 0xC6, 0xF0, 0x0A,
      0xD5, 0xFD, 0xCE, 0xC4, 0x0A,
    ]);
    final scanner = ChapterScanner(encoding: TextEncoding.gbk);
    scanner.addBytes(bytes, 0);
    final chapters = scanner.finish(bytes.length);
    expect(chapters.single.title, '第一章 风起');
    expect(chapters.single.byteStart, 12);
    expect(chapters.single.byteEnd, bytes.length);
  });
}
