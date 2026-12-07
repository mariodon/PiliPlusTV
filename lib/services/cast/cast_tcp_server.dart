import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

part 'nva_frame.dart';
part 'nva_session.dart';

const _serverName = 'Linux/3.0.0, UPnP/1.0, Platinum/1.0.5.13';
const _maxBody = 4 * 1024 * 1024;
const _maxBuffered = _maxBody + 128 * 1024;
final _emptyBytes = Uint8List(0);

class CastHttpRequest {
  const CastHttpRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
    required this.remoteAddress,
    required this.localAddress,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List body;
  final InternetAddress remoteAddress;
  final InternetAddress localAddress;
}

class CastHttpResponse {
  const CastHttpResponse({
    this.statusCode = 200,
    this.headers = const {},
    this.body = const [],
  });

  final int statusCode;
  final Map<String, String> headers;
  final List<int> body;
}

class NvaMessage {
  const NvaMessage({
    required this.sequence,
    required this.attributes,
    required this.body,
  });

  final int sequence;
  final Map<String, String> attributes;
  final Uint8List body;
}

class NvaResponse {
  const NvaResponse({this.attributes = const {}, this.body});

  final Map<String, String> attributes;
  final Uint8List? body;
}

/// HTTP and native NVA share one listener and one buffered reader per socket.
class CastTcpServer {
  CastTcpServer._(
    this._listener,
    this._uuid,
    this._onHttp,
    this._onNvaRequest,
    this._enableHeartbeat,
    this._onError,
    this._onDone,
  );

  static Future<CastTcpServer> bind(
    InternetAddress address,
    int port, {
    required String uuid,
    required Future<CastHttpResponse> Function(CastHttpRequest) onHttp,
    required Future<NvaResponse> Function(NvaMessage) onNvaRequest,
    bool enableHeartbeat = true,
    void Function(Object, StackTrace)? onError,
    void Function()? onDone,
  }) async {
    final listener = await ServerSocket.bind(address, port);
    final server = CastTcpServer._(
      listener,
      uuid,
      onHttp,
      onNvaRequest,
      enableHeartbeat,
      onError,
      onDone,
    );
    server._subscription = listener.listen(
      server._accept,
      onError: (Object error, StackTrace stack) {
        if (!server._closing) server._onError?.call(error, stack);
      },
      onDone: () {
        if (!server._closing) server._onDone?.call();
      },
    );
    return server;
  }

  final ServerSocket _listener;
  final String _uuid;
  final Future<CastHttpResponse> Function(CastHttpRequest) _onHttp;
  final Future<NvaResponse> Function(NvaMessage) _onNvaRequest;
  final bool _enableHeartbeat;
  final void Function(Object, StackTrace)? _onError;
  final void Function()? _onDone;
  late final StreamSubscription<Socket> _subscription;
  final Set<_CastConnection> _connections = {};
  final Map<String, _NvaSession> _sessions = {};
  bool _closing = false;
  Future<void>? _closeFuture;

  int get port => _listener.port;

  void _accept(Socket socket) {
    if (_closing || _connections.length >= 32) {
      socket.destroy();
      return;
    }
    final connection = _CastConnection(this, socket);
    _connections.add(connection);
    unawaited(connection.run());
  }

  _NvaSession _attach(String key, _CastConnection connection) {
    var session = _sessions[key];
    if (session == null) {
      if (_sessions.length >= 32) {
        final inactive = _sessions.values.where((s) => s.connection == null);
        if (inactive.isNotEmpty) inactive.first.close();
      }
      session = _NvaSession(this, key);
      _sessions[key] = session;
    }
    session.attach(connection);
    return session;
  }

  void broadcast(Map<String, String> attributes, Uint8List body) {
    if (_closing) return;
    for (final session in _sessions.values) {
      session.sendRequest(attributes, body);
    }
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closing = true;
    final connections = _connections.toList(growable: false);
    for (final session in _sessions.values.toList(growable: false)) {
      session.close();
    }
    for (final connection in connections) {
      connection.close();
    }
    await _listener.close();
    await _subscription.cancel();
    await Future.wait(connections.map((c) => c.cancelled));
  }
}

class _CastConnection {
  _CastConnection(this.server, this.socket) {
    input = _SocketInput(socket, close, () {
      if (session != null) close();
    });
    unawaited(
      socket.done.then<void>((_) => close(), onError: (Object _) => close()),
    );
  }

  final CastTcpServer server;
  final Socket socket;
  late final _SocketInput input;
  bool _isClosed = false;
  Completer<CastHttpResponse?>? _pendingHttp;
  final Queue<_SocketWrite> _writes = Queue<_SocketWrite>();
  int _queuedBytes = 0;
  bool _writing = false;
  _NvaSession? session;
  Timer? _readDeadline;
  Timer? _writeDeadline;

  bool get isClosed => _isClosed;
  Future<void> get cancelled => input.cancelled;

  void close() {
    if (isClosed) return;
    _isClosed = true;
    final pending = _pendingHttp;
    if (pending != null && !pending.isCompleted) pending.complete(null);
    _pendingHttp = null;
    _readDeadline?.cancel();
    _writeDeadline?.cancel();
    input.close();
    socket.destroy();
    while (_writes.isNotEmpty) {
      _writes.removeFirst().done.complete(false);
    }
    _queuedBytes = 0;
    session?.detach(this);
    server._connections.remove(this);
  }

  Future<bool> send(Uint8List bytes) {
    if (isClosed) return Future.value(false);
    if (_queuedBytes + bytes.length > _maxBuffered) {
      close();
      return Future.value(false);
    }
    final write = _SocketWrite(bytes);
    _writes.add(write);
    _queuedBytes += bytes.length;
    if (!_writing) unawaited(_drain());
    return write.done.future;
  }

  Future<void> _drain() async {
    _writing = true;
    try {
      while (!isClosed && _writes.isNotEmpty) {
        final write = _writes.first;
        socket.add(write.bytes);
        _writeDeadline = Timer(const Duration(seconds: 10), close);
        await socket.flush();
        _writeDeadline?.cancel();
        if (isClosed) break;
        _writes.removeFirst();
        _queuedBytes -= write.bytes.length;
        write.done.complete(true);
      }
    } catch (_) {
      close();
    } finally {
      _writing = false;
    }
  }

  Future<void> run() async {
    try {
      while (!isClosed) {
        _readDeadline?.cancel();
        _readDeadline = Timer(const Duration(seconds: 30), close);
        final line = await input.line();
        if (line.isEmpty) continue;
        final parts = line.split(' ');
        if (parts.length != 3) throw const FormatException('Request line');
        final method = parts[0];
        final uri = Uri.parse(parts[1]);
        final protocol = parts[2];
        final nva = protocol.toUpperCase().startsWith('NVA/');
        if (!nva && protocol != 'HTTP/1.0' && protocol != 'HTTP/1.1') {
          throw const FormatException('Protocol');
        }
        final headers = await _headers(nva: nva);
        if (nva) {
          _readDeadline?.cancel();
          final persistent =
              headers['connection'] == null ||
              headers['connection']!.toLowerCase() == 'keep-alive';
          final id = headers['session'];
          final responseHeaders = <String, String>{
            if (id != null) ...{
              'NvaVersion': '1',
              'Session': id,
              'Connection': persistent ? 'Keep-Alive' : 'close',
              if (server._uuid.isNotEmpty) 'UUID': server._uuid,
            },
            if (!persistent) 'Connection': 'close',
          };
          if (!await _respond(
            CastHttpResponse(
              statusCode: id == null ? 400 : 200,
              headers: responseHeaders,
            ),
            protocol: 'NVA/1.0',
            language: headers.containsKey('accept-language'),
          )) {
            return;
          }
          if (id == null) {
            if (!persistent) return;
            continue;
          }
          if (!persistent || input.ended) return;
          final path = uri.path;
          session = server._attach(
            '${path.isEmpty ? '' : path.substring(1)}:$id',
            this,
          );
          while (!isClosed) {
            try {
              final frame = await _NvaFrame.read(input);
              session!.receive(this, frame);
            } on FormatException {
              if (!isClosed) {
                await send(
                  _NvaFrame.encode(
                    sequence: session!._allocate(),
                    request: true,
                    operation: 2,
                  ),
                );
              }
              return;
            }
          }
          return;
        }
        final transfer = headers['transfer-encoding'];
        final length = headers['content-length'];
        final Uint8List body;
        if (transfer != null && transfer.toLowerCase() == 'chunked') {
          body = await _chunkedBody();
        } else {
          final count = length == null ? 0 : int.tryParse(length);
          if (count == null || count < 0 || count > _maxBody) {
            throw const FormatException('Body length');
          }
          body = await input.bytes(count);
        }
        _readDeadline?.cancel();
        final request = CastHttpRequest(
          method: method,
          uri: uri,
          headers: Map.unmodifiable(headers),
          body: body,
          remoteAddress: socket.remoteAddress,
          localAddress: socket.address,
        );
        _readDeadline = Timer(const Duration(seconds: 30), close);
        final pending = Completer<CastHttpResponse?>();
        _pendingHttp = pending;
        unawaited(
          Future.sync(() => server._onHttp(request)).then<void>(
            (response) {
              if (!pending.isCompleted) pending.complete(response);
            },
            onError: (Object error, StackTrace stack) {
              if (!pending.isCompleted) pending.completeError(error, stack);
            },
          ),
        );
        final response = await pending.future;
        _pendingHttp = null;
        _readDeadline?.cancel();
        if (response == null || isClosed) return;
        final connectionTokens = headers['connection']
            ?.toLowerCase()
            .split(',')
            .map((e) => e.trim());
        final persistent =
            !(connectionTokens?.contains('close') ?? false) &&
            (protocol == 'HTTP/1.1' ||
                (connectionTokens?.contains('keep-alive') ?? false));
        final responseClose = response.headers.entries.any(
          (e) =>
              e.key.toLowerCase() == 'connection' &&
              e.value.toLowerCase() == 'close',
        );
        if (!await _respond(
          response,
          protocol: protocol,
          head: method == 'HEAD',
          closeAfter: !persistent || responseClose,
          language: headers.containsKey('accept-language'),
        )) {
          return;
        }
        if (!persistent || responseClose) return;
      }
    } catch (_) {
      // Client errors close only this connection.
    } finally {
      close();
    }
  }

  Future<Map<String, String>> _headers({bool nva = false}) async {
    final headers = <String, String>{};
    var total = 0;
    while (true) {
      final line = await input.line();
      total += line.length + 2;
      if (total > 32768) throw const FormatException('Headers too large');
      if (line.isEmpty) return headers;
      final colon = line.indexOf(':');
      if (colon <= 0) throw const FormatException('Header');
      final name = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();
      // Native NVA header lookup returns the first case-insensitive match.
      // In particular, a repeated Session must not select another session.
      if (nva && headers.containsKey(name)) continue;
      if (headers.containsKey(name) && name == 'connection') {
        headers[name] = '${headers[name]},$value';
      } else {
        headers[name] = value;
      }
    }
  }

  Future<Uint8List> _chunkedBody() async {
    final body = BytesBuilder(copy: false);
    while (true) {
      final line = await input.line();
      final token = line.split(';').first.trim();
      final size = int.tryParse(token, radix: 16);
      if (size == null || size < 0 || size > _maxBody - body.length) {
        throw const FormatException('Chunk size');
      }
      if (size == 0) {
        await _headers();
        return body.takeBytes();
      }
      body.add(await input.bytes(size));
      final end = await input.bytes(2);
      if (end[0] != 13 || end[1] != 10) {
        throw const FormatException('Chunk terminator');
      }
    }
  }

  Future<bool> _respond(
    CastHttpResponse response, {
    String protocol = 'HTTP/1.1',
    bool head = false,
    bool closeAfter = false,
    bool language = false,
  }) {
    final noBody =
        response.statusCode < 200 ||
        response.statusCode == 204 ||
        response.statusCode == 304;
    final headers = <String, String>{};
    for (final entry in response.headers.entries) {
      final name = entry.key.toLowerCase();
      if (name != 'content-length' &&
          name != 'transfer-encoding' &&
          name != 'date' &&
          name != 'server') {
        headers[entry.key] = entry.value;
      }
    }
    if (closeAfter || protocol == 'HTTP/1.0') {
      headers.removeWhere((key, _) => key.toLowerCase() == 'connection');
      headers['Connection'] = closeAfter ? 'close' : 'keep-alive';
    }
    headers['Date'] = HttpDate.format(DateTime.now());
    if (language) headers['Content-Language'] = 'en';
    if (!noBody) headers['Content-Length'] = '${response.body.length}';
    headers['Server'] = _serverName;
    final text = StringBuffer(
      '$protocol ${response.statusCode} ${_reasons[response.statusCode] ?? 'Status'}\r\n',
    );
    for (final entry in headers.entries) {
      text.write('${entry.key}: ${entry.value}\r\n');
    }
    text.write('\r\n');
    final output = BytesBuilder(copy: false)
      ..add(latin1.encode(text.toString()));
    if (!head && !noBody) output.add(response.body);
    return send(output.takeBytes());
  }
}

const _reasons = <int, String>{
  200: 'OK',
  204: 'No Content',
  304: 'Not Modified',
  400: 'Bad Request',
  403: 'Forbidden',
  404: 'Not Found',
  405: 'Method Not Allowed',
  412: 'Precondition Failed',
  500: 'Internal Server Error',
  501: 'Not Implemented',
  503: 'Service Unavailable',
};

class _SocketWrite {
  _SocketWrite(this.bytes);
  final Uint8List bytes;
  final Completer<bool> done = Completer<bool>();
}

class _SocketInput {
  _SocketInput(Socket socket, this.onDisconnect, this.onReadClosed) {
    _subscription = socket.listen(
      (bytes) {
        if (_closed) return;
        if (_length + bytes.length > _maxBuffered) {
          onDisconnect();
          return;
        }
        _chunks.add(bytes);
        _length += bytes.length;
        _wake();
      },
      onDone: () {
        if (_closed) return;
        ended = true;
        _wake();
        onReadClosed();
      },
      onError: (Object _) => onDisconnect(),
    );
  }

  final void Function() onDisconnect;
  final void Function() onReadClosed;
  late final StreamSubscription<Uint8List> _subscription;
  final Queue<Uint8List> _chunks = Queue<Uint8List>();
  int _offset = 0;
  int _length = 0;
  bool _closed = false;
  bool ended = false;
  Completer<void>? _ready;
  Future<void> cancelled = Future.value();

  void _wake() {
    _ready?.complete();
    _ready = null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _chunks.clear();
    _length = 0;
    _wake();
    cancelled = _subscription.cancel();
  }

  Future<void> _available(int length) async {
    while (_length < length) {
      if (_closed || ended) throw const SocketException('Input closed');
      _ready ??= Completer<void>();
      await _ready!.future;
    }
  }

  void _consume(int count) {
    _length -= count;
    _offset += count;
    if (_offset == _chunks.first.length) {
      _chunks.removeFirst();
      _offset = 0;
    }
  }

  Future<Uint8List> bytes(int count) async {
    if (count == 0) return _emptyBytes;
    if (count < 0 || count > _maxBody) {
      throw const FormatException('Input limit');
    }
    await _available(count);
    final first = _chunks.first;
    if (first.length - _offset >= count) {
      final result = Uint8List.sublistView(first, _offset, _offset + count);
      _consume(count);
      return result;
    }
    final result = Uint8List(count);
    var written = 0;
    while (written < count) {
      final chunk = _chunks.first;
      final remaining = count - written;
      final available = chunk.length - _offset;
      final take = remaining < available ? remaining : available;
      result.setRange(written, written + take, chunk, _offset);
      _consume(take);
      written += take;
    }
    return result;
  }

  Future<String> line() async {
    final result = BytesBuilder(copy: false);
    while (true) {
      await _available(1);
      final chunk = _chunks.first;
      final newline = chunk.indexOf(10, _offset);
      final end = newline < 0 ? chunk.length : newline + 1;
      final count = end - _offset;
      if (result.length + count > 8192) {
        throw const FormatException('Line limit');
      }
      result.add(Uint8List.sublistView(chunk, _offset, end));
      _consume(count);
      if (newline >= 0) {
        final bytes = result.takeBytes();
        if (bytes.length < 2 || bytes[bytes.length - 2] != 13) {
          throw const FormatException('Expected CRLF');
        }
        return latin1.decode(Uint8List.sublistView(bytes, 0, bytes.length - 2));
      }
    }
  }
}
