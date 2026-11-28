import 'package:PiliPlus/pages/main/widgets/home_navigation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _Home extends StatefulWidget {
  const _Home({super.key});

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  final settings = FocusNode();
  final card = FocusNode();
  bool cardExists = true;

  void removeCard() => setState(() => cardExists = false);

  @override
  void dispose() {
    settings.dispose();
    card.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: HomeNavigation(
      fallbackFocusNode: settings,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HomeSettingsButton(focusNode: settings),
            if (cardExists)
              TextButton(
                focusNode: card,
                onPressed: () => Get.toNamed('/video'),
                child: const Text('播放视频'),
              )
            else
              const Text('列表已刷新'),
          ],
        ),
      ),
    ),
  );
}

void main() {
  tearDown(Get.reset);

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<_HomeState> openVideo(WidgetTester tester) async {
    final key = GlobalKey<_HomeState>();
    await tester.pumpWidget(GetMaterialApp(
      defaultTransition: Transition.noTransition,
      builder: FlutterSmartDialog.init(),
      navigatorObservers: [FlutterSmartDialog.observer],
      home: _Home(key: key),
      getPages: [
        GetPage(
          name: '/video',
          page: () => Scaffold(
            body: TextButton(
              autofocus: true,
              onPressed: () => Get.back<void>(),
              child: const Text('退出播放'),
            ),
          ),
        ),
        GetPage(
          name: '/setting',
          page: () => const Scaffold(body: Text('设置页面')),
        ),
      ],
    ));
    await tester.pumpAndSettle();
    final home = key.currentState!;
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(home.card.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('退出播放'), findsOneWidget);
    return home;
  }

  testWidgets('return preserves a surviving card instead of jumping to settings', (
    tester,
  ) async {
    final home = await openVideo(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.card.hasPrimaryFocus, isTrue);
    expect(home.settings.hasFocus, isFalse);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('退出播放'), findsOneWidget);
  });

  testWidgets('return from a refreshed-away card restores a usable settings focus', (
    tester,
  ) async {
    final home = await openVideo(tester);
    home.removeCard();
    await tester.pumpAndSettle();
    expect(home.settings.hasFocus, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('列表已刷新'), findsOneWidget);
    expect(home.settings.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('设置页面'), findsOneWidget);
  });

  testWidgets('a remaining modal keeps focus until it closes', (tester) async {
    final home = await openVideo(tester);
    final videoContext = tester.element(find.text('退出播放'));
    final videoRoute = ModalRoute.of(videoContext)!;
    final modalFocus = FocusNode();
    addTearDown(modalFocus.dispose);
    showDialog<void>(
      context: videoContext,
      builder: (_) => AlertDialog(
        content: TextButton(
          focusNode: modalFocus,
          autofocus: true,
          onPressed: () => Get.back<void>(),
          child: const Text('关闭弹窗'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    home.removeCard();
    Get.key.currentState!.removeRoute(videoRoute);
    await tester.pumpAndSettle();
    expect(modalFocus.hasPrimaryFocus, isTrue);
    expect(home.settings.hasFocus, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.settings.hasPrimaryFocus, isTrue);
  });

  testWidgets('SmartDialog focus is not stolen by home recovery', (tester) async {
    final home = await openVideo(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final modalFocus = FocusNode();
    addTearDown(modalFocus.dispose);
    SmartDialog.show(
      builder: (_) => Material(
        child: TextButton(
          focusNode: modalFocus,
          autofocus: true,
          onPressed: SmartDialog.dismiss,
          child: const Text('浮层操作'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    modalFocus.requestFocus();
    home.removeCard();
    await tester.pumpAndSettle();
    expect(modalFocus.hasPrimaryFocus, isTrue);
    expect(home.settings.hasFocus, isFalse);
    final dismissal = SmartDialog.dismiss(force: true);
    await tester.pumpAndSettle();
    await dismissal;
    expect(find.text('浮层操作'), findsNothing);
    expect(home.settings.hasPrimaryFocus, isTrue);
  });
}
