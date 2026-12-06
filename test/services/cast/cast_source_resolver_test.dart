import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/services/cast/cast_source_resolver.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('phone accessKey is sent only as mobile_access_key without cookies', () async {
    final client = Dio();
    late RequestOptions observed;
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.uri.path == '/pgc/view/web/season') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'code': 0,
                  'result': {
                    'title': '番剧标题',
                    'episodes': [
                      {'id': 789, 'share_copy': '番剧标题 第1话'},
                    ],
                  },
                },
              ),
            );
            return;
          }
          observed = options;
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'code': 0,
                'data': {
                  'quality': 80,
                  'durl': [
                    {'url': 'https://media.example/video.mp4', 'length': 12000},
                  ],
                },
              },
            ),
          );
        },
      ),
    );
    final resolver = AppCastSourceResolver(client: client);
    addTearDown(resolver.dispose);
    final source = await resolver.resolve(
      CastMediaRequest.play({
        'aid': 123,
        'cid': 456,
        'ct': 1,
        'eid': 789,
        'sid': 11,
        'key': 'phone-token',
        'userDesireQn': 80,
      }),
    );
    expect(source.url, 'https://media.example/video.mp4');
    expect(source.title, '番剧标题 第1话');
    expect(observed.uri.path, '/x/tv/playurl');
    expect(
      observed.queryParameters,
      containsPair('mobile_access_key', 'phone-token'),
    );
    expect(observed.queryParameters, isNot(contains('access_key')));
    expect(observed.queryParameters['appkey'], Constants.appKey);
    expect(observed.queryParameters['sign'], isNotEmpty);
    expect(
      observed.headers.keys.map((key) => key.toLowerCase()),
      isNot(contains('cookie')),
    );
  });

  test('resolver error preserves numeric code without response text', () async {
    final client = Dio();
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': -10403, 'message': 'private response'},
          ),
        ),
      ),
    );
    final resolver = AppCastSourceResolver(client: client);
    addTearDown(resolver.dispose);
    await expectLater(
      resolver.resolve(
        CastMediaRequest.play({'aid': 123, 'cid': 456, 'contentType': 0}),
      ),
      throwsA(
        isA<CastPlaybackFailure>().having((error) => error.code, 'code', -10403),
      ),
    );
  });

  test('contentType maps UGC, PGC, PUGV, live and list-current parameters', () {
    for (final (type, expectedType, objectId) in [
      (0, 1, 123),
      (1, 2, 789),
      (2, 3, 789),
      (3, 4, 987),
      (4, 1, 123),
    ]) {
      final params = AppCastSourceResolver.parameters(
        CastMediaRequest.play({
          'aid': 123,
          'cid': 456,
          'epId': 789,
          'roomId': 987,
          'contentType': type,
        }),
      );
      expect(params['playurl_type'], expectedType);
      expect(params['object_id'], objectId);
      expect(params['cid'], type == 3 ? 987 : 456);
      expect(params['mobi_app'], 'android_tv_yst');
      expect(params['build'], 108900);
      if (type == 3) {
        expect(params['qn'], 10000);
        expect(params['is_h265'], '1');
        expect(params['is_dolby'], '0');
      }
    }
    final roomOnly = AppCastSourceResolver.parameters(
      CastMediaRequest.play({'roomId': 7734200}),
    );
    expect(roomOnly['playurl_type'], 4);
    expect(roomOnly['object_id'], 7734200);
    expect(roomOnly['cid'], 7734200);
  });

  test('direct URL bypasses API and rejects non-HTTP schemes', () async {
    final client = Dio();
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (_, _) => fail('Direct URL should not call API'),
      ),
    );
    final resolver = AppCastSourceResolver(client: client);
    addTearDown(resolver.dispose);
    final source = await resolver.resolve(
      CastMediaRequest.playUrl({'url': 'https://media.example/video.mp4'}),
    );
    expect(source.url, 'https://media.example/video.mp4');
    for (final url in ['file:///private/data', 'edl://secret']) {
      expect(() => CastMediaRequest.playUrl({'url': url}), throwsFormatException);
    }
  });

  test('DASH selects target quality by codec rank and highest audio, live skips DRM', () {
    final dash = AppCastSourceResolver.decodeSource(
      {
        'quality': 80,
        'dash': {
          'video': [
            {'id': 120, 'codecid': 13, 'base_url': 'https://media.example/4k-av1'},
            {'id': 120, 'codecid': 12, 'base_url': 'https://media.example/4k-hevc'},
            {'id': 80, 'codecid': 12, 'baseUrl': 'https://media.example/hevc'},
            {'id': 80, 'codecid': 7, 'base_url': 'https://media.example/avc'},
          ],
          'audio': [
            {'id': 30280, 'base_url': 'https://media.example/audio-192k'},
            {'id': 30216, 'base_url': 'https://media.example/audio-64k'},
          ],
        },
        'support_formats': [
          {'quality': 120, 'new_description': '4K 超清', 'display_desc': '4K'},
          {'quality': 80, 'new_description': '1080P'},
        ],
      },
      live: false,
      quality: 80,
    );
    expect(dash.url, 'https://media.example/avc');
    expect(dash.audioUrl, 'https://media.example/audio-192k');
    expect(dash.quality, 80);

    final dash4k = AppCastSourceResolver.decodeSource(
      {
        'quality': 120,
        'dash': {
          'video': [
            {'id': 120, 'codecid': 13, 'base_url': 'https://media.example/4k-av1'},
            {'id': 120, 'codecid': 12, 'base_url': 'https://media.example/4k-hevc'},
          ],
        },
      },
      live: false,
      quality: 120,
    );
    expect(dash4k.url, 'https://media.example/4k-hevc');
    expect(dash4k.quality, 120);

    final live = AppCastSourceResolver.decodeSource(
      {
        'quality': 10000,
        'support_formats': [
          {'quality': 10000, 'new_description': '原画', 'display_desc': ''},
        ],
        'live_stream_v2': {
          'flv': [
            {
              'url': 'https://media.example/encrypted',
              'drm_key_systems': [
                {'name': 3},
              ],
            },
            {'url': 'https://media.example/live.flv'},
          ],
        },
      },
      live: true,
      quality: 10000,
    );
    expect(live.url, 'https://media.example/live.flv');
    expect(live.qualities.single['displayDesc'], '原画');
    expect(
      () => AppCastSourceResolver.decodeSource(
        {'playurl_status': 1},
        live: true,
        quality: 80,
      ),
      throwsStateError,
    );
  });
}
