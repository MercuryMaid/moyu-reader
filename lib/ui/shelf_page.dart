import 'package:material_ui/material_ui.dart';

import '../core/library.dart';
import '../core/models.dart';
import '../platform/native.dart';
import 'reader_page.dart';

class ShelfPage extends StatefulWidget {
  const ShelfPage({super.key, required this.library});

  final Library library;

  @override
  State<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends State<ShelfPage> {
  final _queue = <String>[];
  String _filter = '';
  bool _searching = false;
  int _sort = 0;
  bool _importing = false;
  double _progress = 0;
  String _stage = '';

  @override
  void initState() {
    super.initState();
    NativeBridge.incomingFile.addListener(_onIncomingFile);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkPendingFile());
  }

  @override
  void dispose() {
    NativeBridge.incomingFile.removeListener(_onIncomingFile);
    super.dispose();
  }

  void _onIncomingFile() {
    final path = NativeBridge.incomingFile.value;
    if (path == null) return;
    NativeBridge.incomingFile.value = null;
    _importPath(path);
  }

  Future<void> _checkPendingFile() async {
    while (mounted) {
      final path = await NativeBridge.takePendingFile();
      if (!mounted || path == null) return;
      await _importPath(path);
    }
  }

  Future<void> _pickAndImport() async {
    if (_importing) return;
    try {
      final path = await NativeBridge.pickAndImport();
      if (mounted && path != null) await _importPath(path);
    } catch (error) {
      if (mounted) _toast('导入失败，请检查文件是否可读');
    }
  }

  Future<void> _importPath(String path) async {
    if (_importing) {
      _queue.add(path);
      return;
    }
    setState(() {
      _importing = true;
      _progress = 0;
      _stage = '正在识别编码…';
    });
    try {
      final outcome = await widget.library.importFile(
        path,
        onProgress: (value) {
          if (!mounted) return;
          setState(() {
            _progress = value;
            _stage = value >= 1 ? '整理完成' : '正在解析章节 ${(value * 100).round()}%';
          });
        },
      );
      if (!mounted) return;
      _toast(outcome.duplicate
          ? '《${outcome.book.title}》已经在书架里了'
          : '已导入《${outcome.book.title}》· ${outcome.book.chapterCount} 章');
    } catch (error) {
      if (mounted) _toast('导入失败：$error');
    } finally {
      if (mounted) {
        setState(() => _importing = false);
        if (_queue.isNotEmpty) await _importPath(_queue.removeAt(0));
      }
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(Book book) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(book: book, library: widget.library),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _confirmDelete(Book book) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移出书架'),
        content: Text('删除《${book.title}》及其阅读进度？仅删除应用内副本，保留手机上的源文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.library.remove(book);
      if (mounted) _toast('已删除');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                    hintText: '书名或作者', border: InputBorder.none),
                onChanged: (s) =>
                    setState(() => _filter = s.trim().toLowerCase()))
            : const Text('书架'),
        centerTitle: false,
        actions: [
          IconButton(
              tooltip: _searching ? '关闭搜索' : '搜索书架',
              onPressed: () => setState(() {
                    _searching = !_searching;
                    _filter = '';
                  }),
              icon: Icon(_searching ? Icons.close : Icons.search)),
          if (!_searching)
            PopupMenuButton<int>(
                tooltip: '排序',
                initialValue: _sort,
                icon: const Icon(Icons.sort),
                onSelected: (v) => setState(() => _sort = v),
                itemBuilder: (_) => const [
                      PopupMenuItem(value: 0, child: Text('最近阅读')),
                      PopupMenuItem(value: 1, child: Text('最近导入')),
                      PopupMenuItem(value: 2, child: Text('按书名')),
                    ]),
          IconButton(
            tooltip: '导入 TXT',
            onPressed: _importing ? null : _pickAndImport,
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      floatingActionButton: ListenableBuilder(
        listenable: widget.library,
        builder: (context, _) => FloatingActionButton.extended(
          onPressed: _importing ? null : _pickAndImport,
          icon: const Icon(Icons.file_open_outlined),
          label: const Text('导入'),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: ListenableBuilder(
              listenable: widget.library,
              builder: (context, _) {
                final books = widget.library.sorted;
                if (books.isEmpty) return _EmptyShelf(onImport: _pickAndImport);
                if (_filter.isNotEmpty)
                  books.removeWhere((b) => !('${b.title} ${b.author}')
                      .toLowerCase()
                      .contains(_filter));
                if (books.isEmpty) return const Center(child: Text('没有找到匹配的书'));
                if (_sort == 1)
                  books.sort((a, b) => b.importedAt.compareTo(a.importedAt));
                if (_sort == 2)
                  books.sort((a, b) => a.title.compareTo(b.title));
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
                  itemCount: books.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (context, index) => _BookTile(
                    book: books[index],
                    onTap: () => _open(books[index]),
                    onLongPress: () => _confirmDelete(books[index]),
                  ),
                );
              },
            ),
          ),
          if (_importing)
            Positioned.fill(
              child: ColoredBox(
                color: scheme.scrim.withValues(alpha: 0.35),
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: SizedBox(
                        width: 240,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('正在导入'),
                            const SizedBox(height: 16),
                            LinearProgressIndicator(
                              value: _progress > 0 ? _progress : null,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _stage,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_stories_outlined,
                size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text('书架是空的', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '选择手机里的 TXT 文件导入；\n也可以在其他应用里「用其他应用打开」这个 TXT。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('选择 TXT 文件'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({
    required this.book,
    required this.onTap,
    required this.onLongPress,
  });

  final Book book;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  static const List<int> _palette = [
    0xFF8D6E63,
    0xFF546E7A,
    0xFF7E57C2,
    0xFF26A69A,
    0xFFEF6C00,
    0xFF5C6BC0,
    0xFF66BB6A,
    0xFFEC407A,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = Color(_palette[book.title.hashCode.abs() % _palette.length]);
    final percent = (book.percent * 100).clamp(0, 100).toDouble();
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 46,
              height: 62,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(6),
              ),
              alignment: Alignment.center,
              child: Text(
                book.title.isEmpty ? '?' : book.title.substring(0, 1),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (book.author.isNotEmpty) book.author,
                      '${book.chapterCount} 章',
                      formatBytes(book.sizeBytes),
                      book.encoding.label,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: book.percent,
                            minHeight: 3,
                            backgroundColor:
                                theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        book.finished
                            ? '已读完'
                            : '${percent.toStringAsFixed(percent < 10 ? 1 : 0)}%',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
