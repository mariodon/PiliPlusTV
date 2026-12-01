import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/player_popup_menu_item.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(
    key,
    physicalKey: key == LogicalKeyboardKey.goBack
        ? PhysicalKeyboardKey.escape
        : null,
  );
  await tester.pumpAndSettle();
}

Finder _entry(int value) => find.byWidgetPredicate(
  (widget) => widget is PlayerPopupMenuItem<int> && widget.value == value,
);

BoxDecoration _outline(WidgetTester tester, int value) =>
    tester
            .widget<DecoratedBox>(
              find
                  .descendant(
                    of: _entry(value),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            )
            .decoration
        as BoxDecoration;

Future<void> _mount(
  WidgetTester tester,
  List<int> selections,
  Brightness brightness,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: PopupMenuButton<int>(
            tooltip: '画质',
            requestFocus: true,
            initialValue: 360,
            color: Colors.black,
            onSelected: selections.add,
            itemBuilder: (_) => [
              for (final value in [2160, 1080, 720, 360])
                PlayerPopupMenuItem<int>(
                  isTv: true,
                  value: value,
                  enabled: value != 2160,
                  child: Text('$value P'),
                ),
            ],
            child: const Text('360P'),
          ),
        ),
      ),
    ),
  );
  Focus.of(tester.element(find.text('360P'))).requestFocus();
  await tester.pump();
  await _press(tester, LogicalKeyboardKey.enter);
}

void main() {
  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      '$brightness quality focus skips disabled rows and follows arrows',
      (
        tester,
      ) async {
        final selections = <int>[];
        await _mount(tester, selections, brightness);
        for (final value in [1080, 720]) {
          await _press(tester, LogicalKeyboardKey.arrowDown);
          for (final row in [2160, 1080, 720, 360]) {
            expect(
              _outline(tester, row).border,
              row == value ? RemoteFocusOutline.playerDecoration.border : null,
            );
          }
          expect(selections, isEmpty);
        }
        await _press(tester, LogicalKeyboardKey.select);
        expect(selections, [720]);
        expect(_entry(720), findsNothing);
        expect(Focus.of(tester.element(find.text('360P'))).hasFocus, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Back cancels quality selection and restores trigger focus', (
    tester,
  ) async {
    final selections = <int>[];
    await _mount(tester, selections, Brightness.dark);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.goBack);
    expect(_entry(1080), findsNothing);
    expect(selections, isEmpty);
    expect(Focus.of(tester.element(find.text('360P'))).hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
