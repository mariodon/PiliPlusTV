import 'dart:io';

import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/widgets/action_item.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/widgets/triple_mixin.dart';
import 'package:PiliPlus/pages/video/widgets/detail_action.dart';
import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

// Exercise the real short-tap/triple timer, without issuing account requests.
class _TripleController extends GetxController
    with GetSingleTickerProviderStateMixin, TripleMixin {
  int likes = 0;
  int triples = 0;

  @override
  bool get isLogin => true;
  @override
  int get copyright => 1;
  @override
  void actionLikeVideo() => likes++;
  @override
  void actionTriple() => triples++;
  @override
  void onPayCoin(int coin, bool coinWithLike) => throw UnsupportedError('coin');
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

bool _focused(WidgetTester tester, Finder target) =>
    Focus.of(tester.element(target)).hasFocus;

void _expectOutline(WidgetTester tester, Finder target) {
  final outline = find.ancestor(
    of: target,
    matching: find.byType(RemoteFocusOutline),
  ).first;
  final box = tester.widget<DecoratedBox>(find.descendant(
    of: outline,
    matching: find.byType(DecoratedBox),
  ).first);
  expect((box.decoration as BoxDecoration).border, isNotNull);
}

Future<void> _openPanel(WidgetTester tester, Widget content) async {
  await tester.binding.setSurfaceSize(const Size(960, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: Builder(builder: (context) => TextButton(
      autofocus: true,
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => TvVideoPanel(
          title: '视频详情',
          actions: [TextButton(
            autofocus: true,
            onPressed: () {},
            child: const Text('简介'),
          )],
          child: content,
        ),
      ),
      child: const Text('打开详情'),
    ))),
  ));
  await tester.pumpAndSettle();
  await _press(tester, LogicalKeyboardKey.enter);
  expect(_focused(tester, find.text('简介')), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-detail-remote-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
  });
  setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, true));
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  ]) {
    testWidgets('Like ${key.keyLabel} uses one real short-tap action', (tester) async {
      final controller = _TripleController();
      addTearDown(controller.onClose);
      await _openPanel(tester, ListView(children: [
        SizedBox(height: 64, child: Row(children: [
          SizedBox(width: 120, child: ActionItem(
            expand: false,
            icon: const Icon(Icons.thumb_up),
            semanticsLabel: '点赞',
            onStartTriple: controller.onStartTriple,
            onCancelTriple: controller.onCancelTriple,
          )),
          SizedBox(width: 120, child: VideoDetailAction(
            onTap: () {},
            child: const Text('AI总结'),
          )),
        ])),
      ]));
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focused(tester, find.byIcon(Icons.thumb_up)), isTrue);
      _expectOutline(tester, find.byIcon(Icons.thumb_up));
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(controller.likes, 1);
      expect(controller.triples, 0);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.likes, 1);
      expect(controller.triples, 0);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focused(tester, find.text('AI总结')), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_focused(tester, find.text('简介')), isTrue);
    });
  }

  for (final tvMode in [true, false]) {
    testWidgets('TV=$tvMode Like preserves pointer tap and cancellation', (tester) async {
      await tester.runAsync(
        () => GStorage.setting.put(SettingBoxKey.tvMode, tvMode),
      );
      final controller = _TripleController();
      addTearDown(controller.onClose);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
        child: ActionItem(
          expand: false,
          icon: const Icon(Icons.thumb_up),
          semanticsLabel: '点赞',
          onStartTriple: controller.onStartTriple,
          onCancelTriple: controller.onCancelTriple,
        ),
      ))));
      await tester.tap(find.byType(ActionItem));
      await tester.pumpAndSettle();
      expect(controller.likes, 1);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(ActionItem)));
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.cancel();
      await tester.pump(const Duration(seconds: 2));
      expect(controller.likes, 1);
      expect(controller.triples, 0);
    });
  }

  testWidgets('owner and collaborator actions keep primary and secondary callbacks separate', (tester) async {
    final opened = <String>[];
    var secondary = 0;
    await _openPanel(tester, ListView(children: [
      Row(children: [
        for (final name in ['UP主', '联合投稿作者'])
          VideoDetailAction(
            onTap: () => opened.add(name),
            onSecondaryTap: () => secondary++,
            child: SizedBox(width: 160, height: 48, child: Text(name)),
          ),
      ]),
    ]));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('UP主')), isTrue);
    _expectOutline(tester, find.text('UP主'));
    await _press(tester, LogicalKeyboardKey.select);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('联合投稿作者')), isTrue);
    _expectOutline(tester, find.text('联合投稿作者'));
    await _press(tester, LogicalKeyboardKey.enter);
    expect(opened, ['UP主', '联合投稿作者']);
    expect(secondary, 0);
    await tester.tap(find.text('联合投稿作者'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(secondary, 1);
    expect(opened, ['UP主', '联合投稿作者']);
  });

  testWidgets('phone detail actions retain primary and secondary pointer gestures', (tester) async {
    await tester.runAsync(
      () => GStorage.setting.put(SettingBoxKey.tvMode, false),
    );
    var primary = 0;
    var secondary = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: VideoDetailAction(
      onTap: () => primary++,
      onSecondaryTap: () => secondary++,
      child: const Text('UP主'),
    ))));
    await tester.tap(find.text('UP主'));
    await tester.tap(find.text('UP主'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(primary, 1);
    expect(secondary, 1);
    expect(find.byType(RemoteFocusOutline), findsNothing);
  });

  testWidgets('AI action opens a nested panel once and Back restores its focus', (tester) async {
    var opened = 0;
    await _openPanel(tester, ListView(children: [
      Align(alignment: Alignment.centerLeft, child: Builder(builder: (context) =>
        VideoDetailAction(
          onTap: () {
            opened++;
            showDialog<void>(
              context: context,
              builder: (_) => const TvVideoPanel(
                title: 'AI 总结',
                child: Text('总结内容'),
              ),
            );
          },
          child: const SizedBox(width: 120, height: 48, child: Text('AI总结')),
        ),
      )),
    ]));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('AI总结')), isTrue);
    _expectOutline(tester, find.text('AI总结'));
    await _press(tester, LogicalKeyboardKey.select);
    expect(opened, 1);
    expect(find.text('总结内容'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.text('总结内容'), findsNothing);
    expect(find.byType(TvVideoPanel), findsOneWidget);
    expect(_focused(tester, find.text('AI总结')), isTrue);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(opened, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_focused(tester, find.text('AI总结')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.text('简介')), isTrue);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(_focused(tester, find.text('打开详情')), isTrue);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.select]) {
    testWidgets('inline description links traverse and activate with ${key.keyLabel}', (tester) async {
      final calls = <String>[];
      const labels = ['00:30', 'BV1234567890', '@作者', 'https://example.com'];
      await _openPanel(tester, ListView(children: [
        Text.rich(TextSpan(children: [
          const TextSpan(text: '视频简介\n'),
          for (final label in labels) ...[
            videoDescriptionLink(
              text: label,
              color: Colors.blue,
              onTap: () => calls.add(label),
            ),
            const TextSpan(text: '  '),
          ],
        ])),
      ]));
      await _press(tester, LogicalKeyboardKey.arrowDown);
      for (var index = 0; index < labels.length; index++) {
        expect(_focused(tester, find.text(labels[index])), isTrue);
        _expectOutline(tester, find.text(labels[index]));
        await _press(tester, key);
        expect(calls, labels.take(index + 1).toList());
        if (index + 1 < labels.length) {
          await _press(tester, LogicalKeyboardKey.arrowRight);
        }
      }
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        _focused(tester, find.text('简介')) ||
            _focused(tester, find.byIcon(Icons.close)),
        isTrue,
        reason: 'Up must leave the description links for the dialog actions',
      );
      await _press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(TvVideoPanel), findsNothing);
      expect(_focused(tester, find.text('打开详情')), isTrue);
    });
  }

  testWidgets('phone description link retains its inline tap recognizer', (tester) async {
    await tester.runAsync(
      () => GStorage.setting.put(SettingBoxKey.tvMode, false),
    );
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Text.rich(TextSpan(
      children: [videoDescriptionLink(
        text: '00:30',
        color: Colors.blue,
        onTap: () => calls++,
      )],
    )))));
    await tester.tap(find.text('00:30'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.byType(VideoDetailAction), findsNothing);
  });
}
