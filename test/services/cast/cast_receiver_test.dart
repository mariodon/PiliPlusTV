import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/services/cast/cast_discovery_server.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/services/cast/cast_xml.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cast_test_player.dart';

const _device = CastDiscoveryDevice(
  uuid: '92da7a58-2ab6-4e49-9fa6-dbd213b7e888',
  friendlyName: '我的小电视',
  androidVersion: 28,
  modelName: 'Test TV',
  brandName: 'Test Brand',
  manufacturer: 'Test Manufacturer',
  buvid: 'receiver-test-buvid',
  packageName: 'com.example.receiver.test',
  appKey: 'receiver-test-app-key',
  appSignature: '0123456789abcdef0123456789abcdef',
);

CastDiscoveryServer _receiver(
  CastPlayer Function() createPlayer,
) => CastDiscoveryServer(
  device: _device,
  interfaces: [
    CastDiscoveryInterface(
      address: InternetAddress.loopbackIPv4,
      prefixLength: 8,
    ),
  ],
  createPlayer: createPlayer,
  httpPort: 0,
  ssdpPort: 0,
  ssdpBroadcastPort: 0,
  blinkPort: 0,
  enableMulticast: false,
  enableBroadcast: false,
);

void main() {
  test(
    'sender bootstrap discovers app authorization before NVA playback',
    () async {
      final player = TestCastPlayer();
      final server = _receiver(() => player);
      addTearDown(server.stop);
      await server.start();
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      final location = Uri.parse(
        'http://127.0.0.1:${server.port}/bilibili/description.xml',
      );
      final description = await (await http.getUrl(location)).close();
      final deviceXml = parseCastXml(
        await utf8.decoder.bind(description).join(),
      );
      expect(deviceXml.descendants('UDN').single.text, 'uuid:${_device.uuid}');
      const nirvanaType = 'urn:app-bilibili-com:service:NirvanaControl:3';
      final nirvana = deviceXml
          .descendants('service')
          .singleWhere(
            (service) =>
                service.descendants('serviceType').single.text == nirvanaType,
          );
      final scpd = await (await http.getUrl(
        location.resolve(nirvana.descendants('SCPDURL').single.text),
      )).close();
      final schema = parseCastXml(await utf8.decoder.bind(scpd).join());
      expect(
        schema.descendants('action').map((a) => a.children.first.text),
        contains('GetAppInfo'),
      );

      final peer = await _Phone.connect(server.port!);
      addTearDown(peer.close);
      expect(peer.handshake, startsWith('NVA/1.0 200 OK\r\n'));
      expect(peer.handshake, contains('UUID: ${_device.uuid}\r\n'));
      expect(peer.handshake, contains('NvaVersion: 1\r\n'));
      expect(peer.handshake, contains('Session: phone-session\r\n'));
      expect(
        peer.handshake,
        contains(
          'Server: Linux/3.0.0, UPnP/1.0, Platinum/1.0.5.13\r\n',
        ),
      );
      final before = DateTime.now().millisecondsSinceEpoch;
      peer.command(41, 'ConnectACK', {'mobileTimestamp': 12345, 'extra': true});
      final ack = await peer.response(41);
      expect(ack.attributes, {'Command': 'ConnectACK'});
      expect(ack.json['mobileTimestamp'], 12345);
      expect(ack.json['extra'], isTrue);
      expect(ack.json['version'], '1.0.0');
      expect(
        ack.json['tvTimestamp'],
        inInclusiveRange(
          before,
          DateTime.now().millisecondsSinceEpoch,
        ),
      );

      // Logged-in senders require this service even when using NVA playback.
      final appRequest = await http.postUrl(
        location.resolve(nirvana.descendants('controlURL').single.text),
      );
      appRequest.headers.set('SOAPACTION', '"$nirvanaType#GetAppInfo"');
      appRequest.write(
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body><u:GetAppInfo xmlns:u="$nirvanaType"/></s:Body></s:Envelope>',
      );
      final appResponse = await appRequest.close();
      expect(appResponse.statusCode, 200);
      final appInfo = parseCastXml(await utf8.decoder.bind(appResponse).join());
      expect(
        appInfo.descendants('PackageName').single.text,
        _device.packageName,
      );
      expect(appInfo.descendants('AppKey').single.text, _device.appKey);
      expect(
        appInfo.descendants('Signature').single.text,
        _device.appSignature,
      );
      expect(appInfo.descendants('CurrentSignedIn').single.text, '0');

      const play = {
        'aid': 123,
        'cid': 456,
        'contentType': 0,
        'seekTs': '12',
        'mobileVersion': 6240000,
        'accessKey': 'test-phone-session-token',
      };
      peer.command(42, 'Play', play);
      expect((await peer.response(42)).body, isEmpty);
      expect(player.commands.last.$1, 'Play');
      expect(player.commands.last.$2, play);
      peer.command(43, 'SetVolume', {'volume': 73});
      await peer.response(43);
      peer.command(44, 'GetVolume', {});
      final volume = await peer.response(44);
      expect(volume.attributes, isEmpty);
      expect(volume.json, {'volume': 73});
      peer.command(45, 'Pause', {});
      expect((await peer.response(45)).body, isEmpty);
      peer.command(46, 'GetPlayInfo', {});
      expect((await peer.response(46)).json['playState'], 5);

      player.notifications.add(
        const CastPlayerEvent(
          'OnProgress',
          {'position': 12, 'duration': 300},
        ),
      );
      final event = await peer.event('OnProgress');
      expect(event.json, {'position': 12, 'duration': 300});
      expect(event.header & 0x2000, isNot(0));
    },
  );

  test('UPnP and NVA control the same playback instance', () async {
    final player = TestCastPlayer();
    final server = _receiver(() => player);
    addTearDown(server.stop);
    await server.start();
    final peer = await _Phone.connect(server.port!);
    addTearDown(peer.close);
    peer.command(1, 'PlayUrl', {
      'url': 'http://127.0.0.1:9/video.mp4',
      'title': 'Phone video',
    });
    await peer.response(1);
    expect(player.playState, 4);
    final http = HttpClient();
    addTearDown(() => http.close(force: true));
    final request = await http.postUrl(
      Uri.parse(
        'http://127.0.0.1:${server.port}/AVTransport/${_device.uuid}/control.xml',
      ),
    );
    request.headers.set(
      'SOAPACTION',
      '"urn:schemas-upnp-org:service:AVTransport:1#Pause"',
    );
    request.write(
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
      '<s:Body><u:Pause xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">'
      '<InstanceID>0</InstanceID></u:Pause></s:Body></s:Envelope>',
    );
    final response = await request.close();
    expect(response.statusCode, 200);
    expect(await utf8.decoder.bind(response).join(), contains('PauseResponse'));
    peer.command(2, 'GetPlayInfo', {});
    final info = (await peer.response(2)).json;
    expect(info['playState'], 5);
    expect(info['title'], 'Phone video');
    expect(
      player.commands.map((entry) => entry.$1),
      containsAllInOrder([
        'PlayUrl',
        'Pause',
        'GetPlayInfo',
      ]),
    );
  });

  test(
    'stop closes active sessions and invalidates delayed command completion',
    () async {
      final players = <TestCastPlayer>[];
      final server = _receiver(() {
        final player = TestCastPlayer();
        players.add(player);
        return player;
      });
      addTearDown(server.stop);
      await server.start();
      final peer = await _Phone.connect(server.port!);
      addTearDown(peer.close);
      final entered = Completer<void>();
      final release = Completer<void>();
      players.single.beforeHandle = (command, _) async {
        if (command == 'Play') {
          entered.complete();
          await release.future;
        }
      };
      peer.command(1, 'Play', {'aid': 1, 'cid': 2, 'contentType': 0});
      await entered.future.timeout(const Duration(seconds: 2));
      expect((await peer.response(1)).body, isEmpty);
      await server.stop().timeout(const Duration(seconds: 2));
      expect(players.single.disposed, isTrue);
      expect(server.port, isNull);
      release.complete();
      await peer.untilClosed().timeout(const Duration(seconds: 2));
      expect(players.single.commands, isEmpty);

      await server.start();
      expect(players, hasLength(2));
      expect(players.last.disposed, isFalse);
      final replacement = await _Phone.connect(server.port!);
      addTearDown(replacement.close);
      replacement.command(2, 'GetVolume', {});
      expect((await replacement.response(2)).json, {'volume': 40});
    },
  );

  test(
    'accepted Play ACK does not wait for resolution and preserves failure code',
    () async {
      final player = TestCastPlayer();
      final release = Completer<void>();
      player.beforeHandle = (_, _) async {
        await release.future;
        throw const CastPlaybackFailure(-10403);
      };
      final server = _receiver(() => player);
      addTearDown(server.stop);
      await server.start();
      final peer = await _Phone.connect(server.port!);
      addTearDown(peer.close);
      peer.command(8, 'Play', {'aid': 1, 'cid': 2, 'contentType': 0});
      expect((await peer.response(8)).body, isEmpty);
      expect(release.isCompleted, isFalse);
      release.complete();
      expect((await peer.event('Error')).json, {'errorCode': -10403});
    },
  );
}

class _Message {
  _Message(this.header, this.sequence, this.attributes, this.body);
  final int header;
  final int sequence;
  final Map<String, String> attributes;
  final Uint8List body;
  Map<String, dynamic> get json =>
      jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
}

class _Phone {
  _Phone(this.socket) : input = StreamIterator(socket);
  final Socket socket;
  final StreamIterator<Uint8List> input;
  Uint8List chunk = Uint8List(0);
  int offset = 0;
  String handshake = '';

  static Future<_Phone> connect(int port) async {
    final peer = _Phone(
      await Socket.connect(InternetAddress.loopbackIPv4, port),
    );
    peer.socket.write(
      'SETUP /bilibili NVA/1.0\r\n'
      'Session: phone-session\r\n'
      'NvaVersion: 1\r\n'
      'Connection: Keep-Alive\r\n\r\n',
    );
    final header = <int>[];
    while (header.length < 16384) {
      header.add((await peer.read(1)).single);
      if (header.length >= 4 &&
          header[header.length - 4] == 13 &&
          header[header.length - 3] == 10 &&
          header[header.length - 2] == 13 &&
          header.last == 10) {
        break;
      }
    }
    peer.handshake = ascii.decode(header);
    return peer;
  }

  Future<Uint8List> read(int count) async {
    final result = Uint8List(count);
    var written = 0;
    while (written < count) {
      if (offset == chunk.length) {
        if (!await input.moveNext().timeout(const Duration(seconds: 2))) {
          throw StateError('Unexpected end of NVA stream');
        }
        chunk = input.current;
        offset = 0;
      }
      final remaining = count - written;
      final available = chunk.length - offset;
      final length = remaining < available ? remaining : available;
      result.setRange(written, written + length, chunk, offset);
      offset += length;
      written += length;
    }
    return result;
  }

  void command(int sequence, String command, Map<String, dynamic> body) {
    final name = utf8.encode(command);
    final data = utf8.encode(jsonEncode(body));
    final bytes = Uint8List(6 + 1 + 1 + 7 + 1 + name.length + 4 + data.length);
    final view = ByteData.sublistView(bytes)
      ..setUint16(0, 0xe003)
      ..setUint32(2, sequence);
    bytes[6] = 1;
    bytes[7] = 7;
    bytes.setRange(8, 15, ascii.encode('Command'));
    bytes[15] = name.length;
    bytes.setRange(16, 16 + name.length, name);
    view.setUint32(16 + name.length, data.length);
    bytes.setRange(20 + name.length, bytes.length, data);
    socket.add(bytes);
  }

  Future<_Message> next() async {
    final header = ByteData.sublistView(await read(6));
    final flags = header.getUint16(0);
    final attributes = <String, String>{};
    if (flags & 2 != 0) {
      final count = (await read(1)).single;
      for (var i = 0; i < count; i++) {
        final key = utf8.decode(await read((await read(1)).single));
        final value = utf8.decode(await read((await read(1)).single));
        attributes[key] = value;
      }
    }
    final body = flags & 1 == 0
        ? Uint8List(0)
        : await read(ByteData.sublistView(await read(4)).getUint32(0));
    return _Message(flags, header.getUint32(2), attributes, body);
  }

  void acknowledge(_Message message) {
    final bytes = Uint8List(6);
    ByteData.sublistView(bytes)
      ..setUint16(0, 0xc000)
      ..setUint32(2, message.sequence);
    socket.add(bytes);
  }

  Future<_Message> response(int sequence) async {
    while (true) {
      final message = await next();
      if (message.header & 0x0f00 != 0) continue;
      if (message.header & 0x2000 != 0) {
        acknowledge(message);
        continue;
      }
      expect(message.sequence, sequence);
      return message;
    }
  }

  Future<_Message> event(String command) async {
    while (true) {
      final message = await next();
      if (message.header & 0x0f00 != 0) continue;
      if (message.header & 0x2000 != 0) acknowledge(message);
      if (message.attributes['Command'] == command) return message;
    }
  }

  Future<void> untilClosed() async {
    while (await input.moveNext()) {}
  }

  Future<void> close() async {
    socket.destroy();
    await input.cancel();
  }
}
