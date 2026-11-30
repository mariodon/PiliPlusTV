import 'dart:io';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/dynamic/dynamics_type.dart';
import 'package:PiliPlus/models/common/dynamic/up_panel_position.dart';
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/pages/dynamics/controller.dart';
import 'package:PiliPlus/pages/dynamics/view.dart';
import 'package:PiliPlus/pages/dynamics_tab/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

// Replace network requests only; exercise the real page and focus traversal.
class _OfflineDynamicsController extends DynamicsController {
  @override
  Future<void> queryData([bool isRefresh = true]) async {}
}

class _OfflineTabController extends DynamicsTabController {
  _OfflineTabController({required super.dynamicsType});

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    loadingState.value = const Success(null);
  }
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

FocusNode tabFocus(WidgetTester tester, DynamicsTabType type) =>
    Focus.of(tester.element(find.text(type.label)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'piliplus-dynamics-header-',
    );
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.userInfo = await Hive.openBox<UserInfoData>('userInfo');
    GStorage.reply = null;
    await Accounts.init();
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  Future<DynamicsController> openPage(
    WidgetTester tester,
    UpPanelPosition position, {
    bool tv = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await GStorage.setting.clear();
      await GStorage.setting.putAll({
        SettingBoxKey.tvMode: tv,
        SettingBoxKey.autoUpdate: false,
        SettingBoxKey.upPanelPosition: position.index,
      });
    });
    Get
      ..put(AccountService())
      ..put(MainController());
    final controller = Get.put<DynamicsController>(
      _OfflineDynamicsController(),
    );
    for (final type in DynamicsTabType.values) {
      Get.put<DynamicsTabController>(
        _OfflineTabController(dynamicsType: type),
        tag: type.name,
      );
    }
    await tester.pumpWidget(const GetMaterialApp(home: DynamicsPage()));
    await tester.pumpAndSettle();
    return controller;
  }

  for (final position in UpPanelPosition.values) {
    for (final tv in [true, false]) {
      testWidgets('$position TV=$tv publishing and browsing entries', (
        tester,
      ) async {
        await openPage(tester, position, tv: tv);
        expect(find.byTooltip('发布动态'), tv ? findsNothing : findsOneWidget);
        if (position == UpPanelPosition.leftDrawer ||
            position == UpPanelPosition.rightDrawer) {
          await tester.tap(
            find.byType(
              position == UpPanelPosition.leftDrawer
                  ? DrawerButton
                  : EndDrawerButton,
            ),
          );
          await tester.pumpAndSettle();
          final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold));
          expect(
            position == UpPanelPosition.leftDrawer
                ? scaffold.isDrawerOpen
                : scaffold.isEndDrawerOpen,
            isTrue,
          );
        }
      });
    }

    testWidgets('$position last focused category respects right boundary', (
      tester,
    ) async {
      final controller = await openPage(tester, position);
      final last = tabFocus(tester, DynamicsTabType.values.last)
        ..requestFocus();
      await tester.pumpAndSettle();
      // Focusing UP must not select it: interception follows focus, not selection.
      expect(controller.tabController.index, 0);
      await press(tester, LogicalKeyboardKey.arrowRight);
      if (position == UpPanelPosition.rightDrawer) {
        final icon = find.descendant(
          of: find.byType(EndDrawerButton),
          matching: find.byType(Icon),
        );
        expect(Focus.of(tester.element(icon)).hasFocus, isTrue);
        await press(tester, LogicalKeyboardKey.enter);
        expect(
          tester.state<ScaffoldState>(find.byType(Scaffold)).isEndDrawerOpen,
          isTrue,
        );
      } else {
        expect(last.hasPrimaryFocus, isTrue);
        await press(tester, LogicalKeyboardKey.arrowLeft);
        final previous = tabFocus(
          tester,
          DynamicsTabType.values[DynamicsTabType.values.length - 2],
        );
        expect(previous.hasPrimaryFocus, isTrue);
        await press(tester, LogicalKeyboardKey.arrowRight);
        expect(last.hasPrimaryFocus, isTrue);
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(last.hasFocus, isFalse);
        expect(Focus.of(tester.element(find.text('点击重试'))).hasFocus, isTrue);
      }
    });
  }
}
