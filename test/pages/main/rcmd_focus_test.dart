import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/main/widgets/home_navigation.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/pages/rcmd/view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _DelayedRcmdController extends RcmdController {
  _DelayedRcmdController(this.response);

  final Future<LoadingState> response;

  @override
  Future<LoadingState> customGetData() => page == 0
      ? response
      : Future.value(const Success(<RcmdVideoItemModel>[]));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-rcmd-focus-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.tvMode: true,
      SettingBoxKey.showRefreshFAB: false,
    });
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final covering in ['settings', 'dialog', 'overlay']) {
    testWidgets('delayed recommendations preserve $covering focus', (tester) async {
      final response = Completer<LoadingState>();
      Get.put<RcmdController>(_DelayedRcmdController(response.future));
      final settingsFocus = FocusNode();
      final coveringFocus = FocusNode();
      addTearDown(settingsFocus.dispose);
      addTearDown(coveringFocus.dispose);
      var activations = 0;

      Widget coveringAction() => TextButton(
        autofocus: true,
        focusNode: coveringFocus,
        onPressed: () => activations++,
        child: const Text('Covering action'),
      );

      await tester.pumpWidget(GetMaterialApp(
        defaultTransition: Transition.noTransition,
        builder: FlutterSmartDialog.init(),
        navigatorObservers: [FlutterSmartDialog.observer],
        home: Scaffold(
          body: HomeNavigation(
            fallbackFocusNode: settingsFocus,
            child: Row(
              children: [
                HomeSettingsButton(focusNode: settingsFocus),
                const Expanded(
                  child: HomeNavigationPage(active: true, child: RcmdPage()),
                ),
              ],
            ),
          ),
        ),
        getPages: [
          GetPage(
            name: '/setting',
            page: () => Scaffold(body: Center(child: coveringAction())),
          ),
        ],
      ));
      // The real loading skeleton animates continuously until data arrives.
      await tester.pump();
      expect(settingsFocus.hasPrimaryFocus, isTrue);
      expect(find.byType(VideoCardV), findsNothing);

      switch (covering) {
        case 'settings':
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        case 'dialog':
          unawaited(showDialog<void>(
            context: tester.element(find.byType(RcmdPage)),
            builder: (_) => AlertDialog(content: coveringAction()),
          ));
        case 'overlay':
          unawaited(SmartDialog.show<void>(
            builder: (_) => Material(child: coveringAction()),
          ));
      }
      await tester.pump();
      if (covering == 'overlay') coveringFocus.requestFocus();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(coveringFocus.hasPrimaryFocus, isTrue);

      response.complete(Success([
        RcmdVideoItemModel.fromJson({
          'id': 1,
          'bvid': 'BV1xx411c7mD',
          'title': 'Delayed recommendation',
          'goto': 'picture',
          'duration': 0,
          'pubdate': 0,
          'owner': {'mid': 1, 'name': 'Author'},
          'stat': {'view': 1, 'danmaku': 0},
        }),
      ]));
      await tester.pumpAndSettle();
      expect(find.byType(VideoCardV, skipOffstage: false), findsOneWidget);
      final cardFocus = Focus.of(tester.element(
        find.text('Delayed recommendation', skipOffstage: false),
      ));
      expect(cardFocus.hasFocus, isFalse);
      expect(coveringFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(activations, 1);

      if (covering == 'overlay') {
        final dismissal = SmartDialog.dismiss(force: true);
        await tester.pumpAndSettle();
        await dismissal;
      } else {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(settingsFocus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(cardFocus.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
