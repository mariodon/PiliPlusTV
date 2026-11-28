import 'dart:io';

import 'package:PiliPlus/pages/setting/models/play_settings.dart';
import 'package:PiliPlus/pages/setting/widgets/popup_item.dart';
import 'package:PiliPlus/plugin/pl_player/models/bottom_progress_behavior.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  // The real setting callback persists via Hive before refreshing the tile.
  await tester.runAsync(() async {
    await tester.sendKeyEvent(key);
    await GStorage.setting.flush();
  });
  await tester.pumpAndSettle();
}

Finder _option(BtmProgressBehavior value) => find.byWidgetPredicate(
  (widget) => widget is PopupMenuItem<BtmProgressBehavior> && widget.value == value,
);

bool _tileFocused(WidgetTester tester) =>
    Focus.of(tester.element(find.text('底部进度条展示'))).hasPrimaryFocus;

Future<void> _mount(WidgetTester tester, {Widget? setting}) async {
  await tester.binding.setSurfaceSize(const Size(960, 540));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  // Keep widget callbacks and their Hive writes in the real async zone.
  await tester.runAsync(() => tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 640,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(autofocus: true, onPressed: () {}, child: const Text('前一项')),
              setting ?? playSettings.firstWhere((model) => model.title == '底部进度条展示').widget,
              TextButton(onPressed: () {}, child: const Text('后一项')),
            ],
          ),
        ),
      ),
    ),
  )));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-setting-popup-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });
  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets('${key.keyLabel} opens real progress options and persists selection', (
      tester,
    ) async {
      await _mount(tester);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_tileFocused(tester), isTrue);
      await _press(tester, key);
      for (final option in BtmProgressBehavior.values) {
        expect(_option(option), findsOneWidget);
      }
      expect(_tileFocused(tester), isFalse);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      final label = find.descendant(of: _option(BtmProgressBehavior.alwaysHide), matching: find.byType(Text));
      expect(Focus.of(tester.element(label)).hasPrimaryFocus, isTrue);
      await _press(tester, key);
      expect(_option(BtmProgressBehavior.alwaysHide), findsNothing);
      expect(Pref.btmProgressBehavior, BtmProgressBehavior.alwaysHide);
      expect(GStorage.setting.get(SettingBoxKey.btmProgressBehavior), BtmProgressBehavior.alwaysHide.index);
      expect(find.text('始终隐藏'), findsOneWidget);
      expect(_tileFocused(tester), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(Focus.of(tester.element(find.text('后一项'))).hasPrimaryFocus, isTrue);
    });
  }

  testWidgets('Back cancels without changing the preference and restores tile focus', (
    tester,
  ) async {
    await _mount(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.enter);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(_option(BtmProgressBehavior.alwaysHide), findsNothing);
    expect(Pref.btmProgressBehavior, BtmProgressBehavior.alwaysShow);
    expect(_tileFocused(tester), isTrue);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_option(BtmProgressBehavior.alwaysHide), findsOneWidget);
  });

  testWidgets('disabled popup remains inaccessible to pointer and remote activation', (
    tester,
  ) async {
    var selected = false;
    await _mount(tester, setting: PopupListTile<BtmProgressBehavior>(
      enabled: false,
      title: const Text('底部进度条展示'),
      value: () => (BtmProgressBehavior.alwaysShow, '始终展示'),
      itemBuilder: (_) => enumItemBuilder(BtmProgressBehavior.values),
      onSelected: (_, _) => selected = true,
    ));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(Focus.of(tester.element(find.text('后一项'))).hasPrimaryFocus, isTrue);
    await tester.tap(find.text('底部进度条展示'));
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_option(BtmProgressBehavior.alwaysHide), findsNothing);
    expect(selected, isFalse);
  });

  for (final isTv in [true, false]) {
    group('TV=$isTv pointer', () {
      setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, isTv));
      testWidgets('one tap opens one menu and the real setting remains writable', (
        tester,
      ) async {
        await _mount(tester);
        await tester.runAsync(
          () => tester.tap(find.text('底部进度条展示')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<BtmProgressBehavior>), findsNWidgets(4));
        await tester.runAsync(() async {
          await tester.tap(_option(BtmProgressBehavior.alwaysHide));
          await GStorage.setting.flush();
        });
        await tester.pumpAndSettle();
        expect(Pref.btmProgressBehavior, BtmProgressBehavior.alwaysHide);
        expect(_option(BtmProgressBehavior.alwaysHide), findsNothing);
        expect(find.text('始终隐藏'), findsOneWidget);
      });
    });
  }
}
