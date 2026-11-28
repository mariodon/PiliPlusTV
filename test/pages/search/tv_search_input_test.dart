import 'dart:io';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/pages/search/view.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/pages/search_result/view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  // Keyword activation persists history; run its async continuation outside
  // the fake clock so Hive writes finish before the next test opens the box.
  await tester.runAsync(() => tester.sendKeyEvent(key));
  await tester.pumpAndSettle();
}

Future<void> _openSearch(WidgetTester tester, {String? text}) async {
  await tester.binding.setSurfaceSize(const Size(960, 540));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(GetMaterialApp(
    defaultTransition: Transition.noTransition,
    navigatorObservers: [FlutterSmartDialog.observer],
    builder: FlutterSmartDialog.init(builder: (_, child) => Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      },
      child: child!,
    )),
    home: Scaffold(body: TextButton(
      onPressed: () => Get.toNamed<void>(
        '/search',
        parameters: text == null ? null : {'text': text},
      ),
      child: const Text('打开搜索'),
    )),
    getPages: [
      GetPage(name: '/search', page: () => const SearchPage()),
      GetPage(name: '/searchResult', page: () => const SearchResultPage()),
    ],
  ));
  await tester.tap(find.text('打开搜索'));
  await tester.pumpAndSettle();
}

SearchText? _focusedHistory() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<SearchText>();

Future<String> _chooseHistory(WidgetTester tester) async {
  for (var i = 0; i < 6 && _focusedHistory() == null; i++) {
    await _press(tester, LogicalKeyboardKey.arrowDown);
  }
  final word = _focusedHistory();
  expect(word, isNotNull, reason: 'D-pad must leave the input and reach history');
  await _press(tester, LogicalKeyboardKey.select);
  expect(find.byType(SearchResultPage), findsOneWidget);
  expect(Get.parameters['keyword'], word!.text);
  return word.text;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late FocusHighlightStrategy previousHighlight;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-search-remote-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.historyWord = await Hive.openBox('historyWord');
    Request();
    Request.dio.interceptors
      ..clear()
      ..add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.resolve(Response<Map<String, dynamic>>(
          requestOptions: options,
          statusCode: 200,
          data: {'code': 0, 'data': {'numResults': 0, 'result': <dynamic>[]}},
        ));
      }));
  });

  setUp(() async {
    await GStorage.setting.putAll({
      SettingBoxKey.tvMode: true,
      SettingBoxKey.enableHotKey: false,
      SettingBoxKey.enableSearchRcmd: false,
      SettingBoxKey.searchSuggestion: false,
    });
    await GStorage.historyWord.put('cacheList', ['remote tutorial', 'flutter tv']);
    await GStorage.localCache.putAll({
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
      LocalCacheKey.mixinKey: '0123456789abcdef0123456789abcdef',
    });
    previousHighlight = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  });

  tearDown(() {
    Get.reset();
    FocusManager.instance.highlightStrategy = previousHighlight;
  });

  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets('TV ${key.keyLabel} enters input; Back exits editing before route', (
      tester,
    ) async {
      await _openSearch(tester);
      var field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.readOnly, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);
      await _press(tester, key);
      field = tester.widget<TextField>(find.byType(TextField));
      expect(field.readOnly, isFalse);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.enterText(find.byType(TextField), 'remote');
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(field.controller!.selection.baseOffset, 5);
      expect(field.focusNode!.hasFocus, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(field.focusNode!.hasFocus, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('打开搜索'), findsOneWidget);
    });
  }

  testWidgets('history opens results and Back restores its focus without keyboard', (
    tester,
  ) async {
    await _openSearch(tester);
    final word = await _chooseHistory(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsOneWidget);
    expect(_focusedHistory()?.text, word);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('duplicate history stays unique and focused through import and reorder', (
    tester,
  ) async {
    await tester.runAsync(() => GStorage.historyWord.put(
      'cacheList',
      ['same', 'same', 'other', 'same'],
    ));
    await _openSearch(tester);
    List<String> visibleHistory() => tester
        .widgetList<SearchText>(find.byType(SearchText))
        .map((word) => word.text)
        .toList();
    expect(visibleHistory(), ['same', 'other']);
    final firstSelected = await _chooseHistory(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_focusedHistory()?.text, firstSelected);

    await tester.tap(find.byTooltip('导入/导出历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('输入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField),
      '["same","same","other","same"]',
    );
    await tester.runAsync(() => tester.tap(find.text('确定')));
    await tester.pumpAndSettle();
    final dismissal = SmartDialog.dismiss(status: SmartStatus.toast);
    await tester.pumpAndSettle();
    await dismissal;
    expect(visibleHistory(), ['same', 'other']);
    expect(GStorage.historyWord.get('cacheList'), ['same', 'other']);

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'new');
    await tester.runAsync(
      () => tester.testTextInput.receiveAction(TextInputAction.search),
    );
    await tester.pumpAndSettle();
    expect(Get.parameters['keyword'], 'new');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(visibleHistory(), ['new', 'same', 'other']);

    for (var i = 0; i < 6 && _focusedHistory() == null; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(_focusedHistory(), isNotNull);
    for (var i = 0; i < 3 && _focusedHistory()?.text != 'other'; i++) {
      await _press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(_focusedHistory()?.text, 'other');
    await _press(tester, LogicalKeyboardKey.select);
    expect(Get.parameters['keyword'], 'other');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(visibleHistory(), ['other', 'new', 'same']);
    expect(GStorage.historyWord.get('cacheList'), ['other', 'new', 'same']);
    expect(_focusedHistory()?.text, 'other');
    expect(tester.testTextInput.isVisible, isFalse);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(Get.parameters['keyword'], 'other');
  });

  testWidgets('explicit keyword editing from results reopens input', (tester) async {
    await _openSearch(tester);
    final word = await _chooseHistory(tester);
    final title = find.descendant(of: find.byType(AppBar), matching: find.text(word));
    Focus.of(tester.element(title)).requestFocus();
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.select);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
    expect(field.readOnly, isFalse);
    expect(field.controller!.text, word);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('TV keyboard search submits text and returns to browse mode', (
    tester,
  ) async {
    await _openSearch(tester);
    await _press(tester, LogicalKeyboardKey.enter);
    await tester.enterText(find.byType(TextField), 'typed keyword');
    await tester.runAsync(
      () => tester.testTextInput.receiveAction(TextInputAction.search),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SearchResultPage), findsOneWidget);
    expect(Get.parameters['keyword'], 'typed keyword');
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('prefilled TV search opens the existing keyword for editing', (
    tester,
  ) async {
    await _openSearch(tester, text: 'existing keyword');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'existing keyword');
    expect(field.focusNode!.hasFocus, isTrue);
    expect(field.readOnly, isFalse);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  group('phone', () {
    setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, false));

    testWidgets('search still enters editable input automatically', (tester) async {
      await _openSearch(tester);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.readOnly, isFalse);
      expect(tester.testTextInput.isVisible, isTrue);
    });
  });
}
