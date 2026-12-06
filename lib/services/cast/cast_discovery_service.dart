import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/services/cast/app_cast_player.dart';
import 'package:PiliPlus/services/cast/cast_discovery_server.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

typedef CastDiscoveryServerFactory = CastDiscoveryServer Function(
  CastDiscoveryDevice device,
  List<CastDiscoveryInterface> interfaces,
  void Function(Object, StackTrace) onError,
);

/// Owns the cast receiver while the TV application is visible and enabled.
class CastDiscoveryService with WidgetsBindingObserver {
  CastDiscoveryService({
    required this._isEnabled,
    required this._loadDevice,
    required this._resetIdentity,
    CastDiscoveryServerFactory? createServer,
    this._channel = const MethodChannel(
      'com.example.piliplus/cast_discovery',
    ),
    this._networkEvents = const EventChannel(
      'com.example.piliplus/cast_discovery/network',
    ),
  }) : _createServer = createServer ?? _defaultServer;

  static final instance = CastDiscoveryService(
    isEnabled: () =>
        Platform.isAndroid && Pref.tvMode && Pref.castDiscoveryEnabled,
    loadDevice: () async {
      String? uuid = GStorage.localCache.get(LocalCacheKey.castDeviceUuid);
      if (uuid == null) {
        uuid = const Uuid().v4();
        await GStorage.localCache.put(LocalCacheKey.castDeviceUuid, uuid);
      }
      final info = (await const MethodChannel(
        'com.example.piliplus/cast_discovery',
      ).invokeMapMethod<String, dynamic>('getDeviceInfo'))!;
      return CastDiscoveryDevice(
        uuid: uuid,
        friendlyName: '我的小电视',
        androidVersion: info['androidVersion'] as int,
        modelName: info['modelName'] as String,
        brandName: info['brandName'] as String,
        manufacturer: info['manufacturer'] as String,
        packageName: 'com.xiaodianshi.tv.yst',
        appSignature: info['appSignature'] as String,
        appKey: Constants.appKey,
        buvid: Pref.buvid,
        // Discovery compatibility profile: the inspected YST 1.8.9 client.
        ottVersion: 108900,
      );
    },
    resetIdentity: () => GStorage.localCache.put(
      LocalCacheKey.castDeviceUuid,
      const Uuid().v4(),
    ),
  );

  static CastDiscoveryServer _defaultServer(
    CastDiscoveryDevice device,
    List<CastDiscoveryInterface> interfaces,
    void Function(Object, StackTrace) onError,
  ) => CastDiscoveryServer(
    device: device,
    interfaces: interfaces,
    onError: onError,
    createPlayer: AppCastPlayer.new,
  );

  final bool Function() _isEnabled;
  final Future<CastDiscoveryDevice> Function() _loadDevice;
  final Future<void> Function() _resetIdentity;
  final CastDiscoveryServerFactory _createServer;
  final MethodChannel _channel;
  final EventChannel _networkEvents;
  final ValueNotifier<String> status = ValueNotifier('已关闭');

  CastDiscoveryDevice? _device;
  CastDiscoveryServer? _server;
  StreamSubscription<dynamic>? _networkSubscription;
  List<String> _networkKeys = const [];
  Future<void>? _refreshing;
  (Object, StackTrace)? _failure;
  bool _dirty = false;
  bool _resetPending = false;
  bool _requestPermission = false;
  bool _observing = false;
  bool _foreground = true;
  bool _lockHeld = false;
  bool _networkStreamFailed = false;
  bool _closed = false;

  bool get _wanted => !_closed && _foreground && _isEnabled();

  Future<void> initialize() {
    if (_closed) return Future.value();
    if (!_observing) {
      _observing = true;
      final binding = WidgetsBinding.instance;
      final state = binding.lifecycleState;
      _foreground =
          state == null ||
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
      binding.addObserver(this);
    }
    return refresh(requestPermission: true);
  }

  /// Explicit requests or a network change may retry a previously failed bind.
  Future<void> refresh({bool requestPermission = false}) {
    _requestPermission |= requestPermission;
    _failure = null;
    return _queueUpdate();
  }

  /// Replaces only the receiver identity, after withdrawing the old receiver.
  Future<bool> resetDeviceIdentity() async {
    if (_closed) return false;
    _resetPending = true;
    _failure = null;
    await _queueUpdate();
    return !_closed && _failure == null;
  }

  Future<void> _queueUpdate() {
    if (_closed) return Future.value();
    _dirty = true;
    return _refreshing ??= _drainUpdates();
  }

  Future<void> _drainUpdates() async {
    try {
      while (_dirty && !_closed) {
        _dirty = false;
        try {
          await _update();
        } catch (error, stackTrace) {
          _failure = (error, stackTrace);
          await _stopAfterFailure(error, stackTrace);
        }
      }
    } finally {
      _refreshing = null;
    }
  }

  Future<void> _update() async {
    if (_resetPending) {
      _resetPending = false;
      await _stopServer();
      _device = null;
      await _resetIdentity();
    }
    if (!_wanted) {
      await _stopWatching();
      if (!_closed) {
        status.value = _isEnabled() ? '已暂停：应用在后台' : '已关闭';
      }
      return;
    }
    if (_failure case (final error, final stackTrace)?) {
      await _stopAfterFailure(error, stackTrace);
      return;
    }
    final requestPermission = _requestPermission;
    _requestPermission = false;
    final permitted = await _channel.invokeMethod<bool>(
      'requestLocalNetworkPermission',
      {'request': requestPermission},
    );
    if (!_wanted) return;
    if (permitted != true) {
      await _stopWatching();
      status.value = '未获得局域网权限；授权后可重新检测';
      return;
    }
    _networkSubscription ??= _networkEvents.receiveBroadcastStream().listen(
      (_) => unawaited(refresh()),
      onError: (Object error, StackTrace stackTrace) {
        _networkStreamFailed = true;
        _onError(error, stackTrace);
      },
    );
    final entries = await _channel.invokeListMethod<dynamic>(
      'getNetworkInterfaces',
    );
    final interfaces = <CastDiscoveryInterface>[];
    for (final entry in entries ?? const []) {
      final map = entry as Map;
      interfaces.add(
        CastDiscoveryInterface(
          address: InternetAddress(map['address'] as String),
          prefixLength: map['prefixLength'] as int,
        ),
      );
    }
    final keys =
        interfaces
            .map(
              (interface) =>
                  '${interface.address.address}/${interface.prefixLength}',
            )
            .toList()
          ..sort();
    if (!_wanted) return;
    if (interfaces.isEmpty) {
      await _stopServer();
      status.value = '等待 Wi-Fi 或以太网连接';
      return;
    }
    if (_server != null && listEquals(keys, _networkKeys)) return;

    await _stopServer();
    status.value = '正在启动投屏接收…';
    _device ??= await _loadDevice();
    if (!_wanted) return;
    await _channel.invokeMethod<void>('acquireMulticastLock');
    _lockHeld = true;
    if (!_wanted) {
      await _stopServer();
      return;
    }
    final server = _createServer(_device!, interfaces, _onError);
    _server = server;
    await server.start();
    if (!_wanted) {
      await _stopServer();
      return;
    }
    _networkKeys = keys;
    status.value =
        '${_device!.friendlyName}\n'
        'UUID：${_device!.uuid}\n'
        '${interfaces.map((interface) => '${interface.address.address}:${server.port}').join('\n')}\n'
        'SSDP / Blink / NVA 已开启';
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (_closed) return;
    _failure = (error, stackTrace);
    unawaited(_queueUpdate());
  }

  Future<void> _stopAfterFailure(Object error, StackTrace stackTrace) async {
    debugPrint('Cast discovery failed: $error\n$stackTrace');
    try {
      if (_networkStreamFailed) {
        await _stopWatching();
      } else {
        await _stopServer();
      }
    } catch (cleanupError) {
      debugPrint('Cast discovery cleanup failed: $cleanupError');
    }
    if (!_closed) status.value = '投屏服务启动失败：$error';
  }

  Future<void> _stopServer() async {
    final server = _server;
    _server = null;
    _networkKeys = const [];
    try {
      await server?.stop();
    } finally {
      if (_lockHeld) {
        _lockHeld = false;
        await _channel.invokeMethod<void>('releaseMulticastLock');
      }
    }
  }

  Future<void> _stopWatching() async {
    try {
      await _networkSubscription?.cancel();
    } finally {
      _networkSubscription = null;
      _networkStreamFailed = false;
      await _stopServer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        unawaited(refresh());
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _foreground = false;
        unawaited(_queueUpdate());
      case AppLifecycleState.inactive:
        break;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    await _refreshing;
    await _stopWatching();
    status.dispose();
  }
}
