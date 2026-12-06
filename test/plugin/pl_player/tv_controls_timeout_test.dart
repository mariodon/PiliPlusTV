import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Player extends StatefulWidget {
  const _Player({super.key});

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  bool visible = false;
  bool playing = true;
  bool boosting = false;
  int actions = 0;

  void refresh() => setState(() {});
  void togglePlay() => setState(() => playing = !playing);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TvPlayerControls(
      visible: visible,
      onShow: () => setState(() => visible = true),
      onHide: () => setState(() => visible = false),
      onTogglePlay: togglePlay,
      onActiveChanged: (_) {},
      onBoost: (value) => boosting = value,
      child: Column(
        children: [
          Text(playing ? '播放中' : '已暂停'),
          Offstage(
            offstage: !visible,
            child: Row(
              children: [
                ComBtn(
                  focusLabel: 'player-play',
                  keyboardActivation: false,
                  icon: const Icon(Icons.play_arrow),
                  onTap: togglePlay,
                ),
                ComBtn(
                  focusLabel: 'player-action',
                  icon: const Icon(Icons.info_outline),
                  onTap: () => actions++,
                ),
                PopupMenuButton<int>(
                  requestFocus: true,
                  tooltip: '画质',
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 1, child: Text('1080P')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

void main() {
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump();
  }

  Future<_PlayerState> open(WidgetTester tester) async {
    final key = GlobalKey<_PlayerState>();
    await tester.pumpWidget(MaterialApp(home: _Player(key: key)));
    await tester.pump();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    return key.currentState!;
  }

  Future<void> expectTimeout(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow), findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-remote');
  }

  testWidgets('Menu controls disappear after five idle seconds and retain playback keys', (
    tester,
  ) async {
    await open(tester);
    await expectTimeout(tester);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.text('已暂停'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('direction and child-consumed confirmation each restart the timeout', (
    tester,
  ) async {
    final player = await open(tester);
    await tester.pump(const Duration(seconds: 4));
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-action');
    await tester.pump(const Duration(seconds: 4));
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    expect(player.actions, 1);
    await expectTimeout(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('quality popup suspends hiding and closing it starts a fresh interval', (
    tester,
  ) async {
    final player = await open(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('1080P'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('1080P'), findsOneWidget);
    expect(player.visible, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('1080P'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.play_arrow), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('held playback confirmation cannot be interrupted by idle hiding', (
    tester,
  ) async {
    final player = await open(tester);
    await tester.pump(const Duration(seconds: 4));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 6));
    expect(player.boosting, isTrue);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(player.boosting, isFalse);
    expect(find.text('播放中'), findsOneWidget);
    await expectTimeout(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'held pointer pauses hiding and release starts a fresh interval',
    (tester) async {
      await open(tester);
      await tester.pump(const Duration(seconds: 4));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.info_outline)),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(find.byIcon(Icons.info_outline), findsOneWidget);
      await gesture.up();
      await tester.pump();
      await expectTimeout(tester);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unrelated player rebuilds do not keep idle controls visible', (
    tester,
  ) async {
    final player = await open(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
      player.refresh();
      await tester.pump();
    }
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.play_arrow), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('backgrounding pauses the timeout until the app resumes', (
    tester,
  ) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 4));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await expectTimeout(tester);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
