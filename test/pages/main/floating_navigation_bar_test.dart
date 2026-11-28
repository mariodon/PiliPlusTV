import 'package:PiliPlus/common/widgets/floating_navigation_bar.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget navigationApp({
  required ValueChanged<int>? onSelected,
  bool firstEnabled = true,
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: FloatingNavigationBar(
        onDestinationSelected: onSelected,
        destinations: [
          FloatingNavigationDestination(
            icon: const Icon(Icons.home),
            label: 'Home',
            enabled: firstEnabled,
          ),
          const FloatingNavigationDestination(
            icon: Icon(Icons.block),
            label: 'Disabled',
            enabled: false,
          ),
          const FloatingNavigationDestination(
            icon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    ),
  ),
);

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Finder destination(String label) => find.byWidgetPredicate(
  (widget) => widget is FloatingNavigationDestination && widget.label == label,
);

bool hasFocusBorder(WidgetTester tester, String label) {
  return tester
      .widgetList<DecoratedBox>(
        find.descendant(
          of: destination(label),
          matching: find.byType(DecoratedBox),
        ),
      )
      .any((widget) {
        final decoration = widget.decoration;
        return decoration is BoxDecoration &&
            decoration.border is Border &&
            (decoration.border! as Border).top.width == 3;
      });
}

void main() {
  testWidgets('semantic tap activates only enabled destinations', (tester) async {
    final selections = <int>[];
    await tester.pumpWidget(navigationApp(onSelected: selections.add));
    await tester.pumpAndSettle();

    void activate(String label, {required bool enabled}) {
      final node = tester.getSemantics(
        find.descendant(
          of: destination(label),
          matching: find.byWidgetPredicate(
            (widget) => widget is Semantics && widget.properties.label == label,
          ),
        ),
      );
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), enabled);
      node.owner!.performAction(node.id, SemanticsAction.tap);
    }

    activate('Settings', enabled: true);
    expect(selections, [2]);
    activate('Home', enabled: true);
    expect(selections, [2, 0]);
    activate('Disabled', enabled: false);
    expect(selections, [2, 0]);

    await tester.pumpWidget(navigationApp(onSelected: null));
    await tester.pumpAndSettle();
    activate('Settings', enabled: false);
    expect(selections, [2, 0]);
  });

  testWidgets('D-pad skips disabled destinations and select activates focus', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(navigationApp(onSelected: selections.add));
    await tester.pumpAndSettle();
    expect(hasFocusBorder(tester, 'Home'), isFalse);
    await press(tester, LogicalKeyboardKey.tab);
    expect(hasFocusBorder(tester, 'Home'), isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(hasFocusBorder(tester, 'Home'), isFalse);
    expect(hasFocusBorder(tester, 'Disabled'), isFalse);
    expect(hasFocusBorder(tester, 'Settings'), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(selections, [2]);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.enter);
    expect(selections, [2, 0]);
    await tester.tap(destination('Disabled'));
    await tester.pumpAndSettle();
    expect(selections, [2, 0]);
  });

  testWidgets('disabling a focused destination prevents select activation', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(navigationApp(onSelected: selections.add));
    await tester.pumpAndSettle();
    expect(hasFocusBorder(tester, 'Home'), isFalse);
    await press(tester, LogicalKeyboardKey.tab);
    expect(hasFocusBorder(tester, 'Home'), isTrue);
    await tester.pumpWidget(
      navigationApp(onSelected: selections.add, firstEnabled: false),
    );
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.space);
    expect(selections, isNot(contains(0)));
    expect(selections, isNot(contains(1)));
    expect(hasFocusBorder(tester, 'Home'), isFalse);
  });

  testWidgets('destinations without a callback cannot gain remote focus', (
    tester,
  ) async {
    await tester.pumpWidget(navigationApp(onSelected: null));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    for (final label in ['Home', 'Disabled', 'Settings']) {
      expect(hasFocusBorder(tester, label), isFalse);
      final focus = tester.widget<Focus>(
        find.descendant(of: destination(label), matching: find.byType(Focus)),
      );
      expect(focus.canRequestFocus, isFalse);
      expect(focus.skipTraversal, isTrue);
    }
  });
}
