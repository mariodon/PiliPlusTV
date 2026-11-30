import 'dart:io';

import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/main/widgets/home_navigation.dart';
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

Future<Directory> initVideoMenuStorage() async {
  final directory = await Directory.systemTemp.createTemp(
    'piliplus-home-menu-',
  );
  Hive.init(directory.path);
  GStorage.setting = await Hive.openBox('setting');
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
  await GStorage.setting.put(SettingBoxKey.tvMode, true);
  return directory;
}

RcmdVideoItemModel video(int id) => RcmdVideoItemModel.fromJson({
  'id': id,
  'bvid': 'BV1xx411c7m$id',
  'title': 'Video $id',
  'goto': 'av',
  'duration': 120,
  'pubdate': 0,
  'owner': {'mid': id, 'name': 'Owner $id'},
  'stat': {'view': 1, 'danmaku': 0},
});

Widget videoMenuApp({FocusNode? settingsFocus}) => GetMaterialApp(
  defaultTransition: Transition.noTransition,
  builder: (context, child) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
    },
    child: FlutterSmartDialog.init()(context, child),
  ),
  navigatorObservers: [FlutterSmartDialog.observer],
  home: Scaffold(
    body: HomeNavigation(
      fallbackFocusNode: settingsFocus,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HomeSettingsButton(focusNode: settingsFocus),
            const SizedBox(width: 16),
            for (var id = 1; id <= 2; id++)
              SizedBox(
                width: 240,
                height: 230,
                child: VideoCardV(videoItem: video(id)),
              ),
          ],
        ),
      ),
    ),
  ),
  getPages: [
    GetPage(
      name: '/setting',
      page: () => const Scaffold(body: Text('Settings route')),
    ),
    GetPage(
      name: '/member',
      page: () => Scaffold(body: Text('Member ${Get.parameters['mid']}')),
    ),
  ],
);

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async => directory = await initVideoMenuStorage());
  setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, true));
  tearDown(Get.reset);
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  Future<FocusNode> selectSecondVideo(WidgetTester tester) async {
    final settingsFocus = FocusNode();
    addTearDown(settingsFocus.dispose);
    await tester.pumpWidget(videoMenuApp(settingsFocus: settingsFocus));
    await tester.pumpAndSettle();
    final selected = Focus.of(tester.element(find.text('Video 2')))
      ..requestFocus();
    await tester.pump();
    expect(selected.hasPrimaryFocus, isTrue);
    return selected;
  }

  testWidgets(
    'Menu opens the selected video actions once and Back restores its focus',
    (tester) async {
      final selected = await selectSecondVideo(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('BV1xx411c7m2'), findsOneWidget);
      expect(find.text('访问：Owner 2'), findsOneWidget);
      expect(find.text('访问：Owner 1'), findsNothing);
      expect(find.text('不感兴趣'), findsOneWidget);
      expect(find.text('Settings route'), findsNothing);
      expect(selected.hasFocus, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem), findsNothing);
      expect(selected.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('访问：Owner 2'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    },
  );

  for (final confirm in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets(
      'remote directions and ${confirm.keyLabel} execute the selected video menu action',
      (tester) async {
        await selectSecondVideo(tester);
        await press(tester, LogicalKeyboardKey.contextMenu);
        final ownerAction = Focus.of(tester.element(find.text('访问：Owner 2')));
        for (var i = 0; i < 6 && !ownerAction.hasPrimaryFocus; i++) {
          await press(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(ownerAction.hasPrimaryFocus, isTrue);
        await press(tester, confirm);
        expect(find.text('Member 2'), findsOneWidget);
        expect(find.text('Settings route'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('a covering dialog blocks Menu even if the card retains focus', (
    tester,
  ) async {
    final selected = await selectSecondVideo(tester);
    showDialog<void>(
      context: tester.element(find.text('Video 2')),
      requestFocus: false,
      builder: (_) => const AlertDialog(content: Text('Covering dialog')),
    );
    await tester.pumpAndSettle();
    expect(selected.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Covering dialog'), findsOneWidget);
    expect(find.text('访问：Owner 2'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('访问：Owner 2'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('a SmartDialog overlay blocks the focused card Menu', (
    tester,
  ) async {
    final selected = await selectSecondVideo(tester);
    SmartDialog.show(
      builder: (_) => const Material(child: Text('Covering overlay')),
    );
    await tester.pumpAndSettle();
    selected.requestFocus();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('Covering overlay'), findsOneWidget);
    expect(find.text('访问：Owner 2'), findsNothing);
    final dismissal = SmartDialog.dismiss(force: true);
    await tester.pumpAndSettle();
    await dismissal;
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('访问：Owner 2'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'phone cards retain their three-dot tap without a TV Menu shortcut',
    (tester) async {
      await tester.runAsync(
        () => GStorage.setting.put(SettingBoxKey.tvMode, false),
      );
      await selectSecondVideo(tester);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('访问：Owner 2'), findsNothing);
      expect(find.text('Settings route'), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(VideoCardV).last,
          matching: find.byIcon(Icons.more_vert_outlined),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('访问：Owner 2'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'a recycled card keeps the video selected before its CID request',
    (tester) async {
      final current = ValueNotifier(video(1));
      addTearDown(current.dispose);
      (RequestOptions, RequestInterceptorHandler)? pending;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.queryParameters['bvid'] == 'BV1xx411c7m1') {
            pending = (options, handler);
          } else {
            handler.next(options);
          }
        },
      );
      Request.dio.interceptors.insert(0, interceptor);
      addTearDown(() => Request.dio.interceptors.remove(interceptor));
      await tester.pumpWidget(
        GetMaterialApp(
          defaultTransition: Transition.noTransition,
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: current,
              builder: (_, item, _) => Center(
                child: SizedBox(
                  width: 240,
                  height: 230,
                  child: VideoCardV(videoItem: item),
                ),
              ),
            ),
          ),
          getPages: [
            GetPage(
              name: '/videoV',
              page: () =>
                  Scaffold(body: Text(Get.arguments['title'] as String)),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video 1'));
      await tester.pumpAndSettle();
      expect(pending, isNotNull);
      current.value = video(2);
      await tester.pumpAndSettle();
      expect(find.text('Video 2'), findsOneWidget);
      final (options, handler) = pending!;
      handler.resolve(
        Response(
          requestOptions: options,
          statusCode: 200,
          data: const {
            'code': 0,
            'data': [
              {'cid': 101, 'page': 1, 'part': 'Part 1', 'duration': 120},
            ],
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(Get.currentRoute, '/videoV');
      expect(Get.arguments, containsPair('aid', 1));
      expect(Get.arguments, containsPair('bvid', 'BV1xx411c7m1'));
      expect(Get.arguments, containsPair('cid', 101));
      expect(find.text('Video 1'), findsOneWidget);
    },
  );
}
