import 'dart:io';

import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/pages/video/widgets/player_focus.dart';
import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

// These shortcuts need only the media kind, not a native player or account.
class _Playback extends Fake implements PlPlayerController {
  _Playback({this.isLive = false});

  @override
  final bool isLive;
}

// Intercept account mutations at their boundary; exercise the real focus widget
// and introduction controller type without authenticated network requests.
class _Intro extends UgcIntroController {
  final effects = <String>[];

  @override
  Future<void> actionRelationMod(BuildContext context) async {
    effects.add('follow');
  }

  @override
  void actionCoinVideo() => effects.add('coin');

  @override
  Future<void> actionFavVideo({bool isQuick = false}) async {
    effects.add('favorite');
  }

  @override
  Future<void> viewLater() async {
    effects.add('later');
  }

  @override
  void onStartTriple() => effects.add('triple-start');

  @override
  void onCancelTriple([bool isTapUp = false]) {
    effects.add('triple-end:$isTapUp');
  }
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump();
}

Widget _app({
  required PlPlayerController player,
  _Intro? intro,
  VoidCallback? refresh,
  VoidCallback? sendDanmaku,
  required Widget child,
}) => MaterialApp(
  home: Scaffold(
    body: Focus(
      autofocus: true,
      child: PlayerFocus(
        plPlayerController: player,
        introController: intro,
        onRefresh: refresh,
        onSendDanmaku: sendDanmaku ?? () {},
        child: child,
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-player-focus-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final tv in [true, false]) {
    group('TV=$tv', () {
      setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, tv));

      testWidgets('parent playback focus cannot run desktop account shortcuts in TV mode', (tester) async {
        final intro = _Intro();
        await tester.pumpWidget(_app(
          player: _Playback(),
          intro: intro,
          child: const Text('加载中的播放器'),
        ));
        Focus.of(tester.element(find.text('加载中的播放器'))).requestFocus();
        await tester.pump();
        for (final key in [
          LogicalKeyboardKey.keyG,
          LogicalKeyboardKey.keyW,
          LogicalKeyboardKey.keyE,
          LogicalKeyboardKey.keyT,
          LogicalKeyboardKey.keyV,
          LogicalKeyboardKey.keyQ,
          LogicalKeyboardKey.keyR,
        ]) {
          await _press(tester, key);
        }
        expect(intro.effects, tv ? isEmpty : [
          'follow', 'coin', 'favorite', 'later', 'later',
          'triple-start', 'triple-end:true',
          'triple-start', 'triple-end:false',
        ]);
      });

      testWidgets('live player ignores legacy refresh keys only in TV mode', (tester) async {
        var refreshes = 0;
        await tester.pumpWidget(_app(
          player: _Playback(isLive: true),
          refresh: () => refreshes++,
          child: const Text('直播播放器'),
        ));
        Focus.of(tester.element(find.text('直播播放器'))).requestFocus();
        await tester.pump();
        await _press(tester, LogicalKeyboardKey.keyQ);
        await _press(tester, LogicalKeyboardKey.keyR);
        expect(refreshes, tv ? 0 : 2);
      });
    });
  }

  testWidgets('non-TV control confirmation cannot also run player shortcuts', (tester) async {
    await tester.runAsync(
      () => GStorage.setting.put(SettingBoxKey.tvMode, false),
    );
    var activations = 0;
    var danmaku = 0;
    await tester.pumpWidget(_app(
      player: _Playback(),
      intro: _Intro(),
      sendDanmaku: () => danmaku++,
      child: ComBtn(
        onTap: () => activations++,
        icon: const Icon(Icons.info_outline),
      ),
    ));
    Focus.of(tester.element(find.byIcon(Icons.info_outline))).requestFocus();
    await tester.pump();
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.space,
    ]) {
      final before = activations;
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      expect(activations, before + 1);
      expect(danmaku, 0);
    }
  });

  group('TV remote ownership', () {
    setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, true));

    testWidgets('focused text input does not bubble Q or R into video actions', (tester) async {
      final intro = _Intro();
      await tester.pumpWidget(_app(
        player: _Playback(),
        intro: intro,
        child: const TextField(autofocus: true),
      ));
      final inputFocus = tester.widget<EditableText>(find.byType(EditableText))
          .focusNode..requestFocus();
      await tester.pumpAndSettle();
      expect(inputFocus.hasPrimaryFocus, isTrue);
      for (final key in [LogicalKeyboardKey.keyQ, LogicalKeyboardKey.keyR]) {
        await _press(tester, key);
      }
      expect(intro.effects, isEmpty);
      expect(inputFocus.hasPrimaryFocus, isTrue);
    });

    testWidgets('held seeking cannot mutate accounts; visible details require explicit confirmation', (tester) async {
      final intro = _Intro();
      final seeks = <Duration>[];
      var seekCommits = 0;
      var seekCancels = 0;
      var playToggles = 0;
      var danmaku = 0;
      var visible = false;
      await tester.pumpWidget(_app(
        player: _Playback(),
        intro: intro,
        sendDanmaku: () => danmaku++,
        child: StatefulBuilder(builder: (context, setState) => TvPlayerControls(
          visible: visible,
          onShow: () => setState(() => visible = true),
          onHide: () => setState(() => visible = false),
          onTogglePlay: () => playToggles++,
          onActiveChanged: (_) {},
          onSeek: seeks.add,
          onSeekCommit: () => seekCommits++,
          onSeekCancel: () => seekCancels++,
          child: Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => TvVideoPanel(
                  title: '视频详情',
                  actions: [TextButton(
                    autofocus: true,
                    onPressed: () => intro.actionRelationMod(context),
                    child: const Text('关注'),
                  )],
                  child: const Text('详情内容'),
                ),
              ),
              child: const Text('详情'),
            ),
          ),
        )),
      ));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(seeks, [
        const Duration(seconds: 10),
        const Duration(seconds: 30),
        const Duration(seconds: 30),
      ]);
      expect(seekCommits, 0);
      for (final key in [LogicalKeyboardKey.keyG, LogicalKeyboardKey.keyQ, LogicalKeyboardKey.keyR]) {
        await _press(tester, key);
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(seekCancels, 1);
      expect(intro.effects, isEmpty);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(seekCommits, 0);

      await _press(tester, LogicalKeyboardKey.contextMenu);
      await _press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(TvVideoPanel), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(intro.effects, isEmpty);
      Focus.of(tester.element(find.text('关注'))).requestFocus();
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.select);
      expect(intro.effects, ['follow']);
      await _press(tester, LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TvVideoPanel), findsNothing);
      await _press(tester, LogicalKeyboardKey.contextMenu);
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.select);
      expect(seeks, [
        const Duration(seconds: 10),
        const Duration(seconds: 30),
        const Duration(seconds: 30),
        const Duration(seconds: -10),
      ]);
      expect(seekCommits, 1);
      expect(playToggles, 1);
      expect(intro.effects, ['follow']);
      expect(danmaku, 0);
    });
  });
}
