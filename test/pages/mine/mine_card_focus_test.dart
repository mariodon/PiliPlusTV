import 'dart:io';

import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/pages/mine/widgets/fav_item.dart';
import 'package:PiliPlus/pages/mine/widgets/mine_card_target.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Widget cardApp(Widget child, {List<GetPage<dynamic>>? pages}) => GetMaterialApp(
  defaultTransition: Transition.noTransition,
  builder: (context, child) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
    },
    child: child!,
  ),
  home: Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            autofocus: true,
            onPressed: () {},
            child: const Text('Before cards'),
          ),
          SizedBox(width: 180, child: child),
          TextButton(onPressed: () {}, child: const Text('After cards')),
        ],
      ),
    ),
  ),
  getPages: pages,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-mine-cards-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
  });
  setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, true));
  tearDown(Get.reset);
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [LogicalKeyboardKey.select, LogicalKeyboardKey.enter]) {
    testWidgets('favorite ${key.keyLabel} opens and restores the same card', (
      tester,
    ) async {
      final folder = FavFolderInfo(
        id: 731,
        title: 'Remote favorite',
        mediaCount: 3,
      );
      var opened = 0;
      var popped = 0;
      Object? arguments;
      Map<String, String?>? parameters;
      await tester.pumpWidget(
        cardApp(
          FavFolderItem(item: folder, onPop: () => popped++),
          pages: [
            GetPage(
              name: '/favDetail',
              page: () {
                opened++;
                arguments = Get.arguments;
                parameters = Map.of(Get.parameters);
                return const Scaffold(body: Text('Favorite detail'));
              },
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final heroTag = tester.widget<Hero>(find.byType(Hero)).tag;
      await press(tester, LogicalKeyboardKey.arrowDown);
      final focus = Focus.of(tester.element(find.text(' Remote favorite')));
      expect(focus.hasPrimaryFocus, isTrue);
      await press(tester, key);
      expect(find.text('Favorite detail'), findsOneWidget);
      expect(opened, 1);
      expect(arguments, same(folder));
      expect(parameters, {'mediaId': '731', 'heroTag': heroTag});
      expect(popped, 0);
      Get.back<void>();
      await tester.pumpAndSettle();
      expect(popped, 1);
      expect(focus.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        Focus.of(tester.element(find.text('After cards'))).hasPrimaryFocus,
        isTrue,
      );
      expect(popped, 1);
    });
  }

  testWidgets('mobile favorite keeps touch activation and route arguments', (
    tester,
  ) async {
    await tester.runAsync(
      () => GStorage.setting.put(SettingBoxKey.tvMode, false),
    );
    final folder = FavFolderInfo(id: 912, title: 'Touch favorite');
    var popped = 0;
    Object? arguments;
    Map<String, String?>? parameters;
    await tester.pumpWidget(
      cardApp(
        FavFolderItem(item: folder, onPop: () => popped++),
        pages: [
          GetPage(
            name: '/favDetail',
            page: () {
              arguments = Get.arguments;
              parameters = Map.of(Get.parameters);
              return const Scaffold(body: Text('Touch detail'));
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final heroTag = tester.widget<Hero>(find.byType(Hero)).tag;
    await tester.tap(find.text(' Touch favorite'));
    await tester.pumpAndSettle();
    expect(find.text('Touch detail'), findsOneWidget);
    expect(arguments, same(folder));
    expect(parameters, {'mediaId': '912', 'heroTag': heroTag});
    Get.back<void>();
    await tester.pumpAndSettle();
    expect(popped, 1);
  });

  testWidgets('shared card target activates once and has one focus stop', (
    tester,
  ) async {
    var activated = 0;
    await tester.pumpWidget(
      cardApp(
        MineCardTarget(
          onTap: () => activated++,
          child: const SizedBox(height: 110, child: Text('Preview card')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    final focus = Focus.of(tester.element(find.text('Preview card')));
    expect(focus.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(activated, 1);
    await press(tester, LogicalKeyboardKey.enter);
    expect(activated, 2);
    await tester.tap(find.text('Preview card'));
    await tester.pumpAndSettle();
    expect(activated, 3);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      Focus.of(tester.element(find.text('After cards'))).hasPrimaryFocus,
      isTrue,
    );
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focus.hasPrimaryFocus, isTrue);
  });
}
