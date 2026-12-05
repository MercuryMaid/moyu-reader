import 'encoding.dart';

/// A book on the shelf plus its last reading position.
///
/// Position is stored as (chapter index + character offset inside that
/// chapter), which stays valid across font size changes and re-pagination.
class Book {
  Book({
    required this.id,
    required this.title,
    required this.path,
    required this.sizeBytes,
    required this.encoding,
    required this.chapterCount,
    required this.importedAt,
    this.author = '',
    this.lastOpenedAt = 0,
    this.chapterIndex = 0,
    this.charOffset = 0,
    this.percent = 0,
    this.finished = false,
    this.encodingNote,
  });

  final String id;
  String title;
  String author;
  final String path;
  final int sizeBytes;
  TextEncoding encoding;
  int chapterCount;
  final int importedAt;
  int lastOpenedAt;
  int chapterIndex;
  int charOffset;
  double percent;
  bool finished;
  String? encodingNote;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': author,
        'path': path,
        'size': sizeBytes,
        'enc': encoding.name,
        'note': encodingNote,
        'chapters': chapterCount,
        'importedAt': importedAt,
        'lastOpenedAt': lastOpenedAt,
        'chapterIndex': chapterIndex,
        'charOffset': charOffset,
        'percent': percent,
        'finished': finished,
      };

  static Book fromJson(Map<String, dynamic> json) => Book(
        id: json['id'] as String,
        title: json['title'] as String? ?? '未命名',
        author: json['author'] as String? ?? '',
        path: json['path'] as String,
        sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
        encoding: TextEncoding.byName(json['enc'] as String?),
        encodingNote: json['note'] as String?,
        chapterCount: (json['chapters'] as num?)?.toInt() ?? 0,
        importedAt: (json['importedAt'] as num?)?.toInt() ?? 0,
        lastOpenedAt: (json['lastOpenedAt'] as num?)?.toInt() ?? 0,
        chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
        charOffset: (json['charOffset'] as num?)?.toInt() ?? 0,
        percent: (json['percent'] as num?)?.toDouble() ?? 0,
        finished: json['finished'] as bool? ?? false,
      );

  Book copy() => Book.fromJson(toJson());
}

/// Reader appearance settings, persisted so they survive restarts.
class ReaderSettings {
  ReaderSettings({
    this.fontSize = 19,
    this.lineHeight = 1.75,
    this.themeIndex = 0,
    this.padding = 20,
  });

  double fontSize;
  double lineHeight;
  int themeIndex;
  double padding;

  static const double minFontSize = 14;
  static const double maxFontSize = 34;

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'themeIndex': themeIndex,
        'padding': padding,
      };

  static ReaderSettings fromJson(Map<String, dynamic> json) => ReaderSettings(
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 19,
        lineHeight: (json['lineHeight'] as num?)?.toDouble() ?? 1.75,
        themeIndex: (json['themeIndex'] as num?)?.toInt() ?? 0,
        padding: (json['padding'] as num?)?.toDouble() ?? 20,
      );

  void bumpFont(double delta) {
    fontSize = (fontSize + delta).clamp(minFontSize, maxFontSize).toDouble();
  }
}

class ReaderTheme {
  const ReaderTheme(this.name, this.background, this.foreground, this.chrome);

  final String name;
  final int background;
  final int foreground;
  final int chrome;

  static const List<ReaderTheme> all = [
    ReaderTheme('米黄', 0xFFF3E9D2, 0xFF3A2E1F, 0xFFE7DBC2),
    ReaderTheme('纸白', 0xFFFAFAF7, 0xFF232323, 0xFFEDEDE8),
    ReaderTheme('夜间', 0xFF121212, 0xFF9A9A9A, 0xFF1E1E1E),
  ];
}
