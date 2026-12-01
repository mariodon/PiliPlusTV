import 'dart:io';

import 'package:PiliPlus/common/widgets/remote_scroll_navigation.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/dynamics/widgets/dynamic_panel.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'piliplus-dynamic-media-',
    );
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
  });
  tearDown(Get.reset);
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final confirm in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets(
      'horizontal media detail opens its stream with ${confirm.keyLabel}',
      (
        tester,
      ) async {
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final item = DynamicItemModel.fromJson({
          'id_str': '100',
          'type': 'DYNAMIC_TYPE_LIVE',
          'modules': {
            'module_author': {'mid': 1, 'name': '主播'},
            'module_dynamic': {
              'major': {
                'type': 'MAJOR_TYPE_LIVE',
                'live': {'id': 42, 'title': '直播入口', 'live_state': 1},
              },
            },
          },
        });
        await tester.pumpWidget(
          GetMaterialApp(
            defaultTransition: Transition.noTransition,
            home: Scaffold(
              body: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
                },
                child: RemoteScrollNavigation(
                  child: SizedBox(
                    width: 600,
                    height: 300,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextButton(
                          autofocus: true,
                          onPressed: () => Get.back<void>(),
                          child: const Text('返回'),
                        ),
                        Expanded(
                          child: RemoteScrollNavigation(
                            readingController: scroll,
                            child: ListView(
                              controller: scroll,
                              children: [
                                DynamicPanel(
                                  item: item,
                                  isDetail: true,
                                  isDetailPortraitW: false,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            getPages: [
              GetPage(
                name: '/liveRoom',
                page: () => Scaffold(body: Text('直播间 ${Get.arguments}')),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        // Enter the reading pane's controls before activating its media target.
        expect(
          Focus.of(tester.element(find.byType(ListView))).hasPrimaryFocus,
          isTrue,
        );
        await tester.sendKeyEvent(confirm);
        await tester.pumpAndSettle();
        expect(
          Focus.of(tester.element(find.text('直播入口'))).hasPrimaryFocus,
          isTrue,
        );
        await tester.sendKeyEvent(confirm);
        await tester.pumpAndSettle();
        expect(Get.currentRoute, '/liveRoom');
        expect(find.text('直播间 42'), findsOneWidget);
      },
    );
  }
}
