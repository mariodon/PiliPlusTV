import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/models_new/live/live_dm_info/data.dart';
import 'package:PiliPlus/models_new/live/live_dm_info/host_list.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/services/cast/cast_live_danmaku.dart';
import 'package:PiliPlus/tcp/live.dart';
import 'package:PiliPlus/utils/live_danmaku.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color, Colors;
import 'package:web_socket_channel/web_socket_channel.dart';

class _RealHttp extends HttpOverrides {}

Map<String, dynamic> _message(
  String text, {
  int uid = 42,
  int mode = 1,
  String command = 'DANMU_MSG',
}) {
  final first = List<dynamic>.filled(16, 0);
  first[15] = {
    'user': {
      'uid': uid,
      'base': {'name': 'viewer'},
    },
    'extra': jsonEncode({
      'id_str': 'real-format-id',
      'dm_type': 0,
      'color': 0x12abcd,
      'mode': mode,
      'reply_mid': 0,
    }),
  };
  return {
    'cmd': command,
    'info': [
      first,
      text,
      [uid, 'viewer'],
      [],
      0,
      0,
      0,
      0,
      {},
      {'ts': 1730000000, 'ct': 'check-token'},
    ],
  };
}

Uint8List _packet(List<int> body, {int version = 0, int operation = 5}) =>
    (BytesBuilder()
          ..add(
            PackageHeader(
              protocolVer: version,
              operationCode: operation,
              seq: 1,
            ).toBytes(body.length),
          )
          ..add(body))
        .takeBytes();

Uint8List _jsonPacket(Object body, {int operation = 5}) =>
    _packet(utf8.encode(jsonEncode(body)), operation: operation);

LiveDmInfoData _token([String token = 'token']) => LiveDmInfoData(
  token: token,
  hostList: [HostList(host: 'live.example', wssPort: 443)],
);

class _Sink implements WebSocketSink {
  final sent = <dynamic>[];
  final _done = Completer<void>();
  bool closed = false;

  @override
  void add(dynamic data) => sent.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      throw UnimplementedError('Expected binary packet');

  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (final data in stream) {
      add(data);
    }
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;
}

class _Channel implements WebSocketChannel {
  _Channel({bool ready = true}) {
    if (ready) readiness.complete();
  }

  final readiness = Completer<void>();
  final incoming = StreamController<dynamic>(sync: true);
  @override
  final _Sink sink = _Sink();
  @override
  Future<void> get ready => readiness.future;
  @override
  Stream<dynamic> get stream => incoming.stream;
  @override
  String? get protocol => null;
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppCastLiveDanmakuSource _source({
  required WebSocketChannel Function(Uri) connect,
  Future<LiveDmInfoData> Function(int)? tokenLoader,
}) => AppCastLiveDanmakuSource(
  connect: connect,
  tokenLoader: tokenLoader ?? ((_) async => _token()),
  uid: () => 7,
  selfUid: () => 7,
  blockColorful: () => false,
);

void main() {
  test('parseLiveDanmaku shares formatting, metadata, and optional rules', () {
    final rules = LiveDanmakuBlockRules()..update(['spam'], [99]);
    final parsed = parseLiveDanmaku(
      _message('other viewer', mode: 5, command: 'DANMU_MSG:4:0:2:2:2:0'),
      rules: rules,
      blockColorful: false,
      selfUid: 7,
    )!;
    expect(parsed.item.text, 'other viewer');
    expect(parsed.item.color, const Color(0xff12abcd));
    expect(parsed.item.type, DanmakuItemType.top);
    expect(parsed.item.selfSend, isFalse);
    final extra = parsed.item.extra as LiveDanmaku;
    expect(extra.mid, 42);
    expect(extra.id, 'real-format-id');
    expect(extra.ct, 'check-token');
    final chat = parsed.toChatMessage(showMedal: false);
    expect(chat.text, parsed.item.text);
    expect(chat.name, 'viewer');
    expect(chat.extra, same(extra));

    expect(
      parseLiveDanmaku(
        _message('contains spam'),
        rules: rules,
        blockColorful: false,
        selfUid: null,
      ),
      isNull,
    );
    expect(
      parseLiveDanmaku(
        _message('normal', uid: 99),
        rules: rules,
        blockColorful: false,
        selfUid: null,
      ),
      isNull,
    );
    expect(
      parseLiveDanmaku(
        {'cmd': 'DANMU_MSG', 'info': []},
        blockColorful: false,
        selfUid: null,
      ),
      isNull,
    );

    final white = parseLiveDanmaku(
      _message('own', uid: 7, mode: 4),
      blockColorful: true,
      selfUid: 7,
    )!;
    expect(white.item.color, Colors.white);
    expect(white.item.type, DanmakuItemType.bottom);
    expect(white.item.selfSend, isTrue);
  });

  test('compressed concatenated packets survive malformed payloads', () {
    final transport = LiveMessageStream(
      streamToken: '',
      roomId: 1,
      uid: 0,
      servers: [],
    );
    final received = <String>[];
    transport.addEventListener((message) {
      final parsed = parseLiveDanmaku(
        message,
        blockColorful: false,
        selfUid: null,
      );
      if (parsed != null) received.add(parsed.item.text);
    });
    final nested =
        (BytesBuilder()
              ..add(_jsonPacket(_message('first')))
              ..add(_packet(utf8.encode('{invalid')))
              ..add(_jsonPacket({'cmd': 'DANMU_MSG', 'info': []}))
              ..add(_jsonPacket(_message('last'))))
            .takeBytes();
    transport.onData(_packet(zlib.encode(nested), version: 2));
    expect(received, ['first', 'last']);
    transport
      ..close()
      ..onData(_jsonPacket(_message('after close')));
    expect(received, ['first', 'last']);
  });

  test('real WebSocket delivers Brotli comments from another viewer', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final peers = <WebSocket>[];
      // One protocol-v0 DANMU_MSG packet compressed with Brotli, as sent in v3.
      final compressed = base64Decode(
        'Gy4BIBwJ5abLjJX6ElwIopozJeM7qz+ErqwA1V8BwGUSEK3D0tXXcrc90AsGwt+CVtJpS9KsrGWQQECPbUlQ25wE3QQLorOvud4wSrZhONeMv1LO7rEH7cagP1/1pz0C9zC0dpQhByqhnC57BJ6CUOaEsoDvXxp/HM0d5MJlv/r9v0ImKBfNXjTzsheUsH+stDFC5ijbry5kruf5kZcqQQPKSng8WD3WvjKnoFg0v6///VLfG2kuN96WXuD7Ipb/D27sOzkqdn8gRTDvW+U7',
      );
      server.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peers.add(peer);
        peer.listen((_) {
          peer
            ..add(_jsonPacket({'code': 0}, operation: 8))
            ..add(_packet(compressed, version: 3));
        });
      });
      final source = _source(
        connect: (_) => WebSocketChannel.connect(
          Uri(scheme: 'ws', host: server.address.address, port: server.port),
        ),
      );
      try {
        final received = source.messages.first.timeout(
          const Duration(seconds: 3),
        );
        await source.start(1234);
        final item = await received;
        expect(item.text, 'Brotli viewer');
        expect(item.selfSend, isFalse);
        expect(item.color, const Color(0xff12abcd));
        expect((item.extra as LiveDanmaku).mid, 42);
      } finally {
        await source.dispose();
        for (final peer in peers) {
          await peer.close();
        }
        await server.close(force: true);
      }
    }, _RealHttp());
  });

  testWidgets('disconnect refreshes token and delivers comments again', (
    tester,
  ) async {
    final sockets = <_Channel>[];
    final rooms = <int>[];
    final messages = <DanmakuContentItem<DanmakuExtra>>[];
    final source = _source(
      connect: (_) {
        final socket = _Channel();
        sockets.add(socket);
        return socket;
      },
      tokenLoader: (room) async {
        rooms.add(room);
        return _token('token-${rooms.length}');
      },
    );
    source.messages.listen(messages.add);
    await source.start(1234);
    final auth = jsonDecode(
      utf8.decode((sockets[0].sink.sent.single as Uint8List).sublist(16)),
    );
    expect(auth['roomid'], 1234);
    expect(auth['uid'], 7);
    expect(auth['key'], 'token-1');
    sockets[0].incoming.add(_jsonPacket({'code': 0}, operation: 8));
    sockets[0].incoming.add(_jsonPacket(_message('before disconnect')));
    unawaited(sockets[0].incoming.close());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(rooms, [1234]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(rooms, [1234, 1234]);
    final nextAuth = jsonDecode(
      utf8.decode((sockets[1].sink.sent.single as Uint8List).sublist(16)),
    );
    expect(nextAuth['key'], 'token-2');
    sockets[1].incoming.add(_jsonPacket({'code': 0}, operation: 8));
    sockets[1].incoming.add(_jsonPacket(_message('after reconnect')));
    await tester.pump();
    expect(messages.map((item) => item.text), [
      'before disconnect',
      'after reconnect',
    ]);
    await source.dispose();
    expect(sockets.every((socket) => socket.sink.closed), isTrue);
    unawaited(sockets[1].incoming.close());
  });

  testWidgets(
    'network errors use bounded backoff and disposal cancels retries',
    (tester) async {
      var attempts = 0;
      final source = _source(
        connect: (_) => throw StateError('No socket should be created'),
        tokenLoader: (_) {
          ++attempts;
          return Future<LiveDmInfoData>.error(StateError('offline'));
        },
      );
      source.messages.listen((_) {});
      await source.start(1);
      await tester.pump();
      for (final seconds in [1, 2, 4, 8, 16, 30, 30]) {
        final previous = attempts;
        await tester.pump(Duration(seconds: seconds - 1));
        expect(attempts, previous);
        await tester.pump(const Duration(seconds: 1));
        expect(attempts, previous + 1);
      }
      await source.dispose();
      final previous = attempts;
      await tester.pump(const Duration(seconds: 60));
      expect(attempts, previous);
    },
  );

  testWidgets('dispose cancels pending token load and socket readiness', (
    tester,
  ) async {
    final lateToken = Completer<LiveDmInfoData>();
    var connections = 0;
    final tokenSource = _source(
      connect: (_) {
        ++connections;
        return _Channel();
      },
      tokenLoader: (_) => lateToken.future,
    );
    var completed = false;
    tokenSource.messages.listen((_) {}, onDone: () => completed = true);
    final startToken = tokenSource.start(1);
    await tester.pump();
    await tokenSource.dispose();
    lateToken.complete(_token());
    await startToken;
    await tester.pump(const Duration(seconds: 60));
    expect(connections, 0);
    expect(completed, isTrue);

    final socket = _Channel(ready: false);
    final readySource = _source(connect: (_) => socket);
    final startReady = readySource.start(1);
    await tester.pump();
    await readySource.dispose();
    expect(socket.sink.closed, isTrue);
    socket.readiness.complete();
    await startReady;
    await tester.pump(const Duration(seconds: 60));
    expect(socket.sink.sent, isEmpty);
    unawaited(socket.incoming.close());
  });

  testWidgets('rejected or malformed auth closes socket and refreshes token', (
    tester,
  ) async {
    final sockets = <_Channel>[];
    var tokens = 0;
    final received = <String>[];
    final source = _source(
      connect: (_) {
        final socket = _Channel();
        sockets.add(socket);
        return socket;
      },
      tokenLoader: (_) async => _token('secret-${++tokens}'),
    );
    source.messages.listen((item) => received.add(item.text));
    await source.start(8);
    sockets.last.incoming.add(_jsonPacket({'code': -101}, operation: 8));
    sockets.last.incoming.add(_jsonPacket(_message('rejected')));
    await tester.pump();
    expect(received, isEmpty);
    expect(sockets.last.sink.closed, isTrue);

    await tester.pump(const Duration(seconds: 1));
    expect(tokens, 2);
    sockets.last.incoming.add(_packet(utf8.encode('{bad'), operation: 8));
    await tester.pump();
    expect(sockets.last.sink.closed, isTrue);

    await tester.pump(const Duration(seconds: 2));
    expect(tokens, 3);
    sockets.last.incoming.add(_jsonPacket({'code': 0}, operation: 8));
    sockets.last.incoming.add(_jsonPacket(_message('authenticated')));
    await tester.pump();
    expect(received, ['authenticated']);
    await source.dispose();
    for (final socket in sockets) {
      unawaited(socket.incoming.close());
    }
  });

  testWidgets('socket timeout closes the failed host before trying the next', (
    tester,
  ) async {
    final pending = _Channel(ready: false);
    final connected = _Channel();
    final visited = <String>[];
    final transport = LiveMessageStream(
      streamToken: 'token',
      roomId: 1,
      uid: 7,
      servers: ['wss://first.example/sub', 'wss://second.example/sub'],
      showConnectionErrors: false,
      connect: (uri) {
        visited.add(uri.host);
        return visited.length == 1 ? pending : connected;
      },
    );
    final start = transport.init();
    await tester.pump(const Duration(seconds: 15));
    await start;
    expect(visited, ['first.example', 'second.example']);
    expect(pending.sink.closed, isTrue);
    expect(pending.sink.sent, isEmpty);
    expect(connected.sink.sent, hasLength(1));
    pending.readiness.complete();
    connected.incoming.add(_jsonPacket({'code': 0}, operation: 8));
    await tester.pump();
    expect(pending.sink.sent, isEmpty);
    transport.close();
    expect(connected.sink.closed, isTrue);
    unawaited(pending.incoming.close());
    unawaited(connected.incoming.close());
  });
}
