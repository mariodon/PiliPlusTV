import 'dart:async';

import 'package:PiliPlus/common/widgets/custom_icon.dart';
import 'package:PiliPlus/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/plugin/pl_player/models/tv_seek_preview.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/app_bar_ani.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/player_popup_menu_item.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_seek_feedback.dart';
import 'package:PiliPlus/services/cast/app_cast_player.dart';
import 'package:PiliPlus/services/cast/cast_danmaku_overlay.dart';
import 'package:PiliPlus/services/cast/cast_live_danmaku_overlay.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Shares normal-player TV controls without sharing its playback/account session.
class CastPlaybackPage extends StatefulWidget {
  const CastPlaybackPage({required this.controller, super.key});
  final AppCastPlaybackController controller;

  @override
  State<CastPlaybackPage> createState() => _CastPlaybackPageState();
}

class _CastPlaybackPageState extends State<CastPlaybackPage>
    with SingleTickerProviderStateMixin {
  final _seek = TvSeekPreview();
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  bool _visible = false;
  double? _restoreSpeed;
  AppCastPlaybackController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.updates.addListener(_onPlayback);
  }

  void _onPlayback() {
    final state = controller.snapshot;
    if (state.playState == 2 || state.playState >= 7) {
      _seek.cancel();
    }
    _seek.updatePlayback(
      state.position,
      buffering: controller.buffering || state.playState == 3,
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on CastPlaybackCancelled {
      // A newer cast command or stop took over playback.
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('播放操作失败')),
        );
      }
    }
  }

  void _setVisible(bool visible) {
    if (_visible == visible) return;
    setState(() => _visible = visible);
    if (visible) {
      _animation.forward();
    } else {
      _animation.reverse();
    }
  }

  void _togglePlay() => unawaited(
    _run(
      controller.snapshot.playState == 4 ? controller.pause : controller.resume,
    ),
  );

  void _back() {
    if (_visible) {
      _setVisible(false);
    } else {
      unawaited(_run(controller.stop));
    }
  }

  void _previewSeek(Duration offset) {
    final state = controller.snapshot;
    _seek.preview(offset, position: state.position, total: state.duration);
  }

  void _previewPosition(Duration position) {
    _previewSeek(
      position - (_seek.target.value ?? controller.snapshot.position),
    );
  }

  void _commitSeek() => unawaited(
    _run(
      () => _seek.commit((position) async {
        await controller.seek(position);
        return true;
      }),
    ),
  );

  void _skip(int seconds) {
    _previewSeek(Duration(seconds: seconds));
    _commitSeek();
  }

  void _boost(bool enabled) {
    if (enabled) {
      if (controller.snapshot.playState != 4) return;
      final speed = controller.boostSpeed;
      _restoreSpeed = controller.snapshot.speed;
      unawaited(_run(() => controller.setSpeed(speed)));
    } else if (_restoreSpeed case final speed?) {
      _restoreSpeed = null;
      unawaited(_run(() => controller.setSpeed(speed)));
    }
  }

  void _volume(int offset) => unawaited(
    _run(() async {
      await controller.setVolume(
        ((await controller.getVolume()) + offset).clamp(0, 100).toDouble(),
      );
    }),
  );

  Widget _button(IconData icon, String label, VoidCallback onTap) => ComBtn(
    width: 42,
    height: 34,
    tooltip: label,
    focusLabel: label,
    icon: Icon(icon, size: 20, color: Colors.white, semanticLabel: label),
    onTap: onTap,
  );

  Widget _qualityButton() {
    final current = controller.quality;
    final options = [
      for (final item in controller.qualities)
        if (item['quality'] is int) item,
    ];
    return RemoteFocusOutline(
      decoration: RemoteFocusOutline.playerDecoration,
      position: DecorationPosition.background,
      child: PopupMenuButton<int>(
        tooltip: '清晰度',
        requestFocus: true,
        initialValue: current,
        color: Colors.black.withValues(alpha: 0.95),
        onSelected: (qn) {
          if (qn == current) return;
          unawaited(_run(() => controller.switchQuality(qn)));
        },
        itemBuilder: (_) => [
          for (final item in options)
            _qualityMenuItem(item, selected: item['quality'] == current),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            controller.qualityLabel,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<int> _qualityMenuItem(
    Map<String, dynamic> item, {
    required bool selected,
  }) {
    final qn = item['quality'] as int;
    final description = item['description'] as String?;
    final displayDesc = item['displayDesc'] as String?;
    final label = description?.isNotEmpty == true
        ? description!
        : displayDesc?.isNotEmpty == true
        ? displayDesc!
        : '$qn';
    final badge = item['superscript'] as String? ?? '';
    return PlayerPopupMenuItem<int>(
      isTv: true,
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      value: qn,
      child: Semantics(
        selected: selected,
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: selected
                  ? const Icon(Icons.check, color: Colors.white, size: 20)
                  : null,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (badge.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                badge,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _progress(
    CastPlaybackSnapshot state,
    Duration position, {
    bool interactive = true,
  }) {
    final scheme = ColorScheme.of(context);
    final primary = scheme.isLight ? scheme.inversePrimary : scheme.primary;
    return Listener(
      onPointerCancel: (_) => _seek.cancel(),
      child: ProgressBar(
        progress: position.inSeconds,
        total: state.duration.inSeconds,
        buffered: controller.buffered.inSeconds,
        progressBarColor: primary,
        baseBarColor: const Color(0x33FFFFFF),
        bufferedBarColor: primary.withValues(alpha: 0.4),
        thumbColor: primary,
        thumbGlowColor: primary.withAlpha(80),
        barHeight: 3.5,
        thumbRadius: interactive ? 7 : 0,
        thumbGlowRadius: interactive ? 25 : 0,
        onDragStart: interactive
            ? (details) => _previewPosition(Duration(seconds: details.seconds))
            : null,
        onDragUpdate: interactive
            ? (details) => _previewPosition(Duration(seconds: details.seconds))
            : null,
        onSeek: interactive
            ? (milliseconds) {
                _previewPosition(Duration(milliseconds: milliseconds));
                _commitSeek();
              }
            : null,
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
    child: Row(
      children: [
        _button(
          Icons.arrow_back,
          '结束投屏',
          () => unawaited(_run(controller.stop)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            controller.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
        ),
        const SizedBox(width: 16),
        const Icon(Icons.cast_connected, color: Colors.white70, size: 20),
        if (controller.connectionName.isNotEmpty)
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                controller.connectionName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _footer(CastPlaybackSnapshot state) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!controller.isLive)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 7),
            child: Obx(
              () => _progress(state, _seek.target.value ?? state.position),
            ),
          ),
        Row(
          children: [
            ComBtn(
              width: 42,
              height: 34,
              focusLabel: 'player-play',
              keyboardActivation: false,
              tooltip: state.playState == 4 ? '暂停' : '播放',
              onTap: _togglePlay,
              icon: TweenAnimationBuilder<double>(
                tween: Tween(end: state.playState == 4 ? 1 : 0),
                duration: const Duration(milliseconds: 200),
                builder: (_, value, _) => AnimatedIcon(
                  icon: AnimatedIcons.play_pause,
                  progress: AlwaysStoppedAnimation(value),
                  color: Colors.white,
                  size: 20,
                  semanticLabel: state.playState == 4 ? '暂停' : '播放',
                ),
              ),
            ),
            if (!controller.isLive) ...[
              _button(Icons.replay_10, '后退 10 秒', () => _skip(-10)),
              _button(Icons.forward_10, '前进 10 秒', () => _skip(10)),
              const SizedBox(width: 8),
              Obx(
                () => Text(
                  '${DurationUtils.formatDuration((_seek.target.value ?? state.position).inSeconds)} / '
                  '${DurationUtils.formatDuration(state.duration.inSeconds)}',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ] else
              const Text(
                '直播',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            const Spacer(),
            if (controller.canSwitchQuality) _qualityButton(),
            if (controller.canShowDanmaku)
              _button(
                state.danmaku ? CustomIcons.dm_on : CustomIcons.dm_off,
                state.danmaku ? '关闭弹幕' : '开启弹幕',
                () => unawaited(
                  _run(() => controller.setDanmaku(!state.danmaku)),
                ),
              ),
            _button(Icons.volume_down_outlined, '音量 −', () => _volume(-5)),
            _button(Icons.volume_up_outlined, '音量 +', () => _volume(5)),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller.updates,
    builder: (context, _) {
      final state = controller.snapshot;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent) return KeyEventResult.ignored;
              if (event.logicalKey == LogicalKeyboardKey.mediaPlayPause) {
                _togglePlay();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.mediaStop) {
                unawaited(_run(controller.stop));
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TvPlayerControls(
              visible: _visible,
              onShow: () => _setVisible(true),
              onHide: () => _setVisible(false),
              onTogglePlay: _togglePlay,
              onBack: _back,
              onActiveChanged: (active) {
                if (!active) _seek.cancel();
              },
              onSeek: controller.isLive ? null : _previewSeek,
              onSeekCommit: controller.isLive ? null : _commitSeek,
              onSeekCancel: _seek.cancel,
              onBoost: controller.isLive ? null : _boost,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _setVisible(!_visible),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (controller.video case final video?) ...[
                      FittedBox(
                        fit: BoxFit.contain,
                        child: SimpleVideo(controller: video),
                      ),
                      if (controller.danmakuRoomId case final roomId?)
                        CastLiveDanmakuOverlay(
                          key: ValueKey(roomId),
                          roomId: roomId,
                          snapshot: state,
                          buffering: controller.buffering,
                        )
                      else if (controller.danmakuCid case final cid?)
                        CastDanmakuOverlay(
                          key: ValueKey(cid),
                          cid: cid,
                          snapshot: state,
                          seekRevision: controller.danmakuRevision,
                          remoteDanmaku: controller.remoteDanmaku,
                        ),
                    ],
                    if (state.playState == 8)
                      const Center(
                        child: Text(
                          '投屏播放失败，请在手机上重新播放',
                          style: TextStyle(color: Colors.white),
                        ),
                      )
                    else if (state.playState == 2 ||
                        state.playState == 3 ||
                        controller.buffering)
                      const Center(child: CircularProgressIndicator()),
                    if (_restoreSpeed != null)
                      const Align(
                        alignment: Alignment.topCenter,
                        child: SafeArea(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(
                              '倍速播放中',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ClipRect(
                      child: IgnorePointer(
                        ignoring: !_visible,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            AppBarAni(
                              controller: _animation,
                              isTop: true,
                              isFullScreen: true,
                              removeSafeArea: false,
                              child: _header(),
                            ),
                            AppBarAni(
                              controller: _animation,
                              isTop: false,
                              isFullScreen: true,
                              removeSafeArea: false,
                              child: _footer(state),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!controller.isLive && !_visible)
                      Positioned(
                        left: 32,
                        right: 32,
                        bottom: 28,
                        child: Obx(() {
                          final target = _seek.target.value;
                          if (target == null) return const SizedBox.shrink();
                          return IgnorePointer(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TvSeekFeedback(
                                  target: target,
                                  total: state.duration,
                                ),
                                const SizedBox(height: 12),
                                _progress(state, target, interactive: false),
                              ],
                            ),
                          );
                        }),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    controller.updates.removeListener(_onPlayback);
    _seek.dispose();
    _animation.dispose();
    super.dispose();
  }
}
