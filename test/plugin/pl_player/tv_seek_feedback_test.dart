import 'package:PiliPlus/plugin/pl_player/widgets/tv_seek_feedback.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget scene({
  Duration target = const Duration(hours: 1, minutes: 2, seconds: 3),
  Duration total = const Duration(hours: 2),
  Widget? background,
}) => MaterialApp(
  home: Scaffold(
    body: Stack(
      fit: StackFit.expand,
      children: [
        ?background,
        Positioned(
          left: 32,
          right: 32,
          bottom: 28,
          child: TvSeekFeedback(target: target, total: total),
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('shows and updates the target and total including hours', (tester) async {
    await tester.pumpWidget(scene());
    expect(find.text('01:02:03 / 02:00:00'), findsOneWidget);
    await tester.pumpWidget(scene(target: const Duration(minutes: 2, seconds: 33)));
    expect(find.text('01:02:03 / 02:00:00'), findsNothing);
    expect(find.text('02:33 / 02:00:00'), findsOneWidget);
  });

  testWidgets('time overlay passes pointer input through and retains remote focus', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var taps = 0;
    var keyDowns = 0;
    await tester.pumpWidget(scene(
      background: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent) keyDowns++;
          return KeyEventResult.handled;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: const SizedBox.expand(),
        ),
      ),
    ));
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(TvSeekFeedback)));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(taps, 1);
    expect(keyDowns, 1);
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 540), const Size(960, 540), const Size(1920, 1080)]) {
    testWidgets('long target and total remain inside the viewport at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(scene(
        target: const Duration(hours: 10, minutes: 20, seconds: 30),
        total: const Duration(hours: 12, minutes: 34, seconds: 56),
      ));
      final box = tester.renderObject<RenderBox>(find.text('10:20:30 / 12:34:56'));
      final painted = Rect.fromPoints(
        box.localToGlobal(Offset.zero),
        box.localToGlobal(box.size.bottomRight(Offset.zero)),
      );
      final overlay = tester.getRect(find.byType(TvSeekFeedback));
      expect(painted.left, greaterThanOrEqualTo(overlay.left));
      expect(painted.right, lessThanOrEqualTo(overlay.right + 0.01));
      expect(painted.top, greaterThanOrEqualTo(0));
      expect(painted.bottom, lessThanOrEqualTo(size.height));
    });
  }
}
