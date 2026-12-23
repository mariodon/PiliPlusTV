import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/tv_danmaku_screen.dart';
import 'package:PiliPlus/services/cast/cast_danmaku_overlay.dart';
import 'package:PiliPlus/services/cast/cast_danmaku_timeline.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:canvas_danmaku/scroll_danmaku_painter.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _Source implements CastDanmakuSource {
  final requests = <(int, int, Completer<List<DanmakuElem>>)>[];
  bool disposed = false;

  CastDanmakuSource create() => this;

  @override
  Future<List<DanmakuElem>> load(int cid, int segmentIndex) {
    final completer = Completer<List<DanmakuElem>>();
    requests.add((cid, segmentIndex, completer));
    return completer.future;
  }

  @override
  void dispose() => disposed = true;
}

DanmakuElem _comment(int position, String text, {int mode = 1}) => DanmakuElem(
  progress: position,
  content: text,
  mode: mode,
  color: 0xffffff,
  fontsize: 25,
  weight: 10,
);

ScrollDanmakuPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((widget) => widget.painter)
    .whereType<ScrollDanmakuPainter>()
    .single;

List<String> _comments(WidgetTester tester) => _painter(tester).danmakuItems
    .expand((track) => track)
    .map((item) => item.content.text)
    .toList();

Future<void> _pump(
  WidgetTester tester,
  CastDanmakuSource Function() sourceFactory, {
  int cid = 1,
  int position = 0,
  int revision = 0,
  bool enabled = true,
  bool playing = true,
  double speed = 1,
  Stream<CastRemoteDanmaku>? remoteDanmaku,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox.expand(
        child: CastDanmakuOverlay(
          cid: cid,
          seekRevision: revision,
          sourceFactory: sourceFactory,
          remoteDanmaku: remoteDanmaku,
          snapshot: CastPlaybackSnapshot(
            position: Duration(milliseconds: position),
            playState: playing ? 4 : 5,
            danmaku: enabled,
            speed: speed,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('cast-danmaku-overlay-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets('TV cast pixels move, freeze on pause and clear on seek', (
    tester,
  ) async {
    await tester.runAsync(() => GStorage.setting.put(SettingBoxKey.tvMode, true));
    addTearDown(() => GStorage.setting.delete(SettingBoxKey.tvMode));
    final source = _Source();
    await _pump(tester, source.create);
    source.requests.single.$3.complete([_comment(100, 'moving')]);
    await _flush(tester);
    await _pump(tester, source.create, position: 200);
    await tester.pump();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.descendant(
        of: find.byType(TvDanmakuScreen),
        matching: find.byType(RepaintBoundary),
      ),
    );
    Future<int?> leftEdge() => tester.runAsync<int?>(() async {
      final image = await boundary.toImage(pixelRatio: 0.25);
      try {
        final data = (await image.toByteData())!;
        for (int x = 0; x < image.width; x++) {
          for (int i = x * 4 + 3; i < data.lengthInBytes; i += image.width * 4) {
            if (data.getUint8(i) != 0) return x;
          }
        }
        return null;
      } finally {
        image.dispose();
      }
    });

    await tester.pump(const Duration(milliseconds: 500));
    final first = await leftEdge();
    expect(first, isNotNull);
    await tester.pump(const Duration(milliseconds: 500));
    final second = await leftEdge();
    expect(second, lessThan(first!));
    await _pump(tester, source.create, position: 200, playing: false);
    await tester.pump(const Duration(seconds: 1));
    expect(await leftEdge(), second);
    await _pump(tester, source.create, position: 2000, revision: 1);
    await _flush(tester);
    expect(await leftEdge(), isNull);
  });

  testWidgets('emits intervening comments once and ignores unsupported modes', (
    tester,
  ) async {
    final source = _Source();
    await _pump(tester, source.create);
    source.requests.single.$3.complete([
      _comment(100, 'first'),
      _comment(200, 'on tick'),
      _comment(250, 'ignored code', mode: 8),
      _comment(250, 'malformed special', mode: 7),
    ]);
    await _flush(tester);
    await _pump(tester, source.create, position: 300);
    await _pump(tester, source.create, position: 300);
    expect(_comments(tester), unorderedEquals(['first', 'on tick']));
    await tester.pumpWidget(const SizedBox());
    expect(source.disposed, isTrue);
  });

  testWidgets('pause freezes, seek/toggle clear without refetch, speed scales', (
    tester,
  ) async {
    final source = _Source();
    await _pump(tester, source.create);
    source.requests.single.$3.complete([
      _comment(100, 'before pause'),
      _comment(1000, 'seek target'),
      _comment(1100, 'after toggle'),
    ]);
    await _flush(tester);
    await _pump(tester, source.create, position: 200);
    await tester.pump(const Duration(milliseconds: 100));
    await _pump(tester, source.create, position: 200, playing: false);
    final item = _painter(tester).danmakuItems.expand((t) => t).single;
    final pausedX = item.xPosition;
    final normalDuration = _painter(tester).durationInMilliseconds;
    await tester.pump(const Duration(seconds: 1));
    expect(item.xPosition, pausedX);

    await _pump(tester, source.create, position: 1000, revision: 1);
    expect(_comments(tester), ['seek target']);

    await _pump(tester, source.create, position: 1000, revision: 1, enabled: false);
    expect(_comments(tester), isEmpty);

    await _pump(tester, source.create, position: 1050, revision: 1);
    await _pump(tester, source.create, position: 1200, revision: 1, speed: 2);
    expect(_comments(tester), ['after toggle']);
    expect(_painter(tester).durationInMilliseconds, normalDuration / 2);
    expect(source.requests, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone comments display immediately once and do not replay after seek', (
    tester,
  ) async {
    final source = _Source();
    final remote = StreamController<CastRemoteDanmaku>.broadcast();
    addTearDown(remote.close);
    await _pump(tester, source.create, remoteDanmaku: remote.stream);
    remote.add(const CastRemoteDanmaku(
      content: '手机即时弹幕',
      size: 25,
      type: 1,
      color: 0x12abcd,
    ));
    await _flush(tester);
    expect(_comments(tester), ['手机即时弹幕']);
    final item = _painter(tester).danmakuItems.expand((track) => track).single;
    expect(item.content.selfSend, isTrue);
    expect(item.content.color, const Color(0xff12abcd));
    // A pending server segment must neither delay nor replay the local echo.
    source.requests.single.$3.complete([]);
    await _flush(tester);
    expect(_comments(tester), ['手机即时弹幕']);
    await _pump(
      tester,
      source.create,
      revision: 1,
      remoteDanmaku: remote.stream,
    );
    expect(_comments(tester), isEmpty);
    await _pump(
      tester,
      source.create,
      revision: 1,
      enabled: false,
      remoteDanmaku: remote.stream,
    );
    remote.add(const CastRemoteDanmaku(
      content: 'hidden',
      size: 25,
      type: 1,
      color: 0xffffff,
    ));
    await _flush(tester);
    await _pump(
      tester,
      source.create,
      revision: 1,
      remoteDanmaku: remote.stream,
    );
    expect(_comments(tester), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone comments normalize signed colors and oversized sizes', (
    tester,
  ) async {
    final source = _Source();
    final remote = StreamController<CastRemoteDanmaku>.broadcast();
    addTearDown(remote.close);
    await _pump(tester, source.create, remoteDanmaku: remote.stream);
    remote.add(
      const CastRemoteDanmaku(
        content: 'signed-red',
        size: 9999999999,
        type: 1,
        color: -65536,
      ),
    );
    await _flush(tester);
    final item = _painter(tester).danmakuItems.expand((track) => track).single;
    expect(item.content.text, 'signed-red');
    expect(item.content.color, const Color(0xffff0000));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('load failure shows banner and toggling danmaku retries', (
    tester,
  ) async {
    final source = _Source();
    await _pump(tester, source.create);
    source.requests.single.$3.completeError(StateError('offline'));
    await _flush(tester);
    expect(find.text('弹幕加载失败'), findsOneWidget);

    await _pump(tester, source.create, position: 400);
    expect(source.requests, hasLength(1));

    await _pump(tester, source.create, position: 400, enabled: false);
    expect(find.text('弹幕加载失败'), findsNothing);

    await _pump(tester, source.create, position: 400);
    expect(source.requests, hasLength(2));
    source.requests.last.$3.complete([_comment(500, 'recovered')]);
    await _flush(tester);
    await _pump(tester, source.create, position: 600);
    expect(_comments(tester), ['recovered']);
    await tester.pumpWidget(const SizedBox());
  });
}
