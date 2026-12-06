part of 'cast_tcp_server.dart';

class _NvaSession {
  _NvaSession(this.server, this.key);

  final CastTcpServer server;
  final String key;
  _CastConnection? connection;
  final Map<int, _NvaRecord> _incoming = {};
  final Map<int, _NvaRecord> _outgoing = {};
  int _sequence = 0;
  Timer? _heartbeat;
  Timer? _watchdog;
  Timer? _expiry;
  bool _closed = false;

  int _allocate() {
    if (_sequence == 0) _sequence = 1;
    final result = _sequence;
    _sequence = (_sequence + 1) & 0xffffffff;
    return result;
  }

  void attach(_CastConnection next) {
    final previous = connection;
    connection = null;
    previous?.close();
    _clearTransactions();
    _heartbeat?.cancel();
    _watchdog?.cancel();
    _expiry?.cancel();
    connection = next;
    next.session = this;
    if (server._enableHeartbeat) {
      _sendHeartbeat();
      _heartbeat = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _sendHeartbeat(),
      );
    }
  }

  void detach(_CastConnection source) {
    if (!identical(connection, source)) return;
    connection = null;
    _heartbeat?.cancel();
    _watchdog?.cancel();
    _clearTransactions();
    _expiry?.cancel();
    _expiry = Timer(const Duration(minutes: 5), close);
  }

  void _clearTransactions() {
    for (final record in _incoming.values) {
      record.cancel();
    }
    for (final record in _outgoing.values) {
      record.cancel();
    }
    _incoming.clear();
    _outgoing.clear();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    final socket = connection;
    connection = null;
    _heartbeat?.cancel();
    _watchdog?.cancel();
    _expiry?.cancel();
    _clearTransactions();
    socket?.close();
    server._sessions.remove(key);
  }

  void _sendHeartbeat() {
    final socket = connection;
    if (socket == null) return;
    unawaited(
      socket.send(
        _NvaFrame.encode(
          sequence: _allocate(),
          request: true,
          operation: 4,
        ),
      ),
    );
  }

  void _resetWatchdog() {
    _watchdog?.cancel();
    final socket = connection;
    _watchdog = Timer(const Duration(seconds: 5), () {
      if (identical(connection, socket)) {
        socket?.close();
      }
    });
  }

  void sendRequest(Map<String, String> attributes, Uint8List body) {
    final socket = connection;
    if (_closed || socket == null) return;
    if (_outgoing.length >= 64) {
      socket.close();
      return;
    }
    final sequence = _allocate();
    if (_outgoing.containsKey(sequence)) return;
    final bytes = _NvaFrame.encode(
      sequence: sequence,
      request: true,
      attributes: attributes,
      body: body,
    );
    final record = _NvaRecord();
    _outgoing[sequence] = record;
    record.timer = Timer(const Duration(seconds: 3), () {
      if (identical(_outgoing[sequence], record)) {
        _outgoing.remove(sequence)?.cancel();
      }
    });
    unawaited(socket.send(bytes));
  }

  void receive(_CastConnection source, _NvaFrame frame) {
    if (_closed || !identical(connection, source)) return;
    switch (frame.operation) {
      case 1:
        close();
        return;
      case 2:
      case 4:
        _resetWatchdog();
        return;
      case 3:
        return;
    }
    if (!frame.request) {
      final record = _outgoing[frame.sequence];
      if (record == null || !record.accept(frame)) return;
      if (frame.end) _outgoing.remove(frame.sequence)?.cancel();
      return;
    }
    var record = _incoming[frame.sequence];
    if (record == null) {
      if (!frame.begin) return;
      if (_incoming.length >= 64) {
        source.close();
        return;
      }
      record = _NvaRecord(
        message: NvaMessage(
          sequence: frame.sequence,
          attributes: frame.attributes,
          body: frame.body,
        ),
      );
      _incoming[frame.sequence] = record;
      final pending = record;
      record.timer = Timer(
        const Duration(seconds: 3),
        () => _removeIncoming(frame.sequence, pending),
      );
    }
    if (!record.accept(frame)) return;
    if (frame.end) _dispatch(source, frame.sequence, record);
  }

  void _removeIncoming(int sequence, _NvaRecord record) {
    if (!identical(_incoming[sequence], record)) return;
    _incoming.remove(sequence);
    record.cancel();
  }

  void _dispatch(_CastConnection source, int sequence, _NvaRecord record) {
    final result = Future.sync(() => server._onNvaRequest(record.message!));
    unawaited(
      result.then<void>(
        (response) => _reply(source, sequence, record, response),
        onError: (Object _, StackTrace _) =>
            _reply(source, sequence, record, const NvaResponse()),
      ),
    );
  }

  void _reply(
    _CastConnection source,
    int sequence,
    _NvaRecord record,
    NvaResponse response,
  ) {
    if (!identical(connection, source) ||
        !identical(_incoming[sequence], record)) {
      return;
    }
    try {
      final bytes = _NvaFrame.encode(
        sequence: sequence,
        request: false,
        attributes: response.attributes,
        body: response.body,
      );
      _removeIncoming(sequence, record);
      unawaited(source.send(bytes));
    } catch (_) {
      source.close();
    }
  }
}

class _NvaRecord {
  _NvaRecord({this.message});

  NvaMessage? message;
  Timer? timer;
  int _step = 0;

  bool accept(_NvaFrame frame) {
    if (_step == 2 ||
        (_step == 0 && !frame.begin) ||
        (_step == 1 && frame.begin)) {
      return false;
    }
    _step = frame.end ? 2 : 1;
    // The official simple-message dispatch retains only the begin payload.
    return true;
  }

  void cancel() {
    timer?.cancel();
    message = null;
  }
}
