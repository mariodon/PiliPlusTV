import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class PackageHeader {
  final int protocolVer;
  final int operationCode;
  final int seq;

  @override
  String toString() {
    return 'PackageHeader{protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }

  const PackageHeader({
    required this.protocolVer,
    required this.operationCode,
    required this.seq,
  });

  Uint8List toBytes(int contentSize) {
    final bytes = ByteData(0x10)
      ..setInt32(0, 0x10 + contentSize, Endian.big)
      ..setInt16(4, 0x10, Endian.big)
      ..setInt16(6, protocolVer, Endian.big)
      ..setInt32(8, operationCode, Endian.big)
      ..setInt32(12, seq, Endian.big);
    return bytes.buffer.asUint8List();
  }
}

class PackageHeaderRes extends PackageHeader {
  PackageHeaderRes({
    required this.totalSize,
    required this.headerSize,
    required super.protocolVer,
    required super.operationCode,
    required super.seq,
  });
  final int totalSize;
  final int headerSize;

  static PackageHeaderRes? fromBytesData(Uint8List data) {
    if (data.length < 16) {
      logger.w('数据不足以解析PackageHeader');
      return null;
    }
    final byteData = ByteData.sublistView(data);

    final totalSize = byteData.getUint32(0, Endian.big);
    final headerSize = byteData.getUint16(4, Endian.big);
    final protocolVer = byteData.getUint16(6, Endian.big);
    final operationCode = byteData.getUint32(8, Endian.big);
    final seq = byteData.getUint32(12, Endian.big);
    if (headerSize < 16 || totalSize < headerSize || totalSize > data.length) {
      return null;
    }

    return PackageHeaderRes(
      totalSize: totalSize,
      headerSize: headerSize,
      protocolVer: protocolVer,
      operationCode: operationCode,
      seq: seq,
    );
  }

  @override
  String toString() {
    return 'PackageHeaderRes{totalSize: $totalSize, headerSize: $headerSize, protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }
}

abstract class Message {
  String toJsonStr();
}

class AuthMessage implements Message {
  int roomid;
  int uid;
  int protover;
  String platform;
  int type;
  String key;

  AuthMessage({
    required this.roomid,
    required this.uid,
    required this.protover,
    required this.platform,
    required this.type,
    required this.key,
  });

  @override
  String toJsonStr() {
    final message = {
      'roomid': roomid,
      'uid': uid,
      'protover': protover,
      'platform': platform,
      'type': type,
      'key': key,
    };
    return jsonEncode(message);
  }
}

abstract class AbstractPackage<T> {
  PackageHeader header;
  T body;
  Uint8List marshal();
  AbstractPackage({required this.header, required this.body});
}

//认证包
class AuthPackage extends AbstractPackage<Message> {
  AuthPackage({required super.header, required super.body});

  @override
  Uint8List marshal() {
    final json = utf8.encode(body.toJsonStr());
    final buffer = BytesBuilder()
      ..add(header.toBytes(json.length))
      ..add(json);
    return buffer.toBytes();
  }
}

//心跳包
class HeartbeatPackage extends AbstractPackage<dynamic> {
  HeartbeatPackage({required super.header, super.body});

  @override
  Uint8List marshal() {
    return header.toBytes(0);
  }
}

class LiveMessageStream {
  String streamToken;
  int roomId, uid;
  List<String> servers;
  final List<void Function(dynamic obj)> _eventListeners = [];
  final void Function(Object error, StackTrace stack)? onDisconnected;
  final void Function()? onAuthenticated;
  final WebSocketChannel Function(Uri uri) _connect;
  final bool showConnectionErrors;
  LiveMessageStream({
    required this.streamToken,
    required this.roomId,
    required this.uid,
    required this.servers,
    this.onDisconnected,
    this.onAuthenticated,
    this.showConnectionErrors = true,
    WebSocketChannel Function(Uri uri)? connect,
  }) : _connect = connect ?? WebSocketChannel.connect;

  static final _zlib = ZLibDecoder();

  bool _active = true;
  WebSocketChannel? _channel;
  StreamSubscription? _socketSubscription;
  Timer? _timer;
  Timer? _authTimer;
  bool _initializing = false;
  static const String logTag = "LiveStreamService";

  Future<void> init() async {
    if (!_active || _initializing || _channel != null) return;
    _initializing = true;
    final authPackage = AuthPackage(
      header: const PackageHeader(
        protocolVer: 1,
        operationCode: 7,
        seq: 1,
      ),
      body: AuthMessage(
        roomid: roomId,
        uid: uid,
        protover: 3,
        platform: 'web',
        type: 2,
        key: streamToken,
      ),
    );

    try {
      for (final server in servers) {
        if (!_active) return;
        WebSocketChannel? candidate;
        try {
          candidate = _connect(Uri.parse(server));
          _channel = candidate;
          await candidate.ready.timeout(const Duration(seconds: 15));
          if (!_active) return;
          break;
        } catch (_) {
          if (candidate != null) _closeChannel(candidate);
          _channel = null;
        }
      }
      if (!_active) return;
      final channel = _channel;
      if (channel == null) throw StateError('All live danmaku servers failed');
      _socketSubscription = channel.stream.listen(
        onData,
        onDone: () => _disconnect(StateError('Live danmaku connection closed')),
        onError: _disconnect,
      );
      _authTimer = Timer(
        const Duration(seconds: 15),
        () => _disconnect(
          TimeoutException('Live danmaku authentication timed out'),
        ),
      );
      channel.sink.add(authPackage.marshal());
    } catch (error, stack) {
      if (_active) {
        if (showConnectionErrors) {
          SmartDialog.showToast('弹幕地址链接失败: $error');
        }
        _disconnect(error, stack);
      }
    } finally {
      _initializing = false;
    }
  }

  void _disconnect(Object error, [StackTrace? stack]) {
    if (!_active) return;
    close();
    onDisconnected?.call(error, stack ?? StackTrace.current);
  }

  static void _closeChannel(WebSocketChannel channel) {
    unawaited(channel.sink.close().then<void>((_) {}, onError: (Object _) {}));
  }

  void _heartBeat() {
    if (!_active) {
      if (kDebugMode) logger.i("$logTag init heartBeat inactive $hashCode");
      close();
      return;
    }
    if (kDebugMode) logger.i("$logTag 直播间信息流认证成功 $hashCode");
    int heartBeatCount = 1;
    _timer ??= Timer.periodic(const Duration(seconds: 30), (timer) {
      if (!_active) {
        if (kDebugMode) logger.i("$logTag heartBeat inactive $hashCode");
        timer.cancel();
        close();
        return;
      }
      if (kDebugMode) logger.i("$logTag heartBeat $hashCode");
      final package = HeartbeatPackage(
        header: PackageHeader(
          protocolVer: 1,
          operationCode: 2,
          seq: heartBeatCount,
        ),
      );
      try {
        _channel?.sink.add(package.marshal());
      } catch (error, stack) {
        _disconnect(error, stack);
      }
      heartBeatCount++;
    });
  }

  void addEventListener(void Function(dynamic) func) {
    _eventListeners.add(func);
  }

  @pragma('vm:notify-debugger-on-exception')
  void onData(dynamic data, {bool allowCompressed = true}) {
    if (!_active || data is! List<int>) return;
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    var offset = 0;
    while (_active && offset < bytes.length) {
      final packet = Uint8List.sublistView(bytes, offset);
      final header = PackageHeaderRes.fromBytesData(packet);
      if (header == null) return;
      final body = Uint8List.sublistView(
        packet,
        header.headerSize,
        header.totalSize,
      );
      offset += header.totalSize;
      try {
        if (header.operationCode == 8) {
          final Object? response;
          try {
            response = jsonDecode(utf8.decode(body));
          } catch (error, stack) {
            _disconnect(error, stack);
            return;
          }
          if (response is! Map || response['code'] != 0) {
            _disconnect(StateError('Live danmaku authentication rejected'));
            return;
          }
          _authTimer?.cancel();
          _authTimer = null;
          _heartBeat();
          onAuthenticated?.call();
        } else if (header.operationCode == 5) {
          if (allowCompressed &&
              (header.protocolVer == 2 || header.protocolVer == 3)) {
            final decoded = header.protocolVer == 2
                ? _zlib.convert(body)
                : Request.brotli.convert(body);
            onData(decoded, allowCompressed: false);
          } else if (header.protocolVer == 0 || header.protocolVer == 1) {
            final message = jsonDecode(utf8.decode(body));
            for (final listener in _eventListeners) {
              try {
                listener(message);
              } catch (_) {
                // A malformed command must not discard subsequent commands.
              }
            }
          }
        }
      } catch (_) {
        // Packet framing remains valid even when this payload is malformed.
      }
    }
  }

  void close() {
    _active = false;
    _authTimer?.cancel();
    _authTimer = null;
    if (kDebugMode) logger.i("$logTag close $hashCode");
    _timer?.cancel();
    _timer = null;
    _eventListeners.clear();
    unawaited(_socketSubscription?.cancel().catchError((Object _) {}));
    _socketSubscription = null;
    final channel = _channel;
    if (channel != null) _closeChannel(channel);
    _channel = null;
  }
}
