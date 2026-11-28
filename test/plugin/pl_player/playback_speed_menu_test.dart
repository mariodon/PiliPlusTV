import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/playback_speed_menu.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Finder get _entries => find.byWidgetPredicate(
  (widget) => widget is PopupMenuItem<double>,
);

Finder _entry(double value) => find.byWidgetPredicate(
  (widget) => widget is PopupMenuItem<double> && widget.value == value,
);

BoxDecoration _outline(WidgetTester tester, double value) =>
    tester.widget<DecoratedBox>(find.descendant(
      of: _entry(value),
      matching: find.byType(DecoratedBox),
    ).first).decoration as BoxDecoration;

Future<void> _mount(
  WidgetTester tester,
  List<double> selections, {
  required Brightness brightness,
  bool isTv = true,
}) async {
  var speed = 1.0;
  var visible = true;
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Scaffold(
      backgroundColor: Colors.black,
      body: StatefulBuilder(builder: (context, setState) {
        final menu = Center(child: RemoteFocusOutline(
          enabled: isTv,
          decoration: RemoteFocusOutline.playerDecoration,
          position: DecorationPosition.background,
          child: PlaybackSpeedMenu(
            isTv: isTv,
            speed: speed,
            speeds: const [0.5, 1.0, 1.5, 2.0],
            onSelected: (value) {
              selections.add(value);
              setState(() => speed = value);
            },
          ),
        ));
        return isTv
            ? TvPlayerControls(
                visible: visible,
                onShow: () => setState(() => visible = true),
                onHide: () => setState(() => visible = false),
                onTogglePlay: () {},
                onActiveChanged: (_) {},
                child: menu,
              )
            : menu;
      }),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets('$brightness speed focus is distinct from the applied speed', (
      tester,
    ) async {
      final selections = <double>[];
      await _mount(tester, selections, brightness: brightness);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(_entries, findsNWidgets(4));
      for (final value in [0.5, 1.0, 1.5]) {
        await _press(tester, LogicalKeyboardKey.arrowDown);
        for (final rowValue in [0.5, 1.0, 1.5, 2.0]) {
          final decoration = _outline(tester, rowValue);
          if (rowValue == value) {
            expect(decoration.border, const Border.fromBorderSide(
              BorderSide(color: Colors.white, width: 2),
            ));
            expect(decoration.color, RemoteFocusOutline.playerDecoration.color);
          } else {
            expect(decoration.border, isNull);
          }
        }
        // The check remains on the applied speed while focus moves elsewhere.
        expect(find.descendant(of: _entry(1.0), matching: find.byIcon(Icons.check)), findsOneWidget);
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(selections, isEmpty);
      }
      await _press(tester, LogicalKeyboardKey.select);
      expect(selections, [1.5]);
      expect(_entries, findsNothing);
      expect(find.text('1.5X'), findsOneWidget);
      expect(Focus.of(tester.element(find.text('1.5X'))).hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('cancelling speed selection preserves speed and returns trigger focus', (
    tester,
  ) async {
    final selections = <double>[];
    await _mount(tester, selections, brightness: Brightness.dark);
    await _press(tester, LogicalKeyboardKey.enter);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(_entries, findsNothing);
    expect(selections, isEmpty);
    expect(find.text('1.0X'), findsOneWidget);
    expect(Focus.of(tester.element(find.text('1.0X'))).hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone speed menu keeps compact rows and touch selection', (
    tester,
  ) async {
    final selections = <double>[];
    await _mount(tester, selections, brightness: Brightness.light, isTv: false);
    await tester.tap(find.byTooltip('倍速'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNothing);
    expect(tester.getSize(_entry(1.5)).height, 35);
    await tester.tap(find.text('1.5X'));
    await tester.pumpAndSettle();
    expect(selections, [1.5]);
    expect(_entries, findsNothing);
    expect(find.text('1.5X'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
