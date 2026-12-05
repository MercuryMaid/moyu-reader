import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/library.dart';

void main() {
  group('parseBookFileName', () {
    test('《书名》作者', () {
      final meta = parseBookFileName('《凡人修仙传》忘语.txt');
      expect(meta.title, '凡人修仙传');
      expect(meta.author, '忘语');
    });

    test('bracketed author first', () {
      final meta = parseBookFileName('[忘语]凡人修仙传.txt');
      expect(meta.title, '凡人修仙传');
      expect(meta.author, '忘语');
    });

    test('dash separated', () {
      final meta = parseBookFileName('凡人修仙传 - 忘语.txt');
      expect(meta.title, '凡人修仙传');
      expect(meta.author, '忘语');
    });

    test('parenthesised author', () {
      final meta = parseBookFileName('凡人修仙传（忘语）.txt');
      expect(meta.title, '凡人修仙传');
      expect(meta.author, '忘语');
    });

    test('author prefix is stripped', () {
      final meta = parseBookFileName('作者：忘语《凡人修仙传》.txt');
      expect(meta.title, '凡人修仙传');
      expect(meta.author, '忘语');
    });

    test('plain name is kept as the title', () {
      final meta = parseBookFileName('some novel.txt');
      expect(meta.title, 'some novel');
      expect(meta.author, '');
    });

    test('edition suffixes are trimmed', () {
      final meta = parseBookFileName('《凡人修仙传》忘语 全本完结TXT.txt');
      expect(meta.title, '凡人修仙传');
      expect(meta.author, contains('忘语'));
    });
  });

  test('formatBytes is human readable', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(2048), '2.0 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
  });
}
