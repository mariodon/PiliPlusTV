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
  ],
);

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  tearDown(Get.reset);

  testWidgets('TV exit requires explicit selection and cancel restores focus', (
    tester,
  ) async {
    var exits = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') exits++;
        return null;
      },
    );
    final card = FocusNode();
    addTearDown(card.dispose);
    await tester.pumpWidget(
      homeApp(
        Builder(
          builder: (context) => TextButton(
            focusNode: card,
            autofocus: true,
            onPressed: () => confirmTvExit(context),
            child: const Text('首页'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('确定退出吗？'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(AlertDialog), findsNothing);
    expect(card.hasPrimaryFocus, isTrue);
    expect(exits, 0);

    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(card.hasPrimaryFocus, isTrue);
    expect(exits, 0);

    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    expect(exits, 1);
  });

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

  testWidgets(
    'Menu does not open settings; the settings button still activates',
    (
      tester,
    ) async {
      await tester.pumpWidget(homeApp(const HomeSettingsButton()));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('Settings route'), findsNothing);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('Settings route'), findsOneWidget);
    },
  );
}
