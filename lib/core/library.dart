import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'chapter.dart';
import 'encoding.dart';
import 'models.dart';
import 'text_store.dart';

class ImportOutcome {
  const ImportOutcome(this.book, {this.duplicate = false});
  final Book book;
  final bool duplicate;
}

/// Owns the on-disk library: book files, chapter indexes, progress, settings.
///
/// Deliberately dependency free (plain JSON + files) so the app has no native
/// database to configure and every piece stays inspectable on a real device.
class Library extends ChangeNotifier {
  Library({required this.root});

  /// Directory holding book files, indexes and `library.json`.
  final String root;

  final List<Book> _books = [];
  ReaderSettings settings = ReaderSettings();
  bool _loaded = false;
  Timer? _persistTimer;

  List<Book> get books => List.unmodifiable(_books);
  bool get isLoaded => _loaded;

  List<Book> get sorted {
    final list = [..._books];
    list.sort((a, b) {
      final byOpen = b.lastOpenedAt.compareTo(a.lastOpenedAt);
      if (byOpen != 0) return byOpen;
      return b.importedAt.compareTo(a.importedAt);
    });
    return list;
  }

  String get _libraryPath => p.join(root, 'library.json');
  String get _settingsPath => p.join(root, 'settings.json');
  String get _indexDir => p.join(root, 'index');

  Future<void> load() async {
    await Directory(root).create(recursive: true);
    await Directory(_indexDir).create(recursive: true);
    try {
      final file = File(_libraryPath);
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        if (data is Map<String, dynamic>) {
          final raw = data['books'];
          if (raw is List) {
            for (final item in raw) {
              if (item is Map<String, dynamic>) {
                try {
                  _books.add(Book.fromJson(item));
                } catch (_) {
                  // Skip an unreadable entry rather than losing the shelf.
                }
              }
            }
          }
        }
      }
      final settingsFile = File(_settingsPath);
      if (await settingsFile.exists()) {
        final data = jsonDecode(await settingsFile.readAsString());
        if (data is Map<String, dynamic>) settings = ReaderSettings.fromJson(data);
      }
    } catch (error) {
      debugPrint('Library.load failed: $error');
    }
    _dropMissingFiles();
    _loaded = true;
    notifyListeners();
  }

  /// Removes entries whose underlying file disappeared (e.g. storage cleanup).
  void _dropMissingFiles() {
    final gone = _books.where((b) => !File(b.path).existsSync()).toList();
    if (gone.isEmpty) return;
    for (final book in gone) {
      _books.remove(book);
      _deleteIndexSync(book);
    }
    _persistNow();
  }

  // -------------------------------------------------------------------------
  // Import
  // -------------------------------------------------------------------------

  /// Registers a file that already lives inside [root] (the native picker
  /// copies it there before calling us).
  Future<ImportOutcome> importFile(
    String path, {
    String? displayName,
    void Function(double progress)? onProgress,
  }) async {
    final file = File(path);
    final size = await file.length();
    final id = await _fingerprint(file, size);

    Book? existing;
    for (final candidate in _books) {
      if (candidate.id == id) {
        existing = candidate;
        break;
      }
    }
    if (existing != null) {
      if (p.canonicalize(existing.path) != p.canonicalize(path)) {
        // Same content imported twice: keep one copy only.
        try {
          await file.delete();
        } catch (_) {}
      }
      return ImportOutcome(existing, duplicate: true);
    }

    final bookFile = BookFile(path);
    try {
      final guess = await bookFile.detect();
      final chapters = await bookFile.scanChapters(
        encoding: guess.encoding,
        onProgress: (v) => onProgress?.call(v * 0.95),
      );
      final name = displayName ?? p.basename(path);
      final meta = parseBookFileName(name);
      final book = Book(
        id: id,
        title: meta.title,
        author: meta.author,
        path: path,
        sizeBytes: size,
        encoding: guess.encoding,
        encodingNote: guess.note,
        chapterCount: chapters.length,
        importedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await _writeIndex(book.id, chapters);
      _books.add(book);
      onProgress?.call(1);
      _persistNow();
      notifyListeners();
      return ImportOutcome(book);
    } finally {
      await bookFile.close();
    }
  }

  Future<String> _fingerprint(File file, int size) async {
    final raf = await file.open();
    try {
      final head = await raf.read(size < 64 * 1024 ? size : 64 * 1024);
      var hash = 0xcbf29ce484222325;
      for (final byte in head) {
        hash ^= byte;
        hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
      }
      return '$size-${hash.toRadixString(16)}';
    } finally {
      await raf.close();
    }
  }

  // -------------------------------------------------------------------------
  // Chapters
  // -------------------------------------------------------------------------

  String _indexPath(String id) => p.join(_indexDir, '$id.json');

  Future<void> _writeIndex(String id, List<Chapter> chapters) async {
    final payload = {
      'v': 1,
      'chapters': [for (final c in chapters) c.toJson()],
    };
    await File(_indexPath(id)).writeAsString(jsonEncode(payload));
  }

  /// Chapter list for [book], rescanning the file if the index is missing.
  Future<List<Chapter>> chapters(Book book) async {
    final file = File(_indexPath(book.id));
    if (await file.exists()) {
      try {
        final data = jsonDecode(await file.readAsString());
        final raw = (data as Map<String, dynamic>)['chapters'] as List;
        final list = <Chapter>[];
        for (var i = 0; i < raw.length; i++) {
          list.add(Chapter.fromJson(i, raw[i] as List));
        }
        if (list.isNotEmpty) return list;
      } catch (_) {
        // fall through and rebuild
      }
    }
    final bookFile = BookFile(book.path);
    try {
      final chapters = await bookFile.scanChapters(encoding: book.encoding);
      await _writeIndex(book.id, chapters);
      book.chapterCount = chapters.length;
      _persistNow();
      return chapters;
    } finally {
      await bookFile.close();
    }
  }

  /// Re-reads the file with a different encoding and rebuilds the index.
  Future<List<Chapter>> changeEncoding(Book book, TextEncoding encoding) async {
    if (book.encoding == encoding) return chapters(book);
    book.encoding = encoding;
    book.encodingNote = null;
    final bookFile = BookFile(book.path);
    try {
      final chapters = await bookFile.scanChapters(encoding: encoding);
      await _writeIndex(book.id, chapters);
      book.chapterCount = chapters.length;
      book.chapterIndex = book.chapterIndex.clamp(0, chapters.length - 1).toInt();
      book.charOffset = 0;
      _persistNow();
      notifyListeners();
      return chapters;
    } finally {
      await bookFile.close();
    }
  }

  // -------------------------------------------------------------------------
  // Progress & settings
  // -------------------------------------------------------------------------

  void updateProgress(
    Book book, {
    required int chapterIndex,
    required int charOffset,
    required double percent,
  }) {
    book.chapterIndex = chapterIndex;
    book.charOffset = charOffset;
    book.percent = percent.clamp(0, 1).toDouble();
    book.lastOpenedAt = DateTime.now().millisecondsSinceEpoch;
    if (book.percent >= 0.999) book.finished = true;
    _schedulePersist();
  }

  void touch(Book book) {
    book.lastOpenedAt = DateTime.now().millisecondsSinceEpoch;
    _schedulePersist();
  }

  Future<void> remove(Book book) async {
    _books.remove(book);
    try {
      final file = File(book.path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
    _deleteIndexSync(book);
    _persistNow();
    notifyListeners();
  }

  void _deleteIndexSync(Book book) {
    try {
      final file = File(_indexPath(book.id));
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  void saveSettings() {
    _schedulePersist();
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 400), _persistNow);
  }

  void _persistNow() {
    _persistTimer?.cancel();
    _persistTimer = null;
    try {
      final payload = {
        'v': 1,
        'books': [for (final b in _books) b.toJson()],
      };
      File(_libraryPath).writeAsStringSync(jsonEncode(payload));
      File(_settingsPath).writeAsStringSync(jsonEncode(settings.toJson()));
    } catch (error) {
      debugPrint('Library.persist failed: $error');
    }
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    super.dispose();
  }
}

/// Best-effort extraction of title and author from a downloaded file name.
///
/// Covers the conventions that actually show up in Chinese novel downloads:
/// `《书名》作者.txt`, `[作者]书名.txt`, `书名 - 作者.txt`, `书名（作者）.txt`.
({String title, String author}) parseBookFileName(String rawName) {
  var name = rawName;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  name = name.trim();

  String clean(String value) => value
      .replaceAll(RegExp(r'[\[\]【】《》()（）]'), '')
      .replaceAll(RegExp(r'^(?:作者|作\s*者|by)[:：\s]+', caseSensitive: false), '')
      .replaceAll(RegExp(r'(?:全集|全本|完结|完結|精校|文字版|TXT|txt|下载|下载完)$'), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();

  // 《书名》...  (anything after the closing bracket is usually the author)
  final bracketTitle = RegExp(r'《([^》]{1,80})》').firstMatch(name);
  if (bracketTitle != null) {
    final title = clean(bracketTitle.group(1)!);
    final rest = clean(name.replaceFirst(RegExp(r'《[^》]*》'), ' '));
    return (title: title.isEmpty ? clean(name) : title, author: rest);
  }

  // [作者] 书名
  final bracketed = RegExp(r'^\s*[\[【]([^\]】]{1,40})[\]】]\s*(.+)$').firstMatch(name);
  if (bracketed != null) {
    final author = clean(bracketed.group(1)!);
    final title = clean(bracketed.group(2)!);
    if (title.isNotEmpty) return (title: title, author: author);
  }

  // 书名 - 作者
  final dashed = RegExp(r'^(.{1,80}?)\s*[-–—_]{1,2}\s*(.{1,40})$').firstMatch(name);
  if (dashed != null) {
    final title = clean(dashed.group(1)!);
    final author = clean(dashed.group(2)!);
    if (title.isNotEmpty && author.isNotEmpty) {
      return (title: title, author: author);
    }
  }

  // 书名（作者）
  final paren = RegExp(r'^(.{1,80}?)\s*[（(]([^)）]{1,30})[)）]\s*$').firstMatch(name);
  if (paren != null) {
    final title = clean(paren.group(1)!);
    final author = clean(paren.group(2)!);
    if (title.isNotEmpty && author.isNotEmpty) {
      return (title: title, author: author);
    }
  }

  final fallback = clean(name);
  return (title: fallback.isEmpty ? rawName : fallback, author: '');
}

/// Formats bytes for the shelf subtitle.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Decodes a file directly, used by tests and by the encoding preview screen.
Future<String> readWholeFile(String path, TextEncoding encoding) async {
  final bytes = await File(path).readAsBytes();
  return decodeBytes(Uint8List.fromList(bytes), encoding);
}
