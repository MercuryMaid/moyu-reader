import 'dart:async';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../core/document.dart';
import '../core/models.dart';
import '../platform/native.dart';
import 'flow_reader.dart';

enum PanelMode { contents, search, marks }

class ReaderBrowser extends StatefulWidget {
  const ReaderBrowser(
      {super.key,
      required this.doc,
      required this.book,
      required this.mode,
      required this.onSave});
  final Document doc;
  final Book book;
  final PanelMode mode;
  final VoidCallback onSave;
  @override
  State<ReaderBrowser> createState() => _ReaderBrowserState();
}

class _ReaderBrowserState extends State<ReaderBrowser> {
  String _query = '';
  final _input = TextEditingController();
  late final _scroll = ScrollController(
      initialScrollOffset: widget.mode == PanelMode.contents
          ? math.max(0, widget.book.chapterIndex - 2) * 52.0
          : 0);
  StreamSubscription<ReadingMark>? _subscription;
  final _results = <ReadingMark>[];
  bool _busy = false;
  String _status = '输入关键词后按搜索';
  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _subscription?.cancel();
    super.dispose();
  }

  void _search(String value) {
    _subscription?.cancel();
    setState(() {
      _query = value.trim();
      _busy = _query.isNotEmpty;
      _results.clear();
      _status = '输入关键词后按搜索';
    });
    if (!_busy) return;
    _subscription = widget.doc.search(_query).take(300).listen((item) {
      if (mounted) setState(() => _results.add(item));
    }, onDone: () {
      if (mounted)
        setState(() {
          _busy = false;
          _status = _results.isEmpty
              ? '没有匹配内容'
              : _results.length == 300
                  ? '仅显示前 300 条，请缩小范围'
                  : '共 ${_results.length} 处';
        });
    }, onError: (Object e) {
      if (mounted)
        setState(() {
          _busy = false;
          _status = '搜索失败，请检查源文件';
        });
    }, cancelOnError: true);
  }

  Future<void> _add() async {
    final b = widget.book;
    final ch = b.chapterIndex, pos = b.charOffset;
    final i = widget.doc.locate(ch, pos);
    try {
      final text = await widget.doc.read(i);
      if (!mounted) return;
      final local = (pos - widget.doc.sections[i].offset).clamp(0, text.length);
      final preview =
          text.substring(local, math.min(local + 42, text.length)).trim();
      setState(() {
        b.marks.removeWhere((m) => m.chapter == ch && m.offset == pos);
        b.marks.insert(0, ReadingMark(ch, pos, preview));
      });
      widget.onSave();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('书签添加失败')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final chapters = widget.doc.chapters;
    final toc = widget.mode == PanelMode.contents;
    final marks = widget.mode == PanelMode.marks;
    final items = marks ? book.marks : _results;
    final filtered = toc
        ? chapters.where((c) => c.title.contains(_query)).toList()
        : const [];
    return Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.74,
            child: SafeArea(
                child: Column(children: [
              ListTile(
                  title: Text(toc
                      ? '目录 · 共 ${chapters.length} 章'
                      : marks
                          ? '我的书签'
                          : '全文搜索'),
                  trailing: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context))),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: marks
                      ? FilledButton.tonalIcon(
                          onPressed: _add,
                          icon: const Icon(Icons.bookmark_add_outlined),
                          label: const Text('添加当前位置'))
                      : TextField(
                          controller: _input,
                          autofocus: !toc,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                              isDense: true,
                              border: const OutlineInputBorder(),
                              hintText: toc ? '筛选章节' : '搜索本书正文',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: toc
                                  ? null
                                  : IconButton(
                                      tooltip: '开始搜索',
                                      onPressed: () {
                                        FocusScope.of(context).unfocus();
                                        _search(_input.text);
                                      },
                                      icon: const Icon(Icons.arrow_forward))),
                          onChanged: (s) {
                            if (toc) {
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              setState(() => _query = s.trim());
                            } else if (s.trim() != _query) {
                              _search('');
                            }
                          },
                          onSubmitted: toc ? null : _search)),
              const SizedBox(height: 8),
              if (!toc && !marks)
                _busy ? const LinearProgressIndicator() : Text(_status),
              if (marks && items.isEmpty) const Text('还没有书签'),
              if (toc && filtered.isEmpty) const Text('没有匹配的章节'),
              Expanded(
                  child: ListView.builder(
                      controller: _scroll,
                      itemCount: toc ? filtered.length : items.length,
                      itemExtent: toc ? 52 : null,
                      itemBuilder: (context, i) {
                        if (toc) {
                          final ch = filtered[i];
                          return ListTile(
                              dense: true,
                              selected: ch.index == book.chapterIndex,
                              title: Text(ch.title,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              onTap: () => Navigator.pop(
                                  context, ReadingMark(ch.index, 0, '')));
                        }
                        final m = items[i];
                        return ListTile(
                            title: Text(
                                chapters[
                                        m.chapter.clamp(0, chapters.length - 1)]
                                    .title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            subtitle: Text.rich(
                                highlighted(
                                    m.preview,
                                    Theme.of(context).textTheme.bodySmall!,
                                    marks ? '' : _query),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            trailing: marks
                                ? IconButton(
                                    tooltip: '删除书签',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () {
                                      setState(() => items.removeAt(i));
                                      widget.onSave();
                                    })
                                : null,
                            onTap: () => Navigator.pop(
                                context,
                                marks
                                    ? m
                                    : ReadingMark(
                                        m.chapter, m.offset, _query)));
                      }))
            ]))));
  }
}

class AppearancePanel extends StatefulWidget {
  const AppearancePanel(
      {super.key, required this.settings, required this.onChanged});
  final ReaderSettings settings;
  final VoidCallback onChanged;
  @override
  State<AppearancePanel> createState() => _AppearancePanelState();
}

class _AppearancePanelState extends State<AppearancePanel> {
  @override
  Widget build(BuildContext context) {
    final prefs = widget.settings;
    Widget slider(String name, double value, double min, double max, int steps,
        ValueChanged<double> change,
        {bool brightness = false}) {
      return Row(children: [
        SizedBox(width: 56, child: Text(name)),
        Expanded(
            child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: steps,
                onChanged: (v) {
                  setState(() => change(v));
                  if (brightness) NativeBridge.brightness(v);
                },
                onChangeEnd: (_) => widget.onChanged())),
        SizedBox(
            width: 46,
            child: Text(brightness
                ? '${(value * 100).round()}%'
                : value.toStringAsFixed(name == '行距'
                    ? 2
                    : name == '字距'
                        ? 1
                        : 0)))
      ]);
    }

    return SafeArea(
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Text('阅读设置', style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'))
              ]),
              slider(
                  '字号', prefs.fontSize, 14, 34, 20, (v) => prefs.fontSize = v),
              slider('行距', prefs.lineHeight, 1.15, 2.35, 24,
                  (v) => prefs.lineHeight = v),
              slider('字距', prefs.spacing, 0, 3, 30, (v) => prefs.spacing = v),
              slider('边距', prefs.padding, 8, 42, 34, (v) => prefs.padding = v),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('亮度跟随系统'),
                  value: prefs.brightness < 0,
                  onChanged: (v) {
                    setState(() => prefs.brightness = v ? -1 : 0.5);
                    widget.onChanged();
                  }),
              if (prefs.brightness >= 0)
                slider('亮度', prefs.brightness, 0.03, 1, 97,
                    (v) => prefs.brightness = v,
                    brightness: true),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('阅读时保持亮屏'),
                  value: prefs.keepAwake,
                  onChanged: (v) {
                    setState(() => prefs.keepAwake = v);
                    widget.onChanged();
                  }),
            ])));
  }
}
