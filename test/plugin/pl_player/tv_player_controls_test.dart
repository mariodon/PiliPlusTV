import 'package:PiliPlus/plugin/pl_player/widgets/app_bar_ani.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(
      key,
      // Supply a mapped scan code while preserving Android's logical Back key.
      physicalKey: key == LogicalKeyboardKey.goBack
          ? PhysicalKeyboardKey.escape
          : null,
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('hidden playback shortcuts and visible controls have separate modes', (
    tester,
  ) async {
    var visible = false;
    var playing = false;
    var active = false;
    var seekSeconds = 0;
    var previewSeconds = 0;
    var seekCommits = 0;
    var details = 0;
    var exits = 0;
    late StateSetter update;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              void togglePlay() => setState(() => playing = !playing);
              return TvPlayerControls(
                visible: visible,
                onShow: () => setState(() => visible = true),
                onHide: () => setState(() => visible = false),
                onTogglePlay: togglePlay,
                onSeek: (delta) => previewSeconds += delta.inSeconds,
                onSeekCommit: () {
                  seekSeconds = previewSeconds;
                  seekCommits++;
                },
                onSeekCancel: () => previewSeconds = seekSeconds,
                onActiveChanged: (value) => active = value,
                onBack: () => exits++,
                child: Visibility(
                  visible: visible,
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ComBtn(
                        focusLabel: 'player-play',
                        keyboardActivation: false,
                        icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                        onTap: togglePlay,
                      ),
                      ComBtn(
                        focusLabel: 'player-details',
                        icon: const Icon(Icons.info_outline),
                        onTap: () => details++,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(playing, isTrue);
    expect(visible, isFalse);
    await press(tester, LogicalKeyboardKey.select);
    expect(playing, isFalse);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(seekSeconds, 10);
    expect(seekCommits, 1);
    expect(visible, isFalse);
    expect(playing, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    expect(previewSeconds, 0);
    expect(seekSeconds, 10);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    expect(previewSeconds, 0);
    expect(seekCommits, 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(seekSeconds, 0);
    expect(seekCommits, 2);
    expect(visible, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(playing, isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(visible, isTrue);
    expect(active, isTrue);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-play');
    await press(tester, LogicalKeyboardKey.select);
    expect(playing, isFalse);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-details');
    expect(seekSeconds, 0);
    expect(seekCommits, 2);
    await press(tester, LogicalKeyboardKey.enter);
    expect(details, 1);
    await press(tester, LogicalKeyboardKey.goBack);
    expect(visible, isFalse);
    expect(active, isFalse);
    expect(exits, 0);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-remote');
    await press(tester, LogicalKeyboardKey.goBack);
    expect(exits, 1);

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(visible, isTrue);
    expect(active, isTrue);
    // External hiding also evicts focus, without stealing focus from a modal.
    update(() => visible = false);
    await tester.pump();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-remote');
    expect(active, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('slid-out controls cannot retain or acquire invisible focus', (
    tester,
  ) async {
    final animation = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 100),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppBarAni(
            controller: animation,
            isTop: false,
            isFullScreen: false,
            removeSafeArea: true,
            child: ComBtn(
              focusLabel: 'hidden-control',
              icon: const Icon(Icons.fullscreen),
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    // Focus owns an internal node; obtain it from the button's child context.
    final buttonContext = tester.element(
      find.descendant(
        of: find.byType(ComBtn),
        matching: find.byType(Container),
      ),
    );
    final controlFocus = Focus.of(buttonContext);
    expect(controlFocus.canRequestFocus, isFalse);
    controlFocus.requestFocus();
    await tester.pump();
    expect(controlFocus.hasFocus, isFalse);

    animation.forward();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controlFocus.canRequestFocus, isTrue);
    controlFocus.requestFocus();
    await tester.pump();
    expect(controlFocus.hasFocus, isTrue);

    animation.reverse();
    await tester.pump();
    expect(controlFocus.canRequestFocus, isFalse);
    await tester.pump(const Duration(milliseconds: 100));
    expect(controlFocus.hasFocus, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    animation.dispose();
  });

  testWidgets('preplay buttons accept confirm and real directional traversal', (
    tester,
  ) async {
    int plays = 0;
    int otherActions = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              ComBtn(
                autofocus: true,
                focusLabel: 'player-play',
                icon: const Icon(Icons.play_arrow),
                onTap: () => plays++,
              ),
              ComBtn(
                focusLabel: 'other-control',
                icon: const Icon(Icons.more_horiz),
                onTap: () => otherActions++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
    expect(plays, 1);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'other-control');
    await press(tester, LogicalKeyboardKey.select);
    expect(otherActions, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('leaving the player releases the control visibility hold', (
    tester,
  ) async {
    final outside = FocusNode(debugLabel: 'outside-player');
    bool active = false;
    bool visible = false;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Row(
                children: [
                  TvPlayerControls(
                    visible: visible,
                    onShow: () => setState(() => visible = true),
                    onHide: () => setState(() => visible = false),
                    onTogglePlay: () => setState(() => visible = false),
                    onActiveChanged: (value) => active = value,
                    child: ComBtn(
                      focusLabel: 'player-play',
                      icon: const Icon(Icons.play_arrow),
                      onTap: () => setState(() => visible = false),
                    ),
                  ),
                  IconButton(
                    focusNode: outside,
                    icon: const Icon(Icons.settings),
                    onPressed: () => setState(() => visible = false),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(active, isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(outside.hasPrimaryFocus, isTrue);
    expect(active, isFalse);
    update(() => visible = false);
    await tester.pump();
    // Hiding after focus leaves must not steal focus back from the page.
    expect(outside.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-remote');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'player-play');
    expect(active, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(active, isFalse);
    outside.dispose();
  });

  testWidgets('initial play focus does not depend on release-stripped labels', (
    tester,
  ) async {
    var visible = false;
    var plays = 0;
    var otherActions = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TvPlayerControls(
              visible: visible,
              onShow: () => setState(() => visible = true),
              onHide: () => setState(() => visible = false),
              onTogglePlay: () => plays++,
              onActiveChanged: (_) {},
              child: Column(
                children: [
                  ComBtn(
                    icon: const Icon(Icons.more_horiz),
                    onTap: () => otherActions++,
                  ),
                  ComBtn(
                    focusLabel: 'player-play',
                    icon: const Icon(Icons.play_arrow),
                    onTap: () => plays++,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    for (final element
        in find
            .descendant(
              of: find.byType(ComBtn),
              matching: find.byType(Container),
            )
            .evaluate()) {
      Focus.of(element).debugLabel = null;
    }
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(plays, 1);
    expect(otherActions, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('popup Back dismisses menu before player controls', (tester) async {
    var visible = false;
    var exits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TvPlayerControls(
              visible: visible,
              onShow: () => setState(() => visible = true),
              onHide: () => setState(() => visible = false),
              onTogglePlay: () => exits++,
              onActiveChanged: (_) {},
              onBack: () => exits++,
              child: PopupMenuButton<int>(
                requestFocus: true,
                tooltip: '画质',
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 1, child: Text('1080P')),
                  PopupMenuItem(value: 2, child: Text('720P')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('1080P'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('1080P'), findsNothing);
    expect(visible, isTrue);
    expect(exits, 0);
    await press(tester, LogicalKeyboardKey.escape);
    expect(visible, isFalse);
    expect(exits, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
