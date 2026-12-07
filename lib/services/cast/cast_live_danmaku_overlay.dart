import 'dart:async';

import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/services/cast/cast_live_danmaku.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart';

/// Live room comments follow arrival time, never the video's seek timeline.
class CastLiveDanmakuOverlay extends StatefulWidget {
  const CastLiveDanmakuOverlay({
    super.key,
    required this.roomId,
    required this.snapshot,
    required this.buffering,
    this.sourceFactory,
  });

  final int roomId;
  final CastPlaybackSnapshot snapshot;
  final bool buffering;

  /// Each returned source belongs to this overlay and is disposed on release.
  final CastLiveDanmakuSource Function()? sourceFactory;

  @override
  State<CastLiveDanmakuOverlay> createState() => _CastLiveDanmakuOverlayState();
}

class _CastLiveDanmakuOverlayState extends State<CastLiveDanmakuOverlay>
    with WidgetsBindingObserver {
  late final _option = DanmakuOptions.get(notFullscreen: false);
  late final double _opacity = Pref.danmakuOpacity;
  CastLiveDanmakuSource? _source;
  StreamSubscription<DanmakuContentItem<DanmakuExtra>>? _subscription;
  DanmakuController<DanmakuExtra>? _controller;

  // Only bridge arrivals to the next safe paint frame, not a playback backlog.
  final List<DanmakuContentItem<DanmakuExtra>> _pending = [];
  bool _scheduled = false;
  bool _clearPending = true;
  AppLifecycleState? _lifecycle;

  bool get _foreground => switch (_lifecycle) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  bool get _active =>
      _foreground &&
      widget.snapshot.danmaku &&
      switch (widget.snapshot.playState) {
        0 || 6 || 7 || 8 => false,
        _ => true,
      };

  bool get _playing =>
      _active && widget.snapshot.playState == 4 && !widget.buffering;

  @override
  void initState() {
    super.initState();
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    WidgetsBinding.instance.addObserver(this);
    _scheduleSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (!_foreground) _release();
    _scheduleSync();
  }

  @override
  void didUpdateWidget(CastLiveDanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.roomId != widget.roomId ||
        oldWidget.sourceFactory != widget.sourceFactory ||
        !_active) {
      _release();
    }
    if (!_playing) _pending.clear();
    _scheduleSync();
  }

  void _release() {
    if (_source == null && _subscription == null && _pending.isEmpty) return;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_source?.dispose());
    _source = null;
    _pending.clear();
    _clearPending = true;
  }

  void _connect() {
    final source = widget.sourceFactory?.call() ?? AppCastLiveDanmakuSource();
    _source = source;
    _subscription = source.messages.listen((message) {
      if (_playing) {
        _pending.add(message);
        _scheduleSync();
      }
    });
    unawaited(source.start(widget.roomId));
  }

  void _scheduleSync() {
    if (_scheduled) return;
    _scheduled = true;
    // Canvas controller methods notify painters; never call them during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _synchronize();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _synchronize() {
    if (_active && _source == null) _connect();
    final controller = _controller;
    if (controller == null) return;
    if (_clearPending) {
      controller.clear();
      _clearPending = false;
    }
    if (controller.running != _playing) {
      if (_playing) {
        controller.resume();
      } else {
        controller.pause();
      }
    }
    if (_playing) {
      for (final message in _pending) {
        controller.addDanmaku(message);
      }
    }
    _pending.clear();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _release();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) => Opacity(
          opacity: _active ? _opacity : 0,
          child: DanmakuScreen<DanmakuExtra>(
            option: _option,
            size: constraints.biggest,
            createdController: (controller) {
              _controller = controller;
              _scheduleSync();
            },
          ),
        ),
      ),
    );
  }
}
