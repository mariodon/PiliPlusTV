import 'dart:async';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart'
    show DanmakuElem;
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/danmaku/tv_danmaku_screen.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/services/cast/cast_danmaku_timeline.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart';

/// A video-only overlay with its own data/cache and no normal-player controller.
class CastDanmakuOverlay extends StatefulWidget {
  const CastDanmakuOverlay({
    super.key,
    required this.cid,
    required this.snapshot,
    required this.seekRevision,
    this.sourceFactory,
    this.remoteDanmaku,
  });

  final int cid;
  final CastPlaybackSnapshot snapshot;
  final int seekRevision;
  final Stream<CastRemoteDanmaku>? remoteDanmaku;

  /// The overlay owns each source returned here, including its disposal.
  final CastDanmakuSource Function()? sourceFactory;

  @override
  State<CastDanmakuOverlay> createState() => _CastDanmakuOverlayState();
}

class _CastDanmakuOverlayState extends State<CastDanmakuOverlay> {
  late CastDanmakuTimeline _timeline;
  late DanmakuOption _option;
  late final double _opacity = Pref.danmakuOpacity;
  late final bool _showVipDanmaku = Pref.showVipDanmaku;
  DanmakuController<DanmakuExtra>? _controller;
  StreamSubscription<CastRemoteDanmaku>? _remoteSubscription;
  final List<CastRemoteDanmaku> _remotePending = [];
  final Set<int> _pending = {};
  final Set<int> _failed = {};
  int _epoch = 0;
  int _lastPosition = -1;
  int? _segment;
  bool _clearPending = true;
  bool _scheduled = false;
  bool _loadError = false;
  double? _appliedSpeed;

  int get _position => widget.snapshot.position.inMilliseconds;
  bool get _enabled => widget.snapshot.danmaku;
  bool get _playing => _enabled && widget.snapshot.playState == 4;

  @override
  void initState() {
    super.initState();
    _createTimeline();
    _option = _options();
    _lastPosition = _position - 1;
    _listenRemoteDanmaku();
    _scheduleSync();
  }

  void _listenRemoteDanmaku() {
    _remoteSubscription = widget.remoteDanmaku?.listen((danmaku) {
      if (!_enabled) return;
      _remotePending.add(danmaku);
      _scheduleSync();
    });
  }

  void _createTimeline() {
    _timeline = CastDanmakuTimeline(
      cid: widget.cid,
      source: widget.sourceFactory?.call(),
      filters: Pref.danmakuFilterRule,
      mergeDanmaku: Pref.mergeDanmaku,
    );
  }

  DanmakuOption _options() => DanmakuOptions.get(
    notFullscreen: false,
    speed: widget.snapshot.speed,
  );

  @override
  void didUpdateWidget(CastDanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.remoteDanmaku != widget.remoteDanmaku) {
      unawaited(_remoteSubscription?.cancel());
      _remotePending.clear();
      _listenRemoteDanmaku();
    }
    final sourceChanged =
        oldWidget.cid != widget.cid ||
        oldWidget.sourceFactory != widget.sourceFactory;
    final toggled = oldWidget.snapshot.danmaku != _enabled;
    final discontinuity =
        sourceChanged ||
        oldWidget.seekRevision != widget.seekRevision ||
        _position < oldWidget.snapshot.position.inMilliseconds;
    if (sourceChanged) {
      _timeline.dispose();
      _createTimeline();
      _segment = null;
      _failed.clear();
    }
    if (discontinuity || toggled) {
      _remotePending.clear();
      // Invalidate callbacks, not cached segments (same-video quality/seek/toggle).
      _epoch++;
      _pending.clear();
      _clearPending = true;
      _lastPosition = _position - 1;
      if (toggled && _enabled) _failed.clear();
      _loadError = _enabled && _failed.contains(DmUtils.calcSegment(_position));
    }
    if (oldWidget.snapshot.speed != widget.snapshot.speed) {
      _option = _options();
    }
    _scheduleSync();
  }

  void _scheduleSync() {
    if (_scheduled) return;
    _scheduled = true;
    // Canvas controller callbacks notify painters; never invoke them mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _synchronize();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _synchronize() {
    final controller = _controller;
    if (controller == null) return;
    final position = _position;
    final segment = DmUtils.calcSegment(position);
    if (_segment != segment) {
      _segment = segment;
      _failed.clear();
      _setLoadError(false);
    }
    if (_clearPending) {
      controller.clear();
      _clearPending = false;
    }
    if (_appliedSpeed != widget.snapshot.speed) {
      controller.updateOption(_option);
      _appliedSpeed = widget.snapshot.speed;
    }
    if (controller.running != _playing) {
      if (_playing) {
        controller.resume();
      } else {
        controller.pause();
      }
    }
    if (!_enabled) {
      _lastPosition = position;
      return;
    }

    if (_playing && position > _lastPosition) {
      // Ranges retain comments between sparse native position notifications.
      for (final element in _timeline.between(_lastPosition, position)) {
        // Code/BAS comments are not supported by the canvas video renderer.
        if (element.mode < 1 || element.mode > 7) continue;
        addVideoDanmaku(
          controller,
          element,
          weight: DanmakuOptions.danmakuWeight,
          blockColorful: DanmakuOptions.blockColorful,
          showVipDanmaku: _showVipDanmaku,
        );
      }
    }
    if (_remotePending.isNotEmpty) {
      final pending = _remotePending.toList(growable: false);
      _remotePending.clear();
      for (final danmaku in pending) {
        final element = DanmakuElem(
          content: danmaku.content,
          fontsize: danmaku.size.clamp(1, 0x7fffffff),
          mode: danmaku.type,
          color: danmaku.color & 0xffffffff,
          idStr: danmaku.remoteId,
          action: danmaku.action,
          progress: position,
          isSelf: true,
          weight: 10,
        );
        if (_timeline.filters?.remove(element) ?? false) continue;
        addVideoDanmaku(
          controller,
          element,
          weight: DanmakuOptions.danmakuWeight,
          blockColorful: DanmakuOptions.blockColorful,
          showVipDanmaku: _showVipDanmaku,
        );
      }
    }
    _lastPosition = position;
    _prepare(position);
    // Have the next segment ready before a normal tick crosses its boundary.
    if (_playing && (segment + 1) * DmUtils.segLength - position <= 1000) {
      _prepare((segment + 1) * DmUtils.segLength);
    }
  }

  void _prepare(int position) {
    final segment = DmUtils.calcSegment(position);
    if (_timeline.containsPosition(position) ||
        _pending.contains(segment) ||
        _failed.contains(segment)) {
      return;
    }
    _pending.add(segment);
    unawaited(_load(position, segment, _epoch));
  }

  Future<void> _load(int position, int segment, int epoch) async {
    try {
      await _timeline.prepare(position);
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      _pending.remove(segment);
      _failed.add(segment);
      if (_enabled && DmUtils.calcSegment(_position) == segment) {
        _setLoadError(true);
      }
      return;
    }
    if (!mounted || epoch != _epoch) return;
    _pending.remove(segment);
    if (_enabled && DmUtils.calcSegment(_position) == segment) {
      _setLoadError(false);
      // A delayed load must not dump the backlog from its request position.
      _lastPosition = _position - 1;
    }
    _synchronize();
  }

  void _setLoadError(bool value) {
    if (_loadError == value) return;
    setState(() => _loadError = value);
  }

  @override
  void dispose() {
    unawaited(_remoteSubscription?.cancel());
    _timeline.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
              opacity: _enabled ? _opacity : 0,
              child: VideoDanmakuScreen(
                option: _option,
                size: constraints.biggest,
                createdController: (controller) {
                  _controller = controller;
                  _scheduleSync();
                },
              ),
            ),
            if (_enabled && _loadError)
              const Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      '弹幕加载失败',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
