import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'chapter.dart';
import 'encoding.dart';
import 'models.dart';

/// One bounded reading unit. Offsets always use UTF-16 code units within
/// the original chapter, so older progress records still work.
class Section {
  const Section(this.chapter, this.start, this.end, this.offset);
  final int chapter, start, end, offset;
}

class Document {
  Document._(this.path, this.encoding, this.chapters, this.sections);
  final String path;
  final TextEncoding encoding;
  final List<Chapter> chapters;
  final List<Section> sections;
  final _cache = LinkedHashMap<int, Future<String>>();
  static const limit = 18 * 1024;

  static Future<Document> open(
      String path, TextEncoding encoding, List<Chapter> chapters) async {
    final parts = chapters.any((c) => c.byteLength > limit)
        ? await Isolate.run(() => _index(path, encoding, chapters))
        : [
            for (final c in chapters)
              Section(c.index, c.byteStart, c.byteEnd, 0)
          ];
    return Document._(path, encoding, chapters, parts);
  }

  static List<Section> _index(
      String path, TextEncoding encoding, List<Chapter> chapters) {
    final parts = <Section>[];
    final f = File(path).openSync();
    try {
      for (final ch in chapters) {
        var pos = ch.byteStart, offset = 0;
        while (ch.byteEnd - pos > limit) {
          f.setPositionSync(pos);
          final b = f.readSync(limit + 4);
          if (b.length < limit) throw const FileSystemException('书籍内容不完整');
          var i = 0, lastLine = 0;
          while (i < limit) {
            final n = _unit(b, i, encoding);
            if (i + n > limit) break;
            if (b[i] == 10 &&
                    (n == 1 ||
                        (encoding == TextEncoding.utf16le && b[i + 1] == 0)) ||
                encoding == TextEncoding.utf16be && b[i] == 0 && b[i + 1] == 10)
              lastLine = i + n;
            i += n;
          }
          if (lastLine > limit ~/ 2) i = lastLine;
          parts.add(Section(ch.index, pos, pos + i, offset));
          offset += decodeBytes(b, encoding, end: i).length;
          pos += i;
        }
        parts.add(Section(ch.index, pos, ch.byteEnd, offset));
      }
      return parts;
    } finally {
      f.closeSync();
    }
  }

  static int _unit(Uint8List b, int i, TextEncoding e) {
    final v = b[i];
    switch (e) {
      case TextEncoding.utf8:
        return v < 0xc0
            ? 1
            : v < 0xe0
                ? 2
                : v < 0xf0
                    ? 3
                    : 4;
      case TextEncoding.gbk:
        if (v < 0x81 || v > 0xfe || i + 1 >= b.length) return 1;
        final t = b[i + 1];
        return t >= 0x30 && t <= 0x39
            ? 4
            : t >= 0x40 && t <= 0xfe && t != 0x7f
                ? 2
                : 1;
      case TextEncoding.utf16le:
      case TextEncoding.utf16be:
        final high = e == TextEncoding.utf16le ? b[i + 1] : v;
        return high >= 0xd8 && high <= 0xdb ? 4 : 2;
    }
  }

  int locate(int chapter, int offset) => _floor(
      (s) => s.chapter < chapter || s.chapter == chapter && s.offset <= offset);
  int _floor(bool Function(Section) before) {
    var lo = 0, hi = sections.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (before(sections[mid])) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return math.max(0, lo - 1);
  }

  Future<Uint8List> _bytes(Section s) async {
    final f = await File(path).open();
    try {
      await f.setPosition(s.start);
      final b = await f.read(s.end - s.start);
      if (b.length != s.end - s.start)
        throw const FileSystemException('书籍内容不完整');
      return b;
    } finally {
      await f.close();
    }
  }

  Future<String> read(int i) {
    final hit = _cache.remove(i);
    final result =
        hit ?? _bytes(sections[i]).then((b) => decodeBytes(b, encoding));
    _cache[i] = result;
    if (_cache.length > 12) _cache.remove(_cache.keys.first);
    return result;
  }

  void retry() => _cache.clear();

  Future<int> byteAt(ReadingMark mark) async {
    final s = sections[locate(mark.chapter, mark.offset)];
    final b = await _bytes(s);
    var pos = 0, chars = 0;
    if (encoding == TextEncoding.utf8 &&
        b.length >= 3 &&
        b[0] == 239 &&
        b[1] == 187 &&
        b[2] == 191) pos = 3;
    if (b.length >= 2 &&
        ((encoding == TextEncoding.utf16le && b[0] == 255 && b[1] == 254) ||
            (encoding == TextEncoding.utf16be && b[0] == 254 && b[1] == 255)))
      pos = 2;
    while (pos < b.length && chars < mark.offset - s.offset) {
      final n = _unitSafe(b, pos);
      chars += n == 4 && encoding != TextEncoding.gbk ? 2 : 1;
      pos += n;
    }
    return s.start + pos;
  }

  int _unitSafe(Uint8List b, int i) =>
      i + 1 >= b.length ? 1 : math.min(b.length - i, _unit(b, i, encoding));

  Future<ReadingMark> atByte(int target, String preview) async {
    var index = _floor((s) => s.start <= target);
    if (index + 1 < sections.length && sections[index].end <= target) index++;
    final s = sections[index];
    final b = await _bytes(s);
    var i = 0;
    while (i < b.length && s.start + i < target) {
      final n = _unitSafe(b, i);
      if (s.start + i + n > target) break;
      i += n;
    }
    return ReadingMark(
        s.chapter, s.offset + decodeBytes(b, encoding, end: i).length, preview);
  }

  Stream<ReadingMark> search(String query) async* {
    if (query.isEmpty) return;
    var tail = '';
    for (var i = 0; i < sections.length; i++) {
      final s = sections[i];
      if (s.offset == 0) tail = '';
      final text = tail + await read(i);
      for (var k = text.indexOf(query);
          k >= 0;
          k = text.indexOf(query, k + query.length)) {
        final sample = text.substring(
            math.max(0, k - 14), math.min(text.length, k + query.length + 28));
        yield ReadingMark(s.chapter, s.offset - tail.length + k,
            sample.replaceAll('\n', ' '));
      }
      tail = text.substring(math.max(0, text.length - query.length + 1));
    }
  }
}
