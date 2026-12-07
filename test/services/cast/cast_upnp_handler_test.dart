import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/services/cast/cast_tcp_server.dart';
import 'package:PiliPlus/services/cast/cast_upnp_handler.dart';
import 'package:PiliPlus/services/cast/cast_xml.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter_test/flutter_test.dart';

class _Player implements CastPlayer {
  final controller = StreamController<CastPlayerEvent>.broadcast(sync: true);
  final calls = <(String, Map<String, dynamic>)>[];
  final info = <String, dynamic>{
    'playState': 4,
    'position': 123456,
    'duration': 3600123,
    'url': 'https://media.invalid/initial',
    'title': 'Initial',
    'playItem': <String, dynamic>{},
    'speedInfo': {'currSpeed': 1.25},
  };
  int volume = 42;
  final tvInfo = <String, dynamic>{'tvVipInfo': -1, 'tvMid': 0};
  String? failing;
  Future<void> Function(String, Map<String, dynamic>)? afterMutation;

  @override
  Stream<CastPlayerEvent> get events => controller.stream;

  @override
  Future<Map<String, dynamic>?> handle(
    String command,
    Map<String, dynamic> body,
  ) async {
    calls.add((command, body));
    if (command == failing) throw StateError('Playback failed');
    switch (command) {
      case 'GetPlayInfo':
        return Map.of(info);
      case 'GetTvInfo':
        return Map.of(tvInfo);
      case 'GetVolume':
        return {'volume': volume};
      case 'SetVolume':
        volume = body['volume'] as int;
      case 'PlayUrl':
        info['url'] = body['url'];
        info['title'] = body['title'];
      case 'Play':
        info['url'] = '';
        info['playItem'] = body;
      case 'Pause':
        info['playState'] = 5;
      case 'Resume':
        info['playState'] = 4;
      case 'Stop':
        info['playState'] = 7;
      case 'Seek':
        info['position'] = (body['seekTs'] as int) * 1000;
      case 'SwitchSpeed':
        info['speedInfo'] = {'currSpeed': body['speed']};
      case 'SwitchQn':
        (info['qn'] as Map)['curQn'] = body['qn'];
      case 'SwitchDanmaku':
        info['danmakuState'] = {'open': body['open']};
    }
    await afterMutation?.call(command, body);
    return null;
  }

  @override
  Future<void> dispose() => controller.close();
}

CastHttpRequest _request(
  String method,
  String service,
  String endpoint, {
  Map<String, String> headers = const {},
  String body = '',
}) => CastHttpRequest(
  method: method,
  uri: Uri.parse('/$service/test-uuid/$endpoint.xml'),
  headers: headers,
  body: Uint8List.fromList(utf8.encode(body)),
  remoteAddress: InternetAddress.loopbackIPv4,
  localAddress: InternetAddress.loopbackIPv4,
);

Future<CastHttpResponse> _action(
  CastUpnpHandler handler,
  String action,
  Map<String, String> args, {
  String service = 'AVTransport',
}) async {
  final type = CastUpnpHandler.serviceTypes[service]!;
  return (await handler.handle(
    _request(
      'POST',
      service,
      'control',
      headers: {'soapaction': '"$type#$action"'},
      body:
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
          '<u:$action xmlns:u="$type">${args.entries.map((e) => '<${e.key}>${castXmlEscape(e.value)}</${e.key}>').join()}</u:$action>'
          '</s:Body></s:Envelope>',
    ),
  ))!;
}

String _value(CastHttpResponse response, String name) =>
    parseCastXml(utf8.decode(response.body)).descendants(name).single.text;

void main() {
  late _Player player;
  late CastUpnpHandler handler;

  setUp(() {
    player = _Player();
    handler = CastUpnpHandler(
      player: player,
      uuid: 'test-uuid',
      friendlyName: '小电视',
      modelName: 'TV',
      brandName: 'Brand',
      manufacturer: 'Maker',
      ottVersion: 108900,
      buvid: 'test-buvid',
      packageName: 'test.receiver',
      appKey: 'test-app-key',
      appSignature: '0123456789abcdef0123456789abcdef',
      port: () => 3456,
    );
  });

  tearDown(() async {
    await handler.close();
    await player.dispose();
  });

  test('NirvanaControl handles app info, play info, quality, and danmaku', () async {
    final app = await _action(handler, 'GetAppInfo', {}, service: 'NirvanaControl');
    expect(app.statusCode, 200);
    expect(_value(app, 'PackageName'), 'test.receiver');
    expect(_value(app, 'CurrentSignedIn'), '0');

    player.info
      ..['playItem'] = {'aid': 123, 'cid': 456}
      ..['danmakuState'] = {'open': true}
      ..['qn'] = {
        'curQn': 80,
        'userDesireQn': 64,
        'supportQnList': [
          {
            'quality': 80,
            'description': '1080P',
            'displayDesc': '1080P',
            'superscript': '',
            'needLogin': true,
            'needVip': false,
          },
        ],
      };
    final playInfo = await _action(
      handler,
      'GetPlayInfo',
      {'Params': ''},
      service: 'NirvanaControl',
    );
    final decoded = jsonDecode(_value(playInfo, 'Content')) as Map;
    expect(decoded['aid'], '123');
    expect(decoded['position'], 123);
    expect(decoded['duration'], 3600123);
    expect(decoded['danmakuStatus'], 1);

    await _action(handler, 'SwitchQuality', {'Qn': '64'}, service: 'NirvanaControl');
    expect((player.info['qn'] as Map)['curQn'], 64);

    await _action(
      handler,
      'SetDanmakuSwitch',
      {'DesiredSwitch': '0'},
      service: 'NirvanaControl',
    );
    expect(player.info['danmakuState'], {'open': false});
  });

  test('NirvanaControl reads current account state after login and logout', () async {
    for (final mid in [0, 1001, 1002, 0]) {
      player.tvInfo
        ..['tvMid'] = mid
        ..['tvVipInfo'] = mid == 0 ? -1 : 0;
      final app = await _action(
        handler, 'GetAppInfo', {}, service: 'NirvanaControl',
      );
      expect(app.statusCode, 200);
      expect(_value(app, 'CurrentSignedIn'), mid == 0 ? '0' : '1');
      final account = await _action(
        handler, 'GetAccountInfo', {}, service: 'NirvanaControl',
      );
      expect(account.statusCode, 200);
      expect(_value(account, 'VipInfo'), mid == 0 ? '-1' : '0');
    }
  });

  test('AppendDanmaku decodes SOAP fields and reports invalid or failed requests', () async {
    final args = {
      'Content': '手机 <弹幕> & TV',
      'Size': '25',
      'Type': '5',
      'Color': '1223629',
      'DanmakuId': '987654321012345678',
      'Action': '',
    };
    final response = await _action(
      handler,
      'AppendDanmaku',
      args,
      service: 'NirvanaControl',
    );
    expect(response.statusCode, 200);
    expect(
      parseCastXml(utf8.decode(response.body))
          .descendants('AppendDanmakuResponse'),
      hasLength(1),
    );
    expect(player.calls.single.$1, 'SendDanmaku');
    expect(player.calls.single.$2, {
      'content': '手机 <弹幕> & TV',
      'size': 25,
      'type': 5,
      'color': 1223629,
      'mRemoteDmId': '987654321012345678',
      'action': '',
    });
    final malformed = await _action(
      handler,
      'AppendDanmaku',
      {...args, 'Type': '1.5'},
      service: 'NirvanaControl',
    );
    expect(_value(malformed, 'errorCode'), '402');
    player.failing = 'SendDanmaku';
    final failed = await _action(
      handler,
      'AppendDanmaku',
      args,
      service: 'NirvanaControl',
    );
    expect(_value(failed, 'errorCode'), '501');
  });

  test('AVTransport handles queries, controls, and malformed DIDL fallback', () async {
    final pos = await _action(handler, 'GetPositionInfo', {'InstanceID': '0'});
    expect(_value(pos, 'RelTime'), '00:02:03');
    expect(_value(pos, 'TrackDuration'), '01:00:00');

    await _action(handler, 'Seek', {
      'InstanceID': '0',
      'Unit': 'REL_TIME',
      'Target': '00:02:03',
    });
    expect(player.calls.last.$2, {'seekTs': 123});

    await _action(handler, 'Pause', {'InstanceID': '0'});
    expect(player.info['playState'], 5);

    // Malformed DIDL-Lite metadata degrades gracefully instead of rejecting play.
    final res = await _action(handler, 'SetAVTransportURI', {
      'InstanceID': '0',
      'CurrentURI': 'https://media.invalid/video.mp4',
      'CurrentURIMetaData': '<DIDL-Lite><broken & xml',
    });
    expect(res.statusCode, 200);
    expect(player.info['url'], 'https://media.invalid/video.mp4');
  });

  test('completed playback reports NO_MEDIA_PRESENT and retains replay metadata', () async {
    const uri = 'https://media.invalid/retained.mp4';
    const metadata = '<DIDL-Lite><item><title>Retained</title></item></DIDL-Lite>';
    await _action(handler, 'SetAVTransportURI', {
      'InstanceID': '0',
      'CurrentURI': uri,
      'CurrentURIMetaData': metadata,
    });

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final notifications = StreamController<String>();
    server.listen((request) async {
      notifications.add(await utf8.decoder.bind(request).join());
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await notifications.close();
    });
    final iterator = StreamIterator(notifications.stream);
    addTearDown(iterator.cancel);

    final sub = await handler.handle(
      _request(
        'SUBSCRIBE',
        'AVTransport',
        'event',
        headers: {
          'nt': 'upnp:event',
          'callback': '<http://127.0.0.1:${server.port}/events>',
        },
      ),
    );
    expect(sub!.statusCode, 200);
    expect(await iterator.moveNext().timeout(const Duration(seconds: 2)), isTrue);

    player.info['playState'] = 6;
    player.controller.add(const CastPlayerEvent('OnPlayState', {'playState': 6}));
    expect(await iterator.moveNext().timeout(const Duration(seconds: 2)), isTrue);
    final change = parseCastXml(iterator.current).descendants('LastChange').single.text;
    expect(change, contains('<TransportState val="NO_MEDIA_PRESENT"/>'));
    expect(change, contains('<NumberOfTracks val="0"/>'));
    expect(change, contains('<CurrentMediaDuration val="00:00:00"/>'));
    expect(change, contains('<AVTransportURI val=""/>'));
    expect(change, contains('<CurrentTransportActions val=""/>'));

    final transport = await _action(handler, 'GetTransportInfo', {'InstanceID': '0'});
    expect(_value(transport, 'CurrentTransportState'), 'NO_MEDIA_PRESENT');
    expect(_value(transport, 'CurrentTransportStatus'), 'OK');

    final media = await _action(handler, 'GetMediaInfo', {'InstanceID': '0'});
    expect(_value(media, 'NrTracks'), '0');
    expect(_value(media, 'PlayMedium'), 'NONE');
    expect(_value(media, 'CurrentURI'), isEmpty);
    expect(_value(media, 'CurrentURIMetaData'), isEmpty);
    expect(_value(media, 'MediaDuration'), '00:00:00');

    final pos = await _action(handler, 'GetPositionInfo', {'InstanceID': '0'});
    expect(_value(pos, 'Track'), '0');
    expect(_value(pos, 'RelTime'), '00:00:00');
    expect(_value(pos, 'TrackDuration'), '00:00:00');

    final actions = await _action(handler, 'GetCurrentTransportActions', {'InstanceID': '0'});
    expect(_value(actions, 'Actions'), isEmpty);
    final connections = await _action(handler, 'GetCurrentConnectionIDs', {}, service: 'ConnectionManager');
    expect(_value(connections, 'ConnectionIDs'), isEmpty);

    player.info['playState'] = 8;
    final failed = await _action(handler, 'GetTransportInfo', {'InstanceID': '0'});
    expect(_value(failed, 'CurrentTransportState'), 'STOPPED');
    expect(_value(failed, 'CurrentTransportStatus'), 'ERROR_OCCURRED');

    // Replaying recovers the retained URI and DIDL metadata.
    await _action(handler, 'Play', {'InstanceID': '0', 'Speed': '1'});
    final replay = await _action(handler, 'GetMediaInfo', {'InstanceID': '0'});
    expect(_value(replay, 'NrTracks'), '1');
    expect(_value(replay, 'CurrentURI'), uri);
    expect(_value(replay, 'CurrentURIMetaData'), metadata);
  });

  test('SetAVTransportURI sends encrypted link_reply without awaiting playback', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<HttpRequest>();
    server.listen((request) {
      received.complete(request);
      request.response.close();
    });
    addTearDown(() => server.close(force: true));

    final resolution = Completer<void>();
    player.afterMutation = (command, _) async {
      if (command == 'Play') await resolution.future;
    };
    final extension = Uri.encodeQueryComponent(
      jsonEncode({
        'ver': 0,
        'content': {
          'aid': 123,
          'cid': 456,
          'ct': 0,
          'nl': {
            'cb': 'http://127.0.0.1:${server.port}/link?token=existing',
            'cd': 'phone-code',
          },
        },
      }),
    );
    final response = await _action(handler, 'SetAVTransportURI', {
      'InstanceID': '0',
      'CurrentURI': 'bilibili://projection?nva_ext=$extension',
      'CurrentURIMetaData': '',
    });
    expect(response.statusCode, 200);
    final callback = await received.future.timeout(const Duration(seconds: 2));
    final cipher = encrypt.Encrypter(
      encrypt.AES(
        encrypt.Key.fromUtf8('1pzhA828t4i.6Oq@'),
        mode: encrypt.AESMode.cbc,
      ),
    );
    final metadata = jsonDecode(
      cipher.decrypt(
        encrypt.Encrypted.fromBase16(callback.uri.queryParameters['link_reply']!),
        iv: encrypt.IV.fromUtf8('1pzhA828t4i.6Oq@'),
      ),
    );
    expect(metadata['nvaLinkAddress'], '127.0.0.1:3456');
    expect(metadata['code'], 'phone-code');
    expect(resolution.isCompleted, isFalse);
    await handler.close();
    resolution.complete();
  });

  test('GENA emits initial and changed volume notifications', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final notifications = StreamController<(Map<String, String>, String)>();
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      notifications.add((
        {
          'sid': request.headers.value('sid')!,
          'seq': request.headers.value('seq')!,
        },
        body,
      ));
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await notifications.close();
    });
    final iterator = StreamIterator(notifications.stream);
    addTearDown(iterator.cancel);

    final sub = (await handler.handle(
      _request(
        'SUBSCRIBE',
        'RenderingControl',
        'event',
        headers: {
          'nt': 'upnp:event',
          'callback': '<http://127.0.0.1:${server.port}/events>',
          'timeout': 'Second-30',
        },
      ),
    ))!;
    expect(sub.statusCode, 200);
    expect(await iterator.moveNext().timeout(const Duration(seconds: 2)), isTrue);
    expect(iterator.current.$1['seq'], '0');
    expect(
      parseCastXml(iterator.current.$2).descendants('LastChange').single.text,
      contains('val="42"'),
    );

    await _action(handler, 'SetVolume', {
      'InstanceID': '0',
      'Channel': 'Master',
      'DesiredVolume': '76',
    }, service: 'RenderingControl');
    expect(await iterator.moveNext().timeout(const Duration(seconds: 2)), isTrue);
    expect(iterator.current.$1['seq'], '1');
    expect(
      parseCastXml(iterator.current.$2).descendants('LastChange').single.text,
      contains('val="76"'),
    );

    final unsub = await handler.handle(
      _request(
        'UNSUBSCRIBE',
        'RenderingControl',
        'event',
        headers: {'sid': sub.headers['SID']!},
      ),
    );
    expect(unsub!.statusCode, 200);
  });

  test('SetAVTransportURI routes bili_room_id URL to live Play', () async {
    final response = await _action(handler, 'SetAVTransportURI', {
      'InstanceID': '0',
      'CurrentURI': 'https://live.invalid/stream.flv?bili_room_id=7734200',
      'CurrentURIMetaData': '',
    });
    expect(response.statusCode, 200);
    await Future<void>.delayed(Duration.zero);
    expect(player.calls.first.$1, 'Play');
    expect(player.calls.first.$2['roomId'], 7734200);
    expect(player.calls.first.$2['contentType'], 3);
  });
}
