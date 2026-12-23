import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/special_danmaku_painter.dart';
import 'package:canvas_danmaku/utils/utils.dart' show DmUtils;
import 'package:flutter/widgets.dart';

typedef _Item = DanmakuItem<DanmakuExtra>;
typedef _Content = DanmakuContentItem<DanmakuExtra>;

class VideoDanmakuScreen extends StatelessWidget {
  const VideoDanmakuScreen({
    super.key,
    required this.size,
    required this.option,
    required this.createdController,
  });

  final Size size;
  final DanmakuOption option;
  final ValueChanged<DanmakuController<DanmakuExtra>> createdController;

  @override
  Widget build(BuildContext context) => Pref.tvMode
      ? TvDanmakuScreen(
          size: size,
          option: option,
          createdController: createdController,
        )
      : DanmakuScreen<DanmakuExtra>(
          size: size,
          option: option,
          createdController: createdController,
        );
}

/// TV video overlay. A ticker invalidates only the display list, not the widget
/// tree. Retain the canvas library's content, textures and controller contract.
class TvDanmakuScreen extends StatefulWidget {
  const TvDanmakuScreen({
    super.key,
    required this.size,
    required this.option,
    required this.createdController,
  });

  final Size size;
  final DanmakuOption option;
  final ValueChanged<DanmakuController<DanmakuExtra>> createdController;

  @override
  State<TvDanmakuScreen> createState() => _TvDanmakuScreenState();
}

class _TvDanmakuScreenState extends State<TvDanmakuScreen>
    with SingleTickerProviderStateMixin {
  final _scroll = <List<_Item>>[];
  final _fixed = <_Item?>[];
  final _special = <_Item>[];
  // Remember exact widths, including rejected candidates. Only borrow an
  // image from an on-screen item: disposal clears it even while cached.
  final _recent = <(String, int?, Color, bool, bool), _Item>{};
  final _advances = <int, double>{};
  late final _ticker = createTicker(_tick);
  final _repaint = _Repaint();
  late final _painter = _TvPainter(this);
  late DanmakuOption _option = widget.option;
  late final _random = math.Random();
  double _lineHeight = 0;
  double _density = 0;
  String? _family;
  bool _playing = true;
  int _time = 0;
  int _origin = 0;
  int _frameUs = 0;
  int _carryUs = 0;

  @override
  void initState() {
    super.initState();
    widget.createdController(
      DanmakuController(
        addDanmaku: _add,
        updateOption: _configure,
        pause: () => _setPlaying(false),
        resume: () => _setPlaying(true),
        clear: _clear,
        getOption: () => _option,
        isRunning: () => _playing,
        findDanmaku: _find,
        findSingleDanmaku: (point) => _find(point).firstOrNull,
        getTrackCount: () => _scroll.length,
        scrollDanmaku: _scroll,
        staticDanmaku: _fixed,
        specialDanmaku: _special,
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hz = View.of(context).display.refreshRate;
    _frameUs = hz > 0 ? (Duration.microsecondsPerSecond / hz).round() : 0;
    final density = MediaQuery.devicePixelRatioOf(context);
    final family = DefaultTextStyle.of(context).style.fontFamily;
    if (_density == density && _family == family) return;
    _density = density;
    _family = family;
    _layout();
  }

  @override
  void didUpdateWidget(TvDanmakuScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.size != widget.size) _resize();
  }

  void _layout() {
    _recent.clear();
    _advances.clear();
    DmUtils.devicePixelRatio = _density;
    DmUtils.fontFamily = _family;
    DmUtils.updateSelfSendPaint(_option.strokeWidth);
    final text = TextPainter(
      text: TextSpan(
        text: '弹幕',
        style: TextStyle(
          fontSize: _option.fontSize,
          height: _option.lineHeight,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _lineHeight = text.height;
    text.dispose();
    _resize();
    for (final row in _scroll) {
      for (final item in row) {
        item.dispose();
      }
    }
    for (final item in _fixed) {
      item?.dispose();
    }
    for (final item in _special) {
      item.dispose();
    }
  }

  void _resize() {
    final reserve = _option.safeArea && _option.area == 1 ? 1 : 0;
    final rows = math.max(
      0,
      widget.size.height * _option.area ~/ _lineHeight - reserve,
    );
    while (_scroll.length > rows) {
      _discard(_scroll.removeLast());
      _fixed.removeLast()?.dispose();
    }
    while (_scroll.length < rows) {
      _scroll.add([]);
      _fixed.add(null);
    }
    _repaint.refresh();
  }

  void _configure(DanmakuOption next) {
    if (!mounted) return;
    final old = _option;
    _option = next;
    if (next.hideScroll && !old.hideScroll) {
      for (final row in _scroll) {
        _discard(row);
      }
    }
    for (int i = 0; i < _fixed.length; i++) {
      final item = _fixed[i];
      if (item != null && next.hideWhat(item.content.type)) {
        item.dispose();
        _fixed[i] = null;
      }
    }
    if (next.hideSpecial) _discard(_special);
    if (old.fontSize != next.fontSize ||
        old.fontWeight != next.fontWeight ||
        old.strokeWidth != next.strokeWidth ||
        old.lineHeight != next.lineHeight) {
      _layout();
    } else {
      _resize();
    }
  }

  bool _add(_Content content) {
    if (!mounted || _option.hideWhat(content.type)) return false;
    if (content is SpecialDanmakuContentItem<DanmakuExtra>) {
      _special.add(
        _Item(
          content: content,
          width: 0,
          height: 0,
          image: DmUtils.recordSpecialDanmakuImg(
            content: content,
            fontWeight: _option.fontWeight,
            strokeWidth: _option.strokeWidth,
          ),
        ),
      );
    } else if (!_addNormal(content)) {
      return false;
    }
    _start();
    return true;
  }

  // Use only measured, standalone CJK advances, rounded down. Unknown
  // characters contribute zero. The complete paragraph still decides entry.
  double _knownWidth(String text) {
    double width = 0;
    for (int i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c < 0x20 || c == 0x2028 || c == 0x2029) break;
      final advance = _advances[c];
      if (advance == null) continue;
      // A variation selector or combining mark can change the preceding glyph.
      final next = i + 1 < text.length ? text.codeUnitAt(i + 1) : 0;
      if (next <= 0x7e || _isFullWidth(next)) width += advance;
    }
    return width;
  }

  static bool _isFullWidth(int c) =>
      c >= 0x4e00 && c <= 0x9fff ||
      c >= 0xff01 && c <= 0xff5e ||
      c >= 0x3000 && c <= 0x3002;

  void _learnWidths(String text, ui.Paragraph paragraph) {
    for (int i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (!_isFullWidth(c) || _advances.containsKey(c)) continue;
      final info = paragraph.getGlyphInfoAt(i);
      if (info != null &&
          info.graphemeClusterCodeUnitRange.end == i + 1 &&
          info.graphemeClusterCodeUnitRange.start == i) {
        _advances[c] = info.graphemeClusterLayoutBounds.width.floorToDouble();
      }
    }
  }

  bool _addNormal(_Content content) {
    if (_scroll.isEmpty) return false;
    final screen = widget.size.width;
    final bottom = content.type == DanmakuItemType.bottom;
    var scroll = content.type == DanmakuItemType.scroll;
    int row = -1;
    if (!scroll) {
      row = bottom ? _fixed.lastIndexOf(null) : _fixed.indexOf(null);
      if (row < 0 && !content.selfSend) {
        if (!_option.static2Scroll || _option.hideScroll) return false;
        scroll = true;
      }
    }

    final key = (
      content.text,
      content.count,
      content.color,
      content.isColorful,
      content.selfSend,
    );
    final previous = _recent[key];
    final forced = content.selfSend || _option.massiveMode;
    final needsWidth = previous == null && !_option.scrollFixedVelocity;
    if (scroll && !forced) {
      // Only an estimate needs another collision check after layout.
      final width = needsWidth
          ? _knownWidth(content.text)
          : previous?.width ?? 0.0;
      row = _available(width, bottom);
      if (row < 0) return false;
    }

    final image = previous?.image;
    final paragraph = image == null
        ? DmUtils.generateParagraph(
            content: content,
            fontSize: _option.fontSize,
            fontWeight: _option.fontWeight,
          )
        : null;
    try {
      final item = _Item(
        content: content,
        width:
            previous?.width ??
            (paragraph!.maxIntrinsicWidth +
                _option.strokeWidth +
                (content.selfSend ? 4 : 0)),
        height: previous?.height ?? (paragraph!.height + _option.strokeWidth),
      );
      if (needsWidth && content.count == null) {
        _learnWidths(content.text, paragraph!);
      }
      if (previous == null && _recent.length == 512) _recent.clear();
      _recent[key] = item;
      if (!scroll && _option.static2Scroll && item.width > screen) {
        if (_option.hideScroll) return false;
        scroll = true;
        row = -1;
      }
      if (scroll && (row < 0 || needsWidth)) {
        row = _available(item.width, bottom);
      }
      if (row < 0) {
        if (!forced) return false;
        row = content.selfSend ? 0 : _random.nextInt(_scroll.length);
        scroll = true;
      }
      item.image =
          image?.clone() ??
          DmUtils.recordDanmakuImage(
            contentParagraph: paragraph!,
            content: content,
            fontSize: _option.fontSize,
            fontWeight: _option.fontWeight,
            strokeWidth: _option.strokeWidth,
          );
      if (scroll) {
        item.xPosition = screen;
        _scroll[row].add(item);
      } else {
        item.xPosition = (screen - item.width) / 2;
        _fixed[row] = item;
      }
      return true;
    } finally {
      paragraph?.dispose();
    }
  }

  int _available(double width, bool bottom) {
    final screen = widget.size.width;
    for (int i = 0; i < _scroll.length; i++) {
      final index = bottom ? _scroll.length - i - 1 : i;
      final last = _scroll[index].lastOrNull;
      if (last == null) return index;
      final right = last.xPosition + last.width;
      if (right > screen) continue;
      // A longer comment must not catch its predecessor before it exits.
      if (_option.scrollFixedVelocity ||
          width <= last.width ||
          right * width <= screen * (screen - last.xPosition)) {
        return index;
      }
    }
    return -1;
  }

  Iterable<(double, _Item)> _find(Offset point) sync* {
    if (point.dy < 0 || point.dy >= _lineHeight * _fixed.length) return;
    final i = point.dy ~/ _lineHeight;
    bool hit(_Item item) =>
        point.dx >= item.xPosition && point.dx <= item.xPosition + item.width;
    final fixed = _fixed[i];
    final top = i * _lineHeight;
    if (fixed != null && hit(fixed)) yield (top, fixed);
    for (final item in _scroll[i].reversed) {
      if (hit(item)) yield (top, item);
    }
  }

  void _start() {
    if (!_playing) {
      _repaint.refresh();
    } else if (!_ticker.isActive) {
      _origin = _time;
      _carryUs = 0;
      _ticker.start();
    }
  }

  void _setPlaying(bool playing) {
    if (!mounted || _playing == playing) return;
    _playing = playing;
    if (!playing) {
      _ticker.stop();
    } else if (_special.isNotEmpty ||
        _fixed.nonNulls.isNotEmpty ||
        _scroll.any((row) => row.isNotEmpty)) {
      _start();
    }
  }

  // A missed vsync can reach the ticker several presents after the visible
  // stall. Avoid a second, double-length step. Recover one missed refresh over
  // eight frames, but never accumulate a backlog on a sustained slowdown.
  int _motionStep(int deltaUs) {
    final due = deltaUs + _carryUs;
    final limit = _frameUs + _frameUs ~/ 8;
    _carryUs = deltaUs > 4 * _frameUs
        ? 0
        : (due - limit).clamp(0, 3 * _frameUs);
    return due - _carryUs;
  }

  void _tick(Duration elapsed) {
    final now = _origin + elapsed.inMicroseconds;
    final distance =
        _motionStep(now - _time) / (_option.durationInMilliseconds * 1000);
    _time = now;
    final ms = now ~/ 1000;
    final screen = widget.size.width;
    bool active = false;
    for (int i = 0; i < _scroll.length; i++) {
      final row = _scroll[i];
      for (int j = row.length - 1; j >= 0; j--) {
        final item = row[j];
        if (!item.suspend) {
          if (item.drawTick != null) {
            item.xPosition -=
                distance *
                (_option.scrollFixedVelocity ? screen : screen + item.width);
          }
          if (item.xPosition < -item.width || item.xPosition > screen) {
            row.removeAt(j).dispose();
            continue;
          }
        }
        item.drawTick = ms;
      }
      final fixed = _fixed[i];
      if (fixed != null &&
          !fixed.suspend &&
          ms - (fixed.drawTick ??= ms) >=
              _option.staticDurationInMilliseconds) {
        fixed.dispose();
        _fixed[i] = null;
      }
      active |= row.isNotEmpty || _fixed[i] != null;
    }
    for (int i = _special.length - 1; i >= 0; i--) {
      final item = _special[i];
      if (ms - (item.drawTick ??= ms) >=
          (item.content as SpecialDanmakuContentItem).duration) {
        _special.removeAt(i).dispose();
      }
    }
    if (!active && _special.isEmpty) _ticker.stop();
    _repaint.refresh();
  }

  void _discard(List<_Item> items) {
    for (final item in items) {
      item.dispose();
    }
    items.clear();
  }

  void _clear() {
    if (!mounted) return;
    _ticker.stop();
    for (int i = 0; i < _scroll.length; i++) {
      _discard(_scroll[i]);
      _fixed[i]?.dispose();
      _fixed[i] = null;
    }
    _discard(_special);
    _recent.clear();
    _repaint.refresh();
  }

  @override
  void dispose() {
    _playing = false;
    _clear();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _painter,
        size: widget.size,
        willChange: true,
      ),
    ),
  );
}

class _Repaint extends ChangeNotifier {
  void refresh() => notifyListeners();
}

class _TvPainter extends CustomPainter {
  _TvPainter(this.state) : super(repaint: state._repaint);
  final _TvDanmakuScreenState state;
  final _paint = Paint()..filterQuality = FilterQuality.low;

  void _draw(Canvas canvas, _Item item, double top) {
    if (item.image == null) {
      final option = state._option;
      item.drawParagraphIfNeeded(
        option.fontSize,
        option.fontWeight,
        option.strokeWidth,
      );
    }
    canvas.drawImage(
      item.image!,
      Offset(item.xPosition * state._density, top),
      _paint,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Apply the device scale once; all text images are at display resolution.
    final height = state._lineHeight * state._density;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..scale(1 / state._density);
    _Item? suspended;
    double suspendedTop = 0;
    for (int i = 0; i < state._scroll.length; i++) {
      final top = i * height;
      for (final item in state._scroll[i]) {
        if (item.suspend) {
          suspended = item;
          suspendedTop = top;
        } else {
          _draw(canvas, item, top);
        }
      }
    }
    if (suspended != null) _draw(canvas, suspended, suspendedTop);
    for (int i = 0; i < state._fixed.length; i++) {
      final fixed = state._fixed[i];
      if (fixed == null) continue;
      fixed.xPosition = (size.width - fixed.width) / 2;
      _draw(canvas, fixed, i * height);
    }
    canvas.restore();
    if (state._special.isNotEmpty) {
      final option = state._option;
      SpecialDanmakuPainter(
        length: state._special.length,
        danmakuItems: state._special,
        fontSize: option.fontSize,
        fontWeight: option.fontWeight,
        strokeWidth: option.strokeWidth,
        running: state._playing,
        tick: state._time ~/ 1000,
      ).paint(canvas, size);
    }
  }

  @override
  bool shouldRepaint(_TvPainter oldDelegate) => true;
}
