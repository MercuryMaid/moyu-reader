import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/library.dart';
import 'package:moyu_reader/ui/reader_page.dart';
import 'reader_smoke_test.dart' show settle, teardown, pageRendered;

void main() {
  testWidgets(
      'scroll across chapters both ways, save, reopen, switch back to pages',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory dir;
    late Library library;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('moyu_flow_');
      final file = File('${dir.path}/book.txt');
      await file.writeAsString(List.generate(
          6,
          (i) =>
              '第${i + 1}章 测试\n' +
              List.generate(24, (j) => '段落$j 测试文字。').join('\n')).join('\n'));
      library = Library(root: dir.path);
      await library.load();
      await library.importFile(file.path);
    });
    final book = library.books.first;
    expect(book.chapterCount, 6);
    Widget reader() =>
        MaterialApp(home: ReaderPage(book: book, library: library));
    await tester.pumpWidget(reader());
    await settle(tester, until: () => pageRendered(tester));
    await tester.tapAt(const Offset(180, 300));
    await tester.pump();
    await tester.tap(find.text('连续滚动'));
    await tester.pump();
    await settle(tester, rounds: 12);
    final flow = find.byKey(const ValueKey('continuous'));
    expect(flow, findsOneWidget);
    Future<void> move(double y) async {
      await tester.drag(flow, Offset(0, y));
      await tester.pumpAndSettle();
      await settle(tester, rounds: 3);
    }

    for (var i = 0; i < 4; i++) {
      await move(-390);
    }
    expect(book.chapterIndex, greaterThan(0));
    final ch = book.chapterIndex;
    final pos = book.charOffset;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      library = Library(root: dir.path);
      await library.load();
    });
    expect(library.settings.scroll, isTrue);
    final restored = library.books.first;
    expect(restored.chapterIndex, ch);
    expect(restored.charOffset, pos);
    await tester.pumpWidget(
        MaterialApp(home: ReaderPage(book: restored, library: library)));
    await settle(tester, rounds: 14);
    expect(restored.chapterIndex, ch);
    expect(restored.charOffset, closeTo(pos, 12));
    for (var i = 0; i < 4; i++) {
      await move(390);
    }
    expect(restored.chapterIndex, lessThan(ch));
    await tester.tapAt(const Offset(180, 300));
    await tester.pump();
    await tester.tap(find.text('左右翻页'));
    await tester.pump();
    await settle(tester, until: () => pageRendered(tester));
    expect(pageRendered(tester), isTrue);
    Future<void> menu(String title) async {
      await tester.tapAt(const Offset(180, 300));
      await tester.pump();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await settle(tester, rounds: 5);
    }

    await menu('书签');
    await tester.tap(find.text('添加当前位置'));
    await settle(tester, rounds: 6);
    expect(restored.marks.length, 1);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    await menu('搜索');
    await tester.enterText(find.byType(TextField), '段落23');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester, rounds: 25);
    expect(find.text('共 6 处'), findsOneWidget);
    await tester.tap(find.text('第3章 测试').last);
    await tester.pumpAndSettle();
    await settle(tester, rounds: 6);
    expect(restored.chapterIndex, 2);
    await menu('回退');
    expect(restored.chapterIndex, restored.marks.first.chapter);
    expect(tester.takeException(), isNull);
    await menu('连续滚动');
    for (var i = 0; i < 15; i++) {
      await move(-425);
    }
    expect(restored.finished, isTrue);
    expect(restored.percent, 1);
    for (var i = 0; i < 14; i++) {
      await move(430);
    }
    expect(restored.chapterIndex, 0);
    expect(restored.charOffset, 0);
    await teardown(tester, [dir]);
  });
}
