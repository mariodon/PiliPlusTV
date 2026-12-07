import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/services/cast/cast_tcp_server.dart';
import 'package:flutter_test/flutter_test.dart';

final _loopback = InternetAddress.loopbackIPv4;
const _wireServer = 'Linux/3.0.0, UPnP/1.0, Platinum/1.0.5.13';

void main() {
  Future<CastTcpServer> start({
    String uuid = 'receiver',
    bool heartbeat = false,
    Future<CastHttpResponse> Function(CastHttpRequest)? http,
    Future<NvaResponse> Function(NvaMessage)? nva,
    void Function(Object, StackTrace)? onError,
  }) async {
    final server = await CastTcpServer.bind(
      _loopback,
      0,
      uuid: uuid,
      enableHeartbeat: heartbeat,
      onHttp: http ?? (_) async => const CastHttpResponse(body: [111, 107]),
      onNvaRequest: nva ?? (_) async => const NvaResponse(),
      onError: onError,
    );
    addTearDown(server.close);
    return server;
  }

  Future<_Peer> connect(CastTcpServer server) async {
    final peer = _Peer(await Socket.connect(_loopback, server.port));
    addTearDown(peer.close);
    return peer;
  }

  test('HTTP handles Content-Length, chunked, HEAD, and keep-alive', () async {
    final requests = <CastHttpRequest>[];
    final server = await start(
      http: (request) async {
        requests.add(request);
        return CastHttpResponse(body: utf8.encode('reply:${request.uri.path}'));
      },
    );
    final peer = await connect(server);
    peer.text(
      'POST /length HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello'
      'POST /chunks HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n'
      '2\r\nhe\r\n3\r\nllo\r\n0\r\n\r\n'
      'HEAD /head HTTP/1.1\r\n\r\n'
      'GET /last HTTP/1.1\r\nConnection: close\r\n\r\n',
    );
    final first = await peer.http();
    expect(utf8.decode(first.body), 'reply:/length');
    expect(first.headers['server'], _wireServer);
    expect(utf8.decode((await peer.http()).body), 'reply:/chunks');
    final head = await peer.http(head: true);
    expect(head.headers['content-length'], '11');
    expect(head.body, isEmpty);
    expect(head.headers['server'], _wireServer);
    final last = await peer.http();
    expect(utf8.decode(last.body), 'reply:/last');
    expect(last.headers['connection'], 'close');
    expect(requests.take(2).map((r) => utf8.decode(r.body)), [
      'hello',
      'hello',
    ]);
    await peer.closed;
  });

  test(
    'NVA handshake handles split headers, coalesced frames, and missing Session',
    () async {
      final messages = <NvaMessage>[];
      final server = await start(
        nva: (message) async {
          messages.add(message);
          return const NvaResponse();
        },
      );
      final peer = await connect(server);
      peer.text('SETUP /cast NVA/1.0\r\n\r\n');
      final rejected = await peer.http();
      expect(rejected.protocol, 'NVA/1.0');
      expect(rejected.status, 400);
      expect(rejected.headers['server'], _wireServer);
      expect(rejected.headers['content-length'], '0');
      expect(rejected.headers.containsKey('session'), isFalse);
      expect(rejected.headers.containsKey('nvaversion'), isFalse);
      expect(rejected.headers.containsKey('uuid'), isFalse);
      expect(rejected.headers.containsKey('connection'), isFalse);
      expect(HttpDate.parse(rejected.headers['date']!).isUtc, isTrue);

      peer.text('SETUP /cast NVA/1.0\r\nSess');
      await peer.socket.flush();
      final seek = _frame(
        42,
        attributes: {'Command': 'Seek'},
        body: utf8.encode('{"seekTs":120}'),
      );
      peer.send([...ascii.encode('ion: s\r\n\r\n'), ...seek.take(3)]);
      final accepted = await peer.http();
      expect(accepted.status, 200);
      expect(accepted.protocol, 'NVA/1.0');
      expect(accepted.headers['server'], _wireServer);
      expect(accepted.headers['session'], 's');
      expect(accepted.headers['nvaversion'], '1');
      expect(accepted.headers['connection'], 'Keep-Alive');
      expect(accepted.headers['content-length'], '0');
      expect(HttpDate.parse(accepted.headers['date']!).isUtc, isTrue);
      expect(accepted.headers['uuid'], 'receiver');
      peer.send(seek.skip(3).toList());
      final reply = await peer.frame();
      expect(reply.header, 0xc000);
      expect(reply.sequence, 42);
      expect(messages.single.attributes, {'Command': 'Seek'});
      expect(utf8.decode(messages.single.body), '{"seekTs":120}');
    },
  );

  test('NVA duplicate headers retain the first session and connection', () async {
    final server = await start();
    final first = await connect(server);
    first.text(
      'SETUP /cast NVA/1.0\r\n'
      'Session: original\r\nsEsSiOn: other\r\n'
      'Connection: Keep-Alive\r\nconnection: close\r\n\r\n',
    );
    final accepted = await first.http();
    expect(accepted.status, 200);
    expect(accepted.headers['session'], 'original');
    expect(accepted.headers['connection'], 'Keep-Alive');
    server.broadcast({'Command': 'Event'}, Uint8List(0));
    final event = await first.frame();
    first.send(_frame(event.sequence, header: 0xc000));

    final restored = await connect(server);
    await restored.setup(method: 'RESTORE', id: 'original');
    await first.closed;
    server.broadcast({'Command': 'Event'}, Uint8List(0));
    expect((await restored.frame()).sequence, event.sequence + 1);
  });

  test('NVA accepts empty Session and applies response metadata on close', () async {
    final server = await start(uuid: '');
    final peer = await connect(server);
    peer.text(
      'RESTORE /cast nva/2.0\r\n'
      'Session:\r\nNvaVersion: 99\r\n'
      'Accept-Language: zh-CN\r\nConnection: close\r\n\r\n',
    );
    final response = await peer.http();
    expect(response.protocol, 'NVA/1.0');
    expect(response.status, 200);
    expect(response.headers['session'], '');
    expect(response.headers['nvaversion'], '1');
    expect(response.headers['connection'], 'close');
    expect(response.headers['content-language'], 'en');
    expect(response.headers['content-length'], '0');
    expect(response.headers['server'], _wireServer);
    expect(response.headers.containsKey('uuid'), isFalse);
    expect(response.body, isEmpty);
    await peer.closed;
  });

  test(
    'RESTORE reuses session sequence and isolates stale in-flight replies',
    () async {
      final oldResult = Completer<NvaResponse>();
      final oldEntered = Completer<void>();
      final newResult = Completer<NvaResponse>();
      final server = await start(
        nva: (message) {
          if (message.attributes['Command'] == 'Old') {
            oldEntered.complete();
            return oldResult.future;
          }
          return newResult.future;
        },
      );
      final first = await connect(server);
      await first.setup();
      server.broadcast({'Command': 'Event'}, Uint8List(0));
      final event1 = await first.frame();
      first
        ..send(_frame(event1.sequence, header: 0xc000))
        ..send(_frame(77, attributes: {'Command': 'Old'}));
      await oldEntered.future;

      final replacement = await connect(server);
      await replacement.setup(method: 'RESTORE');
      await first.closed;
      replacement.send(_frame(77, attributes: {'Command': 'New'}));
      oldResult.complete(const NvaResponse(attributes: {'Result': 'stale'}));
      newResult.complete(const NvaResponse(attributes: {'Result': 'new'}));
      final reply = await replacement.frame();
      expect(reply.sequence, 77);
      expect(reply.attributes, {'Result': 'new'});

      server.broadcast({'Command': 'Event'}, Uint8List(0));
      expect((await replacement.frame()).sequence, event1.sequence + 1);

      // Op 1 closes and drops the session so a later RESTORE restarts sequence.
      replacement.send(_frame(999, header: 0x0100));
      await replacement.closed;
      final fresh = await connect(server);
      await fresh.setup(method: 'RESTORE');
      server.broadcast({}, Uint8List(0));
      expect((await fresh.frame()).sequence, 1);
    },
  );

  test('malformed NVA frame requests reconnect without affecting others', () async {
    final errors = <Object>[];
    final server = await start(onError: (error, _) => errors.add(error));
    final bad = await connect(server);
    await bad.setup(id: 'bad');
    bad.send(Uint8List.fromList([0xf0, 0x00]));
    expect((await bad.frame()).header, 0xe200);
    await bad.closed;

    final good = await connect(server);
    await good.setup(id: 'good');
    good.send(_frame(5));
    expect((await good.frame()).sequence, 5);
    expect(errors, isEmpty);
  });

  test('server close completes despite pending HTTP and NVA handlers', () async {
    final httpResult = Completer<CastHttpResponse>();
    final nvaResult = Completer<NvaResponse>();
    final httpEntered = Completer<void>();
    final nvaEntered = Completer<void>();
    final server = await start(
      http: (_) {
        httpEntered.complete();
        return httpResult.future;
      },
      nva: (_) {
        nvaEntered.complete();
        return nvaResult.future;
      },
    );
    final http = await connect(server);
    http.text('GET / HTTP/1.1\r\n\r\n');
    final nva = await connect(server);
    await nva.setup();
    nva.send(_frame(1));
    await Future.wait([httpEntered.future, nvaEntered.future]);

    await server.close().timeout(const Duration(seconds: 2));
    await Future.wait([http.closed, nva.closed]);
    httpResult.complete(const CastHttpResponse());
    nvaResult.complete(const NvaResponse());
  });
}

Uint8List _frame(
  int sequence, {
  int header = 0xe000,
  Map<String, String> attributes = const {},
  List<int> body = const [],
}) {
  final prefix = Uint8List(6);
  ByteData.sublistView(prefix)
    ..setUint16(
      0,
      header | (attributes.isNotEmpty ? 2 : 0) | (body.isNotEmpty ? 1 : 0),
    )
    ..setUint32(2, sequence);
  final bytes = BytesBuilder()..add(prefix);
  if (attributes.isNotEmpty) {
    bytes.addByte(attributes.length);
    for (final entry in attributes.entries) {
      for (final value in [entry.key, entry.value]) {
        final encoded = utf8.encode(value);
        bytes
          ..addByte(encoded.length)
          ..add(encoded);
      }
    }
  }
  if (body.isNotEmpty) {
    final size = Uint8List(4);
    ByteData.sublistView(size).setUint32(0, body.length);
    bytes
      ..add(size)
      ..add(body);
  }
  return bytes.takeBytes();
}

class _WireHttp {
  const _WireHttp(this.protocol, this.status, this.headers, this.body);
  final String protocol;
  final int status;
  final Map<String, String> headers;
  final Uint8List body;
}

class _WireFrame {
  const _WireFrame(this.header, this.sequence, this.attributes, this.body);
  final int header;
  final int sequence;
  final Map<String, String> attributes;
  final Uint8List body;
}

class _Peer {
  _Peer(this.socket) {
    _subscription = socket.listen(
      (data) {
        _buffer.addAll(data);
        _wake();
      },
      onDone: _finish,
      onError: (Object _) => _finish(),
    );
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
  }

  final Socket socket;
  late final StreamSubscription<Uint8List> _subscription;
  final List<int> _buffer = [];
  int _offset = 0;
  Completer<void>? _ready;
  final Completer<void> _done = Completer<void>();

  Future<void> get closed => _done.future;

  void _wake() {
    _ready?.complete();
    _ready = null;
  }

  void _finish() {
    if (!_done.isCompleted) _done.complete();
    _wake();
  }

  void close() {
    socket.destroy();
    unawaited(_subscription.cancel());
    _finish();
  }

  void send(List<int> value) => socket.add(value);
  void text(String value) => send(latin1.encode(value));

  Future<void> setup({
    String method = 'SETUP',
    String name = 'cast',
    String id = 'session',
  }) async {
    text('$method /$name NVA/1.0\r\nSession: $id\r\n\r\n');
    expect((await http()).status, 200);
  }

  Future<Uint8List> bytes(int count) async {
    while (_buffer.length - _offset < count) {
      if (_done.isCompleted) {
        throw StateError('Peer closed before $count bytes');
      }
      _ready ??= Completer<void>();
      await _ready!.future.timeout(const Duration(seconds: 2));
    }
    final result = Uint8List.fromList(
      _buffer.sublist(_offset, _offset + count),
    );
    _offset += count;
    return result;
  }

  Future<String> line() async {
    final result = <int>[];
    while (true) {
      final byte = (await bytes(1))[0];
      if (byte == 10) {
        expect(result.removeLast(), 13);
        return latin1.decode(result);
      }
      result.add(byte);
    }
  }

  Future<_WireHttp> http({bool head = false}) async {
    final first = (await line()).split(' ');
    final headers = <String, String>{};
    while (true) {
      final header = await line();
      if (header.isEmpty) break;
      final colon = header.indexOf(':');
      headers[header.substring(0, colon).toLowerCase()] = header
          .substring(colon + 1)
          .trim();
    }
    final count = head ? 0 : int.parse(headers['content-length'] ?? '0');
    return _WireHttp(
      first[0],
      int.parse(first[1]),
      headers,
      await bytes(count),
    );
  }

  Future<_WireFrame> frame() async {
    final prefix = ByteData.sublistView(await bytes(6));
    final header = prefix.getUint16(0);
    final sequence = prefix.getUint32(2);
    final attributes = <String, String>{};
    if (header & 2 != 0) {
      final count = (await bytes(1))[0];
      for (var i = 0; i < count; i++) {
        final key = utf8.decode(
          await bytes((await bytes(1))[0]),
          allowMalformed: true,
        );
        final value = utf8.decode(
          await bytes((await bytes(1))[0]),
          allowMalformed: true,
        );
        attributes[key] = value;
      }
    }
    final body = header & 1 == 0
        ? Uint8List(0)
        : await bytes(ByteData.sublistView(await bytes(4)).getUint32(0));
    return _WireFrame(header, sequence, attributes, body);
  }
}
