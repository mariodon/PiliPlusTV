import 'dart:io';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/pages/search_panel/pgc/view.dart';
import 'package:PiliPlus/pages/search_result/view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _keyword = '遥控器搜索';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Finder _tab(String label) => find.descendant(
  of: find.byType(TabBar),
  matching: find.textContaining(label),
);

bool _hasFocus(WidgetTester tester, Finder child) =>
    Focus.of(tester.element(child)).hasPrimaryFocus;

Future<void> _openResults(
  WidgetTester tester, {
  bool fromSearch = true,
  ValueChanged<bool?>? onResult,
}) async {
  await tester.binding.setSurfaceSize(const Size(960, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    GetMaterialApp(
      defaultTransition: Transition.noTransition,
      builder: (context, child) => Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        },
        child: child!,
      ),
      home: Scaffold(
        body: TextButton(
          onPressed: () async {
            final result = await Get.toNamed(
              '/searchResult',
              parameters: {'keyword': _keyword},
              arguments: {'fromSearch': fromSearch, 'initIndex': 1},
            );
            onResult?.call(result);
          },
          child: const Text('打开结果'),
        ),
      ),
      getPages: [
        GetPage(name: '/searchResult', page: () => const SearchResultPage()),
        GetPage(
          name: '/search',
          page: () => Scaffold(body: Text('编辑:${Get.parameters['text']}')),
        ),
      ],
    ),
  );
  await tester.tap(find.text('打开结果'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late FocusHighlightStrategy previousHighlight;
  final requests = <String>[];

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-result-remote-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    Request();
    // Only the HTTP boundary is replaced. The actual page, tab controller,
    // panels, response parsing and directional focus traversal run unchanged.
    Request.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options.queryParameters['search_type'] as String);
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'code': 0,
                  'data': {'numResults': 0, 'result': <dynamic>[]},
                },
              ),
            );
          },
        ),
      );
  });

  setUp(() async {
    requests.clear();
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
    await GStorage.localCache.putAll({
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
      LocalCacheKey.mixinKey: '0123456789abcdef0123456789abcdef',
    });
    previousHighlight = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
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
    testWidgets('D-pad reaches keyword and ${key.keyLabel} requests editing', (
      tester,
    ) async {
      bool? result;
      await _openResults(tester, onResult: (value) => result = value);
      Focus.of(tester.element(_tab('番剧'))).requestFocus();
      await tester.pump();

      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_hasFocus(tester, find.text(_keyword)), isTrue);
      await _press(tester, key);

      expect(find.byType(SearchResultPage), findsNothing);
      expect(find.text('打开结果'), findsOneWidget);
      expect(result, isTrue);
    });
  }

  testWidgets('keyword opens search with its text from a direct result route', (
    tester,
  ) async {
    await _openResults(tester, fromSearch: false);
    Focus.of(tester.element(_tab('番剧'))).requestFocus();
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.arrowUp);
    await _press(tester, LogicalKeyboardKey.select);

    expect(Uri.parse(Get.currentRoute).path, '/search');
    expect(find.text('编辑:$_keyword'), findsOneWidget);
  });

  testWidgets('focused category differs from selection and can enter content', (
    tester,
  ) async {
    await _openResults(tester);
    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    Focus.of(tester.element(_tab('番剧'))).requestFocus();
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.arrowRight);

    expect(_hasFocus(tester, _tab('影视')), isTrue);
    expect(tabBar.controller!.index, 1);
    final focusedColor = tabBar.overlayColor!.resolve({WidgetState.focused});
    expect(focusedColor, isNot(Colors.transparent));
    expect(focusedColor, isNot(tabBar.overlayColor!.resolve({})));
    expect(focusedColor, isNot((tabBar.indicator as BoxDecoration).color));

    await _press(tester, LogicalKeyboardKey.select);
    expect(tabBar.controller!.index, 2);
    expect(_hasFocus(tester, _tab('影视')), isTrue);
    expect(requests, contains('media_ft'));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SearchPgcPanel && widget.searchType.name == 'media_ft',
      ),
      findsOneWidget,
    );

    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_hasFocus(tester, find.text('点击重试')), isTrue);

    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TabBar>(),
      isNotNull,
    );
  });

  group('phone', () {
    setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, false));

    testWidgets('retains transparent tab overlay and tappable keyword', (
      tester,
    ) async {
      bool? result;
      await _openResults(tester, onResult: (value) => result = value);
      final tabBar = tester.widget<TabBar>(find.byType(TabBar));
      expect(
        tabBar.overlayColor!.resolve({WidgetState.focused}),
        Colors.transparent,
      );
      await tester.tap(find.text(_keyword));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });
}
