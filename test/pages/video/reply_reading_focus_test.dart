import 'dart:io';
import 'dart:ui' as ui;

import 'package:PiliPlus/common/widgets/image_grid/image_grid_view.dart';
import 'package:PiliPlus/common/widgets/text_ellipsis/text_ellipsis.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<List<int>> pixelsAt(
  WidgetTester tester,
  GlobalKey boundaryKey,
  List<Offset> points,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(boundaryKey),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      return [
        for (final point in points)
          data.getUint32((point.dy.floor() * image.width + point.dx.floor()) * 4),
      ];
    } finally {
      image.dispose();
    }
  }))!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-reply-focus-');
    Hive.init(directory.path);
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
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final confirm in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.select,
  ]) {
    testWidgets(
      'long comment enters its visible image on ${confirm.keyLabel} release',
      (tester) async {
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final reply = ReplyInfo(
          id: Int64(1),
          member: Member(name: 'Author'),
          content: Content(
            message: List.filled(40, 'Long comment line').join('\n'),
            pictures: [
              Picture(imgSrc: '', imgWidth: 200, imgHeight: 2000),
            ],
          ),
        );
        await tester.pumpWidget(
          GetMaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => TvVideoPanel(
                      title: '评论详情',
                      child: CustomScrollView(
                        controller: scroll,
                        slivers: [
                          SliverToBoxAdapter(
                            child: ReplyItemGrpc(
                              replyItem: reply,
                              replyLevel: 2,
                              needDivider: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: const Text('Open comments'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open comments'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final reading = FocusManager.instance.primaryFocus!;
        final thumbnail = find.byWidgetPredicate(
          (widget) => widget is Semantics &&
              widget.properties.label == '图片，第 1 张，共 1 张',
        );
        final imageFocus = Focus.of(tester.element(thumbnail));
        expect(reading.context!.findAncestorWidgetOfExactType<ReplyItemGrpc>(),
            isNotNull);
        expect(imageFocus.hasPrimaryFocus, isFalse);

        final viewportTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
        final imageTop = tester.getTopLeft(find.byType(ImageGridView)).dy;
        scroll.jumpTo(scroll.offset + imageTop - viewportTop - 100);
        await tester.pumpAndSettle();
        final offset = scroll.offset;
        expect(offset, greaterThan(0));
        expect(reading.hasPrimaryFocus, isTrue);

        await tester.sendKeyDownEvent(confirm);
        await tester.sendKeyRepeatEvent(confirm);
        await tester.pump();
        expect(reading.hasPrimaryFocus, isTrue);
        await tester.sendKeyUpEvent(confirm);
        await tester.pumpAndSettle();
        expect(imageFocus.hasPrimaryFocus, isTrue);
        expect(scroll.offset, offset);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Open comments'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('TV nested comments retain readable backgrounds in $brightness', (
      tester,
    ) async {
      final boundaryKey = GlobalKey();
      final child = ReplyInfo(
        id: Int64(2),
        root: Int64(1),
        parent: Int64(1),
        member: Member(name: 'Child author'),
        content: Content(message: 'Nested comment'),
      );
      final parent = ReplyInfo(
        id: Int64(1),
        count: Int64(1),
        member: Member(name: 'Parent author'),
        content: Content(message: 'Parent comment'),
        replies: [child],
      );
      (Int64, int?)? openedReply;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.blue,
              brightness: brightness,
            ),
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 600,
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: ReplyItemGrpc(
                    replyItem: parent,
                    replyLevel: 1,
                    replyReply: (reply, rpid) => openedReply = (reply.id, rpid),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final parentFocus = Focus.of(tester.element(find.text('Parent author')));
      final childText = find.byWidgetPredicate(
        (widget) => widget is TextEllipsis &&
            widget.textSpan!.toPlainText().contains('Nested comment'),
      );
      final childFocus = Focus.of(tester.element(childText));
      final origin = tester.getTopLeft(find.byKey(boundaryKey));
      final parentRect = tester.getRect(find.byType(ReplyItemGrpc)).shift(-origin);
      final childRect = tester.getRect(
        find.ancestor(of: childText, matching: find.byType(InkWell)).first,
      ).shift(-origin);
      final backgroundPoints = [
        for (final rect in [parentRect, childRect]) ...[
          rect.topLeft + Offset(rect.width / 2, 1),
          rect.topRight + const Offset(-1, 10),
          rect.topRight + const Offset(-20, 10),
          rect.bottomLeft + Offset(rect.width / 2, -2),
        ],
      ];
      final accentPoints = [
        parentRect.topLeft + const Offset(1, 10),
        childRect.topLeft + const Offset(1, 10),
      ];
      final background = await pixelsAt(tester, boundaryKey, backgroundPoints);
      final unfocusedAccents = await pixelsAt(tester, boundaryKey, accentPoints);

      parentFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(parentFocus.hasPrimaryFocus, isTrue);
      expect(await pixelsAt(tester, boundaryKey, backgroundPoints), background);
      final parentAccents = await pixelsAt(tester, boundaryKey, accentPoints);
      expect(parentAccents[0], isNot(unfocusedAccents[0]));
      expect(parentAccents[1], unfocusedAccents[1]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(openedReply, (Int64(1), null));

      for (var i = 0; i < 6 && !childFocus.hasPrimaryFocus; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(childFocus.hasPrimaryFocus, isTrue);
      expect(parentFocus.hasFocus, isTrue);
      expect(await pixelsAt(tester, boundaryKey, backgroundPoints), background);
      final childAccents = await pixelsAt(tester, boundaryKey, accentPoints);
      expect(childAccents[0], parentAccents[0]);
      expect(childAccents[1], isNot(unfocusedAccents[1]));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(openedReply, (Int64(1), 2));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
