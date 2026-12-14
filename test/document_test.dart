import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/chapter.dart';
import 'package:moyu_reader/core/document.dart';
import 'package:moyu_reader/core/encoding.dart';
import 'package:moyu_reader/core/library.dart';
import 'package:moyu_reader/core/text_store.dart';
import 'package:moyu_reader/core/models.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('doc_reader');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('large single line preserves Unicode and matches across boundaries',
      () async {
    final file = File('${dir.path}/big.txt');
    final text = '江' * 6143 + '🌿目标' + '雨' * 20000;
    await file.writeAsString(text);
    final doc = await Document.open(file.path, TextEncoding.utf8, [
      Chapter(index: 0, title: '正文', byteStart: 0, byteEnd: await file.length())
    ]);
    expect(doc.sections.length, greaterThan(3));
    expect(
        (await Future.wait(
                [for (var i = 0; i < doc.sections.length; i++) doc.read(i)]))
            .join(),
        text);
    final hit = await doc.search('江🌿目标').single;
    expect(hit.offset, 6142);
    expect((await doc.atByte(await doc.byteAt(hit), '')).offset, 6142);
  });
  test(
      'same prefix and size do not cause a false duplicate, backup restores shelf',
      () async {
    final lib = Library(root: dir.path);
    await lib.load();
    final common = 'a' * 65536;
    for (final c in ['1', '2']) {
      final file = File('${dir.path}/$c.txt');
      await file.writeAsString(common + c);
      await lib.importFile(file.path);
    }
    expect(lib.books.length, 2);
    lib.books.first.marks.add(const ReadingMark(0, 12, 'abc'));
    lib.settings.scroll = true;
    lib.flush();
    lib.books.first.charOffset = 42;
    lib.flush();
    await File('${dir.path}/library.json').writeAsString('{');
    final copy = Library(root: dir.path);
    await copy.load();
    expect(copy.books.length, 2);
    expect(copy.settings.scroll, isTrue);
    expect(copy.books.first.marks.single.offset, 12);
  });

  test('streaming scan of long lines finds later chapters', () async {
    final file = File('${dir.path}/huge.txt');
    await file.writeAsString('第一章 开始\n${'水' * 500000}\n第二章 结束\n最后一行。');
    final reader = BookFile(file.path);
    final chapters = await reader.scanChapters(encoding: TextEncoding.utf8);
    expect(chapters.length, 2);
    expect(chapters.last.title, '第二章 结束');
    await reader.close();
  });
  test('encoding switch remaps progress and bookmarks', () async {
    final file = File('${dir.path}/book.txt');
    await file.writeAsString(
        'Chapter 1\n12345678901234567890\nChapter 2\nabcdefghijk');
    final library = Library(root: dir.path);
    await library.load();
    final book = (await library.importFile(file.path)).book;
    book.chapterIndex = 1;
    book.charOffset = 5;
    book.marks.add(const ReadingMark(0, 11, 'mark'));
    final old = await Document.open(
        book.path, book.encoding, await library.chapters(book));
    await library.changeEncoding(book, old, TextEncoding.gbk);
    expect(book.chapterIndex, 1);
    expect(book.charOffset, 5);
    expect(book.marks.single.offset, 11);
  });
  test('UTF16 line detector handles odd chunk sizes and embedded 0x0a bytes',
      () {
    for (final little in [true, false]) {
      final raw = Uint8List.fromList([
        for (final c in '第一章 上\r\n上上下下测试\n第二章 下\n下下上上'.codeUnits)
          ...(little ? [c & 255, c >> 8] : [c >> 8, c & 255])
      ]);
      final scanner = ChapterScanner(
          encoding: little ? TextEncoding.utf16le : TextEncoding.utf16be);
      for (var i = 0; i < raw.length; i++)
        scanner.addBytes(Uint8List.sublistView(raw, i, i + 1), i);
      final ch = scanner.finish(raw.length);
      expect(ch.length, 2);
      expect(
          decodeBytes(raw, scanner.encoding,
              start: ch[0].byteStart, end: ch[0].byteEnd),
          '上上下下测试\n');
    }
  });
}
