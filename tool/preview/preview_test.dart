// Renders the real UI headlessly and writes PNGs, so the app can be reviewed
// without a device or an emulator.
//
//   flutter test tool/preview/preview_test.dart
//
// Output: preview/*.png (1080x1920, i.e. a 360x640 logical screen at 3x).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyu_reader/core/library.dart';
import 'package:moyu_reader/ui/reader_page.dart';
import 'package:moyu_reader/ui/shelf_page.dart';

/// Only used for screenshots; the app itself uses the system font.
const Map<String, String> fonts = {
  'SerifSC': r'C:\Windows\Fonts\NotoSerifSC-VF.ttf',
  'SansSC': r'C:\Windows\Fonts\SourceHanSansSC-Medium.ttf',
  // In a widget test icons render as empty boxes unless this is loaded.
  'MaterialIcons':
      r'D:\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
};

const String outDir = 'preview';

Future<void> loadFonts() async {
  for (final entry in fonts.entries) {
    final file = File(entry.value);
    if (!file.existsSync()) {
      // ignore: avoid_print
      print('font missing: ${entry.value}');
      continue;
    }
    final loader = FontLoader(entry.key);
    loader.addFont(
      Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())),
    );
    await loader.load();
  }
}

/// Copies the sample books into a scratch library with friendly titles.
Future<Library> buildLibrary() async {
  final dir = await Directory.systemTemp.createTemp('moyu_preview');
  final library = Library(root: dir.path);
  await library.load();

  const samples = [
    ('samples/示例小说-雾中山-无目录.txt', '《雾中山》墨上客.txt'),
    ('samples/示例小说-雾中山-带目录.txt', '《长夜行》孤舟.txt'),
    ('samples/示例小说-雾中山-UTF8.txt', '《春水东流》沈砚.txt'),
  ];
  for (final (source, name) in samples) {
    final target = File('${dir.path}/$name');
    await File(source).copy(target.path);
    await library.importFile(target.path, displayName: name);
  }
  return library;
}

Future<void> settle(WidgetTester tester,
    {int rounds = 40, bool Function()? until}) async {
  for (var i = 0; i < rounds; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    if (until != null && until()) return;
  }
}

String longestText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .reduce((a, b) => a.length >= b.length ? a : b);

Future<void> shoot(WidgetTester tester, GlobalKey key, String name) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  late Uint8List? png;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    png = data?.buffer.asUint8List();
    image.dispose();
  });
  Directory(outDir).createSync(recursive: true);
  File('$outDir/$name.png').writeAsBytesSync(png!);
  // ignore: avoid_print
  print('wrote $outDir/$name.png (${(png!.length / 1024).round()} KB)');
}

ThemeData theme() => ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xFF6D5B4A),
      fontFamily: 'SerifSC',
    );

void main() {
  testWidgets('render preview screenshots', (tester) async {
    final fontFile = File(fonts['SerifSC']!);
    if (!fontFile.existsSync()) {
      // ignore: avoid_print
      print('no screenshot font available, skipping');
      return;
    }

    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    // Widget tests disable shadows for golden determinism, which turns every
    // elevation into a solid black outline. Turn them back on for screenshots.
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);

    await tester.runAsync(loadFonts);

    late Library library;
    await tester.runAsync(() async {
      library = await buildLibrary();
    });

    final shelfKey = GlobalKey();

    // 1. empty shelf
    late Library emptyLibrary;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('moyu_preview_empty');
      emptyLibrary = Library(root: dir.path);
      await emptyLibrary.load();
    });
    await tester.pumpWidget(RepaintBoundary(
      key: shelfKey,
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: ShelfPage(library: emptyLibrary)),
    ));
    await settle(tester);
    await shoot(tester, shelfKey, '1-书架-空');

    // 2. shelf with three books
    await tester.pumpWidget(RepaintBoundary(
      key: shelfKey,
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: ShelfPage(library: library)),
    ));
    await settle(tester, until: () => find.text('雾中山').evaluate().isNotEmpty);
    await shoot(tester, shelfKey, '2-书架-三本书');

    // 3. reader, starting at chapter 1
    final book = library.books.firstWhere((b) => b.title == '雾中山');
    book.chapterIndex = 1;
    book.charOffset = 0;
    final readerKey = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: readerKey,
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: ReaderPage(book: book, library: library)),
    ));
    await settle(tester, until: () => find.text('正在排版…').evaluate().isEmpty);
    await shoot(tester, readerKey, '3-阅读页');

    // 4. reader menu open
    await tester.tapAt(const Offset(180, 300));
    await tester.pump();
    await shoot(tester, readerKey, '4-阅读菜单');

    await tester.tap(find.text('连续滚动'));
    await tester.pump();
    await settle(tester, rounds: 15);
    final flow = tester
        .widget<CustomScrollView>(find.byKey(const ValueKey('continuous')));
    // Show the transition between two real chapters.
    final body = tester.widgetList<RichText>(find.byType(RichText)).firstWhere(
        (t) =>
            t.text.toPlainText().length > 120 &&
            tester.getTopLeft(find.byWidget(t)).dy >= 0);
    final bottom = tester.getBottomLeft(find.byWidget(body)).dy;
    flow.controller!.jumpTo(bottom - 240);
    await tester.pumpAndSettle();
    await shoot(tester, readerKey, '8-连续滚动');
    await tester.tapAt(const Offset(180, 300));
    await tester.pump();
    await tester.tap(find.text('左右翻页'));
    await settle(tester, rounds: 10);
    await tester.tapAt(const Offset(180, 300));
    await tester.pump();

    // 5. table of contents
    await tester.tap(find.text('目录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await shoot(tester, readerKey, '5-目录');

    // 6. night theme
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    library.settings.themeIndex = 2;
    final nightKey = GlobalKey();
    final nightBook = library.books.firstWhere((b) => b.title == '雾中山');
    nightBook.chapterIndex = 2;
    nightBook.charOffset = 0;
    await tester.pumpWidget(RepaintBoundary(
      key: nightKey,
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: ReaderPage(book: nightBook, library: library)),
    ));
    await settle(tester, until: () => find.text('正在排版…').evaluate().isEmpty);
    await shoot(tester, nightKey, '6-夜间主题');

    // 7. encoding picker
    await tester.tapAt(const Offset(180, 300));
    await tester.pump();
    await tester.tap(find.text('编码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await shoot(tester, nightKey, '7-编码切换');

    // cleanup
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() async {
      for (final dir in [library.root, emptyLibrary.root]) {
        try {
          await Directory(dir).delete(recursive: true);
        } catch (_) {}
      }
    });
  });
}
