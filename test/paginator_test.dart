import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/paginator.dart';

void main() {
  const style = TextStyle(fontSize: 16, height: 1.6);

  testWidgets('long text splits into contiguous, viewport-sized pages',
      (tester) async {
    final text = List.generate(
      200,
      (i) => '第$i行：这是一段用来测试分页的正文内容，长度足够占满一整行还有余。',
    ).join('\n');

    const width = 300.0;
    const height = 400.0;
    final layout = Paginator.paginate(
      text: text,
      style: style,
      width: width,
      height: height,
    );

    expect(layout.pages.length, greaterThan(2));
    expect(layout.pages.first.start, 0);
    expect(layout.pages.last.end, text.length);
    for (var i = 0; i < layout.pages.length - 1; i++) {
      expect(
        layout.pages[i].end,
        layout.pages[i + 1].start,
        reason: 'pages must tile the text without gaps or overlaps',
      );
    }
    for (final page in layout.pages) {
      expect(page.height, lessThanOrEqualTo(height + 0.5));
      expect(page.end, greaterThan(page.start));
    }
    expect(layout.height, greaterThan(height));
  });

  testWidgets('short text yields exactly one page', (tester) async {
    final layout = Paginator.paginate(
      text: '只有一行字。',
      style: style,
      width: 300,
      height: 400,
    );
    expect(layout.pages.length, 1);
    expect(layout.pages.single.start, 0);
    expect(layout.pages.single.end, '只有一行字。'.length);
    expect(layout.pages.single.top, 0);
  });

  testWidgets('font size changes the page count', (tester) async {
    final text = List.generate(60, (i) => '第$i行 内容内容内容内容内容内容内容内容内容。').join('\n');
    final small = Paginator.paginate(
      text: text,
      style: const TextStyle(fontSize: 14, height: 1.5),
      width: 320,
      height: 480,
    );
    final large = Paginator.paginate(
      text: text,
      style: const TextStyle(fontSize: 26, height: 1.8),
      width: 320,
      height: 480,
    );
    expect(large.pages.length, greaterThan(small.pages.length));
  });

  testWidgets('degenerate viewport does not hang', (tester) async {
    final layout = Paginator.paginate(
      text: '文字' * 500,
      style: style,
      width: 0,
      height: 0,
    );
    expect(layout.pages, isEmpty);
  });

  group('ChunkedText', () {
    test('keeps a short chapter in one chunk', () {
      final chunked = ChunkedText.split('短文本。');
      expect(chunked.length, 1);
      expect(chunked.starts, [0]);
    });

    test('splits long chapters at newlines and tracks offsets', () {
      final text = List.generate(5000, (i) => '第$i段内容。').join('\n');
      final chunked = ChunkedText.split(text, maxChars: 2000);
      expect(chunked.length, greaterThan(1));
      expect(chunked.starts.first, 0);
      // Reassembly must be lossless.
      expect(chunked.chunks.join(), text);
      for (var i = 0; i < chunked.chunks.length; i++) {
        expect(text.substring(chunked.starts[i]).startsWith(chunked.chunks[i]), isTrue);
        if (i > 0) {
          expect(chunked.chunks[i - 1].endsWith('\n'), isTrue);
        }
      }
    });

    test('chunkIndexForOffset finds the containing chunk', () {
      final text = List.generate(5000, (i) => '第$i段内容。').join('\n');
      final chunked = ChunkedText.split(text, maxChars: 2000);
      for (var i = 0; i < chunked.starts.length; i++) {
        expect(chunked.chunkIndexForOffset(chunked.starts[i]), i);
      }
      expect(chunked.chunkIndexForOffset(text.length - 1), chunked.length - 1);
    });
  });
}
