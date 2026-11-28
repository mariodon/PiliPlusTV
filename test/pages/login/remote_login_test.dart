import 'dart:io';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/pages/login/controller.dart';
import 'package:PiliPlus/pages/login/view.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/pages/mine/view.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

// Only the remote QR service is replaced; pages, routing, controllers and
// directional focus traversal run through their production implementations.
class _OfflineLoginController extends LoginPageController {
  int refreshes = 0;

  @override
  Future<void> refreshQRCode() async {
    refreshes++;
    codeInfo.value = const Success((
      authCode: 'test-code',
      url: 'https://example.invalid/login',
    ));
  }
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void focusControl(WidgetTester tester, Finder control) {
  final icon = find.descendant(of: control, matching: find.byType(Icon)).first;
  Focus.of(tester.element(icon)).requestFocus();
}

bool hasFocusedText(String text) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return find.descendant(
    of: find.byElementPredicate((element) => element == context),
    matching: find.text(text),
  ).evaluate().isNotEmpty;
}

Widget app(Widget home) => GetMaterialApp(
  defaultTransition: Transition.noTransition,
  builder: (context, child) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
    },
    child: child!,
  ),
  home: Scaffold(body: home),
  getPages: [
    GetPage(name: '/loginPage', page: () => const LoginPage()),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late FocusHighlightStrategy previousHighlight;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-login-remote-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.userInfo = await Hive.openBox<UserInfoData>('userInfo');
    GStorage.reply = null;
    await Accounts.init();
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.tvMode: true,
      SettingBoxKey.autoUpdate: false,
      SettingBoxKey.mineTabs: <int>[],
    });
    previousHighlight = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    Get
      ..put(AccountService())
      ..put(MainController());
  });

  tearDown(() {
    Get.reset();
    FocusManager.instance.highlightStrategy = previousHighlight;
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets('D-pad reaches personal login header and ${key.keyLabel} opens it', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final login = Get.put<LoginPageController>(_OfflineLoginController());
      await tester.pumpWidget(app(const MinePage()));
      await tester.pumpAndSettle();
      focusControl(tester, find.byTooltip('切换账号'));
      await tester.pump();
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(hasFocusedText('点击登录'), isTrue);
      await press(tester, key);
      expect(Get.currentRoute, '/loginPage');
      expect(login.tabController.index, 2);
      expect(find.text('使用 bilibili 官方 App 扫码登录'), findsOneWidget);
      expect(hasFocusedText('刷新二维码'), isTrue);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('TV can refresh QR and change login methods without losing focus', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final login = _OfflineLoginController();
    Get.put<LoginPageController>(login);
    await tester.pumpWidget(app(const LoginPage()));
    await tester.pumpAndSettle();
    expect(hasFocusedText('刷新二维码'), isTrue);
    final refreshes = login.refreshes;
    await press(tester, LogicalKeyboardKey.select);
    expect(login.refreshes, refreshes + 1);

    // Move from the QR content into the real TabBar, then traverse all methods.
    await press(tester, LogicalKeyboardKey.arrowUp);
    final tabs = find.byType(TabBar);
    final focusContext = FocusManager.instance.primaryFocus!.context!;
    expect(focusContext.findAncestorWidgetOfExactType<TabBar>(), isNotNull);
    // Start at the leftmost method using directional keys, not a forced focus.
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.arrowLeft);
    }
    // The close button is to the left of the tabs.
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var index = 0; index < 4; index++) {
      await press(tester, LogicalKeyboardKey.select);
      expect(login.tabController.index, index);
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<TabBar>(),
        tester.widget<TabBar>(tabs),
      );
      expect(tester.testTextInput.isVisible, isFalse);
      if (index < 3) await press(tester, LogicalKeyboardKey.arrowRight);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('account picker login button accepts remote confirmation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Get.put<LoginPageController>(_OfflineLoginController());
    await tester.pumpWidget(app(const MinePage()));
    await tester.pumpAndSettle();
    focusControl(tester, find.byTooltip('切换账号'));
    await tester.pump();
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsOneWidget);
    // TV starts on Cancel; move into the accounts, then out toward Login.
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.select);
    expect(Get.currentRoute, '/loginPage');
    expect(find.text('使用 bilibili 官方 App 扫码登录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone mode retains password login and touch input', (tester) async {
    await tester.runAsync(
      () => GStorage.setting.put(SettingBoxKey.tvMode, false),
    );
    await tester.binding.setSurfaceSize(const Size(540, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final login = Get.put<LoginPageController>(_OfflineLoginController());
    await tester.pumpWidget(app(const LoginPage()));
    await tester.pumpAndSettle();
    expect(login.tabController.index, 0);
    expect(find.text('使用账号密码登录'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
