import 'dart:async';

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
  Completer<void>? qualitySwitch;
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
    await qualitySwitch?.future;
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
  int? get danmakuRoomId => live ? 987 : null;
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

  void provideQualities(_ViewController controller) {
    controller
      ..currentQuality = controller.live ? 400 : 80
      ..availableQualities = [
        {
          'quality': controller.live ? 10000 : 120,
          'description': controller.live ? '原画' : '4K 超清',
          'displayDesc': controller.live ? '原画' : '4K',
          'superscript': controller.live ? '' : 'VIP',
        },
        {
          'quality': controller.live ? 400 : 80,
          'description': controller.live ? '蓝光' : '1080P 高清',
          'displayDesc': controller.live ? '蓝光' : '1080P',
          'superscript': '',
        },
      ];
    controller.updates.value++;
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

  testWidgets(
    'live exposes its danmaku switch while disabling seek and boost',
    (
      tester,
    ) async {
      final controller = await open(tester, live: true);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(controller.lastSeek, isNull);
      expect(find.byType(TvSeekFeedback), findsNothing);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('直播'), findsOneWidget);
      expect(find.byType(ProgressBar), findsNothing);
      expect(find.byTooltip('关闭弹幕'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭弹幕'));
      await tester.pump();
      expect(controller.danmaku, false);
      expect(find.byTooltip('开启弹幕'), findsOneWidget);
      await tester.tap(find.byTooltip('开启弹幕'));
      await tester.pump();
      expect(controller.danmaku, true);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final live in [false, true]) {
    testWidgets(
      '${live ? 'live' : 'video'} quality uses source options and remote focus',
      (tester) async {
        final controller = await open(tester, live: live);
        await press(tester, LogicalKeyboardKey.contextMenu);
        expect(find.byTooltip('清晰度'), findsNothing);
        provideQualities(controller);
        controller.qualitySwitch = Completer<void>();
        await tester.pump();

        final originalLabel = live ? '蓝光' : '1080P';
        final selectedLabel = live ? '原画' : '4K';
        final selectedDescription = live ? '原画' : '4K 超清';
        for (var i = 0; i < (live ? 1 : 3); i++) {
          await press(tester, LogicalKeyboardKey.arrowRight);
        }
        expect(
          Focus.of(tester.element(find.text(originalLabel))).hasFocus,
          isTrue,
        );
        await press(tester, LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text(selectedDescription), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, LogicalKeyboardKey.select);
        await tester.pumpAndSettle();

        expect(controller.switchedQualities, [live ? 10000 : 120]);
        expect(find.text(originalLabel), findsOneWidget);
        expect(
          Focus.of(tester.element(find.text(originalLabel))).hasFocus,
          isTrue,
        );
        expect(find.byTooltip('清晰度').hitTestable(), findsOneWidget);
        controller.qualitySwitch!.complete();
        await tester.pumpAndSettle();
        expect(find.text(selectedLabel), findsOneWidget);
        expect(
          Focus.of(tester.element(find.text(selectedLabel))).hasFocus,
          isTrue,
        );

        await press(tester, LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.arrowDown);
        await press(tester, LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(controller.switchedQualities, [live ? 10000 : 120]);

        await press(tester, LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.arrowDown);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem<int>),
          findsNWidgets(2),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(controller.stopped, isFalse);
        expect(controller.switchedQualities, [live ? 10000 : 120]);
        expect(
          Focus.of(tester.element(find.text(selectedLabel))).hasFocus,
          isTrue,
        );
        expect(find.byTooltip('清晰度').hitTestable(), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
        expect(find.byTooltip('清晰度').hitTestable(), findsOneWidget);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 220));
        expect(find.byTooltip('清晰度').hitTestable(), findsNothing);
        await press(tester, LogicalKeyboardKey.escape);
        expect(controller.stopped, isTrue);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final cancelled in [false, true]) {
    testWidgets(
      'quality ${cancelled ? 'cancellation' : 'failure'} keeps confirmed quality and permits retry',
      (tester) async {
        final controller = await open(tester);
        provideQualities(controller);
        controller.qualitySwitch = Completer<void>();
        await tester.pump();
        await press(tester, LogicalKeyboardKey.contextMenu);
        await tester.tap(find.text('1080P'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('4K 超清'));
        await tester.pumpAndSettle();
        expect(find.text('1080P'), findsOneWidget);

        controller.qualitySwitch!.completeError(
          cancelled
              ? const CastPlaybackCancelled()
              : StateError('Quality unavailable'),
        );
        await tester.pumpAndSettle();
        expect(controller.currentQuality, 80);
        expect(find.text('1080P'), findsOneWidget);
        expect(
          find.text('播放操作失败'),
          cancelled ? findsNothing : findsOneWidget,
        );
        if (!cancelled) {
          await tester.pump(
            tester.widget<SnackBar>(find.byType(SnackBar)).duration,
          );
          await tester.pumpAndSettle();
          await press(tester, LogicalKeyboardKey.contextMenu);
        }

        controller.qualitySwitch = Completer<void>();
        await tester.tap(find.text('1080P'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('4K 超清'));
        await tester.pumpAndSettle();
        controller.qualitySwitch!.complete();
        await tester.pumpAndSettle();
        expect(controller.switchedQualities, [120, 120]);
        expect(find.text('4K'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
