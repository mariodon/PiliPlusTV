import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('text controls stay centered inside their focus target', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(
        child: ComBtn(
          width: 64,
          autofocus: true,
          onTap: () {},
          icon: const Text('详情'),
        ),
      )),
    ));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('详情')),
      tester.getCenter(find.byType(ComBtn)),
    );
  });

  testWidgets('adjacent popup outlines track focus without changing bounds', (
    tester,
  ) async {
    const labels = ['菜单 A', '菜单 B'];
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, shown, _) => TvPlayerControls(
              visible: shown,
              onShow: () => visible.value = true,
              onHide: () => visible.value = false,
              onTogglePlay: () {},
              onActiveChanged: (_) {},
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ComBtn(
                      focusLabel: 'player-play',
                      onTap: () {},
                      icon: const Icon(Icons.pause),
                    ),
                    for (final label in labels)
                      RemoteFocusOutline(
                        decoration: RemoteFocusOutline.playerDecoration,
                        position: DecorationPosition.background,
                        key: ValueKey(label),
                        child: PopupMenuButton<int>(
                          requestFocus: true,
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 1, child: Text('$label选项')),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              label,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    BoxDecoration outline(String label) => tester
        .widget<DecoratedBox>(
          find.descendant(
            of: find.byKey(ValueKey(label)),
            matching: find.byType(DecoratedBox),
          ).first,
        )
        .decoration as BoxDecoration;

    void expectFocused(String? label) {
      for (final candidate in labels) {
        final border = outline(candidate).border;
        if (candidate == label) {
          expect(border, const Border.fromBorderSide(
            BorderSide(color: Colors.white, width: 2),
          ));
          expect(outline(candidate).color, const Color(0x554488FF));
        } else {
          expect(border, isNull);
        }
      }
    }

    expectFocused(null);
    for (final label in labels) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expectFocused(label);
      final bounds = tester.getRect(find.byKey(ValueKey(label)));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('$label选项'), findsOneWidget);
      expectFocused(null);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('$label选项'), findsNothing);
      expectFocused(label);
      expect(tester.getRect(find.byKey(ValueKey(label))), bounds);
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(visible.value, isFalse);
    expectFocused(null);
  });
}
