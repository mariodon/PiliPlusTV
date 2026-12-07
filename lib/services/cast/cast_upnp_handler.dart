import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/services/cast/cast_projection_uri.dart';
import 'package:PiliPlus/services/cast/cast_tcp_server.dart';
import 'package:PiliPlus/services/cast/cast_xml.dart';

const _soapNamespace = 'http://schemas.xmlsoap.org/soap/envelope/';
const _av = 'AVTransport';
const _rc = 'RenderingControl';
const _cm = 'ConnectionManager';
const _nc = 'NirvanaControl';
const _sinkProtocol = 'http-get:*:*:*';

String _serviceType(String service) => CastUpnpHandler.serviceTypes[service]!;

class CastUpnpHandler {
  static const Map<String, String> serviceTypes = {
    _av: 'urn:schemas-upnp-org:service:AVTransport:1',
    _rc: 'urn:schemas-upnp-org:service:RenderingControl:1',
    _cm: 'urn:schemas-upnp-org:service:ConnectionManager:1',
    _nc: 'urn:app-bilibili-com:service:NirvanaControl:3',
  };

  static String serviceId(String name) => name == _nc
      ? 'urn:app-bilibili-com:serviceId:NirvanaControl'
      : 'urn:upnp-org:serviceId:$name';

  CastUpnpHandler({
    required CastPlayer player,
    required this.uuid,
    required this.friendlyName,
    required this.modelName,
    required this.brandName,
    required this.manufacturer,
    required this.ottVersion,
    required this.buvid,
    required this.packageName,
    required this.appKey,
    required this.appSignature,
    required this.port,
    this.onAsyncError,
  }) : _player = player {
    _client
      ..connectionTimeout = const Duration(seconds: 3)
      ..findProxy = (_) => 'DIRECT';
    _events = player.events.listen((_) => _scheduleEvents());
    documents = Map.unmodifiable({
      for (final service in _actions.keys)
        '/$service/$uuid/scpd.xml': utf8.encode(_scpd(service)),
    });
  }

  final CastPlayer _player;
  final String uuid;
  final String friendlyName;
  final String modelName;
  final String brandName;
  final String manufacturer;
  final int ottVersion;
  final String buvid;
  final String packageName;
  final String appKey;
  final String appSignature;
  final int Function() port;
  final void Function(Object error, StackTrace stack)? onAsyncError;
  late final Map<String, List<int>> documents;
  final _client = HttpClient();
  late final StreamSubscription<CastPlayerEvent> _events;
  final _subscriptions = <String, _Subscription>{};
  final _pending = <Future<void>>{};
  final _closing = Completer<void>();
  String? _source;
  Timer? _eventTimer;
  bool _closed = false;
  String _uri = '';
  String _metadata = '';
  String _playerUrl = '';
  int _uriGeneration = 0;
  int? _pendingUriGeneration;

  Future<CastHttpResponse?> handle(CastHttpRequest request) async {
    String? service;
    for (final candidate in _actions.keys) {
      if (request.uri.path == '/$candidate/$uuid/control.xml' ||
          request.uri.path == '/$candidate/$uuid/event.xml') {
        service = candidate;
        break;
      }
    }
    if (service == null) return null;
    if (_closed) return const CastHttpResponse(statusCode: 503);
    if (request.uri.path.endsWith('/event.xml')) {
      return _handleEvent(request, service);
    }
    if (request.method != 'POST') {
      return const CastHttpResponse(
        statusCode: 405,
        headers: {'Allow': 'POST'},
      );
    }
    try {
      final actionHeader = request.headers['soapaction']?.replaceAll('"', '');
      final prefix = '${_serviceType(service)}#';
      if (actionHeader == null || !actionHeader.startsWith(prefix)) {
        throw const _Fault(401, 'Invalid Action');
      }
      final action = actionHeader.substring(prefix.length);
      final definition = _actions[service]![action];
      if (definition == null) throw const _Fault(401, 'Invalid Action');
      final root = parseCastXml(utf8.decode(request.body));
      final bodies = root.children.where(
        (e) => e.name == 'Body' && e.namespace == _soapNamespace,
      );
      if (root.name != 'Envelope' ||
          root.namespace != _soapNamespace ||
          bodies.length != 1 ||
          bodies.single.children.length != 1) {
        throw const _Fault(402, 'Invalid Args');
      }
      final call = bodies.single.children.single;
      if (call.name != action ||
          (call.namespace.isNotEmpty &&
              call.namespace != _serviceType(service))) {
        throw const _Fault(401, 'Invalid Action');
      }
      final args = <String, String>{
        for (final child in call.children) child.name: child.text,
      };
      for (final requiredArg in definition.inputs.keys) {
        if (!args.containsKey(requiredArg)) {
          if (requiredArg == 'Params' || requiredArg == 'CurrentURIMetaData') {
            args[requiredArg] = '';
          } else {
            throw const _Fault(402, 'Invalid Args');
          }
        }
      }
      if (args.containsKey('InstanceID') && args['InstanceID'] != '0') {
        throw const _Fault(718, 'Invalid InstanceID');
      }
      if (args.containsKey('Channel') && args['Channel'] != 'Master') {
        throw const _Fault(402, 'Invalid Args');
      }
      final result = await _invoke(service, action, args, request);
      return _xmlResponse(
        '<u:${action}Response xmlns:u="${_serviceType(service)}">'
        '${result.entries.map((e) => '<${e.key}>${castXmlEscape(e.value)}</${e.key}>').join()}'
        '</u:${action}Response>',
      );
    } on _Fault catch (error) {
      return _fault(error.code, error.message);
    } on FormatException {
      return _fault(402, 'Invalid Args');
    } on CastPlaybackCancelled {
      return _fault(701, 'Playback superseded');
    } on ArgumentError {
      return _fault(402, 'Invalid Args');
    } on UnsupportedError {
      return _fault(701, 'Transition not available');
    } catch (_) {
      return _fault(501, 'Action Failed');
    }
  }

  Future<Map<String, Object>> _invoke(
    String service,
    String action,
    Map<String, String> args,
    CastHttpRequest request,
  ) async {
    if (service == _nc) {
      switch (action) {
        case 'GetAppInfo':
          final info = await _player.handle('GetTvInfo', {});
          final mid = info?['tvMid'];
          if (mid is! num) throw const _Fault(501, 'Account state unavailable');
          return {
            'PackageName': packageName,
            'AppKey': appKey,
            'Signature': appSignature,
            'CurrentSignedIn': mid > 0 ? '1' : '0',
          };
        case 'GetAccountInfo':
          final info = await _player.handle('GetTvInfo', {});
          final vip = info?['tvVipInfo'];
          if (vip is! int) throw const _Fault(501, 'Account state unavailable');
          return {'VipInfo': vip};
        case 'GetPlayInfo':
          return {'Content': jsonEncode(_legacyPlayInfo(await _info()))};
        case 'AppendDanmaku':
          final size = int.tryParse(args['Size']!);
          final type = int.tryParse(args['Type']!);
          final color = int.tryParse(args['Color']!);
          if (size == null || type == null || color == null) {
            throw const _Fault(402, 'Invalid Args');
          }
          await _player.handle('SendDanmaku', {
            'content': args['Content']!,
            'size': size,
            'type': type,
            'color': color,
            'mRemoteDmId': args['DanmakuId']!,
            'action': args['Action']!,
          });
          return {};
        case 'SetDanmakuSwitch':
          final open = switch (args['DesiredSwitch']!.toLowerCase()) {
            '1' || 'true' || 'yes' => true,
            '0' || 'false' || 'no' => false,
            _ => throw const _Fault(402, 'Invalid Args'),
          };
          await _player.handle('SwitchDanmaku', {'open': open});
          return {};
        case 'SwitchQuality':
          final quality = int.tryParse(args['Qn']!);
          if (quality == null || quality <= 0) {
            throw const _Fault(402, 'Invalid Args');
          }
          await _player.handle('SwitchQn', {'qn': quality});
          _scheduleEvents();
          return {};
      }
    }
    if (service == _rc) {
      if (action == 'GetVolume') {
        final value = await _player.handle('GetVolume', {});
        final volume = value?['volume'];
        if (volume is! num) throw const _Fault(501, 'Volume unavailable');
        return {'CurrentVolume': volume.round()};
      }
      final volume = int.tryParse(args['DesiredVolume']!);
      if (volume == null || volume < 0 || volume > 100) {
        throw const _Fault(402, 'Invalid Args');
      }
      await _player.handle('SetVolume', {'volume': volume});
      _scheduleEvents();
      return {};
    }
    if (service == _cm) {
      if (action == 'GetProtocolInfo') {
        return {'Source': '', 'Sink': _sinkProtocol};
      }
      final info = await _info();
      final present = _hasMedia(info);
      if (action == 'GetCurrentConnectionIDs') {
        return {'ConnectionIDs': present ? '0' : ''};
      }
      if (args['ConnectionID'] != '0' || !present) {
        throw const _Fault(706, 'Invalid connection reference');
      }
      return {
        'RcsID': 0,
        'AVTransportID': 0,
        'ProtocolInfo': _sinkProtocol,
        'PeerConnectionManager': '',
        'PeerConnectionID': -1,
        'Direction': 'Input',
        'Status': info['playState'] == 8 ? 'Unknown' : 'OK',
      };
    }
    switch (action) {
      case 'SetAVTransportURI':
        final value = args['CurrentURI']!;
        if (value.isEmpty) throw const _Fault(402, 'Invalid Args');
        final metadata = args['CurrentURIMetaData']!;
        CastXmlElement? didl;
        if (metadata.isNotEmpty) {
          // Malformed DIDL-Lite from third-party senders must not block playback.
          try {
            didl = parseCastXml(metadata);
          } on FormatException {
            didl = null;
          }
        }
        final title = didl?.descendants('title').firstOrNull?.text ?? '';
        final projection = CastProjectionUri.parse(
          value,
          longDescription: didl
              ?.descendants('longDescription')
              .firstOrNull
              ?.text,
        );
        final content = projection.content;
        final link = content?['nvaLink'] ?? content?['nl'];
        Uri? callback;
        String code = '';
        if (link != null) {
          if (link is! Map) throw const _Fault(402, 'Invalid Args');
          final address = link['callbackUrl'] ?? link['cb'];
          final suppliedCode = link['code'] ?? link['cd'];
          if (suppliedCode != null && suppliedCode is! String) {
            throw const _Fault(402, 'Invalid Args');
          }
          code = suppliedCode as String? ?? '';
          if (address != null && address != '') {
            if (address is! String) throw const _Fault(402, 'Invalid Args');
            callback = castPeerCallback(address, request.remoteAddress);
            if (callback == null) {
              throw const _Fault(402, 'Unsafe callback URL');
            }
          }
        }
        final contentType = content?['contentType'] ?? content?['ct'];
        final identifiers =
            content != null &&
            ([
                  'aid',
                  'cid',
                  'epId',
                  'eid',
                  'seasonId',
                  'sid',
                  'bvid',
                  'bd',
                  'roomId',
                ].any(
                  (key) =>
                      content[key] != null &&
                      content[key] != 0 &&
                      content[key] != '',
                ) ||
                contentType == 3 ||
                contentType == 4);
        if (!identifiers) {
          final media = Uri.tryParse(projection.url);
          if (media == null ||
              !['http', 'https'].contains(media.scheme) ||
              media.host.isEmpty) {
            throw const _Fault(714, 'Illegal MIME-type');
          }
        }
        final generation = ++_uriGeneration;
        _pendingUriGeneration = generation;
        _source = null;
        _uri = value;
        _metadata = metadata;
        _playerUrl = identifiers ? '' : projection.url;
        // Official SetAVTransportURI accepts the launch immediately so the phone
        // can receive link_reply without waiting on upstream media resolution.
        _track(
          _launchPlayback(
            generation,
            identifiers ? 'Play' : 'PlayUrl',
            identifiers
                ? {if (title.isNotEmpty) 'title': title, ...content}
                : {...?content, 'url': projection.url, 'title': title},
          ),
        );
        if (callback != null) {
          final host = request.localAddress.type == InternetAddressType.IPv6
              ? '[${request.localAddress.address}]'
              : request.localAddress.address;
          final reply = encodeCastLinkReply({
            'brandName': brandName,
            'buvid': buvid,
            'code': code,
            'friendlyName': friendlyName,
            'from': 'unknown',
            'manufacturer': manufacturer,
            'modelName': modelName,
            'nvaLinkAddress': '$host:${port()}',
            'ottVersion': ottVersion,
          });
          final query = callback.query.isEmpty
              ? 'link_reply=$reply'
              : '${callback.query}&link_reply=$reply';
          _track(_send(callback.replace(query: query), 'GET'));
        }
      case 'Play':
        final speed = double.tryParse(args['Speed']!);
        if (speed == null || !speed.isFinite || speed <= 0) {
          throw const _Fault(717, 'Play speed not supported');
        }
        await _player.handle('SwitchSpeed', {'speed': speed});
        await _player.handle('Resume', {});
      case 'Pause':
        await _player.handle('Pause', {});
      case 'Stop':
        await _player.handle('Stop', {});
      case 'Seek':
        if (!['REL_TIME', 'ABS_TIME'].contains(args['Unit'])) {
          throw const _Fault(710, 'Seek mode not supported');
        }
        final match = RegExp(
          r'^(\d+):([0-5]\d):([0-5]\d)(?:\.\d+)?$',
        ).firstMatch(args['Target']!);
        if (match == null) throw const _Fault(711, 'Illegal seek target');
        final seconds =
            int.parse(match[1]!) * 3600 +
            int.parse(match[2]!) * 60 +
            int.parse(match[3]!);
        await _player.handle('Seek', {'seekTs': seconds});
      default:
        return _query(action, await _info());
    }
    _scheduleEvents();
    return {};
  }

  Map<String, Object> _legacyPlayInfo(Map<String, dynamic> info) {
    final item = info['playItem'] as Map?;
    final danmaku = info['danmakuState'] as Map?;
    final quality = info['qn'] as Map?;
    return {
      for (final key in ['aid', 'cid', 'epId', 'seasonId', 'roomId'])
        key: '${item?[key] ?? ''}',
      'duration': info['duration'] as int,
      'position': (info['position'] as int) ~/ 1000,
      'playerStatus': info['playState'] as int,
      'danmakuStatus': danmaku?['open'] == true ? 1 : 0,
      'lastEp': false,
      if (quality != null)
        'qn': {
          'currentQn': {'quality': quality['curQn']},
          'userDesireQn': quality['userDesireQn'],
          'supportQnList': [
            for (final option in quality['supportQnList'] as List)
              {
                'quality': option['quality'],
                'description': option['description'],
                'displayDesc': option['displayDesc'],
                'superscript': option['superscript'],
                'need_login': option['needLogin'],
                'need_vip': option['needVip'],
              },
          ],
        },
    };
  }

  Future<void> _launchPlayback(
    int generation,
    String command,
    Map<String, dynamic> body,
  ) async {
    try {
      await Future.any<Map<String, dynamic>?>([
        _player.handle(command, body),
        _closing.future.then((_) => null),
      ]);
      if (_closed || generation != _uriGeneration) return;
      final info = await Future.any<Map<String, dynamic>?>([
        _player.handle('GetPlayInfo', {}),
        _closing.future.then((_) => null),
      ]);
      if (_closed || generation != _uriGeneration) return;
      if (info != null) _source = _identity(info);
    } on CastPlaybackCancelled {
      if (generation == _uriGeneration) {
        _uri = '';
        _metadata = '';
        _playerUrl = '';
        _source = null;
      }
    } catch (error, stack) {
      if (!_closed && generation == _uriGeneration) {
        onAsyncError?.call(error, stack);
      }
    } finally {
      if (generation == _pendingUriGeneration) _pendingUriGeneration = null;
      if (!_closed && generation == _uriGeneration) _scheduleEvents();
    }
  }

  Future<Map<String, dynamic>> _info() async {
    final info = await _player.handle('GetPlayInfo', {});
    if (info == null || info['playState'] is! num) {
      throw const _Fault(501, 'Player state unavailable');
    }
    if (_pendingUriGeneration != null) return info;
    final identity = _identity(info);
    if (_source != null && _source != identity) {
      _uri = info['url'] is String ? info['url'] as String : '';
      _metadata = '';
      _playerUrl = _uri;
    } else if (info['url'] case final String url when url != _playerUrl) {
      _uri = url;
      _metadata = '';
      _playerUrl = url;
    }
    _source = identity;
    return info;
  }

  String _identity(Map<String, dynamic> info) =>
      jsonEncode([info['url'], info['playItem'], info['title']]);

  // Official UPnP exposes completed media as absent, even if replay is retained.
  bool _hasMedia(Map<String, dynamic> info) =>
      _state(info) != 'NO_MEDIA_PRESENT' &&
      (_uri.isNotEmpty || info['playItem'] is Map);

  String _state(Map<String, dynamic> info) => switch (info['playState']) {
    4 => 'PLAYING',
    5 => 'PAUSED_PLAYBACK',
    2 || 3 => 'TRANSITIONING',
    7 || 8 => 'STOPPED',
    _ => 'NO_MEDIA_PRESENT',
  };

  String _speed(Map<String, dynamic> info) {
    final speed = info['speedInfo'];
    return speed is Map && speed['currSpeed'] is num
        ? '${speed['currSpeed']}'
        : '1';
  }

  String _transportActions(Map<String, dynamic> info) =>
      switch (info['playState']) {
        4 => 'Pause,Stop,Seek',
        5 => 'Play,Stop,Seek',
        2 || 3 => 'Stop',
        7 => _hasMedia(info) ? 'Play,Stop,Seek' : '',
        _ => '',
      };

  Map<String, Object> _query(String action, Map<String, dynamic> info) {
    final present = _hasMedia(info);
    final duration = _timestamp(present ? info['duration'] : 0);
    final position = _timestamp(present ? info['position'] : 0);
    return switch (action) {
      'GetTransportInfo' => {
        'CurrentTransportState': _state(info),
        'CurrentTransportStatus': info['playState'] == 8
            ? 'ERROR_OCCURRED'
            : 'OK',
        'CurrentSpeed': _speed(info),
      },
      'GetPositionInfo' => {
        'Track': present ? 1 : 0,
        'TrackDuration': duration,
        'TrackMetaData': present ? _metadata : '',
        'TrackURI': present ? _uri : '',
        'RelTime': position,
        'AbsTime': position,
        'RelCount': 2147483647,
        'AbsCount': 2147483647,
      },
      'GetMediaInfo' => {
        'NrTracks': present ? 1 : 0,
        'MediaDuration': duration,
        'CurrentURI': present ? _uri : '',
        'CurrentURIMetaData': present ? _metadata : '',
        'NextURI': '',
        'NextURIMetaData': '',
        'PlayMedium': present ? 'NETWORK' : 'NONE',
        'RecordMedium': 'NOT_IMPLEMENTED',
        'WriteStatus': 'NOT_IMPLEMENTED',
      },
      'GetCurrentTransportActions' => {'Actions': _transportActions(info)},
      'GetTransportSettings' => {
        'PlayMode': 'NORMAL',
        'RecQualityMode': 'NOT_IMPLEMENTED',
      },
      _ => throw const _Fault(401, 'Invalid Action'),
    };
  }

  Future<CastHttpResponse> _handleEvent(
    CastHttpRequest request,
    String service,
  ) async {
    if (service == _nc) {
      return const CastHttpResponse(statusCode: 412);
    }
    final headers = request.headers;
    final sid = headers['sid'];
    if (request.method == 'UNSUBSCRIBE') {
      final subscription = _subscriptions[sid];
      if (headers.containsKey('callback') || headers.containsKey('nt')) {
        return const CastHttpResponse(statusCode: 400);
      }
      if (subscription == null ||
          subscription.service != service ||
          subscription.peer != request.remoteAddress) {
        return const CastHttpResponse(statusCode: 412);
      }
      _removeSubscription(subscription.sid);
      return const CastHttpResponse();
    }
    if (request.method != 'SUBSCRIBE') {
      return const CastHttpResponse(
        statusCode: 405,
        headers: {'Allow': 'SUBSCRIBE, UNSUBSCRIBE'},
      );
    }
    final timeout = headers['timeout'] ?? 'Second-1800';
    final timeoutMatch = RegExp(
      r'^Second-(\d+)$',
      caseSensitive: false,
    ).firstMatch(timeout);
    final seconds = timeout.toLowerCase() == 'second-infinite'
        ? 1800
        : int.tryParse(timeoutMatch?[1] ?? '');
    if (seconds == null || seconds <= 0) {
      return const CastHttpResponse(statusCode: 400);
    }
    final lifetime = seconds.clamp(1, 1800);
    _Subscription subscription;
    if (sid != null) {
      final existing = _subscriptions[sid];
      if (headers.containsKey('callback') || headers.containsKey('nt')) {
        return const CastHttpResponse(statusCode: 400);
      }
      if (existing == null ||
          existing.service != service ||
          existing.peer != request.remoteAddress) {
        return const CastHttpResponse(statusCode: 412);
      }
      subscription = existing;
    } else {
      if (headers['nt'] != 'upnp:event') {
        return const CastHttpResponse(statusCode: 412);
      }
      final match = RegExp(
        r'^<([^<>]+)>$',
      ).firstMatch(headers['callback'] ?? '');
      final callback = match == null
          ? null
          : castPeerCallback(match[1]!, request.remoteAddress);
      if (callback == null) return const CastHttpResponse(statusCode: 412);
      if (_subscriptions.length >= 32) {
        return const CastHttpResponse(statusCode: 503);
      }
      String initial;
      try {
        initial = await _eventBody(service);
      } catch (_) {
        return const CastHttpResponse(statusCode: 503);
      }
      if (_closed || _subscriptions.length >= 32) {
        return const CastHttpResponse(statusCode: 503);
      }
      final random = Random.secure();
      final id = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      subscription = _Subscription(
        'uuid:${id.substring(0, 8)}-${id.substring(8, 12)}-${id.substring(12, 16)}-${id.substring(16, 20)}-${id.substring(20)}',
        service,
        callback,
        request.remoteAddress,
      );
      _subscriptions[subscription.sid] = subscription;
      Timer.run(() {
        if (!_closed && _subscriptions[subscription.sid] == subscription) {
          _notify(subscription, initial);
        }
      });
    }
    subscription.expiry?.cancel();
    subscription.expiry = Timer(
      Duration(seconds: lifetime),
      () => _removeSubscription(subscription.sid),
    );
    return CastHttpResponse(
      headers: {'SID': subscription.sid, 'TIMEOUT': 'Second-$lifetime'},
    );
  }

  void _scheduleEvents() {
    if (_closed || _subscriptions.isEmpty || _eventTimer != null) return;
    _eventTimer = Timer(const Duration(milliseconds: 100), () {
      _eventTimer = null;
      _track(_publishEvents());
    });
  }

  Future<void> _publishEvents() async {
    for (final service in _subscriptions.values.map((s) => s.service).toSet()) {
      String body;
      try {
        body = await _eventBody(service);
      } catch (_) {
        continue;
      }
      if (_closed) return;
      for (final subscription in _subscriptions.values
          .where((s) => s.service == service)
          .toList()) {
        _notify(subscription, body);
      }
    }
  }

  Future<String> _eventBody(String service) async {
    String properties;
    if (service == _cm) {
      final info = await _info();
      properties =
          '<e:property><SourceProtocolInfo></SourceProtocolInfo></e:property>'
          '<e:property><SinkProtocolInfo>$_sinkProtocol</SinkProtocolInfo></e:property>'
          '<e:property><CurrentConnectionIDs>${_hasMedia(info) ? '0' : ''}</CurrentConnectionIDs></e:property>';
    } else {
      String variables;
      if (service == _rc) {
        final value = await _player.handle('GetVolume', {});
        if (value?['volume'] is! num) {
          throw const _Fault(501, 'Volume unavailable');
        }
        variables =
            '<Volume channel="Master" val="${(value!['volume'] as num).round()}"/>';
      } else {
        final info = await _info();
        final present = _hasMedia(info);
        final duration = _timestamp(present ? info['duration'] : 0);
        final values = <String, Object>{
          'TransportState': _state(info),
          'TransportStatus': info['playState'] == 8 ? 'ERROR_OCCURRED' : 'OK',
          'TransportPlaySpeed': _speed(info),
          'NumberOfTracks': present ? 1 : 0,
          'CurrentTrack': present ? 1 : 0,
          'CurrentTrackDuration': duration,
          'CurrentMediaDuration': duration,
          'AVTransportURI': present ? _uri : '',
          'AVTransportURIMetaData': present ? _metadata : '',
          'CurrentTrackURI': present ? _uri : '',
          'CurrentTrackMetaData': present ? _metadata : '',
          'CurrentTransportActions': _transportActions(info),
        };
        variables = values.entries
            .map((e) => '<${e.key} val="${castXmlEscape(e.value)}"/>')
            .join();
      }
      final change =
          '<Event xmlns="urn:schemas-upnp-org:metadata-1-0/${service == _av ? 'AVT' : 'RCS'}/"><InstanceID val="0">$variables</InstanceID></Event>';
      properties =
          '<e:property><LastChange>${castXmlEscape(change)}</LastChange></e:property>';
    }
    return '<?xml version="1.0"?><e:propertyset xmlns:e="urn:schemas-upnp-org:event-1-0">$properties</e:propertyset>';
  }

  void _notify(_Subscription subscription, String body) {
    if (body == subscription.lastBody) return;
    subscription
      ..lastBody = body
      ..nextBody = body;
    if (subscription.sending) return;
    subscription.sending = true;
    _track(_drainNotifications(subscription));
  }

  Future<void> _drainNotifications(_Subscription subscription) async {
    try {
      while (!_closed &&
          _subscriptions[subscription.sid] == subscription &&
          subscription.nextBody != null) {
        final body = subscription.nextBody!;
        subscription.nextBody = null;
        final ok = await _send(
          subscription.callback,
          'NOTIFY',
          body: body,
          headers: {
            'NT': 'upnp:event',
            'NTS': 'upnp:propchange',
            'SID': subscription.sid,
            'SEQ': '${subscription.sequence}',
            'Content-Type': 'text/xml; charset="utf-8"',
          },
        );
        if (!ok) {
          _removeSubscription(subscription.sid);
          return;
        }
        subscription.sequence++;
      }
    } finally {
      subscription.sending = false;
    }
  }

  Future<bool> _send(
    Uri uri,
    String method, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    if (_closed) return false;
    HttpClientRequest? request;
    try {
      return await (() async {
        request = await _client.openUrl(method, uri);
        if (_closed) {
          request!.abort();
          return false;
        }
        request!.followRedirects = false;
        headers.forEach((name, value) => request!.headers.set(name, value));
        if (body != null) request!.add(utf8.encode(body));
        final response = await request!.close();
        final success = response.statusCode >= 200 && response.statusCode < 300;
        await response.listen((_) {}).cancel();
        return success;
      })().timeout(const Duration(seconds: 3));
    } catch (_) {
      request?.abort();
      return false;
    }
  }

  void _track(Future<dynamic> operation) {
    late final Future<void> tracked;
    tracked = operation
        .then<void>((_) {})
        .whenComplete(() => _pending.remove(tracked));
    _pending.add(tracked);
  }

  void _removeSubscription(String sid) {
    final subscription = _subscriptions.remove(sid);
    if (subscription == null) return;
    subscription.expiry?.cancel();
    subscription.nextBody = null;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _uriGeneration++;
    _pendingUriGeneration = null;
    _closing.complete();
    _eventTimer?.cancel();
    for (final sid in _subscriptions.keys.toList()) {
      _removeSubscription(sid);
    }
    _client.close(force: true);
    await _events.cancel();
    await Future.wait(_pending.toList());
  }
}

String _timestamp(dynamic milliseconds) {
  final seconds = milliseconds is num ? max(0, milliseconds ~/ 1000) : 0;
  return '${(seconds ~/ 3600).toString().padLeft(2, '0')}:'
      '${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';
}

CastHttpResponse _xmlResponse(
  String body, {
  int statusCode = 200,
}) => CastHttpResponse(
  statusCode: statusCode,
  headers: const {'Content-Type': 'text/xml; charset="utf-8"', 'EXT': ''},
  body: utf8.encode(
    '<?xml version="1.0"?><s:Envelope xmlns:s="$_soapNamespace" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>$body</s:Body></s:Envelope>',
  ),
);

CastHttpResponse _fault(int code, String message) => _xmlResponse(
  '<s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring>'
  '<detail><UPnPError xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>$code</errorCode>'
  '<errorDescription>${castXmlEscape(message)}</errorDescription></UPnPError></detail></s:Fault>',
  statusCode: 500,
);

class _Fault implements Exception {
  const _Fault(this.code, this.message);
  final int code;
  final String message;
}

class _Subscription {
  _Subscription(this.sid, this.service, this.callback, this.peer);
  final String sid;
  final String service;
  final Uri callback;
  final InternetAddress peer;
  Timer? expiry;
  int sequence = 0;
  String? lastBody;
  String? nextBody;
  bool sending = false;
}

class _Action {
  const _Action(this.inputs, [this.outputs = const {}]);
  final Map<String, String> inputs;
  final Map<String, String> outputs;
}

const _instance = {'InstanceID': 'A_ARG_TYPE_InstanceID'};
const _channel = {
  'InstanceID': 'A_ARG_TYPE_InstanceID',
  'Channel': 'A_ARG_TYPE_Channel',
};

const _actions = <String, Map<String, _Action>>{
  _nc: {
    'GetAppInfo': _Action({}, {
      'PackageName': 'A_ARG_TYPE_UnlimitedString',
      'AppKey': 'A_ARG_TYPE_UnlimitedString',
      'Signature': 'A_ARG_TYPE_UnlimitedString',
      'CurrentSignedIn': 'SignedIn',
    }),
    'GetAccountInfo': _Action({}, {
      'VipInfo': 'A_ARG_TYPE_UnlimitedInt',
    }),
    'GetPlayInfo': _Action(
      {'Params': 'A_ARG_TYPE_UnlimitedString'},
      {'Content': 'A_ARG_TYPE_UnlimitedString'},
    ),
    'SwitchQuality': _Action({'Qn': 'A_ARG_TYPE_UnlimitedInt'}),
    'SetDanmakuSwitch': _Action({'DesiredSwitch': 'DanmakuSwitch'}),
    'AppendDanmaku': _Action({
      'Content': 'A_ARG_TYPE_UnlimitedString',
      'Size': 'A_ARG_TYPE_UnlimitedInt',
      'Type': 'A_ARG_TYPE_UnlimitedInt',
      'Color': 'A_ARG_TYPE_UnlimitedInt',
      'DanmakuId': 'A_ARG_TYPE_UnlimitedString',
      'Action': 'A_ARG_TYPE_UnlimitedString',
    }),
  },
  _av: {
    'SetAVTransportURI': _Action({
      ..._instance,
      'CurrentURI': 'AVTransportURI',
      'CurrentURIMetaData': 'AVTransportURIMetaData',
    }),
    'Play': _Action({..._instance, 'Speed': 'TransportPlaySpeed'}),
    'Pause': _Action(_instance),
    'Stop': _Action(_instance),
    'Seek': _Action({
      ..._instance,
      'Unit': 'A_ARG_TYPE_SeekMode',
      'Target': 'A_ARG_TYPE_SeekTarget',
    }),
    'GetTransportInfo': _Action(_instance, {
      'CurrentTransportState': 'TransportState',
      'CurrentTransportStatus': 'TransportStatus',
      'CurrentSpeed': 'TransportPlaySpeed',
    }),
    'GetPositionInfo': _Action(_instance, {
      'Track': 'CurrentTrack',
      'TrackDuration': 'CurrentTrackDuration',
      'TrackMetaData': 'CurrentTrackMetaData',
      'TrackURI': 'CurrentTrackURI',
      'RelTime': 'RelativeTimePosition',
      'AbsTime': 'AbsoluteTimePosition',
      'RelCount': 'RelativeCounterPosition',
      'AbsCount': 'AbsoluteCounterPosition',
    }),
    'GetMediaInfo': _Action(_instance, {
      'NrTracks': 'NumberOfTracks',
      'MediaDuration': 'CurrentMediaDuration',
      'CurrentURI': 'AVTransportURI',
      'CurrentURIMetaData': 'AVTransportURIMetaData',
      'NextURI': 'NextAVTransportURI',
      'NextURIMetaData': 'NextAVTransportURIMetaData',
      'PlayMedium': 'PlaybackStorageMedium',
      'RecordMedium': 'RecordStorageMedium',
      'WriteStatus': 'RecordMediumWriteStatus',
    }),
    'GetCurrentTransportActions': _Action(_instance, {
      'Actions': 'CurrentTransportActions',
    }),
    'GetTransportSettings': _Action(_instance, {
      'PlayMode': 'CurrentPlayMode',
      'RecQualityMode': 'CurrentRecordQualityMode',
    }),
  },
  _rc: {
    'GetVolume': _Action(_channel, {'CurrentVolume': 'Volume'}),
    'SetVolume': _Action({..._channel, 'DesiredVolume': 'Volume'}),
  },
  _cm: {
    'GetProtocolInfo': _Action({}, {
      'Source': 'SourceProtocolInfo',
      'Sink': 'SinkProtocolInfo',
    }),
    'GetCurrentConnectionIDs': _Action({}, {
      'ConnectionIDs': 'CurrentConnectionIDs',
    }),
    'GetCurrentConnectionInfo': _Action(
      {'ConnectionID': 'A_ARG_TYPE_ConnectionID'},
      {
        'RcsID': 'A_ARG_TYPE_RcsID',
        'AVTransportID': 'A_ARG_TYPE_AVTransportID',
        'ProtocolInfo': 'A_ARG_TYPE_ProtocolInfo',
        'PeerConnectionManager': 'A_ARG_TYPE_ConnectionManager',
        'PeerConnectionID': 'A_ARG_TYPE_ConnectionID',
        'Direction': 'A_ARG_TYPE_Direction',
        'Status': 'A_ARG_TYPE_ConnectionStatus',
      },
    ),
  },
};

String _scpd(String service) {
  final actions = _actions[service]!;
  final variables = <String>{
    for (final action in actions.values) ...[
      ...action.inputs.values,
      ...action.outputs.values,
    ],
    if (service == _av || service == _rc) 'LastChange',
  };
  const types = {
    'A_ARG_TYPE_UnlimitedInt': 'i4',
    'SignedIn': 'boolean',
    'DanmakuSwitch': 'boolean',
    'A_ARG_TYPE_InstanceID': 'ui4',
    'CurrentTrack': 'ui4',
    'NumberOfTracks': 'ui4',
    'RelativeCounterPosition': 'i4',
    'AbsoluteCounterPosition': 'i4',
    'Volume': 'ui2',
    'A_ARG_TYPE_ConnectionID': 'i4',
    'A_ARG_TYPE_RcsID': 'i4',
    'A_ARG_TYPE_AVTransportID': 'i4',
  };
  final buffer = StringBuffer(
    '<?xml version="1.0"?><scpd xmlns="urn:schemas-upnp-org:service-1-0">'
    '<specVersion><major>1</major><minor>0</minor></specVersion><actionList>',
  );
  for (final entry in actions.entries) {
    buffer.write('<action><name>${entry.key}</name><argumentList>');
    for (final direction in ['in', 'out']) {
      final map = direction == 'in' ? entry.value.inputs : entry.value.outputs;
      for (final arg in map.entries) {
        buffer.write(
          '<argument><name>${arg.key}</name><direction>$direction</direction>'
          '<relatedStateVariable>${arg.value}</relatedStateVariable></argument>',
        );
      }
    }
    buffer.write('</argumentList></action>');
  }
  buffer.write('</actionList><serviceStateTable>');
  for (final name in variables) {
    final evented =
        name == 'LastChange' ||
        (service == _cm &&
            const [
              'SourceProtocolInfo',
              'SinkProtocolInfo',
              'CurrentConnectionIDs',
            ].contains(name));
    buffer.write(
      '<stateVariable sendEvents="${evented ? 'yes' : 'no'}">'
      '<name>$name</name><dataType>${types[name] ?? 'string'}</dataType>'
      '</stateVariable>',
    );
  }
  buffer.write('</serviceStateTable></scpd>');
  return buffer.toString();
}
