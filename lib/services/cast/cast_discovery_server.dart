import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/services/cast/cast_tcp_server.dart';
import 'package:PiliPlus/services/cast/cast_upnp_handler.dart';
import 'package:PiliPlus/services/cast/cast_xml.dart';

class CastDiscoveryDevice {
  const CastDiscoveryDevice({
    required this.uuid,
    required this.friendlyName,
    required this.androidVersion,
    required this.modelName,
    required this.brandName,
    required this.manufacturer,
    required this.buvid,
    required this.packageName,
    required this.appKey,
    required this.appSignature,
    this.ottVersion = 108900,
  });

  final String uuid;
  final String friendlyName;
  final int androidVersion;
  final String modelName;
  final String brandName;
  final String manufacturer;
  final String buvid;
  final String packageName;
  final String appKey;
  final String appSignature;
  final int ottVersion;
}

class CastDiscoveryInterface {
  const CastDiscoveryInterface({
    required this.address,
    required this.prefixLength,
  });

  final InternetAddress address;
  final int prefixLength;
}

/// Owns discovery and the shared HTTP/NVA receiver for one local identity.
class CastDiscoveryServer {
  CastDiscoveryServer({
    required this.device,
    required List<CastDiscoveryInterface> interfaces,
    required this.createPlayer,
    this.onError,
    this.httpPort = 9958,
    this.ssdpPort = 1900,
    this.ssdpBroadcastPort = 39390,
    this.blinkPort = 8100,
    this.blinkOfflinePort = 60001,
    this.enableMulticast = true,
    this.enableBroadcast = true,
    this.notificationAddress,
    this.notificationPort,
    this.announcementInterval = const Duration(minutes: 15),
    Random? random,
  }) : interfaces = List.unmodifiable(interfaces),
       _random = random ?? Random() {
    if (!RegExp(r'^[A-Za-z0-9-]{1,128}$').hasMatch(device.uuid)) {
      throw ArgumentError.value(device.uuid, 'uuid', 'Expected a bare UUID');
    }
    if (interfaces.isEmpty) {
      throw ArgumentError.value(interfaces, 'interfaces', 'No local addresses');
    }
    for (final interface in interfaces) {
      if (interface.address.type != InternetAddressType.IPv4 ||
          !_isUnicast(interface.address) ||
          interface.prefixLength < 0 ||
          interface.prefixLength > 32) {
        throw ArgumentError.value(
          interface,
          'interfaces',
          'Invalid IPv4 subnet',
        );
      }
    }
    for (final port in [
      httpPort,
      ssdpPort,
      ssdpBroadcastPort,
      blinkPort,
      ?notificationPort,
    ]) {
      RangeError.checkValueInInterval(port, 0, 65535, 'port');
    }
    RangeError.checkValueInInterval(
      blinkOfflinePort,
      1,
      65535,
      'blinkOfflinePort',
    );
    if (announcementInterval <= Duration.zero ||
        announcementInterval > const Duration(minutes: 15)) {
      throw ArgumentError.value(announcementInterval, 'announcementInterval');
    }
    if (notificationAddress != null &&
        notificationAddress!.type != InternetAddressType.IPv4) {
      throw ArgumentError.value(notificationAddress, 'notificationAddress');
    }
    _description = utf8.encode(_descriptionXml());
    final json = utf8.encode(
      jsonEncode({
        'uuid': device.uuid,
        'friendlyName': device.friendlyName,
        'androidVersion': device.androidVersion,
        'ottVersion': device.ottVersion,
        'channelName': 'master',
        ..._capabilities,
        'enableHeartBeat': true,
      }),
    );
    // Keep discovery replies small even when the name comes from user input.
    if (json.length > 1400 || _description.length > 8192) {
      throw ArgumentError('Discovery device information is too large');
    }
    _blinkReply = _blinkPacket(json);
    _blinkOfflineReply = _blinkPacket(utf8.encode(device.uuid));
  }

  static const _renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
  static const _rootDevice = 'upnp:rootdevice';
  static const _maxAge = 1800;
  static const _maxPending = 64;
  // Bit order matches official MediaRendererWrapper.setCapability.
  static const _capabilities = {
    'support4K': true,
    'supportGlobalLink': false,
    'supportLiveDanmaku': true,
    'supportVideoDanmaku': true,
    'supportMultiSpeed': true,
    'supportMultiEpisode': false,
    'supportVideoList': false,
    'supportVideoCollection': false,
    'supportLive': true,
  };
  static int get _capabilityMask {
    var mask = 0;
    var bit = 1;
    for (final supported in _capabilities.values) {
      if (supported) mask |= bit;
      bit <<= 1;
    }
    return mask;
  }

  static final _multicast = InternetAddress('239.255.255.250');
  static final _broadcast = InternetAddress('255.255.255.255');
  static final _digits = RegExp(r'^[0-9]+$');
  static final _headerName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

  final CastDiscoveryDevice device;
  final List<CastDiscoveryInterface> interfaces;
  final CastPlayer Function() createPlayer;
  final void Function(Object, StackTrace)? onError;
  final int httpPort;
  final int ssdpPort;
  final int ssdpBroadcastPort;
  final int blinkPort;
  final int blinkOfflinePort;
  final bool enableMulticast;
  final bool enableBroadcast;
  final InternetAddress? notificationAddress;
  final int? notificationPort;
  final Duration announcementInterval;
  final Random _random;
  late final List<int> _description;
  late final Uint8List _blinkReply;
  late final Uint8List _blinkOfflineReply;
  _DiscoverySession? _session;
  Future<void>? _starting;
  Future<void>? _stopping;
  Future<void>? _restart;
  bool _wantRunning = false;

  int? get port => _session?.running == true ? _session!.http!.port : null;
  int? get ssdpBoundPort => port == null ? null : _session!.ssdp!.port;
  int? get ssdpBroadcastBoundPort =>
      port == null ? null : _session!.broadcast?.port;
  int? get blinkBoundPort => port == null ? null : _session!.blink!.port;

  late final String _uuid = 'uuid:${device.uuid}';
  late final List<String> _targets = [
    _rootDevice,
    _uuid,
    _renderer,
    ...CastUpnpHandler.serviceTypes.values,
  ];
  static const _server = 'Linux/3.0.0, UPnP/1.0, Platinum/1.0.5.13';

  Future<void> start() {
    _wantRunning = true;
    final stopping = _stopping;
    if (stopping != null) {
      return _restart ??= stopping.then((_) {
        _restart = null;
        if (!_wantRunning) return Future<void>.value();
        return start();
      });
    }
    if (_starting != null) return _starting!;
    if (_session?.running == true) return Future.value();
    final session = _DiscoverySession();
    _session = session;
    return _starting = _start(session).whenComplete(() => _starting = null);
  }

  Future<void> stop() {
    _wantRunning = false;
    if (_stopping != null) return _stopping!;
    final session = _session;
    if (session == null) return Future.value();
    session
      ..cancelled = true
      ..running = false
      ..cancelTimers();
    return _stopping = _stop(session).whenComplete(() => _stopping = null);
  }

  Future<void> _start(_DiscoverySession session) async {
    try {
      session.player = createPlayer();
      session.upnp = CastUpnpHandler(
        player: session.player!,
        uuid: device.uuid,
        friendlyName: device.friendlyName,
        modelName: device.modelName,
        brandName: device.brandName,
        manufacturer: device.manufacturer,
        ottVersion: device.ottVersion,
        buvid: device.buvid,
        packageName: device.packageName,
        appKey: device.appKey,
        appSignature: device.appSignature,
        port: () => session.http!.port,
        onAsyncError: (error, _) => _reportPlaybackFailure(session, error),
      );
      session.http = await _bindHttp(session);
      _checkStarting(session);
      session.subscriptions.add(
        session.player!.events.listen((event) {
          if (session.cancelled) return;
          session.http?.broadcast(
            {'Command': event.command},
            utf8.encode(jsonEncode(event.body)),
          );
        }),
      );
      session.ssdp = await _bindUdp(session, ssdpPort, shared: true);
      _checkStarting(session);
      if (enableBroadcast) {
        session.broadcast = await _bindUdp(
          session,
          ssdpBroadcastPort,
          shared: true,
        );
        _checkStarting(session);
      }
      // Unlike SSDP, Blink must not silently share an existing receiver's port.
      session.blink = await _bindUdp(session, blinkPort, shared: false);
      _checkStarting(session);

      final networks = enableMulticast
          ? await NetworkInterface.list(
              type: InternetAddressType.IPv4,
              includeLoopback: true,
            )
          : const <NetworkInterface>[];
      _checkStarting(session);
      final joined = <int>{};
      for (final interface in interfaces) {
        NetworkInterface? network;
        if (enableMulticast) {
          for (final candidate in networks) {
            if (candidate.addresses.any(
              (address) => address.address == interface.address.address,
            )) {
              network = candidate;
              break;
            }
          }
          if (network == null) {
            throw StateError('Discovery interface is no longer available');
          }
          if (joined.add(network.index)) {
            session.ssdp!.joinMulticast(_multicast, network);
          }
        }
        final socket = await _bindUdp(
          session,
          0,
          address: interface.address,
          shared: false,
        );
        _checkStarting(session);
        socket
          ..broadcastEnabled = true
          ..multicastHops = 2;
        if (network != null) {
          socket.setRawOption(
            RawSocketOption(
              RawSocketOption.levelIPv4,
              RawSocketOption.IPv4MulticastInterface,
              interface.address.rawAddress,
            ),
          );
        }
        final output = _InterfaceSocket(interface, socket);
        session.outputs.add(output);
        _listenUdp(session, socket, null);
      }
      _listenUdp(session, session.ssdp!, _search);
      if (session.broadcast != null) {
        _listenUdp(session, session.broadcast!, _search);
      }
      _listenUdp(session, session.blink!, _blink);
      _checkStarting(session);
      // No await between advertising readiness and completing startup.
      session
        ..running = true
        ..advertised = true;
      _announce(session, alive: true);
      session.refresh = Timer.periodic(announcementInterval, (_) {
        if (!session.running) return;
        try {
          _announce(session, alive: true);
        } on SocketException catch (error, stack) {
          _fatal(session, error, stack);
        }
      });
    } on _StartupCancelled {
      await _close(session);
    } catch (error, stack) {
      await _close(session);
      if (identical(_session, session)) _session = null;
      onError?.call(error, stack);
      rethrow;
    }
  }

  Future<CastTcpServer> _bindHttp(_DiscoverySession session) async {
    Future<CastTcpServer> bind(int port) => CastTcpServer.bind(
      InternetAddress.anyIPv4,
      port,
      uuid: device.uuid,
      onHttp: (request) => _serve(session, request),
      onNvaRequest: (request) => _serveNva(session, request),
      onError: (error, stack) => _fatal(session, error, stack),
      onDone: () => _listenerClosed(session),
    );
    try {
      return await bind(httpPort);
    } on SocketException catch (error) {
      if (httpPort == 0 || !_addressInUse(error)) rethrow;
    }
    // Match the receiver's bounded fallback range, only for port conflicts.
    for (var attempt = 0; ; attempt++) {
      _checkStarting(session);
      try {
        return await bind(
          16384 + _random.nextInt(16384),
        );
      } on SocketException catch (error) {
        if (!_addressInUse(error) || attempt == 99) rethrow;
      }
    }
  }

  static bool _addressInUse(SocketException error) =>
      const {48, 98, 10048}.contains(error.osError?.errorCode);

  Future<RawDatagramSocket> _bindUdp(
    _DiscoverySession session,
    int port, {
    InternetAddress? address,
    required bool shared,
  }) async {
    final socket = await RawDatagramSocket.bind(
      address ?? InternetAddress.anyIPv4,
      port,
      reuseAddress: shared,
      reusePort: shared,
    );
    session.sockets.add(socket);
    socket.writeEventsEnabled = false;
    return socket;
  }

  void _checkStarting(_DiscoverySession session) {
    if (session.cancelled) throw const _StartupCancelled();
  }

  Future<void> _stop(_DiscoverySession session) async {
    final starting = _starting;
    if (starting != null) {
      // Startup reports its own failure; stop still owns resource cleanup.
      try {
        await starting;
      } catch (_) {
        // The caller of start receives the original startup exception.
      }
    }
    try {
      await _close(session);
    } finally {
      if (identical(_session, session)) _session = null;
    }
  }

  Future<void> _close(_DiscoverySession session) =>
      session.closing ??= _dispose(session);

  Future<void> _dispose(_DiscoverySession session) async {
    session
      ..cancelled = true
      ..running = false
      ..cancelTimers();
    Object? notificationError;
    StackTrace? notificationStack;
    try {
      if (session.advertised) _announce(session, alive: false);
      for (final entry in session.blinkPeers.entries) {
        _sendDatagram(
          entry.value.socket,
          _blinkOfflineReply,
          entry.key,
          blinkOfflinePort,
        );
      }
    } on SocketException catch (error, stack) {
      notificationError = error;
      notificationStack = stack;
    } finally {
      for (final socket in session.sockets) {
        socket.close();
      }
      await Future.wait<void>([
        for (final subscription in session.subscriptions) subscription.cancel(),
        if (session.http != null) session.http!.close(),
        if (session.upnp != null) session.upnp!.close(),
        if (session.player != null) session.player!.dispose(),
      ]);
    }
    if (notificationError != null) {
      onError?.call(notificationError, notificationStack!);
    }
  }

  void _listenerClosed(_DiscoverySession session) {
    if (!session.cancelled) {
      _fatal(
        session,
        StateError('Discovery listener closed'),
        StackTrace.current,
      );
    }
  }

  void _fatal(_DiscoverySession session, Object error, StackTrace stack) {
    if (session.cancelled) return;
    unawaited(stop());
    final handler = onError;
    if (handler == null) {
      Zone.current.handleUncaughtError(error, stack);
    } else {
      handler(error, stack);
    }
  }

  void _listenUdp(
    _DiscoverySession session,
    RawDatagramSocket socket,
    void Function(_DiscoverySession, Datagram)? receive,
  ) {
    session.subscriptions.add(
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          try {
            // Yield to other sockets under sustained UDP traffic.
            for (var count = 0; count < 32; count++) {
              final datagram = socket.receive();
              if (datagram == null) break;
              if (session.running && receive != null) {
                receive(session, datagram);
              }
            }
          } on SocketException catch (error, stack) {
            if (!_isPeerError(error)) _fatal(session, error, stack);
          }
        },
        onError: (Object error, StackTrace stack) {
          if (error is! SocketException || !_isPeerError(error)) {
            _fatal(session, error, stack);
          }
        },
        onDone: () => _listenerClosed(session),
      ),
    );
  }

  void _search(_DiscoverySession session, Datagram datagram) {
    final data = datagram.data;
    if (data.length > 2048 || datagram.port == 0) return;
    final output = _selectInterface(session, datagram.address);
    if (output == null) return;
    // SSDP is an ASCII header protocol; reject controls and malformed framing.
    if (data.any(
      (byte) =>
          byte > 126 || (byte < 32 && byte != 9 && byte != 10 && byte != 13),
    )) {
      return;
    }
    final request = ascii.decode(data);
    if (!request.endsWith('\r\n\r\n')) return;
    final lines = request.substring(0, request.length - 4).split('\r\n');
    if (lines.length < 4 ||
        lines.length > 32 ||
        lines.first != 'M-SEARCH * HTTP/1.1') {
      return;
    }
    final headers = <String, String>{};
    for (final line in lines.skip(1)) {
      final colon = line.indexOf(':');
      if (colon <= 0 || line.contains('\n') || line.contains('\r')) return;
      final name = line.substring(0, colon).toUpperCase();
      if (!_headerName.hasMatch(name) || headers.containsKey(name)) return;
      headers[name] = line.substring(colon + 1).trim();
    }
    final target = headers['ST'];
    final mx = headers['MX'];
    if (headers['MAN'] != '"ssdp:discover"' ||
        mx == null ||
        !_digits.hasMatch(mx) ||
        (target != 'ssdp:all' && !_targets.contains(target))) {
      return;
    }
    final key = '${datagram.address.address}:${datagram.port}:$target';
    if (session.pending.length >= _maxPending ||
        session.pending.containsKey(key)) {
      return;
    }
    final seconds = min(int.tryParse(mx) ?? 5, 5);
    final delay = seconds == 0
        ? Duration.zero
        : Duration(seconds: _random.nextInt(seconds));
    session.pending[key] = Timer(delay, () {
      session.pending.remove(key);
      if (!session.running) return;
      try {
        final date = HttpDate.format(DateTime.now().toUtc());
        for (final st in target == 'ssdp:all' ? _targets : [target!]) {
          if (!session.takeReplyBudget()) break;
          _sendDatagram(
            output.socket,
            ascii.encode(_searchResponse(session, output, st, date)),
            datagram.address,
            datagram.port,
          );
        }
      } on SocketException catch (error, stack) {
        _fatal(session, error, stack);
      }
    });
  }

  void _blink(_DiscoverySession session, Datagram datagram) {
    final data = datagram.data;
    if (data.length < 6 ||
        data.length > 2048 ||
        datagram.port == 0 ||
        data[0] != 0x24 ||
        data[1] != 0x10) {
      return;
    }
    final mode = ByteData.sublistView(data).getUint32(2, Endian.little);
    if (mode < 1 || mode > 3) return;
    final output = _selectInterface(session, datagram.address);
    if (output == null || !session.takeReplyBudget()) return;
    if (!session.blinkPeers.containsKey(datagram.address)) {
      if (session.blinkPeers.length == 10) {
        session.blinkPeers.remove(session.blinkPeers.keys.first);
      }
      session.blinkPeers[datagram.address] = output;
    }
    // The official responder replies from its listening port, not an ephemeral port.
    _sendDatagram(session.blink!, _blinkReply, datagram.address, datagram.port);
  }

  static Uint8List _blinkPacket(List<int> body) {
    final packet = Uint8List(6 + body.length);
    packet[0] = 0x24;
    packet[1] = 0x11;
    ByteData.sublistView(packet).setUint32(2, body.length, Endian.little);
    packet.setRange(6, packet.length, body);
    return packet;
  }

  _InterfaceSocket? _selectInterface(
    _DiscoverySession session,
    InternetAddress remote,
  ) {
    if (!_isUnicast(remote)) return null;
    final ip = _ipv4(remote);
    _InterfaceSocket? best;
    for (final output in session.outputs) {
      final prefix = output.interface.prefixLength;
      final mask = output.mask;
      // Never turn a spoofed subnet-broadcast source into a broadcast reply.
      if (prefix < 31 && ip == (output.network | (0xffffffff ^ mask))) {
        continue;
      }
      if ((ip & mask) == output.network &&
          (best == null || prefix > best.interface.prefixLength)) {
        best = output;
      }
    }
    return best;
  }

  String _location(_DiscoverySession session, _InterfaceSocket output) =>
      'http://${output.interface.address.address}:${session.http!.port}/bilibili/description.xml';

  String _usn(String target) => target == _uuid ? _uuid : '$_uuid::$target';

  String _searchResponse(
    _DiscoverySession session,
    _InterfaceSocket output,
    String target,
    String date,
  ) => [
    'HTTP/1.1 200 OK',
    'CACHE-CONTROL: max-age=$_maxAge',
    'EXT:',
    'LOCATION: ${_location(session, output)}',
    'SERVER: $_server',
    'ST: $target',
    'USN: ${_usn(target)}',
    'DATE: $date',
    'BOOTID.UPNP.ORG: ${session.bootId}',
    '',
    '',
  ].join('\r\n');

  void _announce(_DiscoverySession session, {required bool alive}) {
    final destinations = <(InternetAddress, int)>[
      if (notificationAddress != null || enableMulticast)
        (
          notificationAddress ?? _multicast,
          notificationPort ?? session.ssdp!.port,
        ),
      if (enableBroadcast) (_broadcast, session.broadcast!.port),
    ];
    for (final output in session.outputs) {
      for (final (address, port) in destinations) {
        for (final target in _targets) {
          final message = [
            'NOTIFY * HTTP/1.1',
            'HOST: 239.255.255.250:1900',
            if (alive) 'CACHE-CONTROL: max-age=$_maxAge',
            if (alive) 'LOCATION: ${_location(session, output)}',
            if (alive) 'SERVER: $_server',
            'NT: $target',
            'NTS: ssdp:${alive ? 'alive' : 'byebye'}',
            'USN: ${_usn(target)}',
            'BOOTID.UPNP.ORG: ${session.bootId}',
            '',
            '',
          ].join('\r\n');
          _sendDatagram(output.socket, ascii.encode(message), address, port);
        }
      }
    }
  }

  static void _sendDatagram(
    RawDatagramSocket socket,
    List<int> data,
    InternetAddress address,
    int port,
  ) {
    try {
      socket.send(data, address, port);
    } on SocketException catch (error) {
      // ICMP refusal/unreachable from a departed peer is not a listener failure.
      if (!_isPeerError(error)) rethrow;
    }
  }

  static bool _isPeerError(SocketException error) => const {
    61, 111, 10061, // ECONNREFUSED
    65, 113, 10065, // EHOSTUNREACH
    64, 112, 10064, // EHOSTDOWN
  }.contains(error.osError?.errorCode);

  Future<CastHttpResponse> _serve(
    _DiscoverySession session,
    CastHttpRequest request,
  ) async {
    if (session.cancelled) {
      return const CastHttpResponse(statusCode: HttpStatus.serviceUnavailable);
    }
    final path = request.uri.path;
    final document = path == '/bilibili/description.xml'
        ? _description
        : session.upnp!.documents[path];
    if (document != null) {
      if (request.method != 'GET' && request.method != 'HEAD') {
        return const CastHttpResponse(
          statusCode: HttpStatus.methodNotAllowed,
          headers: {'Allow': 'GET, HEAD'},
        );
      }
      return CastHttpResponse(
        headers: const {'Content-Type': 'text/xml; charset=utf-8'},
        body: document,
      );
    }
    return await session.upnp!.handle(request) ??
        const CastHttpResponse(statusCode: HttpStatus.notFound);
  }

  Future<NvaResponse> _serveNva(
    _DiscoverySession session,
    NvaMessage request,
  ) async {
    if (session.cancelled) return const NvaResponse();
    final command = request.attributes['Command'];
    if (command == null) return const NvaResponse();
    try {
      final decoded = request.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(utf8.decode(request.body));
      if (decoded is! Map<String, dynamic>) return const NvaResponse();
      if (command == 'ConnectACK') {
        return NvaResponse(
          attributes: const {'Command': 'ConnectACK'},
          body: utf8.encode(
            jsonEncode({
              ...decoded,
              'tvTimestamp': DateTime.now().millisecondsSinceEpoch,
              'version': '1.0.0',
            }),
          ),
        );
      }
      if (command == 'Play' || command == 'PlayUrl' || command == 'SwitchQn') {
        // Official commands acknowledge launching work, not media resolution.
        // Waiting for upstream/native loading exceeds NVA's 3-second deadline.
        unawaited(_launchPlayback(session, command, decoded));
        return const NvaResponse();
      }
      final result = await session.player!.handle(command, decoded);
      return NvaResponse(
        body: result == null ? null : utf8.encode(jsonEncode(result)),
      );
    } on CastPlaybackCancelled {
      return const NvaResponse();
    } on UnsupportedError {
      // Official unhandled commands receive an empty same-sequence response.
      return const NvaResponse();
    } on FormatException {
      return const NvaResponse();
    } catch (error) {
      _reportPlaybackFailure(session, error);
      return const NvaResponse();
    }
  }

  Future<void> _launchPlayback(
    _DiscoverySession session,
    String command,
    Map<String, dynamic> body,
  ) async {
    try {
      await session.player!.handle(command, body);
    } on CastPlaybackCancelled {
      // A newer command or receiver shutdown owns playback now.
    } catch (error) {
      _reportPlaybackFailure(session, error);
    }
  }

  void _reportPlaybackFailure(_DiscoverySession session, Object error) {
    if (session.cancelled) return;
    session.http?.broadcast(
      const {'Command': 'Error'},
      utf8.encode(
        jsonEncode({
          'errorCode': error is CastPlaybackFailure ? error.code : -1,
        }),
      ),
    );
  }

  String _servicePath(String name, String resource) =>
      '/$name/${device.uuid}/$resource.xml';

  String _serviceXml(String name) =>
      '''      <service>
        <serviceType>${CastUpnpHandler.serviceTypes[name]}</serviceType>
        <serviceId>${CastUpnpHandler.serviceId(name)}</serviceId>
        <SCPDURL>${_servicePath(name, 'scpd')}</SCPDURL>
        <controlURL>${_servicePath(name, 'control')}</controlURL>
        <eventSubURL>${_servicePath(name, 'event')}</eventSubURL>
      </service>''';

  String _descriptionXml() =>
      '''<?xml version="1.0" encoding="UTF-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0" xmlns:dlna="urn:schemas-dlna-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <device>
    <deviceType>$_renderer</deviceType>
    <friendlyName>${castXmlEscape(device.friendlyName)}</friendlyName>
    <manufacturer>Bilibili Inc.</manufacturer>
    <manufacturerURL>https://bilibili.com/</manufacturerURL>
    <modelDescription>云视听小电视</modelDescription>
    <modelName>${castXmlEscape(device.modelName)}</modelName>
    <modelNumber>1024</modelNumber>
    <modelURL>https://app.bilibili.com/</modelURL>
    <serialNumber>1024</serialNumber>
    <UDN>$_uuid</UDN>
    <X_brandName>${castXmlEscape(device.brandName)}</X_brandName>
    <hostVersion>${device.androidVersion}</hostVersion>
    <ottVersion>${device.ottVersion}</ottVersion>
    <channelName>master</channelName>
    <capability>$_capabilityMask</capability>
    <dlna:X_DLNADOC>DMR-1.50</dlna:X_DLNADOC>
    <dlna:X_DLNACAP>playcontainer-1-0</dlna:X_DLNACAP>
    <serviceList>
${CastUpnpHandler.serviceTypes.keys.map(_serviceXml).join('\n')}
    </serviceList>
  </device>
</root>
''';

  static int _ipv4(InternetAddress address) {
    final bytes = address.rawAddress;
    return (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
  }

  static bool _isUnicast(InternetAddress address) =>
      address.type == InternetAddressType.IPv4 &&
      address.rawAddress[0] != 0 &&
      address.rawAddress[0] < 224;
}

class _DiscoverySession {
  static int _nextBootId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final int bootId = _nextBootId++ & 0x7fffffff;
  CastTcpServer? http;
  CastPlayer? player;
  CastUpnpHandler? upnp;
  RawDatagramSocket? ssdp;
  RawDatagramSocket? broadcast;
  RawDatagramSocket? blink;
  final sockets = <RawDatagramSocket>[];
  final outputs = <_InterfaceSocket>[];
  final subscriptions = <StreamSubscription<dynamic>>[];
  final pending = <String, Timer>{};
  final blinkPeers = <InternetAddress, _InterfaceSocket>{};
  Timer? refresh;
  Future<void>? closing;
  bool running = false;
  bool cancelled = false;
  bool advertised = false;
  final _budgetClock = Stopwatch()..start();
  int _replies = 0;

  bool takeReplyBudget() {
    if (_budgetClock.elapsedMilliseconds >= 1000) {
      _budgetClock.reset();
      _replies = 0;
    }
    if (_replies >= 64) return false;
    _replies++;
    return true;
  }

  void cancelTimers() {
    refresh?.cancel();
    refresh = null;
    for (final timer in pending.values) {
      timer.cancel();
    }
    pending.clear();
  }
}

class _InterfaceSocket {
  _InterfaceSocket(this.interface, this.socket);

  final CastDiscoveryInterface interface;
  final RawDatagramSocket socket;
  late final int mask = interface.prefixLength == 0
      ? 0
      : (0xffffffff << (32 - interface.prefixLength)) & 0xffffffff;
  late final int network = CastDiscoveryServer._ipv4(interface.address) & mask;
}

class _StartupCancelled implements Exception {
  const _StartupCancelled();
}
