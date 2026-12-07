import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/services/cast/cast_live_danmaku.dart';
import 'package:PiliPlus/services/cast/cast_live_danmaku_overlay.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/scroll_danmaku_painter.dart';
import 'package:canvas_danmaku/static_danmaku_painter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _Source implements CastLiveDanmakuSource {
  _Source({this.onStart}) {
    events = StreamController<DanmakuContentItem<DanmakuExtra>>(
      sync: true,
      onCancel: () {
        cancellations++;
      },
    );
  }

  final void Function(_Source)? onStart;
  late final StreamController<DanmakuContentItem<DanmakuExtra>> events;
  final rooms = <int>[];
  int disposals = 0;
  int cancellations = 0;

  @override
  Stream<DanmakuContentItem<DanmakuExtra>> get messages => events.stream;

  @override
  Future<void> start(int roomId) async {
    rooms.add(roomId);
    onStart?.call(this);
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await events.close();
  }
}

class _Sources {
  _Sources({this.onStart}) {
    addTearDown(() async {
      for (final source in sources) {
        await source.events.close();
      }
    });
  }

  final void Function(_Source)? onStart;
  final sources = <_Source>[];

  CastLiveDanmakuSource create() {
    final source = _Source(onStart: onStart);
    sources.add(source);
    return source;
  }

  _Source get current => sources.last;
}

DanmakuContentItem<DanmakuExtra> _comment(
  String text, {
  DanmakuItemType type = DanmakuItemType.scroll,
  Color color = Colors.white,
}) => DanmakuContentItem<DanmakuExtra>(
  text,
  type: type,
  color: color,
  extra: const LiveDanmaku(
    id: 'other-comment',
    mid: 42,
    dmType: 0,
    ts: 1,
    ct: '',
  ),
);

ScrollDanmakuPainter _scroll(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((widget) => widget.painter)
    .whereType<ScrollDanmakuPainter>()
    .single;

StaticDanmakuPainter _static(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((widget) => widget.painter)
    .whereType<StaticDanmakuPainter>()
    .single;

List<String> _comments(WidgetTester tester) => [
  for (final track in _scroll(tester).danmakuItems)
    for (final item in track) item.content.text,
  for (final item in _static(tester).danmakuItems)
    if (item != null) item.content.text,
];

Future<void> _pump(
  WidgetTester tester,
  _Sources sources, {
  int roomId = 1,
  int playState = 4,
  bool enabled = true,
  bool buffering = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox.expand(
        child: CastLiveDanmakuOverlay(
          roomId: roomId,
          sourceFactory: sources.create,
          buffering: buffering,
          snapshot: CastPlaybackSnapshot(
            playState: playState,
            danmaku: enabled,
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
    directory = await Directory.systemTemp.createTemp('cast-live-overlay-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets(
    'live comments render with colors, positions, and saved preferences',
    (tester) async {
      final oldScale = DanmakuOptions.danmakuFontScaleFS;
      final oldArea = DanmakuOptions.danmakuShowArea;
      final oldDuration = DanmakuOptions.danmakuDuration;
      final oldFixed = DanmakuOptions.danmakuFixedV;
      final oldBlocks = DanmakuOptions.blockTypes.toSet();
      addTearDown(() async {
        DanmakuOptions.danmakuFontScaleFS = oldScale;
        DanmakuOptions.danmakuShowArea = oldArea;
        DanmakuOptions.danmakuDuration = oldDuration;
        DanmakuOptions.danmakuFixedV = oldFixed;
        DanmakuOptions.blockTypes
          ..clear()
          ..addAll(oldBlocks);
        await GStorage.setting.delete(SettingBoxKey.danmakuOpacity);
      });
      DanmakuOptions.danmakuFontScaleFS = 1.5;
      DanmakuOptions.danmakuShowArea = 0.6;
      DanmakuOptions.danmakuDuration = 8;
      DanmakuOptions.danmakuFixedV = false;
      DanmakuOptions.blockTypes.clear();
      await tester.runAsync(
        () => GStorage.setting.put(SettingBoxKey.danmakuOpacity, 0.45),
      );
      final sources = _Sources();
      await _pump(tester, sources);
      sources.current.events
        ..add(_comment('other viewer', color: const Color(0xff12abcd)))
        ..add(_comment('top', type: DanmakuItemType.top))
        ..add(_comment('bottom', type: DanmakuItemType.bottom));
      await _flush(tester);
      await tester.pump(const Duration(milliseconds: 100));

      final scrolling = _scroll(tester);
      final item = scrolling.danmakuItems.expand((track) => track).single;
      expect(item.content.text, 'other viewer');
      expect(item.content.color, const Color(0xff12abcd));
      expect(scrolling.fontSize, 22.5);
      expect(scrolling.durationInMilliseconds, 8000);
      final fixed = _static(tester);
      expect(fixed.danmakuItems.first?.content.text, 'top');
      expect(fixed.danmakuItems.last?.content.text, 'bottom');
      final opacity = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byType(DanmakuScreen<DanmakuExtra>),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(opacity.opacity, 0.45);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'pause, buffering, and reload freeze canvas and discard arrivals without reconnecting',
    (tester) async {
      final sources = _Sources();
      await _pump(tester, sources);
      final source = sources.current;
      source.events.add(_comment('already visible'));
      await _flush(tester);
      await tester.pump(const Duration(milliseconds: 100));

      // Pause drops even queued unpainted arrivals and freezes existing items.
      source.events.add(_comment('not painted yet'));
      await _pump(tester, sources, playState: 5);
      final item = _scroll(tester).danmakuItems.expand((track) => track).single;
      final pausedX = item.xPosition;
      source.events.add(_comment('discard while paused'));
      await tester.pump(const Duration(seconds: 1));
      expect(item.xPosition, pausedX);
      expect(_comments(tester), ['already visible']);

      await _pump(tester, sources, buffering: true);
      source.events.add(_comment('discard while buffering'));
      await tester.pump(const Duration(seconds: 1));
      expect(item.xPosition, pausedX);

      for (final state in [1, 2, 3]) {
        await _pump(tester, sources, playState: state);
        source.events.add(_comment('drop during reload $state'));
      }
      await _pump(tester, sources);
      source.events.add(_comment('fresh after resume'));
      await _flush(tester);
      expect(
        _comments(tester),
        unorderedEquals(['already visible', 'fresh after resume']),
      );
      expect(sources.sources, hasLength(1));
      expect(source.rooms, [1]);
      expect(source.disposals, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'disabling, terminal states, and room switches release and reconnect cleanly',
    (tester) async {
      final sources = _Sources();
      await _pump(tester, sources, enabled: false);
      expect(sources.sources, isEmpty);

      await _pump(tester, sources);
      final first = sources.current;
      first.events.add(_comment('before disabling'));
      await _flush(tester);
      expect(_comments(tester), ['before disabling']);

      await _pump(tester, sources, enabled: false);
      expect(_comments(tester), isEmpty);
      expect(first.disposals, 1);
      expect(first.cancellations, 1);

      await _pump(tester, sources);
      final second = sources.current;
      second.events.add(_comment('before failure'));
      await _flush(tester);
      await _pump(tester, sources, playState: 8);
      expect(_comments(tester), isEmpty);
      expect(second.disposals, 1);

      await _pump(tester, sources);
      final third = sources.current;
      third.events.add(_comment('old room'));
      await _flush(tester);
      third.events.add(_comment('old room queued'));
      await _pump(tester, sources, roomId: 2);
      expect(third.disposals, 1);
      expect(sources.current.rooms, [2]);
      expect(_comments(tester), isEmpty);
      sources.current.events.add(_comment('new room'));
      await _flush(tester);
      expect(_comments(tester), ['new room']);

      await tester.pumpWidget(const SizedBox());
      expect(sources.current.disposals, 1);
    },
  );

  testWidgets(
    'inactive preserves stream while backgrounding releases and resume reconnects',
    (tester) async {
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final sources = _Sources();
      await _pump(tester, sources);
      final first = sources.current;
      first.events.add(_comment('visible while inactive'));
      await _flush(tester);
      expect(_comments(tester), ['visible while inactive']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _flush(tester);
      expect(sources.sources, hasLength(1));
      expect(first.disposals, 0);

      first.events.add(_comment('queued before background'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(first.disposals, 1);
      expect(first.cancellations, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _flush(tester);
      expect(sources.sources, hasLength(2));
      expect(_comments(tester), isEmpty);
      sources.current.events.add(_comment('foreground comment'));
      await _flush(tester);
      expect(_comments(tester), ['foreground comment']);
      await tester.pumpWidget(const SizedBox());
      expect(sources.current.disposals, 1);
    },
  );

  testWidgets(
    'synchronous startup messages paint safely and disposal cannot leak',
    (tester) async {
      final sources = _Sources(
        onStart: (source) => source.events.add(
          _comment('immediate top comment', type: DanmakuItemType.top),
        ),
      );
      await _pump(tester, sources);
      await _flush(tester);
      expect(_comments(tester), ['immediate top comment']);
      sources.current.events.add(
        _comment('queued on exit', type: DanmakuItemType.top),
      );
      await tester.pumpWidget(const SizedBox());
      await _flush(tester);
      expect(sources.current.disposals, 1);
      expect(sources.current.cancellations, 1);
    },
  );
}
