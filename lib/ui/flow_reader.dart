import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import '../core/document.dart';

/// The anchor sliver starts at the saved section. The preceding sliver
/// grows upwards, so loading preceding text never shifts the visible page.
class FlowReader extends StatefulWidget {
  const FlowReader(
      {super.key,
      required this.doc,
      required this.anchor,
      required this.text,
      required this.highlight,
      required this.localOffset,
      required this.style,
      required this.onPosition,
      required this.onTap,
      required this.width});
  final Document doc;
  final int anchor, localOffset;
  final String text, highlight;
  final TextStyle style;
  final double width;
  final VoidCallback onTap;
  final void Function(int section, int offset, int length, bool end) onPosition;
  @override
  State<FlowReader> createState() => _FlowReaderState();
}

class _FlowReaderState extends State<FlowReader> {
  final _center = UniqueKey();
  final _viewport = GlobalKey();
  final _body = <int, GlobalKey>{};
  final _loaded = <int, String>{};
  final _loading = <int>{};
  final _failed = <int>{};
  final _heights = <int, double>{};
  late final ScrollController _controller;
  late int _low, _high;
  bool _scheduled = false;
  int get _last => widget.doc.sections.length - 1;
  double _heading(int i) => widget.doc.sections[i].offset == 0 ? 62 : 0;

  @override
  void initState() {
    super.initState();
    final a = widget.anchor;
    _low = _high = a;
    _loaded[a] = widget.text;
    double start = 0;
    if (widget.localOffset > 0) {
      final p = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          textAlign: TextAlign.justify,
          textDirection: TextDirection.ltr)
        ..layout(maxWidth: widget.width);
      start = _heading(a) +
          p
              .getOffsetForCaret(
                  TextPosition(offset: widget.localOffset), Rect.zero)
              .dy;
      p.dispose();
    }
    _controller =
        ScrollController(initialScrollOffset: start, keepScrollOffset: false)
          ..addListener(_queue);
    _queue();
    _warm(a);
  }

  void _warm(int i) {
    for (var j = math.max(0, i - 2); j <= math.min(_last, i + 2); j++) {
      if (!_loaded.containsKey(j) && !_failed.contains(j) && _loading.add(j))
        _fetch(j);
    }
  }

  Future<void> _fetch(int i) async {
    try {
      final text = await widget.doc.read(i);
      if (!mounted) return;
      _loaded[i] = text;
    } catch (_) {
      if (!mounted) return;
      _failed.add(i);
    } finally {
      _loading.remove(i);
    }
    setState(() {
      while (_low > 0 &&
          (_loaded.containsKey(_low - 1) || _failed.contains(_low - 1))) {
        _low--;
      }
      while (_high < _last &&
          (_loaded.containsKey(_high + 1) || _failed.contains(_high + 1))) {
        _high++;
      }
    });
    _queue();
  }

  void _queue() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _measure();
    });
  }

  void _measure() {
    final view = _viewport.currentContext?.findRenderObject() as RenderBox?;
    if (view == null || !view.hasSize || !_controller.hasClients) return;
    int? first;
    var last = -1, offset = 0, length = 0;
    for (final i in _body.keys.toList()) {
      final p = _body[i]?.currentContext?.findRenderObject();
      if (p is! RenderParagraph || !p.hasSize) continue;
      final y = p.localToGlobal(Offset.zero, ancestor: view).dy;
      _heights[i] = p.size.height + _heading(i);
      if (y + p.size.height <= 0 || y - _heading(i) >= view.size.height)
        continue;
      last = math.max(last, i);
      if (first != null && i >= first) continue;
      first = i;
      length = _loaded[i]!.length;
      // Sample near the first visible line, not a percentage of total pixels.
      final line = (widget.style.height ?? 1) * (widget.style.fontSize ?? 19);
      offset = y >= 0
          ? 0
          : p
              .getPositionForOffset(Offset(0, -y + line * 0.35))
              .offset
              .clamp(0, length);
    }
    if (first == null) {
      if (_high < _last && _controller.position.extentAfter < 100) _warm(_high);
      return;
    }
    _warm(first);
    if (last != first) _warm(last);
    final pos = _controller.position;
    widget.onPosition(
        first, offset, length, last == _last && pos.extentAfter < 1);
    // Retain measured extents for distant sections but release their strings.
    for (final i in _loaded.keys.toList()) {
      if ((i < first - 8 || i > last + 8) &&
          _heights.containsKey(i) &&
          _body[i]?.currentContext == null) {
        _loaded.remove(i);
        _body.remove(i);
      }
    }
  }

  Widget _item(int i) {
    if (_failed.contains(i)) {
      return SizedBox(
          height: 100,
          child: Center(
              child: TextButton(
                  onPressed: () {
                    widget.doc.retry();
                    _failed.remove(i);
                    _warm(i);
                  },
                  child: const Text('读取失败 · 点击重试'))));
    }
    final text = _loaded[i];
    if (text == null) {
      if (_loading.add(i)) _fetch(i);
      return SizedBox(height: _heights[i]);
    }
    final part = widget.doc.sections[i];
    final key = _body.putIfAbsent(i, () => GlobalKey());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (part.offset == 0)
        SizedBox(
            height: _heading(i),
            child: Align(
                alignment: Alignment.centerLeft,
                child: Text(widget.doc.chapters[part.chapter].title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: widget.style
                        .copyWith(fontWeight: FontWeight.bold, height: 1.2)))),
      RichText(
          key: key,
          text: highlighted(text, widget.style, widget.highlight),
          textAlign: TextAlign.justify),
    ]);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
      key: _viewport,
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: CustomScrollView(
          key: const ValueKey('continuous'),
          controller: _controller,
          center: _center,
          physics: const ClampingScrollPhysics(),
          slivers: [
            SliverList.builder(
                itemCount: widget.anchor - _low,
                itemBuilder: (_, j) => _item(widget.anchor - j - 1)),
            SliverList.builder(
                key: _center,
                itemCount: _high - widget.anchor + 1,
                itemBuilder: (_, j) => _item(widget.anchor + j)),
            if (_high < _last)
              SliverToBoxAdapter(
                  child: SizedBox(
                      height: _high == widget.anchor
                          ? MediaQuery.sizeOf(context).height
                          : 48,
                      child: Align(
                          alignment: Alignment.topCenter,
                          child: Text('正在载入下一段…',
                              style: widget.style.copyWith(fontSize: 12)))))
            else
              SliverToBoxAdapter(
                  child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text('—  全书完  —',
                          textAlign: TextAlign.center,
                          style: widget.style.copyWith(fontSize: 13)))),
          ]));
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

TextSpan highlighted(String text, TextStyle style, String query) {
  if (query.isEmpty || !text.contains(query))
    return TextSpan(text: text, style: style);
  final spans = <InlineSpan>[];
  var i = 0;
  for (final match in query.allMatches(text)) {
    spans.add(TextSpan(text: text.substring(i, match.start)));
    spans.add(TextSpan(
        text: query,
        style: const TextStyle(
            backgroundColor: Color(0xffffd580), color: Color(0xff322612))));
    i = match.end;
  }
  spans.add(TextSpan(text: text.substring(i)));
  return TextSpan(style: style, children: spans);
}
