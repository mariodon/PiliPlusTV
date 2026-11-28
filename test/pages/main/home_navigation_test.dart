import 'package:PiliPlus/common/widgets/main_layout.dart';
import 'package:PiliPlus/pages/main/widgets/home_navigation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

Widget homeApp(Widget child) => GetMaterialApp(
  defaultTransition: Transition.noTransition,
  builder: FlutterSmartDialog.init(),
  navigatorObservers: [FlutterSmartDialog.observer],
  home: Scaffold(body: HomeNavigation(child: child)),
  getPages: [
    GetPage(
      name: '/setting',
      page: () => const Scaffold(body: Text('Settings route')),
    ),
    GetPage(
      name: '/other',
      page: () => const Scaffold(
        body: TextButton(
          autofocus: true,
          onPressed: _doNothing,
          child: Text('Other route'),
        ),
      ),
    ),
  ],
);

void _doNothing() {}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(Get.reset);

  testWidgets('side navigation allows D-pad travel to content and settings', (
    tester,
  ) async {
    final contentFocus = FocusNode();
    addTearDown(contentFocus.dispose);
    final selections = <int>[];
    var contentActivations = 0;
    await tester.pumpWidget(
      homeApp(
        MainLayout(
          bottomNav: null,
          sideBar: NavigationRail(
            leading: const HomeSettingsButton(),
            selectedIndex: 0,
            onDestinationSelected: selections.add,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.home),
                label: Text('Home'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.person),
                label: Text('Mine'),
              ),
            ],
          ),
          body: Center(
            child: TextButton(
              focusNode: contentFocus,
              onPressed: () => contentActivations++,
              child: const Text('Content'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    contentFocus.requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(contentFocus.hasFocus, isFalse);
    await press(tester, LogicalKeyboardKey.select);
    expect(selections, hasLength(1));
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(contentFocus.hasFocus, isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(contentActivations, 1);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    await press(tester, LogicalKeyboardKey.select);
    expect(Get.currentRoute, '/setting');
  });

  testWidgets('TV home menu key opens settings', (
    tester,
  ) async {
    await tester.pumpWidget(homeApp(const HomeSettingsButton()));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(Get.currentRoute, '/setting');
  });

  testWidgets('home menu key ignores text input', (tester) async {
    await tester.pumpWidget(homeApp(const TextField(autofocus: true)));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Settings route'), findsNothing);
    await tester.enterText(find.byType(TextField), 'search');
    expect(find.text('search'), findsOneWidget);
  });

  testWidgets('home menu key ignores a covering route or dialog', (
    tester,
  ) async {
    await tester.pumpWidget(homeApp(const HomeSettingsButton()));
    await tester.pumpAndSettle();
    Get.toNamed('/other');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(Get.currentRoute, '/other');
    Get.back<void>();
    await tester.pumpAndSettle();
    // Keep focus on home deliberately: the route guard must still reject it.
    showDialog<void>(
      context: tester.element(find.byType(HomeSettingsButton)),
      requestFocus: false,
      builder: (_) => const AlertDialog(content: Text('Dialog')),
    );
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Dialog'), findsOneWidget);
    expect(find.text('Settings route'), findsNothing);
  });

  testWidgets('home menu key ignores a SmartDialog overlay', (tester) async {
    await tester.pumpWidget(homeApp(const HomeSettingsButton()));
    await tester.pumpAndSettle();
    SmartDialog.show(
      builder: (_) => const Material(child: Text('Overlay')),
    );
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Overlay'), findsOneWidget);
    expect(find.text('Settings route'), findsNothing);
    final dismissal = SmartDialog.dismiss(force: true);
    await tester.pumpAndSettle();
    await dismissal;
  });
}
