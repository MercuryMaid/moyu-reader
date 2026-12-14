import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'chapter.dart';
import 'encoding.dart';

/// Random-access reader over one book file.
///
/// Keeps a single [RandomAccessFile] open and reads only the byte ranges the
/// reader actually needs, so a 50 MB book never becomes a 50 MB string.
class BookFile {
  BookFile(this.path);

  final String path;
  RandomAccessFile? _handle;
  int? _length;

  Future<int> get length async => _length ??= await File(path).length();

  Future<RandomAccessFile> _open() async {
    final existing = _handle;
    if (existing != null) return existing;
    return _handle = await File(path).open();
  }

  /// Read `[start, end)` as raw bytes. Clamped to the file bounds.
  Future<Uint8List> readBytes(int start, int end) async {
    final total = await length;
    final from = start.clamp(0, total).toInt();
    final to = end.clamp(from, total).toInt();
    if (to <= from) return Uint8List(0);
    final raf = await _open();
    await raf.setPosition(from);
    final bytes = await raf.read(to - from);
    return bytes;
  }

  /// Read `[start, end)` and decode it into text.
  Future<String> readText(
    int start,
    int end, {
    TextEncoding encoding = TextEncoding.utf8,
  }) async {
    final bytes = await readBytes(start, end);
    return decodeBytes(bytes, encoding);
  }

  /// Sniff the encoding using the head of the file.
  Future<EncodingGuess> detect({int sampleBytes = 512 * 1024}) async {
    final head = await readBytes(0, sampleBytes);
    return detectEncoding(head);
  }

  /// Scan the whole file and produce the chapter list.
  Future<List<Chapter>> scanChapters({
    required TextEncoding encoding,
    void Function(double progress)? onProgress,
    int chunkSize = 256 * 1024,
  }) async {
    final total = await length;
    if (total >= 1024 * 1024) {
      final port = ReceivePort();
      port.listen((v) => onProgress?.call(v as double));
      try {
        return await _scanLarge(
            path, encoding, total, chunkSize, port.sendPort);
      } finally {
        port.close();
      }
    }
    final scanner = ChapterScanner(encoding: encoding);
    var offset = 0;
    while (offset < total) {
      final bytes = await readBytes(offset, offset + chunkSize);
      if (bytes.isEmpty) break;
      scanner.addBytes(bytes, offset);
      offset += bytes.length;
      onProgress?.call(total == 0 ? 1 : offset / total);
    }
    return scanner.finish(total);
  }

  Future<void> close() async {
    final handle = _handle;
    _handle = null;
    await handle?.close();
  }
}

// Keep file handles and UI callbacks out of the isolate capture.
Future<List<Chapter>> _scanLarge(String path, TextEncoding encoding, int total,
        int size, SendPort progress) =>
    Isolate.run(() {
      final f = File(path).openSync();
      try {
        final scanner = ChapterScanner(encoding: encoding);
        var pos = 0;
        while (pos < total) {
          final bytes = f.readSync(size);
          if (bytes.isEmpty) throw const FileSystemException('书籍读取中断');
          scanner.addBytes(bytes, pos);
          pos += bytes.length;
          progress.send(pos / total);
        }
        return scanner.finish(total);
      } finally {
        f.closeSync();
      }
    });
