import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/services/cast/cast_discovery_server.dart';
import 'package:PiliPlus/services/cast/cast_discovery_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cast_test_player.dart';

const _channel = MethodChannel('com.example.piliplus/cast_discovery');
const _events = MethodChannel('com.example.piliplus/cast_discovery/network');
const _device = CastDiscoveryDevice(
  uuid: 'be92bb28-aed7-48b9-9b9c-4fc9e80b5c24',
  friendlyName: '我的小电视',
  androidVersion: 28,
  modelName: 'N1',
  brandName: 'Phicomm',
  manufacturer: 'Phicomm',
  buvid: 'test-buvid',
  packageName: 'com.example.receiver.test',
  appKey: 'receiver-test-app-key',
  appSignature: '0123456789abcdef0123456789abcdef',
  ottVersion: 108900,
);
const _loopback = [
  {'address': '127.0.0.1', 'prefixLength': 8},
];

Future<String> _description(int port) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    socket.write(
      'GET /bilibili/description.xml HTTP/1.1\r\n'
      'Host: 127.0.0.1:$port\r\nConnection: close\r\n\r\n',
    );
    await socket.flush();
    return await utf8.decoder.bind(socket).join();
  } finally {
    socket.destroy();
  }
}

Future<void> _statusWhere(
  CastDiscoveryService service,
  bool Function(String) predicate,
) {
  if (predicate(service.status.value)) return Future.value();
  final completed = Completer<void>();
  void listener() {
    if (!completed.isCompleted && predicate(service.status.value)) {
      completed.complete();
    }
  }

  service.status.addListener(listener);
  return completed.future
      .timeout(const Duration(seconds: 2))
      .whenComplete(
        () => service.status.removeListener(listener),
      );
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late CastDiscoveryService service;
  late List<CastDiscoveryServer> servers;
  late List<Map<String, Object>> interfaces;
  late bool enabled;
  late bool permissionGranted;
  late bool multicastHeld;
  late List<bool> permissionRequests;
  late int blinkPort;
  late CastDiscoveryDevice storedDevice;
  late bool failIdentityWrite;
  Completer<void>? networkReadStarted;
  Completer<List<Map<String, Object>>>? networkRead;

  setUp(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    servers = [];
    interfaces = List.of(_loopback);
    enabled = true;
    permissionGranted = true;
    multicastHeld = false;
    permissionRequests = [];
    blinkPort = 0;
    storedDevice = _device;
    failIdentityWrite = false;
    networkReadStarted = null;
    networkRead = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      switch (call.method) {
        case 'requestLocalNetworkPermission':
          permissionRequests.add((call.arguments as Map)['request'] as bool);
          return permissionGranted;
        case 'getNetworkInterfaces':
          final started = networkReadStarted;
          if (started != null && !started.isCompleted) started.complete();
          return networkRead == null ? interfaces : await networkRead!.future;
        case 'acquireMulticastLock':
          multicastHeld = true;
          return null;
        case 'releaseMulticastLock':
          multicastHeld = false;
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _events,
      (_) async => null,
    );
    service = CastDiscoveryService(
      isEnabled: () => enabled,
      loadDevice: () async => storedDevice,
      resetIdentity: () async {
        expect(multicastHeld, isFalse);
        expect(servers.every((server) => server.port == null), isTrue);
        if (failIdentityWrite) {
          throw const FileSystemException('Cannot persist receiver identity');
        }
        storedDevice = CastDiscoveryDevice(
          uuid: '18e81a33-1a44-4a32-83c1-cd4b77694acd',
          friendlyName: _device.friendlyName,
          androidVersion: _device.androidVersion,
          modelName: _device.modelName,
          brandName: _device.brandName,
          manufacturer: _device.manufacturer,
          buvid: _device.buvid,
          packageName: _device.packageName,
          appKey: _device.appKey,
          appSignature: _device.appSignature,
        );
      },
      createServer: (device, interfaces, onError) {
        final server = CastDiscoveryServer(
          device: device,
          interfaces: interfaces,
          onError: onError,
          createPlayer: TestCastPlayer.new,
          httpPort: 0,
          ssdpPort: 0,
          ssdpBroadcastPort: 0,
          blinkPort: blinkPort,
          enableMulticast: false,
          enableBroadcast: false,
        );
        servers.add(server);
        return server;
      },
    );
  });

  tearDown(() async {
    await service.close();
    for (final server in servers) {
      await server.stop();
    }
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_events, null);
  });

  test(
    'switch off releases listeners and multicast lock; re-enable keeps UUID',
    () async {
      enabled = false;
      await service.initialize();
      expect(servers, isEmpty);
      expect(permissionRequests, isEmpty);

      enabled = true;
      await service.refresh(requestPermission: true);
      final server = servers.single;
      final httpPort = server.port!;
      final ssdpPort = server.ssdpBoundPort!;
      final udpPort = server.blinkBoundPort!;
      expect(await _description(httpPort), contains('uuid:${_device.uuid}'));
      expect(multicastHeld, isTrue);

      enabled = false;
      await service.refresh();
      expect(multicastHeld, isFalse);
      expect(service.status.value, '已关闭');
      final http = await ServerSocket.bind(InternetAddress.anyIPv4, httpPort);
      final ssdp = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        ssdpPort,
      );
      final blink = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        udpPort,
      );
      await http.close();
      ssdp.close();
      blink.close();

      enabled = true;
      await service.refresh(requestPermission: true);
      expect(
        await _description(servers.last.port!),
        contains('uuid:${_device.uuid}'),
      );
    },
  );

  test(
    'reset withdraws old identity and advertises the persisted new UUID',
    () async {
      await service.initialize();
      final oldServer = servers.last;
      expect(await service.resetDeviceIdentity(), isTrue);
      expect(oldServer.port, isNull);
      final response = await _description(servers.last.port!);
      expect(response, contains('uuid:${storedDevice.uuid}'));
      expect(response, isNot(contains(_device.uuid)));
      expect(service.status.value, contains(storedDevice.uuid));
      expect(multicastHeld, isTrue);

      enabled = false;
      await service.refresh();
      enabled = true;
      await service.refresh();
      expect(
        await _description(servers.last.port!),
        contains('uuid:${storedDevice.uuid}'),
      );
    },
  );

  test(
    'reset while disabled persists identity without enabling discovery',
    () async {
      enabled = false;
      await service.initialize();
      expect(await service.resetDeviceIdentity(), isTrue);
      expect(service.status.value, '已关闭');
      expect(servers, isEmpty);
      expect(permissionRequests, isEmpty);
      expect(multicastHeld, isFalse);
      expect(storedDevice.uuid, isNot(_device.uuid));

      enabled = true;
      await service.refresh();
      expect(
        await _description(servers.single.port!),
        contains('uuid:${storedDevice.uuid}'),
      );
    },
  );

  test('reset in background stays paused until foreground resumes', () async {
    await service.initialize();
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(await service.resetDeviceIdentity(), isTrue);
    expect(service.status.value, contains('后台'));
    expect(servers.every((server) => server.port == null), isTrue);
    expect(multicastHeld, isFalse);

    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await service.refresh();
    expect(
      await _description(servers.last.port!),
      contains('uuid:${storedDevice.uuid}'),
    );
  });

  test(
    'reset during startup cannot leave an old-identity server running',
    () async {
      networkReadStarted = Completer<void>();
      networkRead = Completer<List<Map<String, Object>>>();
      final starting = service.initialize();
      await networkReadStarted!.future;
      final resetting = service.resetDeviceIdentity();
      networkRead!.complete(List.of(_loopback));
      await starting;
      expect(await resetting, isTrue);
      expect(
        await _description(servers.last.port!),
        contains('uuid:${storedDevice.uuid}'),
      );
      expect(
        servers.take(servers.length - 1).every((server) => server.port == null),
        isTrue,
      );
    },
  );

  test(
    'failed reset stops discovery and retains the previous persisted UUID',
    () async {
      await service.initialize();
      failIdentityWrite = true;
      expect(await service.resetDeviceIdentity(), isFalse);
      expect(service.status.value, contains('失败'));
      expect(multicastHeld, isFalse);
      expect(servers.every((server) => server.port == null), isTrue);
      expect(storedDevice.uuid, _device.uuid);

      await service.refresh();
      expect(
        await _description(servers.last.port!),
        contains('uuid:${_device.uuid}'),
      );
      failIdentityWrite = false;
      expect(await service.resetDeviceIdentity(), isTrue);
      expect(
        await _description(servers.last.port!),
        contains('uuid:${storedDevice.uuid}'),
      );
    },
  );

  test(
    'background and network loss stop advertising; returning resumes discovery',
    () async {
      await service.initialize();
      final firstServer = servers.single;
      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      await service.refresh();
      expect(firstServer.port, isNull);
      expect(multicastHeld, isFalse);
      expect(service.status.value, contains('后台'));

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await service.refresh();
      expect(
        await _description(servers.last.port!),
        contains(_device.friendlyName),
      );

      interfaces = [];
      await service.refresh();
      expect(multicastHeld, isFalse);
      expect(service.status.value, contains('等待'));
      interfaces = List.of(_loopback);
      await service.refresh();
      expect(
        await _description(servers.last.port!),
        contains(_device.friendlyName),
      );
    },
  );

  test(
    'disable during an in-flight network lookup cannot start a listener',
    () async {
      networkReadStarted = Completer<void>();
      networkRead = Completer<List<Map<String, Object>>>();
      final starting = service.initialize();
      await networkReadStarted!.future;
      enabled = false;
      final stopping = service.refresh();
      networkRead!.complete(List.of(_loopback));
      await Future.wait([starting, stopping]);
      expect(servers, isEmpty);
      expect(multicastHeld, isFalse);
      expect(service.status.value, '已关闭');
    },
  );

  test(
    'permission denial does not prompt again on resume or network refresh',
    () async {
      permissionGranted = false;
      await service.initialize();
      expect(servers, isEmpty);
      expect(service.status.value, contains('权限'));
      expect(permissionRequests, [true]);

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await service.refresh();
      expect(permissionRequests.skip(1), everyElement(isFalse));
      expect(servers, isEmpty);

      permissionGranted = true;
      await service.refresh(requestPermission: true);
      expect(
        await _description(servers.single.port!),
        contains(_device.modelName),
      );
    },
  );

  test(
    'port conflict releases resources and recovers on a network event',
    () async {
      final occupied = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: false,
      );
      addTearDown(occupied.close);
      blinkPort = occupied.port;
      await service.initialize();
      expect(service.status.value, contains('失败'));
      expect(multicastHeld, isFalse);
      expect(servers.single.port, isNull);

      occupied.close();
      final recovered = _statusWhere(
        service,
        (value) => value.contains('SSDP / Blink / NVA 已开启'),
      );
      binding.channelBuffers.push(
        _events.name,
        const StandardMethodCodec().encodeSuccessEnvelope(null),
        (_) {},
      );
      await recovered;
      expect(
        await _description(servers.last.port!),
        contains(_device.friendlyName),
      );
      expect(multicastHeld, isTrue);
    },
  );

  test(
    'failed network event stream can be refreshed and observes new changes',
    () async {
      await service.initialize();
      final failed = _statusWhere(service, (value) => value.contains('失败'));
      binding.channelBuffers.push(
        _events.name,
        const StandardMethodCodec().encodeErrorEnvelope(
          code: 'network',
          message: 'Network observer unavailable',
        ),
        (_) {},
      );
      await failed;
      expect(servers.last.port, isNull);
      expect(multicastHeld, isFalse);

      await service.refresh();
      expect(
        await _description(servers.last.port!),
        contains('uuid:${_device.uuid}'),
      );
      interfaces = [];
      final disconnected = _statusWhere(
        service,
        (value) => value.contains('等待'),
      );
      binding.channelBuffers.push(
        _events.name,
        const StandardMethodCodec().encodeSuccessEnvelope(null),
        (_) {},
      );
      await disconnected;
      expect(servers.last.port, isNull);
      expect(multicastHeld, isFalse);
    },
  );

  test(
    'close during startup waits for cleanup without opening sockets',
    () async {
      networkReadStarted = Completer<void>();
      networkRead = Completer<List<Map<String, Object>>>();
      final starting = service.initialize();
      await networkReadStarted!.future;
      final closing = service.close();
      networkRead!.complete(List.of(_loopback));
      await Future.wait([starting, closing]);
      expect(servers, isEmpty);
      expect(multicastHeld, isFalse);
    },
  );
}
