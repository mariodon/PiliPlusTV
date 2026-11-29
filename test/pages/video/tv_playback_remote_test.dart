import 'package:PiliPlus/common/widgets/remote_back_handler.dart';
import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _Video extends StatefulWidget {
  const _Video({super.key});

  @override
  State<_Video> createState() => _VideoState();
}

class _VideoState extends State<_Video> {
  bool loaded = false;
  bool visible = false;
  bool playing = true;
  double speed = 1.5;
  int position = 30;
  int? seekTarget;
  int seekCommits = 0;

  void load() => setState(() => loaded = true);
  void toggle() => setState(() => playing = !playing);
  void showDetails() => showDialog<void>(
    context: context,
    builder: (_) => const TvVideoPanel(
      title: '详情',
      child: Text('简介、评论、分 P'),
    ),
  );

  @override
  Widget build(BuildContext context) => VideoRouteBackScope(
    isTv: true,
    controlsVisible: loaded && visible,
    phoneCanPop: false,
    hideControls: () => setState(() => visible = false),
    onPopInvokedWithResult: (_, _) {},
    child: TvVideoSurface(
      onBack: () => Navigator.of(context).maybePop(),
      builder: (context, _) => loaded
          ? TvPlayerControls(
              visible: visible,
              onShow: () => setState(() => visible = true),
              onHide: () => setState(() => visible = false),
              onTogglePlay: toggle,
              onBoost: (boost) => setState(() => speed = boost ? 3 : 1.5),
              onSeek: (delta) => setState(() {
                seekTarget = (seekTarget ?? position) + delta.inSeconds;
              }),
              onSeekCommit: () => setState(() {
                position = seekTarget!;
                seekCommits++;
              }),
              onSeekCancel: () {
                // Cancellation may arrive after this route has been removed.
                if (mounted) setState(() => seekTarget = null);
              },
              onActiveChanged: (_) {},
              onBack: () => Navigator.of(context).maybePop(),
              child: Offstage(
                offstage: !visible,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ComBtn(
                        focusLabel: 'player-play',
                        keyboardActivation: false,
                        onTap: toggle,
                        icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                      ),
                      ComBtn(
                        focusLabel: 'player-details',
                        onTap: showDetails,
                        icon: const Icon(Icons.info_outline),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Center(
              child: TextButton(
                autofocus: true,
                onPressed: showDetails,
                child: const Text('加载中的视频详情'),
              ),
            ),
    ),
  );
}

void main() {
  tearDown(Get.reset);

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(
      key,
      physicalKey: key == LogicalKeyboardKey.goBack
          ? PhysicalKeyboardKey.escape
          : null,
    );
    await tester.pumpAndSettle();
  }

  Future<({GlobalKey<_VideoState> video, ValueNotifier<int> exits})> openVideo(
    WidgetTester tester,
  ) async {
    final video = GlobalKey<_VideoState>();
    final exits = ValueNotifier(0);
    addTearDown(exits.dispose);
    KeyEventResult handleBack(KeyEvent event) => RemoteBackHandler.handle(
      event,
      () => Get.key.currentState?.maybePop(),
    );
    FocusManager.instance.addEarlyKeyEventHandler(handleBack);
    addTearDown(() => FocusManager.instance.removeEarlyKeyEventHandler(handleBack));
    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/',
        getPages: [
          GetPage(
            name: '/',
            page: () => PopScope<Object?>(
              canPop: false,
              onPopInvokedWithResult: (_, _) => exits.value++,
              child: Scaffold(
                body: TextButton(
                  autofocus: true,
                  onPressed: () => Get.toNamed<void>('/video'),
                  child: const Text('视频列表'),
                ),
              ),
            ),
          ),
          GetPage(name: '/video', page: () => _Video(key: video)),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('加载中的视频详情'), findsOneWidget);
    return (video: video, exits: exits);
  }

  testWidgets('Menu toggles controls; details remain a separate button', (
    tester,
  ) async {
    final app = await openVideo(tester);
    final video = app.video.currentState!;
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.byType(TvVideoPanel), findsNothing);
    video.load();
    await tester.pumpAndSettle();
    expect(video.visible, isFalse);
    expect(find.byIcon(Icons.pause), findsNothing);
    expect(find.byIcon(Icons.info_outline), findsNothing);
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.playing, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.visible, isFalse);
    expect(video.playing, isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.visible, isTrue);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    expect(video.playing, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.visible, isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.visible, isFalse);
    expect(video.playing, isTrue);
    expect(video.position, 30);
    expect(video.speed, 1.5);

    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(video.visible, isTrue);
    expect(find.byType(TvVideoPanel), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(TvVideoPanel), findsOneWidget);
    await press(tester, LogicalKeyboardKey.goBack);
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.visible, isTrue);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(video.visible, isFalse);
    expect(video.playing, isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    expect(video.playing, isFalse);

    for (final key in [LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown]) {
      await press(tester, key);
      expect(video.visible, isTrue);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      await press(tester, LogicalKeyboardKey.goBack);
      expect(video.visible, isFalse);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('视频列表'), findsOneWidget);
    expect(app.exits.value, 0);
  });

  testWidgets('loaded player takes loading focus; details and Back stay in app', (
    tester,
  ) async {
    final app = await openVideo(tester);
    final video = app.video.currentState!..load();
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(video.visible, isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    expect(video.playing, isFalse);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('简介、评论、分 P'), findsOneWidget);

    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pump();
    expect(find.byType(TvVideoPanel), findsOneWidget);
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(video.visible, isTrue);

    await press(tester, LogicalKeyboardKey.goBack);
    expect(video.visible, isFalse);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(video.position, 20);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(video.visible, isTrue);
    await press(tester, LogicalKeyboardKey.enter);
    expect(video.playing, isTrue);
    await press(tester, LogicalKeyboardKey.goBack);
    await press(tester, LogicalKeyboardKey.goBack);
    expect(find.text('视频列表'), findsOneWidget);
    expect(find.byType(TvVideoSurface), findsNothing);
    expect(app.exits.value, 0);
  });

  testWidgets('held seeking previews rapidly and submits once on release', (
    tester,
  ) async {
    final app = await openVideo(tester);
    final video = app.video.currentState!..load();
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    expect(video.seekTarget, 40);
    expect(video.position, 30);
    await tester.pump(const Duration(milliseconds: 399));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    expect(video.seekTarget, 40);
    await tester.pump(const Duration(milliseconds: 1));
    expect(video.seekTarget, 70);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    expect(video.seekTarget, 100);
    await tester.pump(const Duration(milliseconds: 100));
    expect(video.seekTarget, 130);
    expect(video.position, 30);
    expect(video.seekCommits, 0);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(video.position, 130);
    expect(video.seekCommits, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(video.seekTarget, 130);
    expect(video.seekCommits, 1);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(video.seekTarget, isNull);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(video.position, 130);
    expect(video.seekCommits, 1);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-details');
  });

  testWidgets('holding confirm boosts without pausing and restores on release', (
    tester,
  ) async {
    final app = await openVideo(tester);
    final video = app.video.currentState!..load();
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.arrowUp);
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.sendKeyRepeatEvent(key);
      expect(video.speed, 3);
      expect(video.playing, isTrue);
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      expect(video.speed, 1.5);
      expect(video.playing, isTrue);
      if (video.visible) await press(tester, LogicalKeyboardKey.goBack);
    }
    expect(app.exits.value, 0);
  });

  for (final holdMilliseconds in [200, 450]) {
    testWidgets('Tab during ${holdMilliseconds}ms confirm cancels only the originating control', (
      tester,
    ) async {
      final app = await openVideo(tester);
      final video = app.video.currentState!..load();
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-play');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump(Duration(milliseconds: holdMilliseconds));
      expect(video.speed, holdMilliseconds < 400 ? 1.5 : 3);
      await press(tester, LogicalKeyboardKey.tab);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-details');
      expect(video.visible, isTrue);
      expect(video.speed, 1.5);
      await tester.pump(const Duration(milliseconds: 450));
      expect(video.speed, 1.5);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(video.playing, isTrue);
      expect(video.speed, 1.5);
      expect(find.byType(TvVideoPanel), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-details');

      await press(tester, LogicalKeyboardKey.enter);
      expect(find.byType(TvVideoPanel), findsOneWidget);
      expect(video.playing, isTrue);
      expect(app.exits.value, 0);
    });
  }

  testWidgets('loading below details does not steal focus; dismissal recovers', (
    tester,
  ) async {
    final app = await openVideo(tester);
    final video = app.video.currentState!;
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(TvVideoPanel), findsOneWidget);
    video.load();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(TvVideoPanel), findsNothing);
    await press(tester, LogicalKeyboardKey.enter);
    expect(video.playing, isFalse);
  });

  testWidgets('losing route or application focus cancels held acceleration', (
    tester,
  ) async {
    final app = await openVideo(tester);
    final video = app.video.currentState!..load();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 450));
    expect(video.speed, 3);
    video.showDetails();
    await tester.pumpAndSettle();
    expect(video.speed, 1.5);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.goBack);
    expect(video.playing, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 450));
    expect(video.speed, 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(video.speed, 1.5);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(video.playing, isTrue);
  });
}
