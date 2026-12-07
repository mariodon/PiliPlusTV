import 'dart:async';

import 'package:PiliPlus/services/cast/cast_projection_uri.dart';

class CastPlayerEvent {
  const CastPlayerEvent(this.command, this.body);
  final String command;
  final Map<String, dynamic> body;
}

abstract interface class CastPlayer {
  Stream<CastPlayerEvent> get events;
  Future<Map<String, dynamic>?> handle(
    String command,
    Map<String, dynamic> body,
  );
  Future<void> dispose();
}

/// The requested media was replaced or the receiver stopped before completion.
class CastPlaybackCancelled implements Exception {
  const CastPlaybackCancelled();

  @override
  String toString() => 'Cast playback cancelled';
}

/// A resolver failure code safe to send to the phone without response text.
class CastPlaybackFailure implements Exception {
  const CastPlaybackFailure(this.code);
  final int code;

  @override
  String toString() => 'Cast playback failed ($code)';
}

/// The phone's credentials belong to this request, never to the saved account.
class CastMediaRequest {
  CastMediaRequest._(this.fields, this.url, this.title, this.position);

  factory CastMediaRequest.play(Map<String, dynamic> body) {
    final fields = Map<String, dynamic>.of(body);
    const aliases = {
      'epId': 'eid',
      'seasonId': 'sid',
      'contentType': 'ct',
      'bvid': 'bd',
      'isOpen': 'io',
      'accessKey': 'key',
      'mobileVersion': 'mv',
      'seekTs': 'sk',
    };
    for (final entry in aliases.entries) {
      if (!fields.containsKey(entry.key) && fields.containsKey(entry.value)) {
        fields[entry.key] = fields[entry.value];
      }
    }
    final seek = castNumber(fields['seekTs'] ?? 0, 'seekTs').toInt();
    if (seek < 0) throw const FormatException('Negative seekTs');
    final version = castNumber(fields['mobileVersion'] ?? 0, 'mobileVersion');
    final seconds = version < 6240000 ? seek ~/ 1000 : seek;
    return CastMediaRequest._(
      Map.unmodifiable(fields),
      fields['url'] as String?,
      fields['title'] as String? ?? '',
      Duration(seconds: seconds),
    );
  }

  factory CastMediaRequest.playUrl(Map<String, dynamic> body) {
    final url = body['url'];
    if (url is! String) throw const FormatException('Missing media URL');
    final projection = CastProjectionUri.parse(url);
    validateCastUrl(projection.url);
    return CastMediaRequest.play({
      ...?projection.content,
      ...body,
      'url': projection.url,
    });
  }

  final Map<String, dynamic> fields;
  final String? url;
  final String title;
  final Duration position;
  int integer(String key, [int fallback = 0]) =>
      castNumber(fields[key] ?? fallback, key).toInt();
  int get contentType {
    final raw = integer('contentType', -1);
    if (raw < 0 && integer('roomId') > 0) return 3;
    return raw;
  }

  String? get accessKey => fields['accessKey'] as String?;
  bool get isLive => contentType == 3;
  int? get liveRoomId {
    if (!isLive) return null;
    final roomId = integer('roomId', integer('cid'));
    return roomId > 0 ? roomId : null;
  }

  bool? get danmakuPreference =>
      fields['isOpen'] is bool ? fields['isOpen'] as bool : null;
  bool get danmakuEnabled => danmakuPreference ?? false;
  int get desiredQuality => integer('userDesireQn', -1);
  double get speed =>
      castNumber(fields['userDesireSpeed'] ?? 1, 'speed').toDouble();

  Map<String, dynamic> get playItem => {
    for (final key in ['aid', 'cid', 'epId', 'seasonId', 'roomId'])
      if (fields.containsKey(key)) key: integer(key),
    // NVA reports the player's biz, not the input contentType enum.
    'contentType': switch (contentType) {
      0 => 1,
      1 => 2,
      2 => 3,
      3 => 4,
      _ => 21,
    },
  };
}

num castNumber(Object? value, String field) {
  final number = value is num
      ? value
      : value is String
      ? num.tryParse(value)
      : null;
  if (number == null || !number.isFinite) {
    throw FormatException('Invalid $field');
  }
  return number;
}

Uri validateCastUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('Media URL must be HTTP(S)');
  }
  return uri;
}

class CastMediaSource {
  const CastMediaSource({
    required this.url,
    this.audioUrl,
    this.title = '',
    this.quality = 0,
    this.qualities = const [],
    this.headers = const {},
  });
  final String url;
  final String? audioUrl;
  final String title;
  final int quality;
  final List<Map<String, dynamic>> qualities;
  final Map<String, String> headers;
}

abstract interface class CastSourceResolver {
  Future<CastMediaSource> resolve(CastMediaRequest request, {int? quality});
  Future<void> dispose();
}

class CastPlaybackSnapshot {
  const CastPlaybackSnapshot({
    this.playState = 0,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 100,
    this.speed = 1,
    this.danmaku = false,
    this.errorCode,
  });
  final int playState;
  final Duration position;
  final Duration duration;
  final double volume;
  final double speed;
  final bool danmaku;
  final int? errorCode;
}

/// A phone-submitted comment to display locally, not a request to post again.
class CastRemoteDanmaku {
  const CastRemoteDanmaku({
    required this.content,
    required this.size,
    required this.type,
    required this.color,
    this.remoteId = '',
    this.action = '',
  });

  factory CastRemoteDanmaku.fromJson(Map<String, dynamic> body) {
    final content = body['content'];
    final remoteId = body['mRemoteDmId'] ?? '';
    final action = body['action'] ?? '';
    final size = castNumber(body['size'] ?? 1, 'size');
    final type = castNumber(body['type'] ?? 1, 'type');
    final color = castNumber(body['color'] ?? 1, 'color');
    if (content is! String ||
        content.isEmpty ||
        remoteId is! String ||
        action is! String ||
        size <= 0 ||
        size > 0x7fffffff ||
        size != size.toInt() ||
        type < 1 ||
        type > 7 ||
        type != type.toInt() ||
        color < -0x80000000 ||
        color > 0xffffffff ||
        color != color.toInt()) {
      throw const FormatException('Invalid remote danmaku');
    }
    return CastRemoteDanmaku(
      content: content,
      size: size.toInt(),
      type: type.toInt(),
      color: color.toInt() & 0xffffffff,
      remoteId: remoteId,
      action: action,
    );
  }

  final String content;
  final int size;
  final int type;
  final int color;
  final String remoteId;
  final String action;
}

/// Native playback and presentation boundary; injected in protocol tests.
abstract interface class CastPlaybackController {
  CastPlaybackSnapshot get snapshot;
  Stream<CastPlaybackSnapshot> get changes;
  Future<void> open(
    CastMediaSource source,
    CastMediaRequest request, {
    required Duration position,
    required bool play,
  });
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<double> getVolume();
  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);
  Future<void> setDanmaku(bool open);
  Future<void> appendDanmaku(CastRemoteDanmaku danmaku);
  Future<void> setConnection(bool connected, String name);
  Future<void> dispose();
}

/// Protocol mapping is independent of Flutter, routes and native media plugins.
class CastSessionPlayer implements CastPlayer {
  CastSessionPlayer({
    required this._resolver,
    required this._createController,
    Map<String, dynamic> Function()? tvInfo,
  }) : _tvInfo = tvInfo ?? (() => {'tvVipInfo': -1, 'tvMid': 0});

  final CastSourceResolver _resolver;
  final CastPlaybackController Function() _createController;
  final Map<String, dynamic> Function() _tvInfo;
  final _events = StreamController<CastPlayerEvent>.broadcast();
  CastPlaybackController? _controller;
  StreamSubscription<CastPlaybackSnapshot>? _subscription;
  CastMediaRequest? _request;
  CastMediaSource? _source;
  int _generation = 0;
  int? _lastState;
  int? _lastControllerState;
  int? _protocolState;
  (int, int)? _lastProgress;
  bool? _lastDanmaku;
  bool _success = false;
  bool _disposed = false;
  Future<void>? _disposing;
  int _desiredQuality = -1;
  int _remoteStops = 0;

  @override
  Stream<CastPlayerEvent> get events => _events.stream;

  CastPlaybackController get _playback {
    if (_disposed) throw StateError('Cast player disposed');
    if (_controller == null) {
      _controller = _createController();
      _subscription = _controller!.changes.listen(_onSnapshot);
    }
    return _controller!;
  }

  void _emit(String command, Map<String, dynamic> body) {
    if (!_disposed) _events.add(CastPlayerEvent(command, body));
  }

  void _publishState(int state) {
    if (state != _lastState) {
      _lastState = state;
      _emit('OnPlayState', {'playState': state});
    }
  }

  void _publishDanmaku(bool open) {
    if (_lastDanmaku != open) {
      _lastDanmaku = open;
      _emit('OnDanmakuSwitch', {'open': open});
    }
  }

  void _onSnapshot(CastPlaybackSnapshot state) {
    if (state.playState == 7 &&
        _lastControllerState != 7 &&
        _remoteStops == 0) {
      ++_generation;
      _request = null;
      _source = null;
      _protocolState = null;
    }
    _lastControllerState = state.playState;
    final playState = _protocolState ?? state.playState;
    _publishState(playState);
    _publishDanmaku(state.danmaku);
    if (playState == 4 && !_success) {
      _success = true;
      _emit('PLAY_SUCCESS', {'playState': 4});
      _emit('OnQnSwitch', _qualityInfo);
    }
    final progress = (state.position.inSeconds, state.duration.inSeconds);
    if (progress != _lastProgress) {
      _lastProgress = progress;
      _emit('OnProgress', {'position': progress.$1, 'duration': progress.$2});
    }
    if (_protocolState == null && state.errorCode != null) {
      _emit('Error', {'errorCode': state.errorCode});
    }
  }

  Map<String, dynamic> _speedInfo(CastPlaybackSnapshot state) => {
    'currSpeed': state.speed,
    'supportSpeedList': _request?.isLive == true
        ? [1.0]
        : [0.5, 0.75, 1.0, 1.25, 1.5, 2.0],
  };

  Map<String, dynamic> get _qualityInfo => {
    'curQn': _source?.quality ?? 0,
    'userDesireQn': _desiredQuality,
    'supportQnList': _source?.qualities ?? const [],
  };

  void _requireCurrent(int generation) {
    if (_disposed || generation != _generation) {
      throw const CastPlaybackCancelled();
    }
  }

  @override
  Future<Map<String, dynamic>?> handle(
    String command,
    Map<String, dynamic> body,
  ) async {
    if (_disposed) {
      if (command == 'Play' || command == 'PlayUrl' || command == 'SwitchQn') {
        throw const CastPlaybackCancelled();
      }
      throw StateError('Cast player disposed');
    }
    switch (command) {
      case 'Play':
      case 'PlayUrl':
        final request = command == 'Play'
            ? CastMediaRequest.play(body)
            : CastMediaRequest.playUrl(body);
        final generation = ++_generation;
        _request = request;
        _source = null;
        _desiredQuality = request.desiredQuality;
        _success = false;
        _lastProgress = null;
        _protocolState = 2;
        _publishState(2);
        try {
          final source = await _resolver.resolve(request);
          _requireCurrent(generation);
          _source = source;
          _protocolState = null;
          await _playback.open(
            source,
            request,
            position: request.position,
            play: true,
          );
          _requireCurrent(generation);
        } catch (error) {
          _requireCurrent(generation);
          if (error is! CastPlaybackCancelled) {
            _protocolState = 8;
            _publishState(8);
          }
          rethrow;
        }
      case 'Pause':
        await _playback.pause();
      case 'Resume':
        await _playback.resume();
      case 'Stop':
        ++_generation;
        _request = null;
        _source = null;
        _protocolState = 7;
        _publishState(7);
        _remoteStops++;
        try {
          await _controller?.stop();
        } finally {
          _remoteStops--;
        }
      case 'Seek':
        final seconds = castNumber(body['seekTs'], 'seekTs');
        if (seconds < 0) throw const FormatException('Negative seekTs');
        await _playback.seek(Duration(milliseconds: (seconds * 1000).toInt()));
      case 'GetPlayInfo':
        final state = _controller?.snapshot ?? const CastPlaybackSnapshot();
        return {
          'playState': _protocolState ?? state.playState,
          'position': state.position.inMilliseconds,
          'duration': state.duration.inMilliseconds,
          'danmakuState': {'open': state.danmaku},
          'playItem': _request?.playItem,
          'qn': _qualityInfo,
          'title': _request?.title.isNotEmpty == true
              ? _request!.title
              : (_source?.title ?? ''),
          'url': _request?.url ?? '',
          'volume': (await _playback.getVolume()).round(),
          'speedInfo': _speedInfo(state),
        };
      case 'GetTvInfo':
        return _tvInfo();
      case 'GetVolume':
        return {'volume': (await _playback.getVolume()).round()};
      case 'SetVolume':
        await _playback.setVolume(
          castNumber(body['volume'], 'volume').clamp(0, 100).toDouble(),
        );
      case 'SwitchSpeed':
        final speed = castNumber(body['speed'], 'speed').toDouble();
        if (speed <= 0 || speed > 4) {
          throw const FormatException('Invalid speed');
        }
        if (_request?.isLive == true && speed != 1) {
          throw UnsupportedError('Live speed');
        }
        await _playback.setSpeed(speed);
        _emit('SpeedChanged', _speedInfo(_playback.snapshot));
      case 'SwitchQn':
        final request = _request;
        if (request == null || request.url != null || _protocolState != null) {
          throw UnsupportedError('No selectable quality');
        }
        final quality = castNumber(body['qn'], 'qn').toInt();
        if (quality <= 0) throw const FormatException('Invalid quality');
        final generation = ++_generation;
        try {
          final source = await _resolver.resolve(request, quality: quality);
          _requireCurrent(generation);
          final state = _playback.snapshot;
          await _playback.open(
            source,
            request,
            position: state.position,
            play: state.playState == 4,
          );
          _requireCurrent(generation);
          final previousTitle = _source?.title ?? '';
          _source = source.title.isNotEmpty || previousTitle.isEmpty
              ? source
              : CastMediaSource(
                  url: source.url,
                  audioUrl: source.audioUrl,
                  title: previousTitle,
                  quality: source.quality,
                  qualities: source.qualities,
                  headers: source.headers,
                );
          _desiredQuality = quality;
          _emit('OnQnSwitch', _qualityInfo);
        } catch (_) {
          _requireCurrent(generation);
          rethrow;
        }
      case 'SendDanmaku':
        final danmaku = CastRemoteDanmaku.fromJson(body);
        final request = _request;
        if (request == null ||
            request.isLive ||
            request.integer('cid') <= 0 ||
            _source == null ||
            _protocolState != null) {
          throw UnsupportedError('No active video danmaku');
        }
        await _playback.appendDanmaku(danmaku);
      case 'SwitchDanmaku':
        final open = body['open'];
        if (open is! bool) {
          throw const FormatException('Invalid danmaku switch');
        }
        await _playback.setDanmaku(open);
        _publishDanmaku(_playback.snapshot.danmaku);
      case 'SetConnection':
        final connected = body['connect'];
        final name = body['name'];
        if (connected is! bool || name is! String || name.isEmpty) {
          throw const FormatException('Invalid connection state');
        }
        await _playback.setConnection(connected, name);
      default:
        throw UnsupportedError('Unknown cast command');
    }
    return null;
  }

  @override
  Future<void> dispose() {
    if (_disposing case final pending?) return pending;
    _disposed = true;
    ++_generation;
    _request = null;
    _source = null;
    return _disposing = _dispose();
  }

  Future<void> _dispose() async {
    await _resolver.dispose();
    await _subscription?.cancel();
    await _controller?.dispose();
    await _events.close();
  }
}
