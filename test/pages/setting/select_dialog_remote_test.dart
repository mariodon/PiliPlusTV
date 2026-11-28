import 'dart:io';

import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/pages/setting/models/recommend_settings.dart';
import 'package:PiliPlus/pages/setting/widgets/select_dialog.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  // Real recommendation callbacks write Hive after the dialog completes.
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

Finder _dialogText(String label) => find.descendant(
  of: find.byType(SelectDialog<RcmdSource>),
  matching: find.text(label),
);

bool _focused(WidgetTester tester, Finder text) =>
    Focus.of(tester.element(text)).hasPrimaryFocus;

ListTile _option(WidgetTester tester, RcmdSource source) => tester.widget<ListTile>(
  find.ancestor(of: _dialogText(source.label), matching: find.byType(ListTile)),
);

Future<void> _mount(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(960, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    builder: FlutterSmartDialog.init(),
    navigatorObservers: [FlutterSmartDialog.observer],
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 640, child: child),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _mountRecommendation(WidgetTester tester) => _mount(
  tester,
  Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextButton(autofocus: true, onPressed: () {}, child: const Text('前一项')),
      recommendSettings.first.widget,
      TextButton(onPressed: () {}, child: const Text('后一项')),
    ],
  ),
);

Future<void> _openRecommendation(WidgetTester tester) async {
  await _mountRecommendation(tester);
  await _press(tester, LogicalKeyboardKey.arrowDown);
  expect(_focused(tester, find.text('首页推荐来源')), isTrue);
  await _press(tester, LogicalKeyboardKey.enter);
  expect(find.byType(SelectDialog<RcmdSource>), findsOneWidget);
}

Future<void> _dismissToast(WidgetTester tester) async {
  final dismissal = SmartDialog.dismiss(status: SmartStatus.toast);
  await tester.pumpAndSettle();
  await dismissal;
}

Future<void> _mountDialog(
  WidgetTester tester,
  List<int?> results, {
  int? value = 2,
  bool toggleable = false,
}) => _mount(
  tester,
  Builder(
    builder: (context) => TextButton(
      autofocus: true,
      onPressed: () async {
        results.add(await showDialog<int>(
          context: context,
          builder: (_) => SelectDialog<int>(
            title: '选择数值',
            value: value,
            values: const [(1, '一'), (2, '二'), (3, '三')],
            toggleable: toggleable,
            subtitleBuilder: (_, index, value) => Text('说明 $index / $value'),
          ),
        ));
      },
      child: const Text('打开'),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-select-dialog-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });
  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.tvMode: true,
      SettingBoxKey.rcmdSource: RcmdSource.web.index,
      SettingBoxKey.appRcmd: false,
    });
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  ]) {
    testWidgets('${key.keyLabel} commits recommendation only after navigation', (
      tester,
    ) async {
      final writes = <BoxEvent>[];
      final subscription = GStorage.setting
          .watch(key: SettingBoxKey.rcmdSource)
          .listen(writes.add);
      addTearDown(subscription.cancel);
      await _openRecommendation(tester);
      expect(_focused(tester, _dialogText(RcmdSource.web.label)), isTrue);
      expect(_option(tester, RcmdSource.web).selected, isTrue);
      expect(find.textContaining('沿用公开的网页推荐接口'), findsOneWidget);

      for (final movement in [
        (LogicalKeyboardKey.arrowUp, RcmdSource.app),
        (LogicalKeyboardKey.arrowDown, RcmdSource.web),
        (LogicalKeyboardKey.arrowRight, RcmdSource.desktop),
        (LogicalKeyboardKey.arrowLeft, RcmdSource.web),
        (LogicalKeyboardKey.arrowDown, RcmdSource.desktop),
      ]) {
        await _press(tester, movement.$1);
        expect(find.byType(SelectDialog<RcmdSource>), findsOneWidget);
        expect(_focused(tester, _dialogText(movement.$2.label)), isTrue);
        expect(_option(tester, RcmdSource.web).selected, isTrue);
        expect(_option(tester, RcmdSource.desktop).selected, isFalse);
        expect(Pref.rcmdSource, RcmdSource.web);
        expect(GStorage.setting.get(SettingBoxKey.appRcmd), isFalse);
        expect(writes, isEmpty);
      }

      await _press(tester, key);
      expect(find.byType(SelectDialog<RcmdSource>), findsNothing);
      expect(Pref.rcmdSource, RcmdSource.desktop);
      expect(GStorage.setting.get(SettingBoxKey.rcmdSource), RcmdSource.desktop.index);
      expect(writes, hasLength(1));
      expect(writes.single.value, RcmdSource.desktop.index);
      expect(find.text(RcmdSource.desktop.label), findsOneWidget);
      expect(_focused(tester, find.text('首页推荐来源')), isTrue);
      await _dismissToast(tester);
    });
  }

  for (final key in [LogicalKeyboardKey.escape, LogicalKeyboardKey.goBack]) {
    testWidgets('${key.keyLabel} cancels recommendation and restores opener', (
      tester,
    ) async {
      await _openRecommendation(tester);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      final physicalKey = key == LogicalKeyboardKey.goBack
          ? PhysicalKeyboardKey.escape
          : null;
      await tester.sendKeyDownEvent(key, physicalKey: physicalKey);
      await tester.pump();
      expect(find.byType(SelectDialog<RcmdSource>), findsOneWidget);
      await tester.sendKeyUpEvent(key, physicalKey: physicalKey);
      await tester.pumpAndSettle();
      expect(find.byType(SelectDialog<RcmdSource>), findsNothing);
      expect(Pref.rcmdSource, RcmdSource.web);
      expect(_focused(tester, find.text('首页推荐来源')), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(_focused(tester, _dialogText(RcmdSource.web.label)), isTrue);
      await _press(tester, key);
    });
  }

  for (final toggleable in [false, true]) {
    testWidgets('selected option confirms once with toggleable=$toggleable', (
      tester,
    ) async {
      final results = <int?>[];
      await _mountDialog(tester, results, toggleable: toggleable);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(_focused(tester, find.text('二')), isTrue);
      expect(find.text('说明 1 / 2'), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.select);
      expect(find.byType(SelectDialog<int>), findsNothing);
      expect(results, [2]);
      expect(_focused(tester, find.text('打开')), isTrue);
    });
  }

  for (final value in <int?>[null, 99]) {
    testWidgets('missing selection $value focuses first and Back returns null', (
      tester,
    ) async {
      final results = <int?>[];
      await _mountDialog(tester, results, value: value);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(_focused(tester, find.text('一')), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focused(tester, find.text('二')), isTrue);
      expect(results, isEmpty);
      await _press(tester, LogicalKeyboardKey.goBack);
      expect(results, [null]);
      expect(_focused(tester, find.text('打开')), isTrue);
    });
  }

  group('phone touch', () {
    setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, false));

    testWidgets('real recommendation radio tap persists and closes', (tester) async {
      await _mountRecommendation(tester);
      await tester.runAsync(() => tester.tap(find.text('首页推荐来源')));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<RcmdSource>), findsNWidgets(3));
      expect(find.textContaining('沿用公开的网页推荐接口'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(_dialogText(RcmdSource.app.label));
        await GStorage.setting.flush();
      });
      await tester.pumpAndSettle();
      expect(find.byType(SelectDialog<RcmdSource>), findsNothing);
      expect(Pref.rcmdSource, RcmdSource.app);
      expect(GStorage.setting.get(SettingBoxKey.appRcmd), isTrue);
      expect(find.text(RcmdSource.app.label), findsOneWidget);
      await _dismissToast(tester);
    });

    for (final toggleable in [false, true]) {
      testWidgets('current radio touch preserves toggleable=$toggleable behavior', (
        tester,
      ) async {
        final results = <int?>[];
        await _mountDialog(tester, results, toggleable: toggleable);
        await tester.tap(find.text('打开'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('二'));
        await tester.pumpAndSettle();
        if (toggleable) {
          expect(find.byType(SelectDialog<int>), findsNothing);
          expect(results, [2]);
        } else {
          expect(find.byType(SelectDialog<int>), findsOneWidget);
          expect(results, isEmpty);
          await tester.tap(find.text('三'));
          await tester.pumpAndSettle();
          expect(results, [3]);
        }
      });
    }
  });
}
