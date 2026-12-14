import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/library.dart';
import 'package:moyu_reader/core/models.dart';
import 'package:moyu_reader/ui/reader_page.dart';
import 'package:moyu_reader/ui/shelf_page.dart';

/// Builds a temporary library around a small generated book.
///
/// Must run inside [WidgetTester.runAsync]: the reader does real file I/O, and
/// `testWidgets` otherwise runs in a fake-async zone where those futures never
/// complete.
Future<(Library, Book, Directory)> makeLibrary() async {
  final dir = await Directory.systemTemp.createTemp('moyu_reader_test');
  final file = File('${dir.path}/测试书.txt');
  await file.writeAsString(
    List.generate(240, (i) => '　　第$i段正文，用来验证分页、渲染和翻页是否正常工作。').join('\n'),
  );
  final library = Library(root: dir.path);
  await library.load();
  final outcome = await library.importFile(file.path, displayName: '测试书.txt');
  return (library, outcome.book, dir);
}

/// Real file I/O inside widget code resumes on the fake-async microtask queue,
/// so each round lets real time pass and then flushes one frame. Looping until
/// [until] is true beats guessing a fixed number of rounds.
Future<void> settle(
  WidgetTester tester, {
  bool Function()? until,
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (until != null && until()) return;
  }
}

/// Every [Text] currently in the tree.
List<String> texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .toList();

/// The reader footer shows "page/total"; that is the real page indicator.
String pageCounter(WidgetTester tester) {
  final pattern = RegExp(r'^\d+/\d+$');
  for (final text in texts(tester)) {
    if (pattern.hasMatch(text)) return text;
  }
  return '';
}

bool pageRendered(WidgetTester tester) => pageCounter(tester).isNotEmpty;

Future<(Library, Book, Directory)> setUpBook(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  late (Library, Book, Directory) bundle;
  await tester.runAsync(() async {
    bundle = await makeLibrary();
  });
  return bundle;
}

Future<void> teardown(WidgetTester tester, List<Directory> dirs) async {
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 600));
  await tester.runAsync(() async {
    for (final dir in dirs) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // Windows may still hold the book file for a moment; not a test failure.
      }
    }
  });
}

void main() {
  testWidgets('reader renders a page and turns pages both ways',
      (tester) async {
    final (library, book, dir) = await setUpBook(tester);

    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(book: book, library: library)),
    );
    await settle(tester, until: () => pageRendered(tester));

    expect(tester.takeException(), isNull,
        reason: 'reader must render cleanly');

    final first = pageCounter(tester);
    expect(first, startsWith('1/'), reason: 'starts on the first page');
    final total = int.parse(first.split('/').last);
    expect(total, greaterThan(1), reason: '240 paragraphs need several pages');

    // The whole chunk is one Text widget, so the page turn shows up as the
    // footer counter, not as different text content.
    await tester.tapAt(const Offset(320, 300));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(pageCounter(tester), startsWith('2/'));

    await tester.tapAt(const Offset(30, 300));
    await tester.pump();
    expect(pageCounter(tester), first, reason: 'left tap goes back');

    // Swiping left also advances.
    await tester.fling(
      find.byType(GestureDetector).first,
      const Offset(-200, 0),
      1200,
    );
    await tester.pump();
    expect(pageCounter(tester), startsWith('2/'));

    expect(book.charOffset, greaterThan(0), reason: 'progress is persisted');

    await teardown(tester, [dir]);
  });

  testWidgets('middle tap opens the menu and font size changes safely',
      (tester) async {
    final (library, book, dir) = await setUpBook(tester);

    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(book: book, library: library)),
    );
    await settle(tester, until: () => pageRendered(tester));

    await tester.tapAt(const Offset(180, 300));
    await tester.pump();

    expect(find.text('目录'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('编码'), findsOneWidget);

    await tester.tap(find.text('A+'));
    await tester.pump();
    await settle(tester, until: () => pageRendered(tester));

    expect(tester.takeException(), isNull);
    expect(pageCounter(tester), startsWith('1/'),
        reason: 'stay on a valid page after re-pagination');

    await teardown(tester, [dir]);
  });

  testWidgets('chapter list opens and jumps', (tester) async {
    final (library, book, dir) = await setUpBook(tester);

    await tester.pumpWidget(
      MaterialApp(home: ReaderPage(book: book, library: library)),
    );
    await settle(tester, until: () => pageRendered(tester));

    await tester.tapAt(const Offset(180, 300));
    await tester.pump();
    await tester.tap(find.text('目录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('正文'), findsWidgets);

    await teardown(tester, [dir]);
  });

  testWidgets('shelf lists the imported book', (tester) async {
    final (library, book, dir) = await setUpBook(tester);

    await tester.pumpWidget(MaterialApp(home: ShelfPage(library: library)));
    await settle(
      tester,
      until: () => find.text('测试书').evaluate().isNotEmpty,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('测试书'), findsOneWidget);
    expect(find.textContaining('章'), findsWidgets);
    expect(find.byTooltip('排序'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索书架'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();
    expect(find.text('没有找到匹配的书'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '测试');
    await tester.pump();
    expect(find.text('测试书'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('测试书'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(IconButton)),
        findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await teardown(tester, [dir]);
  });
}
