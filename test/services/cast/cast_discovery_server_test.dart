import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:PiliPlus/services/cast/cast_discovery_server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cast_test_player.dart';

const _uuid = 'bf005401-1234-4567-89ab-0123456789ab';
const _renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const _name = '客厅 <TV> & "朋友" \'📺';
const _model = 'TV <Model> "测试"';
const _brand = 'Test & Brand';
const _wireServer = 'Linux/3.0.0, UPnP/1.0, Platinum/1.0.5.13';
const _services = {
  'AVTransport': 'urn:schemas-upnp-org:service:AVTransport:1',
  'RenderingControl': 'urn:schemas-upnp-org:service:RenderingControl:1',
  'ConnectionManager': 'urn:schemas-upnp-org:service:ConnectionManager:1',
  'NirvanaControl': 'urn:app-bilibili-com:service:NirvanaControl:3',
};
final _targetUsns = {
  'upnp:rootdevice': 'uuid:$_uuid::upnp:rootdevice',
  'uuid:$_uuid': 'uuid:$_uuid',
  _renderer: 'uuid:$_uuid::$_renderer',
  for (final type in _services.values) type: 'uuid:$_uuid::$type',
};
final _loopback = InternetAddress.loopbackIPv4;

CastDiscoveryServer _server({
  int httpPort = 0,
  int blinkPort = 0,
  _UdpPeer? notifications,
  _UdpPeer? offlineNotifications,
  Duration announcementInterval = const Duration(minutes: 15),
  Random? random,
  void Function(Object, StackTrace)? onError,
}) => CastDiscoveryServer(
  device: const CastDiscoveryDevice(
    uuid: _uuid,
    friendlyName: _name,
    manufacturer: 'Test Manufacturer',
    buvid: 'test-buvid',
    packageName: 'com.example.receiver.test',
    appKey: 'receiver-test-app-key',
    appSignature: '0123456789abcdef0123456789abcdef',
    androidVersion: 13,
    modelName: _model,
    brandName: _brand,
    ottVersion: 108900,
  ),
  interfaces: [CastDiscoveryInterface(address: _loopback, prefixLength: 8)],
  createPlayer: TestCastPlayer.new,
  httpPort: httpPort,
  ssdpPort: 0,
  ssdpBroadcastPort: 0,
  blinkPort: blinkPort,
  blinkOfflinePort: offlineNotifications?.socket.port ?? 60001,
  enableMulticast: false,
  enableBroadcast: false,
  notificationAddress: notifications == null ? null : _loopback,
  notificationPort: notifications?.socket.port,
  announcementInterval: announcementInterval,
  random: random,
  onError: onError,
);

String _search({String target = 'upnp:rootdevice', String mx = '0'}) =>
    'M-SEARCH * HTTP/1.1\r\n'
    'HOST: 239.255.255.250:1900\r\n'
    'MAN: "ssdp:discover"\r\n'
    'MX: $mx\r\n'
    'ST: $target\r\n\r\n';

Map<String, String> _headers(Datagram datagram) {
  final lines = ascii.decode(datagram.data).split('\r\n');
  return {
    for (final line in lines.skip(1))
      if (line.contains(':'))
        line.substring(0, line.indexOf(':')).toUpperCase(): line
            .substring(line.indexOf(':') + 1)
            .trim(),
  };
}

Uint8List _blink(int mode, {int trailing = 0}) {
  final data = Uint8List(6 + trailing);
  data[0] = 0x24;
  data[1] = 0x10;
  ByteData.sublistView(data).setUint32(2, mode, Endian.little);
  return data;
}

Future<(HttpClientResponse, List<int>)> _http(
  HttpClient client,
  Uri uri, {
  String method = 'GET',
}) async {
  final request = await client.openUrl(method, uri);
  final response = await request.close();
  final bytes = await response.fold<List<int>>(
    [],
    (all, part) => all..addAll(part),
  );
  return (response, bytes);
}

void main() {
  test(
    'directed discovery returns official metadata and usable UTF-8 XML',
    () async {
      final server = _server();
      addTearDown(server.stop);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await server.start();

      peer.send(ascii.encode(_search()), server.ssdpBoundPort!);
      final reply = await peer.next();
      expect(ascii.decode(reply.data), startsWith('HTTP/1.1 200 OK\r\n'));
      final headers = _headers(reply);
      expect(headers['ST'], 'upnp:rootdevice');
      expect(headers['USN'], 'uuid:$_uuid::upnp:rootdevice');
      expect(headers['CACHE-CONTROL'], 'max-age=1800');
      expect(headers['SERVER'], _wireServer);
      expect(HttpDate.parse(headers['DATE']!).isUtc, isTrue);
      expect(int.parse(headers['BOOTID.UPNP.ORG']!), greaterThanOrEqualTo(0));
      final location = Uri.parse(headers['LOCATION']!);
      expect(location.host, reply.address.address);
      expect(location.host, _loopback.address);
      expect(location.port, server.port);
      expect(location.path, '/bilibili/description.xml');

      final (response, bytes) = await _http(client, location);
      expect(response.statusCode, HttpStatus.ok);
      expect(response.headers.contentType?.mimeType, 'text/xml');
      expect(response.headers.contentType?.charset, 'utf-8');
      expect(response.headers.value(HttpHeaders.serverHeader), _wireServer);
      expect(response.contentLength, bytes.length);
      final xml = utf8.decode(bytes);
      expect(xml, contains('客厅 &lt;TV&gt; &amp; &quot;朋友&quot; &apos;📺'));
      expect(xml, contains('<UDN>uuid:$_uuid</UDN>'));
      expect(xml, contains('<manufacturer>Bilibili Inc.</manufacturer>'));
      expect(
        xml,
        contains('<manufacturerURL>https://bilibili.com/</manufacturerURL>'),
      );
      expect(xml, contains('<modelDescription>云视听小电视</modelDescription>'));
      expect(
        xml,
        contains('<modelName>TV &lt;Model&gt; &quot;测试&quot;</modelName>'),
      );
      expect(xml, contains('<modelNumber>1024</modelNumber>'));
      expect(xml, contains('<modelURL>https://app.bilibili.com/</modelURL>'));
      expect(xml, contains('<serialNumber>1024</serialNumber>'));
      expect(xml, contains('<X_brandName>Test &amp; Brand</X_brandName>'));
      expect(xml, contains('<dlna:X_DLNADOC>DMR-1.50</dlna:X_DLNADOC>'));
      expect(
        xml,
        contains('<dlna:X_DLNACAP>playcontainer-1-0</dlna:X_DLNACAP>'),
      );
      expect(xml, contains('<hostVersion>13</hostVersion>'));
      expect(xml, contains('<ottVersion>108900</ottVersion>'));
      expect(xml, contains('<channelName>master</channelName>'));
      expect(xml, contains('<capability>281</capability>'));
      expect(xml, contains('<serviceList>'));
      for (final type in _services.values) {
        expect(xml, contains('<serviceType>$type</serviceType>'));
      }
      expect(bytes.length, greaterThan(xml.length));
    },
  );

  test('all supported search targets have matching ST and USN', () async {
    final server = _server();
    addTearDown(server.stop);
    final peer = await _UdpPeer.open();
    addTearDown(peer.close);
    await server.start();
    final expected = _targetUsns;
    for (final entry in expected.entries) {
      peer.send(
        ascii.encode(_search(target: entry.key)),
        server.ssdpBoundPort!,
      );
      final headers = _headers(await peer.next());
      expect(headers['ST'], entry.key);
      expect(headers['USN'], entry.value);
    }
    peer.send(ascii.encode(_search(target: 'ssdp:all')), server.ssdpBoundPort!);
    final all = <String, String>{};
    for (var i = 0; i < expected.length; i++) {
      final headers = _headers(await peer.next());
      all[headers['ST']!] = headers['USN']!;
    }
    expect(all, expected);
    await expectLater(
      peer.next(timeout: const Duration(milliseconds: 60)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test(
    'malformed searches are ignored without poisoning later requests',
    () async {
      final errors = <Object>[];
      final server = _server(onError: (error, _) => errors.add(error));
      addTearDown(server.stop);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      await server.start();
      final valid = _search();
      final malformed = [
        '',
        valid.replaceFirst('M-SEARCH', 'NOTIFY'),
        valid.replaceFirst('M-SEARCH', 'm-search'),
        valid.replaceFirst('* HTTP', '/ HTTP'),
        valid.replaceFirst('HTTP/1.1', 'HTTP/1.0'),
        valid.replaceFirst('"ssdp:discover"', 'ssdp:discover'),
        valid.replaceFirst('"ssdp:discover"', '"ssdp:alive"'),
        valid.replaceFirst('MAN: "ssdp:discover"\r\n', ''),
        valid.replaceFirst('ST: upnp:rootdevice\r\n', ''),
        valid.replaceFirst('MX: 0\r\n', ''),
        _search(mx: '-1'),
        _search(mx: '+1'),
        _search(mx: '1.5'),
        _search(mx: 'NaN'),
        _search(mx: ''),
        _search(target: 'urn:schemas-upnp-org:service:ContentDirectory:1'),
        valid.replaceFirst('MX: 0', 'MX: 0\r\nMX: 0'),
        valid.replaceFirst('ST: ', 'ST : '),
        valid.replaceFirst('HOST:', 'X Bad:'),
        valid.replaceAll('\r\n', '\n'),
        valid.substring(0, valid.length - 2),
        '$valid body',
        valid.replaceFirst('HOST:', 'HOST:\u0000'),
        '${'x' * 2049}\r\n\r\n',
      ];
      for (final request in malformed) {
        peer.send(ascii.encode(request), server.ssdpBoundPort!);
      }
      peer
        ..send([0xff, 0xfe], server.ssdpBoundPort!)
        ..send(
          ascii.encode(
            valid
                .replaceFirst('MAN:', 'mAn:')
                .replaceFirst('ST:', 'sT:')
                .replaceFirst('MX:', 'mx:'),
          ),
          server.ssdpBoundPort!,
        );
      expect(_headers(await peer.next())['ST'], 'upnp:rootdevice');
      await expectLater(
        peer.next(timeout: const Duration(milliseconds: 100)),
        throwsA(isA<TimeoutException>()),
      );
      expect(errors, isEmpty);
    },
  );

  test(
    'Blink accepts all three LE modes and returns byte-counted device JSON',
    () async {
      final server = _server();
      addTearDown(server.stop);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      await server.start();
      for (var mode = 1; mode <= 3; mode++) {
        peer.send(
          _blink(mode, trailing: mode == 3 ? 4 : 0),
          server.blinkBoundPort!,
        );
        final packet = await peer.next();
        expect(packet.address.address, _loopback.address);
        expect(packet.port, server.blinkBoundPort);
        final data = packet.data;
        expect(data.sublist(0, 2), [0x24, 0x11]);
        expect(
          ByteData.sublistView(data).getUint32(2, Endian.little),
          data.length - 6,
        );
        final info =
            jsonDecode(utf8.decode(data.sublist(6))) as Map<String, dynamic>;
        expect(info['uuid'], _uuid);
        expect(info['friendlyName'], _name);
        expect(info['androidVersion'], isA<int>());
        expect(info['androidVersion'], 13);
        expect(info['ottVersion'], isA<int>());
        expect(info['ottVersion'], 108900);
        expect(info['channelName'], 'master');
        for (final capability in [
          'supportGlobalLink',
          'supportLiveDanmaku',
          'supportMultiEpisode',
          'supportVideoList',
          'supportVideoCollection',
        ]) {
          expect(info[capability], isFalse, reason: capability);
        }
        for (final capability in [
          'support4K',
          'supportVideoDanmaku',
          'supportMultiSpeed',
          'supportLive',
        ]) {
          expect(info[capability], isTrue, reason: capability);
        }
        expect(info['enableHeartBeat'], isTrue);
      }
      for (final data in <List<int>>[
        [],
        [0x24],
        [0x24, 0x10, 1, 0, 0],
        [0x24, 0x11, 1, 0, 0, 0],
        [0x24, 0x10, 0, 0, 0, 1],
        _blink(0),
        _blink(4),
        _blink(0xffffffff),
        _blink(1, trailing: 2048),
      ]) {
        peer.send(data, server.blinkBoundPort!);
      }
      peer.send(_blink(1), server.blinkBoundPort!);
      expect((await peer.next()).data[1], 0x11);
      await expectLater(
        peer.next(timeout: const Duration(milliseconds: 100)),
        throwsA(isA<TimeoutException>()),
      );
    },
  );

  test(
    'Blink shutdown notifies discovered phones with UUID rather than JSON',
    () async {
      final offline = await _UdpPeer.open();
      addTearDown(offline.close);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      final server = _server(offlineNotifications: offline);
      addTearDown(server.stop);
      await server.start();
      peer.send(_blink(1), server.blinkBoundPort!);
      await peer.next();
      await server.stop();
      final packet = (await offline.next()).data;
      expect(packet.sublist(0, 2), [0x24, 0x11]);
      expect(
        ByteData.sublistView(packet).getUint32(2, Endian.little),
        packet.length - 6,
      );
      expect(utf8.decode(packet.sublist(6)), _uuid);
      await expectLater(
        offline.next(timeout: const Duration(milliseconds: 60)),
        throwsA(isA<TimeoutException>()),
      );
    },
  );

  test(
    'HTTP HEAD preserves GET length and unregistered paths return 404',
    () async {
      final server = _server();
      addTearDown(server.stop);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await server.start();
      final uri = Uri.parse(
        'http://127.0.0.1:${server.port}/bilibili/description.xml',
      );
      final (_, getBytes) = await _http(client, uri);
      final (head, headBytes) = await _http(client, uri, method: 'HEAD');
      expect(head.statusCode, HttpStatus.ok);
      expect(head.contentLength, getBytes.length);
      expect(headBytes, isEmpty);
      final (post, _) = await _http(client, uri, method: 'POST');
      expect(post.statusCode, HttpStatus.methodNotAllowed);
      expect(post.headers.value(HttpHeaders.allowHeader), 'GET, HEAD');
      for (final path in ['/bilibili/nva', '/upnp/control/AVTransport', '/']) {
        final (response, _) = await _http(
          client,
          uri.replace(path: path),
          method: 'POST',
        );
        expect(response.statusCode, HttpStatus.notFound);
      }
    },
  );

  test(
    'advertised service URLs expose working controls and query responses',
    () async {
      final server = _server();
      addTearDown(server.stop);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await server.start();
      final location = Uri.parse(
        'http://127.0.0.1:${server.port}/bilibili/description.xml',
      );
      final (_, description) = await _http(client, location);
      final services = RegExp(
        r'<service>(.*?)</service>',
        dotAll: true,
      ).allMatches(utf8.decode(description));
      final found = <String>{};
      for (final service in services) {
        final xml = service.group(1)!;
        String value(String tag) =>
            RegExp('<$tag>(.*?)</$tag>').firstMatch(xml)!.group(1)!;
        final type = value('serviceType');
        final name = type.split(':')[3];
        found.add(name);
        expect(
          value('serviceId'),
          name == 'NirvanaControl'
              ? 'urn:app-bilibili-com:serviceId:NirvanaControl'
              : 'urn:upnp-org:serviceId:$name',
        );
        expect(value('SCPDURL'), '/$name/$_uuid/scpd.xml');
        expect(value('controlURL'), '/$name/$_uuid/control.xml');
        expect(value('eventSubURL'), '/$name/$_uuid/event.xml');
        final scpdUri = location.resolve(value('SCPDURL'));
        final (schema, schemaBytes) = await _http(client, scpdUri);
        expect(schema.statusCode, HttpStatus.ok);
        expect(schema.contentLength, schemaBytes.length);
        final scpd = utf8.decode(schemaBytes);
        expect(scpd, contains('xmlns="urn:schemas-upnp-org:service-1-0"'));
        expect(scpd, contains('<actionList>'));
        expect(scpd, contains('<serviceStateTable>'));
        final (head, headBytes) = await _http(client, scpdUri, method: 'HEAD');
        expect(head.contentLength, schemaBytes.length);
        expect(headBytes, isEmpty);

        final action = switch (name) {
          'AVTransport' => 'GetTransportInfo',
          'RenderingControl' => 'GetVolume',
          'NirvanaControl' => 'GetAppInfo',
          _ => 'GetProtocolInfo',
        };
        expect(scpd, contains('<name>$action</name>'));
        final arguments = switch (name) {
          'AVTransport' => '<InstanceID>0</InstanceID>',
          'RenderingControl' =>
            '<InstanceID>0</InstanceID><Channel>Master</Channel>',
          _ => '',
        };
        final request = await client.postUrl(
          location.resolve(value('controlURL')),
        );
        request.headers.contentType = ContentType(
          'text',
          'xml',
          charset: 'utf-8',
        );
        request.headers.set('SOAPACTION', '"$type#$action"');
        request.write(
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
          '<s:Body><u:$action xmlns:u="$type">$arguments</u:$action></s:Body></s:Envelope>',
        );
        final response = await request.close();
        final body = await utf8.decoder.bind(response).join();
        expect(response.statusCode, HttpStatus.ok);
        expect(body, contains('${action}Response'));
        expect(body, isNot(contains('<s:Fault>')));
        final (event, _) = await _http(
          client,
          location.resolve(value('eventSubURL')),
          method: 'SUBSCRIBE',
        );
        expect(event.statusCode, HttpStatus.preconditionFailed);
        expect(event.headers.value('SID'), isNull);
      }
      expect(found, _services.keys.toSet());
    },
  );

  test('nonnegative MX values remain usable without overflow', () async {
    final server = _server(random: _DelayedRandom());
    addTearDown(server.stop);
    final peer = await _UdpPeer.open();
    addTearDown(peer.close);
    await server.start();
    for (final mx in ['1', '0000', '99999999999999999999999999999999']) {
      peer.send(ascii.encode(_search(mx: mx)), server.ssdpBoundPort!);
      expect(_headers(await peer.next())['ST'], 'upnp:rootdevice');
    }
  });

  test(
    'occupied HTTP port falls back and LOCATION uses its actual port',
    () async {
      final occupied = await HttpServer.bind(_loopback, 0);
      addTearDown(() => occupied.close(force: true));
      final server = _server(httpPort: occupied.port);
      addTearDown(server.stop);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await server.start();
      expect(server.port, isNot(occupied.port));
      expect(server.port, inInclusiveRange(16384, 32767));
      peer.send(ascii.encode(_search()), server.ssdpBoundPort!);
      final location = Uri.parse(_headers(await peer.next())['LOCATION']!);
      expect(location.port, server.port);
      final (response, _) = await _http(client, location);
      expect(response.statusCode, HttpStatus.ok);
    },
  );

  test(
    'Blink conflicts fail startup and roll back the HTTP listener',
    () async {
      final occupied = await _UdpPeer.open();
      addTearDown(occupied.close);
      final reservation = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      final httpPort = reservation.port;
      await reservation.close(force: true);
      final errors = <Object>[];
      final server = _server(
        httpPort: httpPort,
        blinkPort: occupied.socket.port,
        onError: (error, _) => errors.add(error),
      );
      addTearDown(server.stop);
      await expectLater(server.start(), throwsA(isA<SocketException>()));
      expect(server.port, isNull);
      expect(errors, hasLength(1));
      final rebound = await HttpServer.bind(InternetAddress.anyIPv4, httpPort);
      await rebound.close(force: true);
      await server.stop();
    },
  );

  test(
    'start and stop races clean up and allow a fresh responsive start',
    () async {
      final server = _server();
      addTearDown(server.stop);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      final firstStart = server.start();
      final repeatedStart = server.start();
      final firstStop = server.stop();
      await Future.wait([firstStart, repeatedStart, firstStop, server.stop()]);
      expect(server.port, isNull);

      await Future.wait([server.start(), server.start()]);
      final port = server.port;
      await server.start();
      expect(server.port, port);
      peer.send(ascii.encode(_search()), server.ssdpBoundPort!);
      expect(_headers(await peer.next())['ST'], 'upnp:rootdevice');
      final stopping = server.stop();
      final restarting = server.start();
      await Future.wait([stopping, restarting]);
      peer.send(_blink(1), server.blinkBoundPort!);
      expect((await peer.next()).data[1], 0x11);
      final nextStop = server.stop();
      final cancelledRestart = server.start();
      await Future.wait([nextStop, cancelledRestart, server.stop()]);
      expect(server.port, isNull);
    },
  );

  test(
    'alive and byebye cover all targets and stop cancels delayed replies',
    () async {
      final notices = await _UdpPeer.open();
      addTearDown(notices.close);
      final peer = await _UdpPeer.open();
      addTearDown(peer.close);
      final server = _server(notifications: notices, random: _DelayedRandom());
      addTearDown(server.stop);
      await server.start();
      final aliveTargets = <String>{};
      for (var i = 0; i < _targetUsns.length; i++) {
        final headers = _headers(await notices.next());
        expect(headers['NTS'], 'ssdp:alive');
        expect(headers['HOST'], '239.255.255.250:1900');
        expect(int.parse(headers['BOOTID.UPNP.ORG']!), greaterThanOrEqualTo(0));
        expect(Uri.parse(headers['LOCATION']!).port, server.port);
        aliveTargets.add(headers['NT']!);
      }
      expect(aliveTargets, _targetUsns.keys.toSet());
      peer
        ..send(
          ascii.encode(_search(target: 'ssdp:all', mx: '2')),
          server.ssdpBoundPort!,
        )
        ..send(
          ascii.encode(_search(target: 'uuid:$_uuid')),
          server.ssdpBoundPort!,
        );
      expect(_headers(await peer.next())['ST'], 'uuid:$_uuid');
      await server.stop();
      final byeTargets = <String>{};
      for (var i = 0; i < _targetUsns.length; i++) {
        final headers = _headers(await notices.next());
        expect(headers['NTS'], 'ssdp:byebye');
        byeTargets.add(headers['NT']!);
      }
      expect(byeTargets, aliveTargets);
      await expectLater(
        peer.next(timeout: const Duration(milliseconds: 1200)),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        notices.next(timeout: const Duration(milliseconds: 60)),
        throwsA(isA<TimeoutException>()),
      );
    },
  );

  test('announcements refresh before expiry and cease after byebye', () async {
    final notices = await _UdpPeer.open();
    addTearDown(notices.close);
    final server = _server(
      notifications: notices,
      announcementInterval: const Duration(milliseconds: 60),
    );
    addTearDown(server.stop);
    await server.start();
    for (var i = 0; i < _targetUsns.length * 2; i++) {
      expect(_headers(await notices.next())['NTS'], 'ssdp:alive');
    }
    await server.stop();
    var byebyes = 0;
    while (byebyes < _targetUsns.length) {
      if (_headers(await notices.next())['NTS'] == 'ssdp:byebye') byebyes++;
    }
    await expectLater(
      notices.next(timeout: const Duration(milliseconds: 150)),
      throwsA(isA<TimeoutException>()),
    );
  });
}

class _UdpPeer {
  _UdpPeer(this.socket) {
    subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? datagram;
      while ((datagram = socket.receive()) != null) {
        if (_waiting.isNotEmpty) {
          _waiting.removeFirst().complete(datagram);
        } else {
          _received.add(datagram!);
        }
      }
    });
    socket.writeEventsEnabled = false;
  }

  static Future<_UdpPeer> open() async => _UdpPeer(
    await RawDatagramSocket.bind(_loopback, 0, reuseAddress: false),
  );

  final RawDatagramSocket socket;
  late final StreamSubscription<RawSocketEvent> subscription;
  final _received = Queue<Datagram>();
  final _waiting = Queue<Completer<Datagram>>();

  void send(List<int> data, int port) => socket.send(data, _loopback, port);

  Future<Datagram> next({Duration timeout = const Duration(seconds: 2)}) {
    if (_received.isNotEmpty) return Future.value(_received.removeFirst());
    final completer = Completer<Datagram>();
    _waiting.add(completer);
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _waiting.remove(completer);
        throw TimeoutException('No discovery datagram', timeout);
      },
    );
  }

  Future<void> close() async {
    socket.close();
    await subscription.cancel();
  }
}

class _DelayedRandom implements Random {
  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0.5;

  @override
  int nextInt(int max) => min(1, max - 1);
}
