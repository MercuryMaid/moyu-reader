import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/chapter.dart';
import '../core/document.dart';
import '../core/encoding.dart';
import '../core/library.dart';
import '../core/models.dart';
import '../core/paginator.dart';
import '../platform/native.dart';
import 'flow_reader.dart';
import 'reader_panels.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({super.key, required this.book, required this.library});

  final Book book;
  final Library library;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  static const double _chromeHeight = 28;
  Book get book => widget.book;
  ReaderSettings get _settings => widget.library.settings;
  ReaderTheme get _theme => ReaderTheme
      .all[_settings.themeIndex.clamp(0, ReaderTheme.all.length - 1)];
  Document? _doc;
  List<Chapter> get _chapters => _doc?.chapters ?? const [];
  int _chapterIndex = 0,
      _section = 0,
      _local = 0,
      _pageIndex = 0,
      _token = 0,
      _generation = 0;
  int _anchor = 0, _anchorOffset = 0;
  String _text = '';
  String? _error;
  PageLayout _layout = PageLayout.empty;
  Size _viewport = Size.zero;
  bool _ready = false, _menuVisible = false;
  double? _drag;
  String _highlight = '';
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyDisplay();
    _bootstrap();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _applyDisplay() {
    NativeBridge.setKeepScreenOn(_settings.keepAwake);
    NativeBridge.brightness(_settings.brightness);
    if (_settings.immersive)
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      widget.library.flush();
    } else {
      _applyDisplay();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    _token++;
    NativeBridge.setKeepScreenOn(false);
    NativeBridge.brightness(-1);
    if (_settings.immersive)
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    widget.library.flush();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final token = ++_token;
    try {
      final chapters = await widget.library.chapters(book);
      if (chapters.isEmpty) throw const FormatException('空文件');
      final doc = await Document.open(book.path, book.encoding, chapters);
      if (!mounted || token != _token) return;
      _doc = doc;
      _openAt(book.chapterIndex, book.charOffset);
    } catch (_) {
      _fail(token);
    }
  }

  void _fail(int token) {
    if (!mounted || token != _token) return;
    setState(() {
      _ready = false;
      _error = '正文读取失败，请检查书籍文件';
    });
  }

  void _onViewport(Size size) {
    if (size.isEmpty || size == _viewport) return;
    _viewport = size;
    if (!_ready) return;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _ready && _generation == generation)
        _openAt(book.chapterIndex, book.charOffset);
    });
  }

  void _openAt(int chapter, int offset) {
    final doc = _doc!;
    final part = doc.locate(chapter.clamp(0, _chapters.length - 1), offset);
    _openPart(part, offset - doc.sections[part].offset);
  }

  Future<void> _openPart(int index, int local, {bool last = false}) async {
    final doc = _doc!;
    final token = ++_token;
    setState(() {
      _ready = false;
      _error = null;
    });
    try {
      final text = await doc.read(index);
      if (!mounted || token != _token) return;
      if (_viewport.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && token == _token) _openPart(index, local, last: last);
        });
        return;
      }
      final part = doc.sections[index];
      _section = _anchor = index;
      _chapterIndex = part.chapter;
      _text = text;
      _local = _anchorOffset = local.clamp(0, text.length);
      _pageIndex = 0;
      if (!_settings.scroll) {
        _layout = Paginator.paginate(
            text: text,
            style: _textStyle(),
            width: _viewport.width,
            height: _viewport.height,
            textAlign: TextAlign.justify);
        _pageIndex = last
            ? _layout.pages.length - 1
            : _layout.pages
                .lastIndexWhere((p) => p.start <= _local)
                .clamp(0, _layout.pages.length - 1);
        _local = _layout.pages[_pageIndex].start;
      }
      setState(() {
        _ready = true;
        _generation++;
      });
      _record(
          text.length,
          !_settings.scroll &&
              index == doc.sections.length - 1 &&
              _pageIndex == _layout.pages.length - 1);
      if (!_settings.scroll && index + 1 < doc.sections.length) {
        unawaited(doc.read(index + 1).catchError((_) => ''));
      }
    } catch (_) {
      _fail(token);
    }
  }

  void _record(int length, bool end) {
    final part = _doc!.sections[_section];
    final pos =
        part.start + (part.end - part.start) * _local / math.max(1, length);
    widget.library.updateProgress(book,
        chapterIndex: part.chapter,
        charOffset: part.offset + _local,
        percent:
            end ? 1 : (pos / math.max(1, book.sizeBytes)).clamp(0.0, 0.9994));
  }

  void _scrollPosition(int i, int offset, int length, bool end) {
    if (!mounted || !_ready || !_settings.scroll) return;
    if (_section == i && _local == offset && (book.percent == 1) == end) return;
    _section = i;
    _local = offset;
    final previous = _chapterIndex;
    final percent = book.percent;
    _chapterIndex = _doc!.sections[i].chapter;
    _record(length, end);
    if (previous != _chapterIndex ||
        (percent * 1000).round() != (book.percent * 1000).round()) {
      setState(() {});
    }
  }

  void _turn(int delta) {
    if (!_ready || _settings.scroll) return;
    final next = _pageIndex + delta;
    if (next >= 0 && next < _layout.pages.length) {
      setState(() {
        _pageIndex = next;
        _local = _layout.pages[next].start;
      });
      _record(
          _text.length,
          _section == _doc!.sections.length - 1 &&
              next == _layout.pages.length - 1);
    } else if (_section + delta >= 0 &&
        _section + delta < _doc!.sections.length) {
      _openPart(_section + delta, 0, last: delta < 0);
    } else {
      _toast(delta > 0 ? '已经是最后一页了' : '已经是第一页了');
    }
  }

  ReadingMark get _here => ReadingMark(
      book.chapterIndex, book.charOffset, _chapters[book.chapterIndex].title);

  void _jump(ReadingMark mark, {bool remember = true, String highlight = ''}) {
    if (remember) {
      book.history.insert(0, _here);
      if (book.history.length > 10) book.history.removeLast();
    }
    _highlight = highlight;
    setState(() {
      _menuVisible = false;
    });
    _openAt(mark.chapter, mark.offset);
  }

  void _reflow() {
    widget.library.saveSettings();
    _openAt(book.chapterIndex, book.charOffset);
  }

  void _bumpFont(double delta) {
    _settings.bumpFont(delta);
    _reflow();
  }

  void _cycleTheme() {
    setState(() => _settings.themeIndex =
        (_settings.themeIndex + 1) % ReaderTheme.all.length);
    widget.library.saveSettings();
  }

  Future<void> _encoding() async {
    final chosen = await showModalBottomSheet<TextEncoding>(
        context: context,
        builder: (context) => SafeArea(
            child: SingleChildScrollView(
                child: RadioGroup<TextEncoding>(
                    groupValue: book.encoding,
                    onChanged: (v) => Navigator.pop(context, v),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const ListTile(
                          title: Text('文本编码'), subtitle: Text('切换后将尽量保留原文位置')),
                      for (final e in TextEncoding.manualChoices)
                        RadioListTile<TextEncoding>(
                            value: e, title: Text(e.label))
                    ])))));
    if (!mounted || chosen == null || chosen == book.encoding) return;
    final old = _doc!;
    final token = ++_token;
    setState(() {
      _ready = false;
      _menuVisible = false;
    });
    try {
      final doc = await widget.library.changeEncoding(book, old, chosen);
      if (!mounted || token != _token) return;
      _doc = doc;
      _highlight = '';
      _openAt(book.chapterIndex, book.charOffset);
      _toast('已切换为 ${chosen.label}');
    } catch (_) {
      if (!mounted) return;
      _toast('切换失败，请检查文件');
      _bootstrap();
    }
  }

  Future<void> _browse(PanelMode mode) async {
    setState(() => _menuVisible = false);
    final result = await showModalBottomSheet<ReadingMark>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) => ReaderBrowser(
            doc: _doc!, book: book, mode: mode, onSave: widget.library.flush));
    if (!mounted || result == null) return;
    _jump(result, highlight: mode == PanelMode.search ? result.preview : '');
  }

  Future<void> _appearance() async {
    setState(() => _menuVisible = false);
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => AppearancePanel(
            settings: _settings,
            onChanged: () {
              if (!mounted) return;
              _applyDisplay();
              _reflow();
            }));
    if (mounted) _applyDisplay();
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
    if (!_ready) return;
    if (_menuVisible) {
      setState(() => _menuVisible = false);
      return;
    }
    final width = _viewport.width;
    final x = details.localPosition.dx;
    if (x < width * 0.3) {
      _turn(-1);
    } else if (x > width * 0.7) {
      _turn(1);
    } else {
      setState(() => _menuVisible = true);
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -120) {
      _turn(1);
    } else if (velocity > 120) {
      _turn(-1);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  TextStyle _textStyle() => TextStyle(
        fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
        fontSize: _settings.fontSize,
        height: _settings.lineHeight,
        color: Color(_theme.foreground),
        letterSpacing: _settings.spacing,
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
                  if (!_settings.immersive) _buildHeader(theme),
                  Expanded(
                    child: Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: _settings.padding),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          _onViewport(
                            Size(constraints.maxWidth, constraints.maxHeight),
                          );
                          if (_error != null)
                            return Center(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                  Text(_error!,
                                      style: TextStyle(
                                          color: Color(theme.foreground))),
                                  TextButton(
                                      onPressed: () {
                                        _doc?.retry();
                                        _bootstrap();
                                      },
                                      child: const Text('重新加载')),
                                  TextButton(
                                      onPressed: () =>
                                          Navigator.maybePop(context),
                                      child: const Text('返回书架'))
                                ]));
                          if (_ready && _settings.scroll) {
                            return FlowReader(
                                key: ValueKey(_generation),
                                doc: _doc!,
                                anchor: _anchor,
                                text: _text,
                                localOffset: _anchorOffset,
                                width: _viewport.width,
                                style: _textStyle(),
                                highlight: _highlight,
                                onPosition: _scrollPosition,
                                onTap: () =>
                                    setState(() => _menuVisible = true));
                          }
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
                  if (!_settings.immersive) _buildFooter(theme),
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
              _settings.scroll
                  ? '连续滚动  ·  ${_chapterIndex + 1}/${_chapters.length} 章'
                  : total > 0
                      ? '${_pageIndex + 1}/$total'
                      : '',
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
    final page =
        _layout.pages[_pageIndex.clamp(0, _layout.pages.length - 1).toInt()];
    final chunk = _text;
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
                child: RichText(
                  text: highlighted(chunk, _textStyle(), _highlight),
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
    final count = _chapters.length;
    final fg = Color(theme.foreground);
    Widget action(IconData icon, String label, VoidCallback tap) => Expanded(
        child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: tap,
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 22, color: fg),
                  const SizedBox(height: 4),
                  Text(label, style: TextStyle(fontSize: 12, color: fg))
                ]))));
    return Positioned.fill(
        child: Stack(children: [
      Positioned.fill(
          child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _menuVisible = false),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.18)))),
      Align(
          alignment: Alignment.bottomCenter,
          child: Material(
              color: Color(theme.chrome),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      IconButton(
                          tooltip: '返回书架',
                          onPressed: () => Navigator.maybePop(context),
                          icon: Icon(Icons.arrow_back, color: fg)),
                      Expanded(
                          child: Text(
                              _chapters.isEmpty
                                  ? book.title
                                  : _chapters[_drag?.round() ?? _chapterIndex]
                                      .title,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: TextStyle(
                                  color: fg, fontWeight: FontWeight.w600))),
                      Text('${(book.percent * 100).toStringAsFixed(1)}%',
                          style: TextStyle(color: fg, fontSize: 12)),
                    ]),
                    if (count > 1)
                      Slider(
                          value: _drag ?? _chapterIndex.toDouble(),
                          max: (count - 1).toDouble(),
                          activeColor: fg,
                          onChanged: (v) => setState(() => _drag = v),
                          onChangeEnd: (v) {
                            setState(() => _drag = null);
                            if (v.round() != _chapterIndex)
                              _jump(ReadingMark(v.round(), 0, ''));
                          }),
                    Row(children: [
                      for (final scroll in [false, true])
                        Expanded(
                            child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                child: Material(
                                    borderRadius: BorderRadius.circular(12),
                                    color: scroll == _settings.scroll
                                        ? fg
                                        : Color(theme.background),
                                    child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () {
                                          setState(() => _menuVisible = false);
                                          if (scroll != _settings.scroll) {
                                            _settings.scroll = scroll;
                                            _reflow();
                                          }
                                        },
                                        child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 11),
                                            child: Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(
                                                      scroll
                                                          ? Icons.swap_vert
                                                          : Icons.swap_horiz,
                                                      size: 18,
                                                      color: scroll ==
                                                              _settings.scroll
                                                          ? Color(
                                                              theme.background)
                                                          : fg),
                                                  const SizedBox(width: 6),
                                                  Text(scroll ? '连续滚动' : '左右翻页',
                                                      style: TextStyle(
                                                          fontSize: 14,
                                                          color: scroll ==
                                                                  _settings
                                                                      .scroll
                                                              ? Color(theme
                                                                  .background)
                                                              : fg))
                                                ])))))),
                    ]),
                    const SizedBox(height: 6),
                    Row(children: [
                      action(
                          Icons.list, '目录', () => _browse(PanelMode.contents)),
                      action(
                          Icons.search, '搜索', () => _browse(PanelMode.search)),
                      action(Icons.bookmark_outline, '书签',
                          () => _browse(PanelMode.marks)),
                      action(Icons.undo, '回退', () {
                        if (book.history.isEmpty) {
                          _toast('暂无跳转记录');
                          return;
                        }
                        _jump(book.history.removeAt(0), remember: false);
                      }),
                      action(Icons.translate, '编码', _encoding),
                    ]),
                    Row(children: [
                      action(Icons.text_decrease, 'A-', () => _bumpFont(-1)),
                      action(Icons.text_increase, 'A+', () => _bumpFont(1)),
                      action(Icons.palette_outlined, '主题', _cycleTheme),
                      action(Icons.tune, '排版', _appearance),
                      action(
                          _settings.immersive
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          _settings.immersive ? '退出全屏' : '全屏', () {
                        setState(() {
                          _settings.immersive = !_settings.immersive;
                          _menuVisible = false;
                        });
                        SystemChrome.setEnabledSystemUIMode(_settings.immersive
                            ? SystemUiMode.immersiveSticky
                            : SystemUiMode.edgeToEdge);
                        widget.library.saveSettings();
                      }),
                    ])
                  ]))))
    ]));
  }
}
