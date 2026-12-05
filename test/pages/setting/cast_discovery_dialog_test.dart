import 'package:PiliPlus/pages/setting/widgets/cast_discovery_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'remote confirmation closes status without restarting discovery',
    (tester) async {
      final status = ValueNotifier('已关闭');
      addTearDown(status.dispose);
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => CastDiscoveryDialog(
                    status: status,
                    onRefresh: () => refreshes++,
                  ),
                ),
                child: const Text('状态'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('状态'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(CastDiscoveryDialog), findsNothing);
      expect(refreshes, 0);

      await tester.tap(find.text('状态'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(find.byType(CastDiscoveryDialog), findsOneWidget);
    },
  );

  testWidgets('long network failure remains usable on a small TV viewport', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final status = ValueNotifier('设备发现失败：${'网络不可用 ' * 80}');
    addTearDown(status.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => CastDiscoveryDialog(
                  status: status,
                  onRefresh: () {},
                ),
              ),
              child: const Text('状态'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('状态'));
    await tester.pumpAndSettle();
    final close = tester.getRect(find.widgetWithText(TextButton, '关闭'));
    expect(close.bottom, lessThanOrEqualTo(360));
    expect(close.right, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(CastDiscoveryDialog), findsNothing);
  });
}
