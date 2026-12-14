import 'dart:typed_data';

import 'encoding.dart';

/// One chapter: a title plus the byte range holding its body.
///
/// Ranges are byte offsets into the original file, which is what makes random
/// access possible without ever decoding the whole book.
class Chapter {
  const Chapter({
    required this.index,
    required this.title,
    required this.byteStart,
    required this.byteEnd,
  });

  final int index;
  final String title;

  /// First byte of the body (the heading line itself is excluded).
  final int byteStart;

  /// Exclusive end of the body.
  final int byteEnd;

  int get byteLength => byteEnd - byteStart;

  List<dynamic> toJson() => [title, byteStart, byteEnd];

  static Chapter fromJson(int index, List<dynamic> json) => Chapter(
        index: index,
        title: json[0] as String,
        byteStart: json[1] as int,
        byteEnd: json[2] as int,
      );

  @override
  String toString() => 'Chapter($index, $title, $byteStart..$byteEnd)';
}

class _Heading {
  const _Heading(this.lineStart, this.contentStart, this.title);
  final int lineStart;
  final int contentStart;
  final String title;
}

/// Streaming chapter detector.
///
/// Feed it raw bytes in order via [addBytes]; it never holds more than one line
/// at a time and only decodes candidate heading lines, so memory stays flat no
/// matter how large the file is.
///
/// Byte-level newline scanning is safe for every encoding we support: UTF-8
/// continuation bytes are 0x80..0xBF, GBK trail bytes are 0x40..0xFE minus 0x7F,
/// and GB18030 four-byte codes end in 0x30..0x39 - none of them can be 0x0A.
class ChapterScanner {
  ChapterScanner({
    this.encoding = TextEncoding.gbk,
    this.maxHeadingBytes = 160,
    this.minContentBytes = 8,
  });

  final TextEncoding encoding;

  /// A heading line longer than this is treated as body text.
  final int maxHeadingBytes;

  /// Headings followed by fewer bytes than this are dropped; this is what
  /// removes table-of-contents lines, which have no body of their own.
  final int minContentBytes;

  static final List<RegExp> _patterns = [
    // 第一章 / 第 12 回 / 第两百零三节 / 第1卷 ...
    RegExp(
      r'^第[ \t　]{0,3}[0-9０-９零〇一二三四五六七八九十百千万两]{1,12}[ \t　]{0,3}'
      r'[章回節节卷部篇集话話幕](?:[ \t　:：、.．\-—_·]*)(.{0,40})$',
    ),
    // 楔子 / 序章 / 番外 / 尾声 / 后记 ...
    // Section keywords must stand alone or be followed by a separator, or a
    // prose line such as "番外内容很不错" would be promoted to a heading.
    RegExp(
      r'^(?:序章|序言|楔子|引子|引言|前言|后记|後記|尾声|尾聲|番外|终章|終章|'
      r'大结局|大結局|完结|完結|附录|附錄|作者的话|作者的話|正文完结|序)'
      r'(?:[ \t　:：、.．\-—_·]+.{0,40})?$',
    ),
    RegExp(
        r'^(?:Chapter|CHAPTER|chapter)[ \t]+[0-9IVXLCivxlc]{1,8}(?:[ \t.:：\-—]+.{0,40})?$'),
    RegExp(
        r'^(?:Prologue|Epilogue|PART|Part)[ \t]+[0-9IVXLC]{1,8}(?:[ \t.:：\-—]+.{0,40})?$'),
  ];

  final List<_Heading> _headings = [];
  final _line = <int>[];
  int _lineStart = 0;
  int _scanned = 0;
  bool _finished = false;
  int? _half;

  int get scannedBytes => _scanned;

  void addBytes(Uint8List chunk, int absoluteOffset) {
    assert(!_finished);
    final wide =
        encoding == TextEncoding.utf16le || encoding == TextEncoding.utf16be;
    final little = encoding == TextEncoding.utf16le;
    for (var i = 0; i < chunk.length; i++) {
      final b = chunk[i];
      final first = _half;
      if (wide && first == null) {
        _half = b;
        continue;
      }
      _half = null;
      final newline = wide
          ? (little ? first == 10 && b == 0 : first == 0 && b == 10)
          : b == 10;
      if (newline) {
        _consumeLine(Uint8List.fromList(_line), absoluteOffset + i);
        _line.clear();
        _lineStart = absoluteOffset + i + 1;
      } else if (_line.length <= maxHeadingBytes) {
        // Never accumulate an entire book if it contains no line breaks.
        if (first != null) _line.add(first);
        _line.add(b);
      }
    }
    _scanned = absoluteOffset + chunk.length;
  }

  void _consumeLine(Uint8List raw, int newlineOffset) {
    if (raw.length < 2 || raw.length > maxHeadingBytes) return;
    final rawText = decodeBytes(raw, encoding);
    // Body paragraphs in Chinese novels are indented with ideographic spaces;
    // headings rarely are, so this keeps prose out of the table of contents.
    if (rawText.startsWith('\u3000\u3000')) return;
    final text = _normalise(rawText);
    if (text.isEmpty || !_plausible(text)) return;
    for (final pattern in _patterns) {
      if (pattern.hasMatch(text)) {
        _headings.add(_Heading(_lineStart, newlineOffset + 1, text));
        return;
      }
    }
  }

  /// Headings are short and free of sentence punctuation.
  bool _plausible(String text) {
    if (text.length > 40) return false;
    for (final mark in _sentenceMarks) {
      if (text.contains(mark)) return false;
    }
    return true;
  }

  static const List<String> _sentenceMarks = [
    '。',
    '，',
    '；',
    '！',
    '？',
    '…',
    '“',
    '”',
    '‘',
    '’',
    '「',
    '」',
    '《',
    '》',
  ];

  String _normalise(String raw) => raw
      .replaceAll(RegExp(r'[\u3000\t]+'), ' ')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();

  /// Close the scan. [fileLength] is needed to bound the final chapter.
  List<Chapter> finish(int fileLength) {
    assert(!_finished);
    _finished = true;
    // A last line without a trailing newline may itself be a heading.
    if (_line.isNotEmpty) {
      final raw = Uint8List.fromList(_line);
      _consumeLine(raw, fileLength);
      _line.clear();
    }

    if (_headings.isEmpty) {
      return [
        if (fileLength > 0)
          Chapter(index: 0, title: '正文', byteStart: 0, byteEnd: fileLength),
      ];
    }

    // Drop headings with no body of their own (table of contents lines).
    final kept = <_Heading>[];
    for (var i = 0; i < _headings.length; i++) {
      final heading = _headings[i];
      final nextStart =
          i + 1 < _headings.length ? _headings[i + 1].lineStart : fileLength;
      final isLast = i + 1 == _headings.length;
      final bodyBytes = nextStart - heading.contentStart;
      // A table-of-contents line has no body of its own. The final heading may
      // be short (some books end with a two-character "完"), but it is still
      // dropped when nothing at all follows it.
      if (isLast ? bodyBytes > 0 : bodyBytes >= minContentBytes) {
        kept.add(heading);
      }
    }
    if (kept.isEmpty) {
      return [
        Chapter(index: 0, title: '正文', byteStart: 0, byteEnd: fileLength)
      ];
    }

    final chapters = <Chapter>[];
    // Anything before the first heading (book title, author, blurb) is kept as
    // a leading section so no text is silently lost.
    final leading = kept.first.lineStart;
    if (leading >= minContentBytes) {
      chapters.add(Chapter(
        index: 0,
        title: '卷首',
        byteStart: 0,
        byteEnd: leading,
      ));
    }
    for (var i = 0; i < kept.length; i++) {
      final heading = kept[i];
      final end = i + 1 < kept.length ? kept[i + 1].lineStart : fileLength;
      if (end <= heading.contentStart) continue;
      chapters.add(Chapter(
        index: chapters.length,
        title: heading.title,
        byteStart: heading.contentStart,
        byteEnd: end,
      ));
    }
    if (chapters.isEmpty) {
      return [
        Chapter(index: 0, title: '正文', byteStart: 0, byteEnd: fileLength)
      ];
    }
    return chapters;
  }
}
