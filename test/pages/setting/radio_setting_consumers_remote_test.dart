import 'dart:io';

import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/pages/setting/models/extra_settings.dart';
import 'package:PiliPlus/pages/setting/pages/display_mode.dart';
import 'package:PiliPlus/pages/setting/widgets/select_dialog.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _mode60 = DisplayMode(id: 1, width: 1920, height: 1080, refreshRate: 60);
const _mode120 = DisplayMode(id: 2, width: 1920, height: 1080, refreshRate: 120);
const _displayChannel = MethodChannel('flutter_display_mode');

bool _focused(WidgetTester tester, Finder text) =>
    Focus.of(tester.element(text)).hasPrimaryFocus;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.runAsync(() async {
    await tester.sendKeyEvent(
      key,
      physicalKey: key == LogicalKeyboardKey.goBack
          ? PhysicalKeyboardKey.escape
          : null,
    );
    await GStorage.setting.flush();
  });
  await tester.pumpAndSettle();
}

Future<void> _mount(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(960, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.runAsync(() => tester.pumpWidget(MaterialApp(
    builder: FlutterSmartDialog.init(),
    navigatorObservers: [FlutterSmartDialog.observer],
    home: Scaffold(body: child),
  )));
  await tester.pumpAndSettle();
}

Future<void> _openFavorites(WidgetTester tester) async {
  await _mount(
    tester,
    Center(
      child: Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => showDefaultFavoriteDialog(context, [
            FavFolderInfo(id: 11, title: '收藏一'),
            FavFolderInfo(id: 22, title: '收藏二'),
            FavFolderInfo(id: 33, title: '收藏三'),
          ]),
          child: const Text('默认收藏夹'),
        ),
      ),
    ),
  );
  await _press(tester, LogicalKeyboardKey.enter);
}

Future<void> _dismissToast(WidgetTester tester) async {
  final dismissal = SmartDialog.dismiss(status: SmartStatus.toast);
  await tester.pumpAndSettle();
  await dismissal;
}

Future<void> _settleDisplay(WidgetTester tester) async {
  // Build and activate in the real async zone: native refresh timers write Hive.
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await GStorage.setting.flush();
  });
  await tester.pumpAndSettle();
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-radio-consumers-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });
  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.tvMode: true,
      SettingBoxKey.quickFavId: 22,
      SettingBoxKey.displayMode: _mode60.toString(),
    });
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets('activation alone persists a navigated default favorite', (
    tester,
  ) async {
    final writes = <BoxEvent>[];
    final subscription = GStorage.setting
        .watch(key: SettingBoxKey.quickFavId)
        .listen(writes.add);
    addTearDown(subscription.cancel);
    await _openFavorites(tester);
    expect(_focused(tester, find.text('收藏二')), isTrue);
    for (final movement in [
      (LogicalKeyboardKey.arrowUp, '收藏一'),
      (LogicalKeyboardKey.arrowDown, '收藏二'),
      (LogicalKeyboardKey.arrowRight, '收藏三'),
      (LogicalKeyboardKey.arrowLeft, '收藏二'),
      (LogicalKeyboardKey.arrowDown, '收藏三'),
    ]) {
      await _press(tester, movement.$1);
      expect(find.byType(SelectDialog<int>), findsOneWidget);
      expect(_focused(tester, find.text(movement.$2)), isTrue);
      expect(Pref.quickFavId, 22);
      expect(writes, isEmpty);
    }
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SelectDialog<int>), findsNothing);
    expect(Pref.quickFavId, 33);
    expect(writes, hasLength(1));
    expect(writes.single.value, 33);
    expect(_focused(tester, find.text('默认收藏夹')), isTrue);
    await _dismissToast(tester);
  });

  testWidgets('Back cancels favorite changes; activating current folder clears it', (
    tester,
  ) async {
    await _openFavorites(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.goBack);
    expect(Pref.quickFavId, 22);
    expect(_focused(tester, find.text('默认收藏夹')), isTrue);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_focused(tester, find.text('收藏二')), isTrue);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.byType(SelectDialog<int>), findsNothing);
    expect(Pref.quickFavId, isNull);
    await _dismissToast(tester);
  });

  group('phone favorite', () {
    setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, false));

    for (final selection in [('收藏一', 11), ('收藏二', null)]) {
      testWidgets('touching ${selection.$1} preserves favorite toggle behavior', (
        tester,
      ) async {
        await _openFavorites(tester);
        expect(find.byType(RadioListTile<int>), findsNWidgets(3));
        await tester.runAsync(() => tester.tap(find.text(selection.$1)));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(Pref.quickFavId, selection.$2);
        await _dismissToast(tester);
      });
    }
  });

  group('display mode native boundary', () {
    late int preferred;
    late List<int> changes;
    final modes = [DisplayMode.auto, _mode60, _mode120];

    Map<String, Object> json(DisplayMode mode) => {
      'id': mode.id,
      'width': mode.width,
      'height': mode.height,
      'refreshRate': mode.refreshRate,
    };

    setUp(() {
      preferred = 1;
      changes = [];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _displayChannel,
        (call) async {
          switch (call.method) {
            case 'getSupportedModes':
              return [_mode60, _mode120].map(json).toList();
            case 'getPreferredMode':
              return json(modes[preferred]);
            case 'getActiveMode':
              return json(_mode60);
            case 'setPreferredMode':
              preferred = (call.arguments as Map)['mode'] as int;
              changes.add(preferred);
              return null;
            default:
              throw UnsupportedError(call.method);
          }
        },
      );
    });
    tearDown(() {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_displayChannel, null);
    });

    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.gameButtonA,
    ]) {
      testWidgets('${key.keyLabel} applies mode only after explicit activation', (
        tester,
      ) async {
        await _mount(tester, const SetDisplayMode());
        await _settleDisplay(tester);
        expect(changes, [1]); // The existing initialization reapplies saved mode.
        changes.clear();
        expect(_focused(tester, find.textContaining('#1 ')), isTrue);
        for (final movement in [
          (LogicalKeyboardKey.arrowDown, '#2 '),
          (LogicalKeyboardKey.arrowUp, '#1 '),
          (LogicalKeyboardKey.arrowRight, '#2 '),
          (LogicalKeyboardKey.arrowLeft, '#1 '),
          (LogicalKeyboardKey.arrowDown, '#2 '),
        ]) {
          await tester.sendKeyEvent(movement.$1);
          await tester.pumpAndSettle();
          expect(_focused(tester, find.textContaining(movement.$2)), isTrue);
          expect(changes, isEmpty);
          expect(GStorage.setting.get(SettingBoxKey.displayMode), _mode60.toString());
        }
        await tester.runAsync(() => tester.sendKeyEvent(key));
        await _settleDisplay(tester);
        expect(changes, [2]);
        expect(GStorage.setting.get(SettingBoxKey.displayMode), _mode120.toString());
        final selected = tester.widget<ListTile>(find.ancestor(
          of: find.textContaining('#2 '),
          matching: find.byType(ListTile),
        ));
        expect(selected.selected, isTrue);
      });
    }

    group('phone touch', () {
      setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, false));

      testWidgets('native mode radio remains directly tappable', (tester) async {
        await _mount(tester, const SetDisplayMode());
        await _settleDisplay(tester);
        expect(changes, [1]);
        changes.clear();
        expect(find.byType(RadioListTile<DisplayMode>), findsNWidgets(3));
        await tester.runAsync(() => tester.tap(find.textContaining('#2 ')));
        await _settleDisplay(tester);
        expect(changes, [2]);
        expect(GStorage.setting.get(SettingBoxKey.displayMode), _mode120.toString());
      });
    });
  });
}
