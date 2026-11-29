import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SeekHarness extends StatefulWidget {
  const _SeekHarness({super.key});

  @override
  State<_SeekHarness> createState() => _SeekHarnessState();
}

class _SeekHarnessState extends State<_SeekHarness> {
  final outside = FocusNode(debugLabel: 'outside-player');
  final previews = <Duration>[];
  bool visible = false;
  bool enabled = true;
  int? target;
  int position = 0;
  int commits = 0;
  int cancels = 0;

  void setVisible(bool value) => setState(() => visible = value);
  void disableSeek() => setState(() => enabled = false);
  void openDialog() => showDialog<void>(
    context: context,
    builder: (_) => const AlertDialog(content: Text('Dialog')),
  );

  @override
  void dispose() {
    outside.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TvPlayerControls(
          visible: visible,
          onShow: () => setVisible(true),
          onHide: () => setVisible(false),
          onTogglePlay: () {},
          onBack: () {},
          onActiveChanged: (_) {},
          onSeek: enabled
              ? (delta) {
                  previews.add(delta);
                  target = (target ?? position) + delta.inSeconds;
                }
              : null,
          onSeekCommit: () {
            commits++;
            position = target!;
          },
          onSeekCancel: () {
            cancels++;
            // Exercise callbacks that rebuild UI, including deferred cleanup.
            if (mounted) setState(() => target = null);
          },
          child: TextButton(onPressed: () {}, child: const Text('Control')),
        ),
        TextButton(
          focusNode: outside,
          onPressed: () {},
          child: const Text('Outside'),
        ),
      ],
    ),
  );
}

Future<_SeekHarnessState> _mount(WidgetTester tester) async {
  final key = GlobalKey<_SeekHarnessState>();
  await tester.pumpWidget(MaterialApp(home: _SeekHarness(key: key)));
  await tester.pump();
  return key.currentState!;
}

Focus _remote(WidgetTester tester) => tester.widget<Focus>(
  find.byWidgetPredicate(
    (widget) => widget is Focus && widget.focusNode?.debugLabel == 'player-remote',
  ),
);

void main() {
  testWidgets('direction switch keeps target and only the latest release commits', (
    tester,
  ) async {
    final state = await _mount(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.target, 40);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    expect(state.target, 30);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 399));
    expect(state.target, 30);
    expect(state.commits, 0);
    expect(state.cancels, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(state.target, 0);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    expect(state.commits, 1);
    expect(state.position, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('synthetic presses and releases never submit or restart seeking', (
    tester,
  ) async {
    final state = await _mount(tester);
    final remote = _remote(tester);
    remote.onKeyEvent!(remote.focusNode!, const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.arrowRight,
      logicalKey: LogicalKeyboardKey.arrowRight,
      timeStamp: Duration.zero,
      synthesized: true,
    ));
    expect(state.previews, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 400));
    remote.onKeyEvent!(remote.focusNode!, const KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.arrowRight,
      logicalKey: LogicalKeyboardKey.arrowRight,
      timeStamp: Duration.zero,
      synthesized: true,
    ));
    expect(state.cancels, 1);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(state.previews.length, 2);
    expect(state.commits, 0);
    expect(state.target, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final key in [
    LogicalKeyboardKey.contextMenu,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.keyG,
  ]) {
    testWidgets('${key.keyLabel} cancels held seeking without submitting', (
      tester,
    ) async {
      final state = await _mount(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(state.previews.length, 2);
      expect(state.commits, 0);
      expect(state.cancels, 1);
      expect(state.target, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('lost focus cancels even if focus returns before key release', (
    tester,
  ) async {
    final state = await _mount(tester);
    final remote = _remote(tester).focusNode!;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    state.outside.requestFocus();
    await tester.pump();
    expect(state.cancels, 1);
    remote.requestFocus();
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(state.previews.length, 1);
    expect(state.commits, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final reason in ['visibility', 'disabled', 'route', 'background']) {
    for (final milliseconds in [200, 450]) {
      testWidgets('$reason cancels a ${milliseconds}ms hold and its pending timer', (
        tester,
      ) async {
        final state = await _mount(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(Duration(milliseconds: milliseconds));
        final count = state.previews.length;
        switch (reason) {
          case 'visibility':
            state.setVisible(true);
          case 'disabled':
            state.disableSeek();
          case 'route':
            state.openDialog();
          case 'background':
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(state.previews.length, count);
        expect(state.cancels, 1);
        expect(state.target, isNull);
        expect(tester.takeException(), isNull);
        if (reason == 'route') {
          Navigator.of(state.context).pop();
          await tester.pumpAndSettle();
        } else if (reason == 'background') {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pump();
        }
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        expect(state.commits, 0);
        expect(state.previews.length, count);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('disposing a held gesture cancels feedback and the repeat timer', (
    tester,
  ) async {
    final state = await _mount(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(state.previews.length, 2);
    expect(state.commits, 0);
    expect(state.cancels, 1);
  });

  testWidgets('live controls without preview callback remain inert', (tester) async {
    final state = await _mount(tester);
    state.disableSeek();
    await tester.pump();
    for (final key in [LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight]) {
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 800));
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
    }
    expect(state.visible, isFalse);
    expect(state.previews, isEmpty);
    expect(state.commits, 0);
    expect(state.cancels, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
