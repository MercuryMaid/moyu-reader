import 'dart:math' as math;
import 'package:flutter/painting.dart';

/// One screenful of a text chunk.
///
/// [start]/[end] are character offsets for progress bookkeeping; [top]/[bottom]
/// are the pixel band this page occupies in the full chunk layout. The reader
/// renders the whole chunk once and slides it by [top], so line breaking and
/// punctuation compression stay identical across the page boundary.
class PageSpan {
  const PageSpan(this.start, this.end, this.top, this.bottom);

  final int start;
  final int end;
  final double top;
  final double bottom;

  double get height => bottom - top;

  @override
  String toString() => 'PageSpan($start..$end @${top.toStringAsFixed(0)})';
}

class PageLayout {
  const PageLayout(this.pages, this.width, this.height);

  final List<PageSpan> pages;
  final double width;

  /// Full laid-out height of the chunk; the reader sizes the text box to this.
  final double height;

  static const PageLayout empty = PageLayout([], 0, 0);
}

/// Turns text into page bands for a given viewport.
class Paginator {
  const Paginator._();

  static PageLayout paginate({
    required String text,
    required TextStyle style,
    required double width,
    required double height,
    TextAlign textAlign = TextAlign.start,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    if (width <= 0 || height <= 0) return PageLayout.empty;
    if (text.isEmpty) {
      return const PageLayout([PageSpan(0, 0, 0, 0)], 0, 0);
    }

    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: textAlign,
      textScaler: textScaler,
    );
    try {
      painter.layout(maxWidth: width);
      final totalHeight = painter.height;
      final lines = painter.computeLineMetrics();

      if (lines.isEmpty || totalHeight <= height + 0.5) {
        return PageLayout(
          [PageSpan(0, text.length, 0, totalHeight)],
          width,
          totalHeight,
        );
      }

      // Cumulative top of every line.
      final tops = List<double>.filled(lines.length, 0);
      var y = 0.0;
      for (var i = 0; i < lines.length; i++) {
        tops[i] = y;
        y += lines[i].height;
      }

      final pages = <PageSpan>[];
      var cursor = 0;
      while (cursor < lines.length) {
        final pageTop = tops[cursor];
        var last = cursor;
        while (last + 1 < lines.length &&
            tops[last + 1] + lines[last + 1].height - pageTop <= height + 0.5) {
          last++;
        }
        _push(pages, painter, text, tops, lines, cursor, last, height);
        cursor = last + 1;
      }

      if (pages.isEmpty) {
        return PageLayout(
          [PageSpan(0, text.length, 0, totalHeight)],
          width,
          totalHeight,
        );
      }
      return PageLayout(pages, width, totalHeight);
    } finally {
      painter.dispose();
    }
  }

  static void _push(
    List<PageSpan> pages,
    TextPainter painter,
    String text,
    List<double> tops,
    List<LineMetrics> lines,
    int first,
    int last,
    double pageHeight,
  ) {
    final pageTop = tops[first];
    final start = first == 0
        ? 0
        : painter.getPositionForOffset(Offset(0, tops[first] + 0.5)).offset;
    final end = last + 1 < lines.length
        ? painter.getPositionForOffset(Offset(0, tops[last + 1] + 0.5)).offset
        : text.length;
    if (end <= start) {
      // Degenerate layout (unbreakable glyph wider than the page). Emit the
      // remainder as one page so the reader can never get stuck.
      pages.add(PageSpan(start, text.length, pageTop, pageTop + pageHeight));
      return;
    }
    // Deliberately not clamped to pageHeight: an overflowing line must show up
    // in the numbers, otherwise tests cannot catch an off-by-one page break.
    final bottom = tops[last] + lines[last].height;
    pages.add(PageSpan(start, end, pageTop, bottom));
  }
}

/// Splits a chapter body into layout-sized chunks.
///
/// Some files have no headings at all, so one "chapter" can be a whole 5 MB
/// book. Laying that out in one go would stall the UI, so chunks are cut at a
/// paragraph boundary near [maxChars].
class ChunkedText {
  const ChunkedText(this.chunks, this.starts);

  final List<String> chunks;

  /// Character offset of each chunk relative to the chapter body.
  final List<int> starts;

  int get length => chunks.length;

  int chunkIndexForOffset(int charOffset) {
    for (var i = starts.length - 1; i >= 0; i--) {
      if (charOffset >= starts[i]) return i;
    }
    return 0;
  }

  static ChunkedText split(String text, {int maxChars = 20000}) {
    if (text.length <= maxChars) return ChunkedText([text], const [0]);
    final chunks = <String>[];
    final starts = <int>[];
    var start = 0;
    while (start < text.length) {
      var end = math.min(start + maxChars, text.length);
      if (end < text.length) {
        final newline = text.lastIndexOf('\n', end);
        if (newline > start + maxChars ~/ 2) end = newline + 1;
      }
      chunks.add(text.substring(start, end));
      starts.add(start);
      start = end;
    }
    return ChunkedText(chunks, starts);
  }
}
