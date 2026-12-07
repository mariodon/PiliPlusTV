import 'package:PiliPlus/common/widgets/progress_bar/audio_video_progress_bar.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_seek_feedback.dart';
import 'package:PiliPlus/services/cast/app_cast_player.dart';
import 'package:PiliPlus/services/cast/cast_playback_page.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ViewController extends AppCastPlaybackController {
  bool playing = true;
  bool stopped = false;
  bool danmaku = true;
  bool live = false;
  Duration position = const Duration(seconds: 12);
  double speed = 1;
  double volume = 50;
  final speeds = <double>[];
  final switchedQualities = <int>[];
  int currentQuality = 80;
  List<Map<String, dynamic>> availableQualities = const [];
  int? playState;
  bool isBuffering = false;
  Duration? lastSeek;

  @override
  bool get isLive => live;
  @override
  bool get buffering => isBuffering;
  @override
  int get quality => currentQuality;
  @override
  List<Map<String, dynamic>> get qualities => availableQualities;
  @override
  bool get canSwitchQuality => availableQualities.isNotEmpty;
  @override
  String get qualityLabel {
    for (final item in availableQualities) {
      if (item['quality'] == currentQuality) {
        return (item['displayDesc'] as String?) ??
            (item['description'] as String?) ??
            '';
      }
    }
    return availableQualities.isNotEmpty ? '画质' : '';
  }
  @override
  Future<void> switchQuality(int qn) async {
    switchedQualities.add(qn);
    currentQuality = qn;
    updates.value++;
  }
  @override
  Duration get buffered => const Duration(seconds: 60);
  @override
  double get boostSpeed => 3;
  @override
  int? get danmakuCid => live ? null : 456;
  @override
  String get title => '投屏视频';

  @override
  CastPlaybackSnapshot get snapshot => CastPlaybackSnapshot(
    playState: playState ?? (playing ? 4 : 5),
    position: position,
    duration: const Duration(minutes: 5),
    danmaku: danmaku,
    speed: speed,
    volume: volume,
  );

  @override
  Future<void> pause() async {
    playing = false;
    updates.value++;
  }

  @override
  Future<void> resume() async {
    playing = true;
    updates.value++;
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> seek(Duration destination) async {
    lastSeek = destination;
    position = destination;
    updates.value++;
  }

  @override
  Future<double> getVolume() async => volume;

  @override
  Future<void> setVolume(double value) async {
    volume = value;
    updates.value++;
  }

  @override
  Future<void> setSpeed(double value) async {
    speeds.add(value);
    speed = value;
    updates.value++;
  }

  @override
  Future<void> setDanmaku(bool open) async {
    danmaku = open;
    updates.value++;
  }

  @override
  Future<void> dispose() async {
    updates.dispose();
  }
}

void main() {
  Future<_ViewController> open(WidgetTester tester, {bool live = false}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _ViewController()
      ..live = live
      ..connectionName = 'Phone';
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: CastPlaybackPage(controller: controller)),
    );
    await tester.pump();
    return controller;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
  }

  testWidgets('live failure replaces loading and clears after replay starts', (
    tester,
  ) async {
    final controller = await open(tester, live: true);
    controller
      ..playState = 2
      ..isBuffering = true;
    controller.updates.value++;
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    controller.playState = 8;
    controller.updates.value++;
    await tester.pump();
    expect(find.textContaining('投屏播放失败'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    controller
      ..playState = 4
      ..isBuffering = false;
    controller.updates.value++;
    await tester.pump();
    expect(find.textContaining('投屏播放失败'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('TV controls toggle play, danmaku, volume, auto-hide, and back', (
    tester,
  ) async {
    final controller = await open(tester);
    expect(find.byTooltip('暂停').hitTestable(), findsNothing);
    await press(tester, LogicalKeyboardKey.enter);
    expect(controller.playing, false);

    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.byTooltip('播放').hitTestable(), findsOneWidget);
    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(controller.playing, true);
    await tester.tap(find.byTooltip('关闭弹幕'));
    await tester.pump();
    expect(controller.danmaku, false);
    await tester.tap(find.byTooltip('音量 +'));
    await tester.pump();
    expect(controller.volume, 55);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byTooltip('暂停').hitTestable(), findsNothing);

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(find.byTooltip('暂停').hitTestable(), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(controller.stopped, false);
    await press(tester, LogicalKeyboardKey.escape);
    expect(controller.stopped, true);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('seek preview commits on release and held confirm boosts speed', (
    tester,
  ) async {
    final controller = await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.lastSeek, isNull);
    expect(
      find.descendant(
        of: find.byType(TvSeekFeedback),
        matching: find.text('00:22 / 05:00'),
      ),
      findsOneWidget,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.lastSeek, const Duration(seconds: 22));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.speed, 3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.speeds, [3, 1]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('progress drag seeks without hiding and cancel discards seek', (
    tester,
  ) async {
    final controller = await open(tester);
    await press(tester, LogicalKeyboardKey.contextMenu);
    final rect = tester.getRect(find.byType(ProgressBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.2, rect.center.dy),
    );
    await gesture.moveTo(Offset(rect.left + rect.width * 0.5, rect.center.dy));
    await tester.pump(const Duration(seconds: 6));
    expect(find.byTooltip('暂停').hitTestable(), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(controller.lastSeek!.inSeconds, closeTo(150, 2));

    final committed = controller.lastSeek;
    final cancelled = await tester.startGesture(
      Offset(rect.left + rect.width * 0.8, rect.center.dy),
    );
    await cancelled.moveBy(const Offset(-40, 0));
    await tester.pump();
    await cancelled.cancel();
    await tester.pump();
    expect(controller.lastSeek, committed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('live disables seek, boost, and video danmaku controls', (
    tester,
  ) async {
    final controller = await open(tester, live: true);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(controller.lastSeek, isNull);
    expect(find.byType(TvSeekFeedback), findsNothing);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('直播'), findsOneWidget);
    expect(find.byType(ProgressBar), findsNothing);
    expect(find.byTooltip('关闭弹幕'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV quality menu switches quality and updates footer label', (
    tester,
  ) async {
    final controller = await open(tester);
    controller
      ..currentQuality = 80
      ..availableQualities = const [
        {
          'quality': 120,
          'description': '4K 超清',
          'displayDesc': '4K',
          'superscript': 'VIP',
        },
        {
          'quality': 80,
          'description': '1080P 高清',
          'displayDesc': '1080P',
          'superscript': '',
        },
      ];
    controller.updates.value++;
    await tester.pump();

    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('1080P'), findsOneWidget);
    await tester.tap(find.text('1080P'));
    await tester.pumpAndSettle();
    expect(find.text('4K 超清'), findsOneWidget);
    await tester.tap(find.text('4K 超清'));
    await tester.pumpAndSettle();
    expect(controller.switchedQualities, [120]);
    expect(find.text('4K'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
