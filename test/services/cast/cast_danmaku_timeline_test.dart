import 'dart:async';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart'
    show DanmakuElem;
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/services/cast/cast_danmaku_timeline.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _Source implements CastDanmakuSource {
  _Source(this.reply);

  final Future<List<DanmakuElem>> Function(int cid, int segment) reply;
  final calls = <(int, int)>[];
  int disposals = 0;

  @override
  Future<List<DanmakuElem>> load(int cid, int segmentIndex) {
    calls.add((cid, segmentIndex));
    return reply(cid, segmentIndex);
  }

  @override
  void dispose() => disposals++;
}

DanmakuElem _elem(int progress, [String? content]) =>
    DanmakuElem(progress: progress, content: content ?? '$progress');

List<int> _positions(Iterable<DanmakuElem> elems) =>
    elems.map((elem) => elem.progress).toList();

void main() {
  group('AppCastDanmakuSource', () {
    // field 1: DanmakuElem { field 2: 100, field 7: "public" }.
    const webSegment = <int>[
      0x0a,
      0x0a,
      0x10,
      0x64,
      0x3a,
      0x06,
      0x70,
      0x75,
      0x62,
      0x6c,
      0x69,
      0x63,
    ];

    test('loads public protobuf segment without cookies and handles closed state', () async {
      final client = Dio();
      late RequestOptions observed;
      var closed = false;
      client.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            observed = options;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: closed ? <int>[0x10, 0x01, ...webSegment] : webSegment,
              ),
            );
          },
        ),
      );
      final source = AppCastDanmakuSource(client: client);
      addTearDown(source.dispose);

      final result = await source.load(456, 2);
      expect(result.single.content, 'public');
      expect(result.single.progress, 100);
      expect(observed.uri.path, '/x/v2/dm/web/seg.so');
      expect(observed.queryParameters, {'type': 1, 'oid': 456, 'segment_index': 2});
      expect(
        observed.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('cookie')),
      );

      closed = true;
      expect(await source.load(456, 2), isEmpty);
    });
  });

  group('CastDanmakuTimeline', () {
    const boundary = DmUtils.segLength;

    test('queries half-open ranges across segment boundaries', () async {
      final source = _Source(
        (cid, segment) async => switch (segment) {
          1 => [_elem(boundary - 1), _elem(0)],
          2 => [_elem(boundary + 1), _elem(boundary)],
          _ => <DanmakuElem>[],
        },
      );
      final timeline = CastDanmakuTimeline(cid: 456, source: source);
      addTearDown(timeline.dispose);
      await timeline.prepare(0);
      await timeline.prepare(boundary);

      expect(_positions(timeline.between(-1, 0)), [0]);
      expect(_positions(timeline.between(boundary - 2, boundary)), [
        boundary - 1,
        boundary,
      ]);
      expect(_positions(timeline.between(boundary, boundary + 1)), [
        boundary + 1,
      ]);
      expect(timeline.between(boundary, boundary), isEmpty);
    });

    test('applies rule filters and merges duplicate text', () async {
      final source = _Source(
        (cid, segment) async => [
          _elem(300, 'same'),
          _elem(100, 'same'),
          _elem(10, 'blocked text'),
          _elem(20, 'PATTERN match'),
          _elem(30, 'user blocked')..midHash = 'muted',
          _elem(60, 'survivor'),
        ],
      );
      final timeline = CastDanmakuTimeline(
        cid: 456,
        source: source,
        filters: RuleFilter(
          ['blocked text'],
          [RegExp('^pattern', caseSensitive: false)],
          {'muted'},
        ),
        mergeDanmaku: true,
      );
      addTearDown(timeline.dispose);
      await timeline.prepare(0);

      expect(
        timeline
            .between(-1, 1000)
            .map((elem) => (elem.content, elem.progress, elem.count)),
        [('survivor', 60, 1), ('same', 300, 2)],
      );
    });

    test('coalesces concurrent loads and ignores completions after dispose', () async {
      final response = Completer<List<DanmakuElem>>();
      final source = _Source((cid, segment) => response.future);
      final timeline = CastDanmakuTimeline(cid: 456, source: source);
      final first = timeline.prepare(0);
      final second = timeline.prepare(17);
      expect(source.calls, [(456, 1)]);

      timeline.dispose();
      response.complete([_elem(0)]);
      await Future.wait([first, second]);
      expect(timeline.containsPosition(0), isFalse);
      expect(source.disposals, 1);
    });
  });
}
