import 'dart:async';

import 'package:PiliPlus/http/live.dart';
import 'package:PiliPlus/models_new/live/live_dm_info/data.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/tcp/live.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/live_danmaku.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

abstract interface class CastLiveDanmakuSource {
  Stream<DanmakuContentItem<DanmakuExtra>> get messages;
  Future<void> start(int roomId);
  Future<void> dispose();
}

class AppCastLiveDanmakuSource implements CastLiveDanmakuSource {
  AppCastLiveDanmakuSource({
    Future<LiveDmInfoData> Function(int roomId)? tokenLoader,
    this._connect,
    int Function()? uid,
    int? Function()? selfUid,
    bool Function()? blockColorful,
  }) : _tokenLoader = tokenLoader ?? _loadToken,
       _uid = uid ?? (() => Accounts.heartbeat.mid),
       _selfUid =
           selfUid ?? (() => Accounts.main.isLogin ? Accounts.main.mid : null),
       _blockColorful = blockColorful ?? (() => DanmakuOptions.blockColorful);

  final Future<LiveDmInfoData> Function(int) _tokenLoader;
  final WebSocketChannel Function(Uri)? _connect;
  final int Function() _uid;
  final int? Function() _selfUid;
  final bool Function() _blockColorful;
  final _messages =
      StreamController<DanmakuContentItem<DanmakuExtra>>.broadcast();
  LiveMessageStream? _connection;
  Timer? _retry;
  int? _roomId;
  int _generation = 0;
  int _failures = 0;
  bool _disposed = false;

  @override
  Stream<DanmakuContentItem<DanmakuExtra>> get messages => _messages.stream;

  static Future<LiveDmInfoData> _loadToken(int roomId) async =>
      (await LiveHttp.liveRoomGetDanmakuToken(roomId: roomId)).data;

  @override
  Future<void> start(int roomId) async {
    if (_disposed || _roomId != null) return;
    _roomId = roomId;
    await _attempt();
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  Future<void> _attempt() async {
    final generation = ++_generation;
    try {
      // Refresh the token and host list on every reconnect, including auth failure.
      final info = await _tokenLoader(_roomId!).timeout(
        const Duration(seconds: 15),
      );
      if (!_isCurrent(generation)) return;
      final connection = LiveMessageStream(
        streamToken: info.token,
        roomId: _roomId!,
        uid: _uid(),
        servers: info.hostList
            .map((host) => 'wss://${host.host}:${host.wssPort}/sub')
            .toList(),
        connect: _connect,
        showConnectionErrors: false,
        onAuthenticated: () {
          if (_isCurrent(generation)) _failures = 0;
        },
        onDisconnected: (_, _) => _failed(generation),
      );
      _connection = connection;
      connection.addEventListener((object) {
        if (!_isCurrent(generation)) return;
        final parsed = parseLiveDanmaku(
          object,
          blockColorful: _blockColorful(),
          selfUid: _selfUid(),
        );
        if (parsed != null) _messages.add(parsed.item);
      });
      await connection.init();
    } catch (_) {
      _failed(generation);
    }
  }

  void _failed(int generation) {
    if (!_isCurrent(generation)) return;
    ++_generation;
    _connection = null;
    // 1, 2, 4, 8, 16, then 30 seconds; no unbounded retry storm.
    final seconds = _failures < 5 ? 1 << _failures : 30;
    if (_failures < 5) ++_failures;
    _retry = Timer(Duration(seconds: seconds), () {
      _retry = null;
      if (!_disposed) unawaited(_attempt());
    });
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _retry?.cancel();
    _retry = null;
    _connection?.close();
    _connection = null;
    await _messages.close();
  }
}
