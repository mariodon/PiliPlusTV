import 'dart:io';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/dynamics/widgets/dynamic_panel.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

DynamicItemModel dynamicItem(int id) => DynamicItemModel.fromJson({
  'id_str': '$id',
  'type': 'DYNAMIC_TYPE_WORD',
  'basic': {'comment_type': 17, 'comment_id_str': '$id'},
  'modules': {
    'module_author': {'mid': id, 'name': 'Author $id'},
    'module_dynamic': {
      'desc': {
        'text': 'Dynamic $id',
        'rich_text_nodes': [
          {'type': 'RICH_TEXT_NODE_TYPE_TEXT', 'text': 'Dynamic $id'},
        ],
      },
    },
    'module_stat': {
      'forward': {'count': 0},
      'comment': {'count': 0},
      'like': {'count': 0, 'status': false},
    },
  },
});

Widget dynamicMenuApp({bool isSave = false, VoidCallback? onUnhandledMenu}) =>
    GetMaterialApp(
      defaultTransition: Transition.noTransition,
      navigatorObservers: [FlutterSmartDialog.observer],
      builder: (context, child) => Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        },
        child: FlutterSmartDialog.init()(context, child),
      ),
      home: Scaffold(
        body: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event.logicalKey == LogicalKeyboardKey.contextMenu) {
              if (event is KeyDownEvent) onUnhandledMenu?.call();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final id in [1, 2])
                Expanded(
                  child: DynamicPanel(item: dynamicItem(id), isSave: isSave),
                ),
            ],
          ),
        ),
      ),
    );

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<FocusNode> focusCard(WidgetTester tester, int id) async {
  final node = Focus.of(tester.element(find.text('Author $id')))
    ..requestFocus();
  await tester.pump();
  expect(node.hasPrimaryFocus, isTrue);
  return node;
}

Future<void> closeMenu(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(find.text('保存动态'), findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-dynamic-menu-');
    Hive.init(directory.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    Request();
    Request.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: const {
              'code': 0,
              'data': {'b_3': 'test-buvid3', 'b_4': 'test-buvid4'},
            },
          ),
        ),
      ),
    );
    await Accounts.init();
  });
  setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, true));
  tearDown(Get.reset);
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets('Menu opens only the focused card and Back restores focus', (
    tester,
  ) async {
    await tester.pumpWidget(dynamicMenuApp());
    await tester.pumpAndSettle();
    for (final id in [2, 1]) {
      final selected = await focusCard(tester, id);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('临时屏蔽：Author $id'), findsOneWidget);
      expect(find.text('临时屏蔽：Author ${3 - id}'), findsNothing);
      expect(find.text('保存动态'), findsOneWidget);
      expect(selected.hasFocus, isFalse);
      await closeMenu(tester);
      expect(selected.hasPrimaryFocus, isTrue);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('保存动态'), findsNothing);
    }
  });

  testWidgets('Menu bubbles from the internal more button', (tester) async {
    await tester.pumpWidget(dynamicMenuApp());
    await tester.pumpAndSettle();
    final button = find.byTooltip('更多').last;
    final selected = Focus.of(
      tester.element(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.more_vert_outlined),
        ),
      ),
    )..requestFocus();
    await tester.pump();
    expect(selected.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('临时屏蔽：Author 2'), findsOneWidget);
    await closeMenu(tester);
    expect(selected.hasPrimaryFocus, isTrue);

    var handled = 0;
    selected.onKeyEvent = (_, event) {
      if (event.logicalKey == LogicalKeyboardKey.contextMenu) {
        if (event is KeyDownEvent) handled++;
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(handled, 1);
    expect(find.text('保存动态'), findsNothing);
  });

  for (final confirm in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets('directions reach Cancel and ${confirm.keyLabel} closes it', (
      tester,
    ) async {
      await tester.pumpWidget(dynamicMenuApp());
      await tester.pumpAndSettle();
      final selected = await focusCard(tester, 2);
      await press(tester, LogicalKeyboardKey.contextMenu);
      final cancel = Focus.of(tester.element(find.text('取消')));
      for (var i = 0; i < 10 && !cancel.hasPrimaryFocus; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(cancel.hasPrimaryFocus, isTrue);
      await press(tester, confirm);
      expect(find.text('保存动态'), findsNothing);
      expect(selected.hasPrimaryFocus, isTrue);
    });
  }

  testWidgets('a native dialog retaining card focus blocks Menu', (
    tester,
  ) async {
    await tester.pumpWidget(dynamicMenuApp());
    await tester.pumpAndSettle();
    final selected = await focusCard(tester, 2);
    showDialog<void>(
      context: tester.element(find.text('Author 2')),
      requestFocus: false,
      builder: (_) => const AlertDialog(content: Text('Covering dialog')),
    );
    await tester.pumpAndSettle();
    expect(selected.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Covering dialog'), findsOneWidget);
    expect(find.text('保存动态'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('临时屏蔽：Author 2'), findsOneWidget);
    await closeMenu(tester);
  });

  testWidgets('a SmartDialog overlay blocks Menu', (tester) async {
    await tester.pumpWidget(dynamicMenuApp());
    await tester.pumpAndSettle();
    final selected = await focusCard(tester, 2);
    SmartDialog.show(
      builder: (_) => const Material(child: Text('Covering overlay')),
    );
    await tester.pumpAndSettle();
    selected.requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Covering overlay'), findsOneWidget);
    expect(find.text('保存动态'), findsNothing);
    final dismissal = SmartDialog.dismiss(force: true);
    await tester.pumpAndSettle();
    await dismissal;
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('临时屏蔽：Author 2'), findsOneWidget);
    await closeMenu(tester);
  });

  testWidgets('phone Menu is not intercepted and touch still opens the menu', (
    tester,
  ) async {
    await tester.runAsync(
      () => GStorage.setting.put(SettingBoxKey.tvMode, false),
    );
    var unhandled = 0;
    await tester.pumpWidget(dynamicMenuApp(onUnhandledMenu: () => unhandled++));
    await tester.pumpAndSettle();
    await focusCard(tester, 2);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(unhandled, 1);
    expect(find.text('保存动态'), findsNothing);
    await tester.tap(find.byTooltip('更多').last);
    await tester.pumpAndSettle();
    expect(find.text('临时屏蔽：Author 2'), findsOneWidget);
    await closeMenu(tester);
    await tester.longPress(find.text('Author 2'));
    await tester.pumpAndSettle();
    expect(find.text('临时屏蔽：Author 2'), findsOneWidget);
    await closeMenu(tester);
  });

  testWidgets('save rendering has neither a more button nor a Menu shortcut', (
    tester,
  ) async {
    var unhandled = 0;
    await tester.pumpWidget(
      dynamicMenuApp(
        isSave: true,
        onUnhandledMenu: () => unhandled++,
      ),
    );
    await tester.pumpAndSettle();
    await focusCard(tester, 2);
    expect(find.byTooltip('更多'), findsNothing);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(unhandled, 1);
    expect(find.text('保存动态'), findsNothing);
  });
}
