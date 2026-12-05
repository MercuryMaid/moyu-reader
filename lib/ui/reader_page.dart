import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/chapter.dart';
import '../core/encoding.dart';
import '../core/library.dart';
import '../core/models.dart';
import '../core/paginator.dart';
import '../core/text_store.dart';
import '../platform/native.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.book, required this.library});

  final Book book;
  final Library library;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  static const double _chromeHeight = 28;

  late final BookFile _file = BookFile(widget.book.path);

  List<Chapter> _chapters = const [];
  int _chapterIndex = 0;
  String _chapterText = '';
  ChunkedText _chunked = const ChunkedText([''], [0]);
  int _chunkIndex = 0;
  PageLayout _layout = PageLayout.empty;
  int _pageIndex = 0;
  Size _viewport = Size.zero;
  bool _ready = false;
  bool _menuVisible = false;
  int _pendingOffset = 0;
  bool _jumpToLastPage = false;
  int _token = 0;
  final Map<String, String> _chapterCache = {};

  ReaderSettings get _settings => widget.library.settings;

  ReaderTheme get _theme =>
      ReaderTheme.all[_settings.themeIndex.clamp(0, ReaderTheme.all.length - 1).toInt()];

  @override
  void initState() {
    super.initState();
    NativeBridge.setKeepScreenOn(true);
    _bootstrap();
  }

  @override
  void dispose() {
    _file.close();
    NativeBridge.setKeepScreenOn(false);
    widget.library.saveSettings();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------

  Future<void> _bootstrap() async {
    List<Chapter> chapters;
    try {
      chapters = await widget.library.chapters(widget.book);
    } catch (error) {
      chapters = const [];
    }
    if (!mounted) return;
    if (chapters.isEmpty) {
      chapters = [
        Chapter(
          index: 0,
          title: '正文',
          byteStart: 0,
          byteEnd: widget.book.sizeBytes,
        ),
      ];
    }
    setState(() {
      _chapters = chapters;
      _chapterIndex = widget.book.chapterIndex.clamp(0, chapters.length - 1).toInt();
      _pendingOffset = widget.book.charOffset;
      _ready = true;
    });
    widget.library.touch(widget.book);
    _schedulePaginate();
  }

  void _schedulePaginate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _paginate();
    });
  }

  Future<String> _loadChapterText(Chapter chapter) async {
    final key = '${widget.book.encoding.name}:${chapter.index}';
    final cached = _chapterCache[key];
    if (cached != null) return cached;
    final text = await _file.readText(
      chapter.byteStart,
      chapter.byteEnd,
      encoding: widget.book.encoding,
    );
    _chapterCache[key] = text;
    if (_chapterCache.length > 8) {
      _chapterCache.remove(_chapterCache.keys.first);
    }
    return text;
  }

  Future<void> _paginate() async {
    if (!_ready || _viewport.isEmpty || _chapters.isEmpty) return;
    final token = ++_token;
    final chapter = _chapters[_chapterIndex.clamp(0, _chapters.length - 1).toInt()];

    String text;
    try {
      text = await _loadChapterText(chapter);
    } catch (error) {
      if (!mounted || token != _token) return;
      setState(() {
        _chapterText = '这一段读不出来：$error';
        _layout = PageLayout.empty;
      });
      return;
    }
    if (!mounted || token != _token) return;

    final chunked = ChunkedText.split(text);
    final target = _pendingOffset;
    final chunkIndex = chunked.chunkIndexForOffset(target);
    final local = (target - chunked.starts[chunkIndex])
        .clamp(0, chunked.chunks[chunkIndex].length).toInt();
    final layout = Paginator.paginate(
      text: chunked.chunks[chunkIndex],
      style: _textStyle(),
      width: _viewport.width,
      height: _viewport.height,
      textAlign: TextAlign.justify,
    );
    var page = 0;
    for (var i = 0; i < layout.pages.length; i++) {
      if (layout.pages[i].start <= local) {
        page = i;
      } else {
        break;
      }
    }
    if (_jumpToLastPage) {
      page = layout.pages.length - 1;
      _jumpToLastPage = false;
    }
    setState(() {
      _chapterText = text;
      _chunked = chunked;
      _chunkIndex = chunkIndex;
      _layout = layout;
      _pageIndex = page.clamp(0, layout.pages.length - 1).toInt();
    });
    _saveProgress();
  }

  // ---------------------------------------------------------------------------
  // Position bookkeeping
  // ---------------------------------------------------------------------------

  int _currentOffset() {
    if (_layout.pages.isEmpty) return _pendingOffset;
    final page = _pageIndex.clamp(0, _layout.pages.length - 1).toInt();
    final base =
        _chunkIndex < _chunked.starts.length ? _chunked.starts[_chunkIndex] : 0;
    return base + _layout.pages[page].start;
  }

  void _saveProgress() {
    if (_chapters.isEmpty || _layout.pages.isEmpty) return;
    final chapter = _chapters[_chapterIndex.clamp(0, _chapters.length - 1).toInt()];
    final offset = _currentOffset();
    final chapterChars = _chapterText.length;
    final fraction =
        chapterChars == 0 ? 0.0 : (offset / chapterChars).clamp(0.0, 1.0).toDouble();
    final bytePosition = chapter.byteStart + (fraction * chapter.byteLength);
    final total = widget.book.sizeBytes;
    final percent = total == 0 ? 0.0 : (bytePosition / total).clamp(0.0, 1.0).toDouble();
    widget.library.updateProgress(
      widget.book,
      chapterIndex: _chapterIndex,
      charOffset: offset,
      percent: percent,
    );
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------

  void _next() {
    if (!_ready || _layout.pages.isEmpty) return;
    if (_pageIndex + 1 < _layout.pages.length) {
      setState(() => _pageIndex++);
      _saveProgress();
      return;
    }
    if (_chunkIndex + 1 < _chunked.length) {
      _pendingOffset = _chunked.starts[_chunkIndex + 1];
      _schedulePaginate();
      return;
    }
    if (_chapterIndex + 1 < _chapters.length) {
      _goChapter(_chapterIndex + 1, 0);
      return;
    }
    _toast('已经是最后一页了');
  }

  void _previous() {
    if (!_ready || _layout.pages.isEmpty) return;
    if (_pageIndex > 0) {
      setState(() => _pageIndex--);
      _saveProgress();
      return;
    }
    if (_chunkIndex > 0) {
      _pendingOffset = _chunked.starts[_chunkIndex - 1];
      _jumpToLastPage = true;
      _schedulePaginate();
      return;
    }
    if (_chapterIndex > 0) {
      _goChapter(_chapterIndex - 1, -1);
      return;
    }
    _toast('已经是第一页了');
  }

  void _goChapter(int index, int offset) {
    if (index < 0 || index >= _chapters.length) return;
    setState(() {
      _chapterIndex = index;
      _pendingOffset = offset < 0 ? 0 : offset;
      _jumpToLastPage = offset < 0;
      _layout = PageLayout.empty;
      _pageIndex = 0;
      _chapterText = '';
    });
    _schedulePaginate();
  }

  // ---------------------------------------------------------------------------
  // Viewport
  // ---------------------------------------------------------------------------

  void _onViewport(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if (size == _viewport) return;
    final hadLayout = _layout.pages.isNotEmpty;
    _viewport = size;
    if (!_ready) return;
    if (hadLayout) _pendingOffset = _currentOffset();
    _schedulePaginate();
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  void _bumpFont(double delta) {
    final before = _currentOffset();
    setState(() {
      _settings.bumpFont(delta);
      _layout = PageLayout.empty;
    });
    _pendingOffset = before;
    widget.library.saveSettings();
    _schedulePaginate();
  }

  void _cycleTheme() {
    setState(() {
      _settings.themeIndex = (_settings.themeIndex + 1) % ReaderTheme.all.length;
    });
    widget.library.saveSettings();
  }

  Future<void> _showEncodingMenu() async {
    final chosen = await showModalBottomSheet<TextEncoding>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('文本编码（乱码时切换）'),
              ),
            ),
            for (final encoding in TextEncoding.manualChoices)
              RadioListTile<TextEncoding>(
                value: encoding,
                groupValue: widget.book.encoding,
                title: Text(encoding.label),
                onChanged: (value) => Navigator.pop(context, value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (chosen == null || chosen == widget.book.encoding) return;
    await _applyEncoding(chosen);
  }

  Future<void> _applyEncoding(TextEncoding encoding) async {
    setState(() {
      _ready = false;
      _layout = PageLayout.empty;
      _chapterText = '';
    });
    try {
      final chapters = await widget.library.changeEncoding(widget.book, encoding);
      if (!mounted) return;
      setState(() {
        _chapters = chapters.isEmpty
            ? [
                Chapter(
                  index: 0,
                  title: '正文',
                  byteStart: 0,
                  byteEnd: widget.book.sizeBytes,
                )
              ]
            : chapters;
        _chapterIndex = 0;
        _pendingOffset = 0;
        _jumpToLastPage = false;
        _pageIndex = 0;
        _chapterCache.clear();
        _ready = true;
      });
      _schedulePaginate();
      _toast('已切换为 ${encoding.label}');
    } catch (error) {
      if (!mounted) return;
      setState(() => _ready = true);
      _toast('切换失败：$error');
    }
  }

  void _showChapters() {
    setState(() => _menuVisible = false);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.62,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '目录 · 共 ${_chapters.length} 章',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: _chapters.length,
                itemBuilder: (context, index) => ListTile(
                  dense: true,
                  selected: index == _chapterIndex,
                  title: Text(
                    _chapters[index].title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _goChapter(index, 0);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 1400),
      ));
  }

  // ---------------------------------------------------------------------------
  // Input
  // ---------------------------------------------------------------------------

  void _onTapUp(TapUpDetails details) {
    if (_menuVisible) {
      setState(() => _menuVisible = false);
      return;
    }
    final width = _viewport.width;
    final x = details.localPosition.dx;
    if (x < width * 0.3) {
      _previous();
    } else if (x > width * 0.7) {
      _next();
    } else {
      setState(() => _menuVisible = true);
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -120) {
      _next();
    } else if (velocity > 120) {
      _previous();
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  TextStyle _textStyle() => TextStyle(
        fontSize: _settings.fontSize,
        height: _settings.lineHeight,
        color: Color(_theme.foreground),
        letterSpacing: 0.2,
      );

  @override
  Widget build(BuildContext context) {
    final theme = _theme;
    final background = Color(theme.background);
    return MediaQuery.withNoTextScaling(
      child: Scaffold(
        backgroundColor: background,
        body: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _buildHeader(theme),
                  Expanded(
                    child: Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: _settings.padding),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          _onViewport(
                            Size(constraints.maxWidth, constraints.maxHeight),
                          );
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: _onTapUp,
                            onHorizontalDragEnd: _onDragEnd,
                            child: _buildPage(theme),
                          );
                        },
                      ),
                    ),
                  ),
                  _buildFooter(theme),
                ],
              ),
              if (_menuVisible) _buildMenu(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ReaderTheme theme) {
    final muted = Color(theme.foreground).withValues(alpha: 0.42);
    final title = _chapters.isEmpty
        ? widget.book.title
        : _chapters[_chapterIndex.clamp(0, _chapters.length - 1).toInt()].title;
    return SizedBox(
      height: _chromeHeight,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: _settings.padding),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: muted),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${(widget.book.percent * 100).toStringAsFixed(1)}%',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(ReaderTheme theme) {
    final muted = Color(theme.foreground).withValues(alpha: 0.42);
    final total = _layout.pages.length;
    final now = DateTime.now();
    final clock =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    return SizedBox(
      height: _chromeHeight,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: _settings.padding),
        child: Row(
          children: [
            Text(
              total > 0 ? '${_pageIndex + 1}/$total' : '',
              style: TextStyle(fontSize: 11, color: muted),
            ),
            const Spacer(),
            Text(clock, style: TextStyle(fontSize: 11, color: muted)),
          ],
        ),
      ),
    );
  }

  Widget _buildPage(ReaderTheme theme) {
    final muted = Color(theme.foreground).withValues(alpha: 0.35);
    if (!_ready || _layout.pages.isEmpty) {
      return Center(
        child: Text('正在排版…', style: TextStyle(fontSize: 13, color: muted)),
      );
    }
    final page = _layout.pages[_pageIndex.clamp(0, _layout.pages.length - 1).toInt()];
    final chunk = _chunked.chunks[_chunkIndex];
    // Clip exactly at the bottom of the last line that belongs to this page.
    // Clipping at the full viewport instead would leave the first line of the
    // next page half visible along the bottom edge.
    final visibleHeight = math.min(_viewport.height, page.bottom - page.top);
    return Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: _viewport.width,
        height: visibleHeight,
        child: ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: 0,
                top: -page.top,
                width: _viewport.width,
                height: _layout.height,
                child: Text(
                  chunk,
                  style: _textStyle(),
                  textAlign: TextAlign.justify,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMenu(ReaderTheme theme) {
    final chapters = _chapters.length;
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _menuVisible = false),
        child: Container(
          color: Colors.black.withValues(alpha: 0.12),
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: double.infinity,
              color: Color(theme.chrome),
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (chapters > 1)
                    Slider(
                      value: _chapterIndex
                          .toDouble()
                          .clamp(0, (chapters - 1).toDouble()).toDouble(),
                      max: (chapters - 1).toDouble(),
                      onChanged: (value) {
                        final target = value.round();
                        if (target == _chapterIndex) return;
                        _goChapter(target, 0);
                      },
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _MenuAction(
                        icon: Icons.list,
                        label: '目录',
                        onTap: _showChapters,
                      ),
                      _MenuAction(
                        icon: Icons.text_decrease,
                        label: 'A-',
                        onTap: () => _bumpFont(-1),
                      ),
                      _MenuAction(
                        icon: Icons.text_increase,
                        label: 'A+',
                        onTap: () => _bumpFont(1),
                      ),
                      _MenuAction(
                        icon: Icons.palette_outlined,
                        label: '主题',
                        onTap: _cycleTheme,
                      ),
                      _MenuAction(
                        icon: Icons.translate,
                        label: '编码',
                        onTap: _showEncodingMenu,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuAction extends StatelessWidget {
  const _MenuAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}
