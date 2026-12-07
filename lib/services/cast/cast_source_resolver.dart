import 'dart:convert';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:dio/dio.dart';

/// Deliberately does not use Request(), its cookies, interceptors or account.
/// The phone access key is sent only as mobile_access_key to the TV resolver.
class AppCastSourceResolver implements CastSourceResolver {
  AppCastSourceResolver({
    Dio? client,
    this._preferredCodecs,
    this._liveStream,
  }) : _client =
           client ??
           Dio(
             BaseOptions(
               baseUrl: 'https://api.bilibili.com',
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
               followRedirects: false,
               headers: {'user-agent': BrowserUa.pc},
             ),
           );

  final Dio _client;
  final List<VideoDecodeFormatType> Function()? _preferredCodecs;
  final List? Function()? _liveStream;
  final _cancel = CancelToken();
  bool _disposed = false;

  static const _mediaHeaders = {
    'user-agent': BrowserUa.pc,
    'referer': 'https://www.bilibili.com/',
  };

  @override
  Future<CastMediaSource> resolve(
    CastMediaRequest request, {
    int? quality,
  }) async {
    if (_disposed) throw StateError('Cast resolver disposed');
    if (request.url case final url? when url.isNotEmpty) {
      validateCastUrl(url);
      return CastMediaSource(url: url);
    }
    final liveStream = request.isLive ? _liveStream?.call() : null;
    final preferredCodecs = request.isLive
        ? const <VideoDecodeFormatType>[]
        : _preferredCodecs?.call() ?? const <VideoDecodeFormatType>[];
    final params = parameters(
      request,
      quality: quality,
      liveStream: liveStream,
    );
    final titleFuture = quality == null && request.title.isEmpty
        ? _resolveTitle(request)
        : null;
    AppSign.appSign(
      params,
      appkey: Constants.appKey,
      appsec: Constants.appSec,
    );
    late Response<Map<String, dynamic>> response;
    try {
      response = await _client.get<Map<String, dynamic>>(
        'https://api.bilibili.com/x/tv/playurl',
        queryParameters: params,
        cancelToken: _cancel,
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      throw StateError(
        'Cast source request failed (${error.type.name}'
        '${status == null ? '' : ' HTTP $status'})',
      );
    }
    if (_disposed) throw StateError('Cast resolver disposed');
    final body = response.data!;
    final code = castNumber(body['code'], 'resolver code').toInt();
    if (code != 0) {
      throw CastPlaybackFailure(code);
    }
    final title = titleFuture == null ? '' : await titleFuture;
    if (_disposed) throw StateError('Cast resolver disposed');
    return decodeSource(
      body['data'] as Map<String, dynamic>,
      live: request.isLive,
      quality: quality ?? request.desiredQuality,
      title: title,
      preferredCodecs: preferredCodecs,
      liveStream: liveStream,
    );
  }

  Future<String> _resolveTitle(CastMediaRequest request) async {
    try {
      final type = request.contentType;
      if (type == 0 || type == 4) {
        var aid = request.integer('aid');
        final bvid = request.fields['bvid'] as String?;
        if (aid <= 0 && bvid != null && IdUtils.bvRegexExact.hasMatch(bvid)) {
          aid = IdUtils.bv2av(bvid);
        }
        if (aid <= 0) return '';
        final res = await _client.get<Map<String, dynamic>>(
          'https://api.bilibili.com/x/web-interface/view',
          queryParameters: {'aid': aid},
          options: Options(receiveTimeout: const Duration(seconds: 5)),
          cancelToken: _cancel,
        );
        final data = res.data?['data'];
        return data is Map ? (data['title'] as String? ?? '') : '';
      }
      if (type == 1 || type == 2) {
        final epId = request.integer('epId');
        final seasonId = request.integer('seasonId');
        if (epId <= 0 && seasonId <= 0) return '';
        final url = type == 1
            ? 'https://api.bilibili.com/pgc/view/web/season'
            : 'https://api.bilibili.com/pugv/view/web/season';
        final res = await _client.get<Map<String, dynamic>>(
          url,
          queryParameters: {
            if (epId > 0) 'ep_id': epId,
            if (seasonId > 0) 'season_id': seasonId,
          },
          options: Options(receiveTimeout: const Duration(seconds: 5)),
          cancelToken: _cancel,
        );
        final root = res.data?[type == 1 ? 'result' : 'data'];
        if (root is! Map) return '';
        if (epId > 0 && root['episodes'] is List) {
          for (final item in root['episodes'] as List) {
            if (item is Map && (item['id'] == epId || item['ep_id'] == epId)) {
              for (final key in [
                'share_copy',
                'show_title',
                'long_title',
                'title',
              ]) {
                final text = item[key];
                if (text is String && text.isNotEmpty) return text;
              }
            }
          }
        }
        return (root['season_title'] as String?) ??
            (root['title'] as String?) ??
            '';
      }
      if (type == 3) {
        final roomId = request.integer('roomId', request.integer('cid'));
        if (roomId <= 0) return '';
        final res = await _client.get<Map<String, dynamic>>(
          'https://api.live.bilibili.com/xlive/web-room/v1/index/getH5InfoByRoom',
          queryParameters: {'room_id': roomId},
          options: Options(receiveTimeout: const Duration(seconds: 5)),
          cancelToken: _cancel,
        );
        final data = res.data?['data'];
        final roomInfo = data is Map ? data['room_info'] : null;
        return roomInfo is Map ? (roomInfo['title'] as String? ?? '') : '';
      }
    } catch (_) {
      // Title lookup is best-effort and must never fail playback.
    }
    return '';
  }

  static Map<String, dynamic> parameters(
    CastMediaRequest request, {
    int? quality,
    List? liveStream,
  }) {
    final type = request.contentType;
    if (![0, 1, 2, 3, 4].contains(type)) {
      throw UnsupportedError('Play requires a supported contentType or URL');
    }
    var aid = request.integer('aid');
    if (aid <= 0) {
      if (request.fields['bvid'] case final String bvid) {
        if (!IdUtils.bvRegexExact.hasMatch(bvid)) {
          throw const FormatException('Invalid bvid');
        }
        aid = IdUtils.bv2av(bvid);
      }
    }
    final cid = request.isLive
        ? request.integer('roomId', request.integer('cid'))
        : request.integer('cid');
    final objectId = switch (type) {
      1 || 2 => request.integer('epId'),
      3 => cid,
      _ => aid,
    };
    if (objectId <= 0 || (cid <= 0 && (type == 0 || type == 4))) {
      throw const FormatException('Missing playable identifiers');
    }
    final qn = quality ?? request.desiredQuality;
    return {
      'actionKey': 'appkey',
      'mobi_app': 'android_tv_yst',
      'platform': 'android',
      'build': 108900,
      'object_id': objectId,
      if (cid > 0) 'cid': cid,
      if (aid > 0) 'ogv_aid': aid,
      if (request.integer('seasonId') > 0)
        'season_id': request.integer('seasonId'),
      'playurl_type': type == 4 ? 1 : type + 1,
      'qn': qn > 0 ? qn : (request.isLive ? 10000 : 80),
      'fnval': 4048,
      'fnver': 0,
      'fourk': 1,
      'is_proj': 1,
      'from_outside': 1,
      'device_type': 1,
      'protocol': 0,
      if (request.accessKey?.isNotEmpty == true)
        'mobile_access_key': request.accessKey,
      if (request.isLive) ...{
        'is_dolby': '0',
        'is_h265': switch (liveStream) {
          [_, _, 'avc'] => '0',
          _ => '1',
        },
        'live_formats': switch (_liveFormats(liveStream).first) {
          'fmp4' => '0,2',
          'ts' => '0,1',
          _ => '0',
        },
        'live_drm_types': '0',
      },
    };
  }

  static CastMediaSource decodeSource(
    Map<String, dynamic> data, {
    required bool live,
    required int quality,
    String title = '',
    List<VideoDecodeFormatType> preferredCodecs = const [],
    List? liveStream,
  }) {
    final qualities = [
      for (final format in (data['support_formats'] as List? ?? const []))
        _decodeQuality(format as Map),
    ];
    if (live) {
      if ((data['playurl_status'] ?? 0) != 0) {
        throw StateError('Live stream is offline');
      }
      final streams = data['live_stream_v2'] ?? data['live_stream'];
      if (streams is Map) {
        for (final format in _liveFormats(liveStream)) {
          for (final item in (streams[format] as List? ?? const [])) {
            if (item is Map &&
                (item['drm_key_systems'] as List?)?.isNotEmpty == true) {
              continue;
            }
            final url = item is String ? item : item['url'] as String?;
            if (url != null && url.isNotEmpty) {
              validateCastUrl(url);
              return CastMediaSource(
                url: url,
                title: title,
                quality: (data['quality'] as int?) ?? 0,
                qualities: qualities,
                headers: _mediaHeaders,
              );
            }
          }
        }
      }
      throw StateError('No supported live stream');
    }
    final model = PlayUrlModel.fromJson(data);
    final videos = model.dash?.video;
    if (videos != null && videos.isNotEmpty) {
      final target = quality > 0 ? quality : model.quality ?? 80;
      VideoItem? selected;
      for (final video in videos) {
        if (selected == null ||
            (video.id <= target &&
                (selected.id > target || video.id > selected.id)) ||
            (video.id > target &&
                selected.id > target &&
                video.id < selected.id) ||
            (video.id == selected.id &&
                _codecRank(video, preferredCodecs) <
                    _codecRank(selected, preferredCodecs))) {
          selected = video;
        }
      }
      final videoUrl = selected!.playUrls.first;
      validateCastUrl(videoUrl);
      final audio = model.dash?.audio;
      final audioUrl = audio?.isNotEmpty == true
          ? audio!.first.playUrls.first
          : null;
      if (audioUrl != null) validateCastUrl(audioUrl);
      return CastMediaSource(
        url: videoUrl,
        audioUrl: audioUrl,
        title: title,
        quality: selected.id,
        qualities: qualities,
        headers: _mediaHeaders,
      );
    }
    final durls = model.durl;
    if (durls == null || durls.isEmpty) {
      throw StateError('No playable media source');
    }
    final urls = [for (final part in durls) part.playUrls.first];
    for (final url in urls) {
      validateCastUrl(url);
    }
    final url = urls.length == 1
        ? urls.single
        : 'edl://!no_chapters;${[
            for (var i = 0; i < urls.length; i++) '%${utf8.encode(urls[i]).length}%${urls[i]}${durls[i].length == null ? '' : ',length=${durls[i].length! / 1000}'};',
          ].join()}';
    return CastMediaSource(
      url: url,
      title: title,
      quality: model.quality ?? 0,
      qualities: qualities,
      headers: _mediaHeaders,
    );
  }

  static Map<String, dynamic> _decodeQuality(Map<dynamic, dynamic> format) {
    final newDesc = format['new_description'] as String?;
    final description = newDesc?.isNotEmpty == true
        ? newDesc!
        : (format['description'] as String? ?? '');
    final rawDisplay = format['display_desc'] as String?;
    return {
      'quality': format['quality'],
      'description': description,
      'displayDesc': rawDisplay?.isNotEmpty == true ? rawDisplay! : description,
      'superscript': format['superscript'] ?? '',
      'needLogin': format['need_login'] == true,
      'needVip': format['need_vip'] == true,
    };
  }

  // Match the official expected-format selection and its FLV fallback.
  static List<String> _liveFormats(List? preference) => switch (preference) {
    ['http_hls', 'fmp4', _] => const ['fmp4', 'ts', 'flv'],
    ['http_hls', 'ts', _] => const ['ts', 'flv'],
    _ => const ['flv'],
  };

  static int _codecRank(
    VideoItem video,
    List<VideoDecodeFormatType> preferences,
  ) {
    for (var i = 0; i < preferences.length; i++) {
      final preference = preferences[i];
      final codecs = video.codecs;
      final matches = codecs != null && codecs.isNotEmpty
          ? preference.codes.any(codecs.startsWith)
          : switch (preference) {
              VideoDecodeFormatType.AVC => video.codecid == 7,
              VideoDecodeFormatType.HEVC => video.codecid == 12,
              VideoDecodeFormatType.AV1 => video.codecid == 13,
              _ => false,
            };
      if (matches) return i;
    }
    return preferences.length;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _cancel.cancel();
    _client.close(force: true);
  }
}
