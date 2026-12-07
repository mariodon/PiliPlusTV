import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/playback_wakelock.dart';
import 'package:PiliPlus/services/cast/cast_native_playback.dart';
import 'package:PiliPlus/services/cast/cast_playback_page.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/services/cast/cast_source_resolver.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Isolated media_kit session that does not mutate normal player state.
class AppCastPlayer extends CastSessionPlayer {
  factory AppCastPlayer({
    CastSourceResolver? resolver,
    CastPlaybackController Function()? createController,
  }) {
    late final AppCastPlayer player;
    player = AppCastPlayer._(
      resolver:
          resolver ??
          AppCastSourceResolver(
            preferredCodecs: () => Pref.preferCodecs,
            liveStream: () => Pref.liveStream,
          ),
      tvInfo: () {
        final account = Accounts.main;
        final isLogin = account.isLogin;
        return {
          'tvMid': isLogin ? account.mid : 0,
          // Ordinary VIP status does not establish TV VIP entitlement.
          'tvVipInfo': isLogin ? 0 : -1,
        };
      },
      createController:
          createController ??
          () => AppCastPlaybackController(
            onSwitchQuality: (qn) => player.handle('SwitchQn', {'qn': qn}),
          ),
    );
    return player;
  }

  AppCastPlayer._({
    required super.resolver,
    required super.createController,
    required super.tvInfo,
  });
}

class AppCastPlaybackController implements CastPlaybackController {
  AppCastPlaybackController({this.onSwitchQuality});

  final Future<void> Function(int quality)? onSwitchQuality;
  final updates = ValueNotifier<int>(0);
  final _changes = StreamController<CastPlaybackSnapshot>.broadcast();
  final _remoteDanmaku = StreamController<CastRemoteDanmaku>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Player? _player;
  VideoController? video;
  Route<void>? _route;
  NavigatorState? _navigator;
  CastMediaRequest? _request;
  Future<void> _tail = Future.value();
  Future<void>? _disposing;
  bool _disposed = false;
  bool _opening = false;
  bool _stopped = true;
  int _generation = 0;
  int _state = 0;
  CastNativePlaybackEvents? _nativePlayback;
  int _loadGeneration = -1;
  int _nativeGeneration = -1;
  int? _nativeEntryId;
  int? _nativeTerminalState;
  bool _mediaLoaded = false;
  bool _playbackStarted = false;
  double _volume = 100;
  bool _danmaku = false;
  int _danmakuRevision = 0;
  String _sourceTitle = '';
  int _quality = 0;
  List<Map<String, dynamic>> _qualities = const [];
  String connectionName = '';

  String get title =>
      _request?.title.isNotEmpty == true ? _request!.title : _sourceTitle;
  bool get isLive => _request?.isLive == true;
  int get quality => _quality;
  List<Map<String, dynamic>> get qualities => _qualities;
  bool get canSwitchQuality => onSwitchQuality != null && _qualities.isNotEmpty;
  String get qualityLabel {
    for (final item in _qualities) {
      if (item['quality'] == _quality) {
        final display = item['displayDesc'] as String?;
        if (display != null && display.isNotEmpty) return display;
        final desc = item['description'] as String?;
        if (desc != null && desc.isNotEmpty) return desc;
      }
    }
    return _qualities.isNotEmpty ? '画质' : '';
  }

  int get danmakuRevision => _danmakuRevision;
  Stream<CastRemoteDanmaku> get remoteDanmaku => _remoteDanmaku.stream;
  Duration get buffered => _player?.state.buffer ?? Duration.zero;
  bool get buffering => _player?.state.buffering ?? false;
  double get boostSpeed => Pref.enableAutoLongPressSpeed
      ? snapshot.speed * 2
      : Pref.longPressSpeedDefault;
  int? get danmakuCid {
    if (isLive) return null;
    final cid = _request?.integer('cid') ?? 0;
    return cid > 0 ? cid : null;
  }

  int? get danmakuRoomId => _request?.liveRoomId;
  bool get canShowDanmaku => danmakuCid != null || danmakuRoomId != null;

  bool get _systemVolume => Platform.isAndroid || Platform.isIOS;

  @override
  Stream<CastPlaybackSnapshot> get changes => _changes.stream;

  @override
  CastPlaybackSnapshot get snapshot => CastPlaybackSnapshot(
    playState: _state,
    position: _player?.state.position ?? Duration.zero,
    duration: _player?.state.duration ?? Duration.zero,
    volume: _volume,
    speed: _player?.state.rate ?? 1,
    danmaku: _danmaku,
  );

  void _notify({int? errorCode}) {
    if (_disposed) return;
    final state = snapshot;
    _changes.add(
      errorCode == null
          ? state
          : CastPlaybackSnapshot(
              playState: state.playState,
              position: state.position,
              duration: state.duration,
              volume: state.volume,
              speed: state.speed,
              errorCode: errorCode,
              danmaku: state.danmaku,
            ),
    );
    updates.value++;
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    if (_disposed) return Future.error(StateError('Cast playback disposed'));
    final result = _tail.then((_) async {
      if (!_disposed) await operation();
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _wake(bool enabled) =>
      PlaybackWakeLock.instance.set(this, enabled);

  bool _current(int generation) => !_disposed && generation == _generation;

  void _requireCurrent(int generation) {
    if (!_current(generation)) throw const CastPlaybackCancelled();
  }

  void _onNativePlayback(CastNativePlaybackEvent event) {
    if (_disposed || _stopped) return;
    if (event.type == CastNativePlaybackEventType.started) {
      _nativeGeneration = _loadGeneration;
      _nativeEntryId = event.entryId;
      _nativeTerminalState = null;
      _mediaLoaded = false;
      _playbackStarted = false;
    }
    if (!_current(_nativeGeneration) || event.entryId != _nativeEntryId) return;
    switch (event.type) {
      case CastNativePlaybackEventType.started:
        break;
      case CastNativePlaybackEventType.loaded:
        _mediaLoaded = true;
      case CastNativePlaybackEventType.restarted:
        _playbackStarted = true;
        _nativeTerminalState = null;
      case CastNativePlaybackEventType.completed:
        _nativeTerminalState = 6;
      case CastNativePlaybackEventType.failed:
        _nativeTerminalState = 8;
    }
    _syncPlaybackState(
      errorCode: event.type == CastNativePlaybackEventType.failed ? -1 : null,
    );
  }

  void _resetNativePlayback() {
    _loadGeneration = -1;
    _nativeGeneration = -1;
    _nativeEntryId = null;
    _nativeTerminalState = null;
    _mediaLoaded = false;
    _playbackStarted = false;
  }

  void _syncPlaybackState({int? errorCode}) {
    final player = _player;
    if (_disposed ||
        _opening ||
        _stopped ||
        player == null ||
        !_current(_nativeGeneration)) {
      return;
    }
    final wasPlaying = _state == 4;
    final native = player.state;
    _state =
        _nativeTerminalState ??
        (!_mediaLoaded
            ? 2
            : native.completed
            ? 6
            : native.playing
            ? (_playbackStarted ? 4 : 3)
            : 5);
    _notify(errorCode: errorCode);
    if (_state == 8 || wasPlaying != (_state == 4)) {
      unawaited(_wake(_state == 4));
    }
  }

  Future<void> _createPlayer(int generation) async {
    if (_player != null) return;
    final hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;
    final options = <String, String>{
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
    };
    final autosync = Pref.autosync;
    if (autosync != '0') {
      options['autosync'] = autosync;
    }
    final player = await Player.create(
      configuration: PlayerConfiguration(options: options),
    );
    if (!_current(generation)) {
      await player.dispose();
      return;
    }
    CastNativePlaybackEvents? nativePlayback;
    try {
      final controller = await VideoController.create(
        player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: hwdec != null,
          androidAttachSurfaceAfterVideoParameters: false,
          hwdec: hwdec,
        ),
      );
      if (!_current(generation)) {
        await player.dispose();
        return;
      }
      if (Platform.isAndroid) player.setProperty('force-window', 'no');
      if (!_systemVolume) await player.setVolume(_volume);
      if (!_current(generation)) {
        await player.dispose();
        return;
      }
      // Decoder log errors are not terminal; libmpv END_FILE supplies that result.
      nativePlayback = CastNativePlaybackEvents(player, _onNativePlayback);
      final stream = player.stream;
      _player = player;
      video = controller;
      _nativePlayback = nativePlayback;
      _subscriptions.addAll([
        stream.playing.listen((_) => _syncPlaybackState()),
        stream.completed.listen((completed) {
          if (completed) {
            if (_mediaLoaded &&
                _nativeTerminalState != 8 &&
                _current(_nativeGeneration)) {
              _nativeTerminalState = 6;
              _syncPlaybackState();
            }
          } else {
            _syncPlaybackState();
          }
        }),
        stream.position.listen((_) {
          if (!_opening) _notify();
        }),
        stream.duration.listen((_) {
          if (!_opening) _notify();
        }),
        stream.buffer.listen((_) {
          if (!_opening) _notify();
        }),
        stream.buffering.listen((_) {
          if (!_opening) _notify();
        }),
      ]);
    } catch (_) {
      if (!identical(_nativePlayback, nativePlayback)) {
        nativePlayback?.dispose();
      }
      if (!identical(_player, player)) await player.dispose();
      rethrow;
    }
  }

  void _showRoute() {
    if (_route != null) return;
    final navigator = Get.key.currentState;
    if (navigator == null) {
      throw StateError('Application navigator unavailable');
    }
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: '/cast'),
      builder: (_) => CastPlaybackPage(controller: this),
    );
    _route = route;
    _navigator = navigator;
    unawaited(
      navigator.push(route).then((_) {
        if (identical(_route, route)) {
          _route = null;
          _navigator = null;
          if (!_disposed) unawaited(stop());
        }
      }),
    );
  }

  void _closeRoute() {
    final route = _route;
    final navigator = _navigator;
    _route = null;
    _navigator = null;
    if (route != null && navigator != null && route.isActive) {
      navigator.removeRoute(route);
    }
  }

  @override
  Future<void> open(
    CastMediaSource source,
    CastMediaRequest request, {
    required Duration position,
    required bool play,
  }) {
    if (_disposed) return Future.error(const CastPlaybackCancelled());
    final generation = ++_generation;
    return _enqueue(() async {
      _requireCurrent(generation);
      _nativePlayback?.drain();
      _resetNativePlayback();
      _opening = true;
      _stopped = false;
      _state = 2;
      final speed = identical(_request, request)
          ? snapshot.speed
          : request.speed;
      final defaultDanmaku = request.isLive
          ? Pref.enableShowLiveDanmaku
          : Pref.enableShowDanmaku;
      _danmaku =
          (request.isLive
              ? request.liveRoomId != null
              : request.integer('cid') > 0) &&
          (identical(_request, request)
              ? _danmaku
              : (request.danmakuPreference ?? defaultDanmaku));
      ++_danmakuRevision;
      if (!identical(_request, request) || source.title.isNotEmpty) {
        _sourceTitle = source.title;
      }
      _quality = source.quality;
      _qualities = List.unmodifiable(source.qualities);
      _request = request;
      _notify();
      var mediaOpened = false;
      try {
        if (speed <= 0 || speed > 4) {
          throw const FormatException('Invalid playback speed');
        }
        await _createPlayer(generation);
        _requireCurrent(generation);
        await PlPlayerController.pauseIfExists();
        _requireCurrent(generation);
        _showRoute();
        final audio = source.audioUrl;
        final url = audio == null
            ? source.url
            : 'edl://!no_chapters;%${utf8.encode(source.url).length}%${source.url};'
                  '!new_stream;!no_chapters;%${utf8.encode(audio).length}%$audio';
        _nativePlayback?.drain();
        _loadGeneration = generation;
        _player!.setMediaHeader(
          userAgent: source.headers['user-agent'] ?? '',
          referer: source.headers['referer'] ?? '',
        );
        mediaOpened = true;
        await _player!.open(
          Media(url, start: request.isLive ? null : position),
          play: false,
        );
        _requireCurrent(generation);
        await _player!.setRate(request.isLive ? 1 : speed);
        _requireCurrent(generation);
        if (play) await _player!.play();
        _requireCurrent(generation);
        if (_nativeTerminalState == 8) {
          throw StateError('Unable to open cast media');
        }
        _opening = false;
        _syncPlaybackState();
      } catch (_) {
        if (mediaOpened && _current(generation)) {
          _loadGeneration = -1;
          try {
            await _player?.stop();
          } catch (_) {}
          _nativePlayback?.drain();
        }
        _requireCurrent(generation);
        _nativeTerminalState = 8;
        _state = 8;
        _notify();
        unawaited(_wake(false));
        rethrow;
      } finally {
        _opening = false;
      }
    }).then((_) => _requireCurrent(generation));
  }

  Player get _activePlayer {
    if (_player == null || _stopped) throw StateError('No active cast media');
    return _player!;
  }

  @override
  Future<void> pause() => _enqueue(() => _activePlayer.pause());
  @override
  Future<void> resume() => _enqueue(() => _activePlayer.play());

  @override
  Future<void> seek(Duration position) => _enqueue(() async {
    if (isLive) throw UnsupportedError('Live seeking');
    final player = _activePlayer;
    final end = player.state.duration;
    ++_danmakuRevision;
    await player.seek(end > Duration.zero && position > end ? end : position);
    _notify();
  });

  @override
  Future<void> setSpeed(double speed) => _enqueue(() async {
    await _activePlayer.setRate(speed);
    _notify();
  });

  Future<void> switchQuality(int quality) {
    final switcher = onSwitchQuality;
    if (switcher == null) {
      return Future.error(UnsupportedError('Quality switching unavailable'));
    }
    return switcher(quality);
  }

  @override
  Future<void> stop() {
    ++_generation;
    return _enqueue(() async {
      _stopped = true;
      _resetNativePlayback();
      await _player?.stop();
      _nativePlayback?.drain();
      _state = 7;
      _request = null;
      _sourceTitle = '';
      _quality = 0;
      _qualities = const [];
      _danmaku = false;
      ++_danmakuRevision;
      _notify();
      _closeRoute();
      await _wake(false);
    });
  }

  @override
  Future<double> getVolume() async {
    if (_systemVolume) {
      final volume = await FlutterVolumeController.getVolume();
      if (volume == null) throw StateError('System volume unavailable');
      _volume = volume * 100;
    }
    return _volume;
  }

  @override
  Future<void> setVolume(double volume) => _enqueue(() async {
    if (_systemVolume) {
      await FlutterVolumeController.setVolume(volume / 100);
    } else {
      await _player?.setVolume(volume);
    }
    _volume = volume;
    _notify();
  });

  @override
  Future<void> setDanmaku(bool open) => _enqueue(() async {
    if (!canShowDanmaku) {
      throw UnsupportedError('This media has no danmaku');
    }
    if (_danmaku == open) return;
    _danmaku = open;
    _notify();
  });

  @override
  Future<void> appendDanmaku(CastRemoteDanmaku danmaku) async {
    if (_disposed ||
        _stopped ||
        _opening ||
        danmakuCid == null ||
        !_remoteDanmaku.hasListener) {
      throw UnsupportedError('No active video danmaku');
    }
    _remoteDanmaku.add(danmaku);
  }

  @override
  Future<void> setConnection(bool connected, String name) async {
    connectionName = connected ? name : '';
    _notify();
  }

  @override
  Future<void> dispose() {
    if (_disposing case final pending?) return pending;
    _disposed = true;
    ++_generation;
    _closeRoute();
    return _disposing = _disposePlayback();
  }

  Future<void> _disposePlayback() async {
    await _tail;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    _nativePlayback?.dispose();
    _nativePlayback = null;
    await _player?.dispose();
    _player = null;
    video = null;
    _request = null;
    _sourceTitle = '';
    _quality = 0;
    _qualities = const [];
    await _wake(false);
    await _changes.close();
    await _remoteDanmaku.close();
    updates.dispose();
  }
}
