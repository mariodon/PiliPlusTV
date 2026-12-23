import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/danmaku/tv_danmaku_screen.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const size = Size(480, 40);
  late DanmakuController<DanmakuExtra> controller;

  Future<void> mount(WidgetTester tester, DanmakuOption option) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: TvDanmakuScreen(
            size: size,
            option: option,
            createdController: (value) => controller = value,
          ),
        ),
      ),
    );
  }

  void send(String text, {int mode = 1, bool self = false}) {
    addVideoDanmaku(
      controller,
      DanmakuElem(content: text, mode: mode, isSelf: self, fontsize: 25),
      weight: 0,
      blockColorful: true,
      showVipDanmaku: false,
    );
  }

  Iterable<String> scrolling() =>
      controller.scrollDanmaku.single.map((item) => item.content.text);

  const normal = DanmakuOption(safeArea: false);
  testWidgets('a free entrance admits only followers that cannot catch up', (
    tester,
  ) async {
    await mount(tester, normal);
    send('短');
    send('堵');
    final lead = controller.scrollDanmaku.single.single;
    lead.xPosition = size.width - lead.width;
    send('弹幕测试！');
    send('弹幕测试！'); // Exact cached width.
    send('测试！'); // Previously measured glyphs, new text.
    send('短');
    expect(scrolling(), ['短', '短']);

    controller.scrollDanmaku.single.last.xPosition = 0;
    send('弹幕测试！');
    expect(scrolling(), ['短', '短', '弹幕测试！']);

    controller
      ..clear()
      ..updateOption(normal.copyWith(scrollFixedVelocity: true));
    send('短');
    controller.scrollDanmaku.single.single.xPosition = size.width - lead.width;
    send('弹幕测试！');
    expect(scrolling(), ['短', '弹幕测试！']);
  });

  testWidgets('special comments expire independently of scrolling ones', (
    tester,
  ) async {
    await mount(tester, normal);
    send('[0,0,"1-1",1,"text",0,0,1,1,1000,0,1,"",0]', mode: 7);
    send('normal');
    await tester.pump();
    expect(controller.specialDanmaku.single.image, isNotNull);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(controller.specialDanmaku, isEmpty);
    expect(scrolling(), ['normal']);
  });

  testWidgets('a full track still accepts own and massive-mode comments', (
    tester,
  ) async {
    await mount(tester, normal);
    send('lead');
    send('mine', self: true);
    controller.updateOption(normal.copyWith(massiveMode: true));
    send('overlap');
    expect(scrolling(), ['lead', 'mine', 'overlap']);
  });

  testWidgets('repeated text retains independent lifetimes and appearance', (
    tester,
  ) async {
    await mount(tester, normal.copyWith(massiveMode: true));
    send('same');
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    send('same');
    send('same', self: true);
    final row = controller.scrollDanmaku.single;
    final first = row.first;
    final second = row[1];
    expect(second.width, first.width);
    expect(row.last.width, greaterThan(second.width));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(seconds: 5));
    expect(first.image, isNull);
    expect(second.image, isNotNull);
    final oldWidth = second.width;
    controller.updateOption(normal.copyWith(fontSize: normal.fontSize * 1.2));
    await tester.pump();
    expect(second.width, greaterThan(oldWidth));
  });

  testWidgets('motion follows elapsed time across pauses and speed changes', (
    tester,
  ) async {
    await mount(tester, normal.copyWith(scrollFixedVelocity: true));
    send('first');
    final item = controller.scrollDanmaku.single.single;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(item.xPosition, closeTo(456, 0.01));
    expect(controller.findSingleDanmaku(const Offset(457, 4))?.$2, item);
    controller.pause();
    await tester.pump(const Duration(seconds: 5));
    expect(item.xPosition, closeTo(456, 0.01));
    controller
      ..updateOption(controller.option.copyWith(duration: 5))
      ..resume();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(item.xPosition, closeTo(408, 0.01));
    controller.clear();
    expect(scrolling(), isEmpty);
    expect(item.image, isNull);
  });

  testWidgets('a missed refresh is recovered without a second visible jump', (
    tester,
  ) async {
    await mount(tester, normal.copyWith(scrollFixedVelocity: true));
    final hz = tester.view.display.refreshRate;
    final frame = const Duration(seconds: 1) * (1 / hz);
    final step = size.width * frame.inMicroseconds / (normal.duration * 1e6);
    send('smooth');
    await tester.pump();
    final first = controller.scrollDanmaku.single.single;
    final frames = hz.round();
    for (int i = 0; i < frames; i++) {
      final before = first.xPosition;
      await tester.pump(i == 0 ? frame * 2 : frame);
      expect(before - first.xPosition, inInclusiveRange(step * .9, step * 1.5));
    }
    expect(size.width - first.xPosition, closeTo(step * (frames + 1), 0.01));
    await tester.pump(frame * 3);
    controller.pause();
    final paused = first.xPosition;
    await tester.pump(const Duration(seconds: 2));
    controller.resume();
    await tester.pump();
    await tester.pump(frame);
    expect(paused - first.xPosition, closeTo(step, 0.0001));
    await tester.pump(frame * 2);
    controller.clear();
    send('fresh');
    await tester.pump();
    await tester.pump(frame);
    final fresh = controller.scrollDanmaku.single.single;
    expect(size.width - fresh.xPosition, closeTo(step, 0.0001));
  });

  testWidgets('a suspended comment stays still and does not jump on release', (
    tester,
  ) async {
    await mount(tester, normal);
    send('hold');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final lead = controller.scrollDanmaku.single.single;
    final x = lead.xPosition;
    lead.suspend = true;
    await tester.pump(const Duration(seconds: 12));
    expect(lead.xPosition, x);
    lead.suspend = false;
    await tester.pump(const Duration(milliseconds: 10));
    expect(lead.xPosition, closeTo(x - (size.width + lead.width) / 1000, 0.01));
    await tester.pump(const Duration(seconds: 10));
    expect(scrolling(), isEmpty);
    expect(lead.image, isNull);
  });

  testWidgets('static comments expire and tracks reopen after resize', (
    tester,
  ) async {
    await mount(tester, normal);
    send('top', mode: 5);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(controller.staticDanmaku.single, isNull);
    controller.updateOption(normal.copyWith(area: 0.1));
    send('too small');
    expect(controller.scrollDanmaku, isEmpty);
    controller.updateOption(normal);
    send('visible');
    expect(scrolling(), ['visible']);
  });

  testWidgets('fixed tracks and scrolling fallback are independent', (
    tester,
  ) async {
    await mount(tester, normal);
    send('top', mode: 5);
    send('blocked', mode: 4);
    controller.updateOption(normal.copyWith(static2Scroll: true));
    send('fallback', mode: 4);
    expect(controller.staticDanmaku.single!.content.text, 'top');
    expect(scrolling(), ['fallback']);
  });
}
