import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/dynamic/article_type.dart';
import 'package:PiliPlus/models/dynamics/article_content_model.dart'
    show ArticleContentModel;
import 'package:PiliPlus/models/dynamics/result.dart'
    show DynamicStat, ModuleStatModel;
import 'package:PiliPlus/models_new/article/article_view/data.dart';
import 'package:PiliPlus/pages/article/controller.dart';
import 'package:PiliPlus/pages/article/view.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

// Preloaded content isolates the real article page from network requests.
class _ArticleFixture extends ArticleController {
  _ArticleFixture(this.fixtureType);

  final ArticleType fixtureType;
  late final paragraphs = List.generate(
    60,
    (index) => ArticleContentModel.fromJson({
      'para_type': 1,
      'text': {
        'nodes': [
          {
            'type': 'TEXT_NODE_TYPE_WORD',
            'word': {'words': 'Article paragraph $index'},
          },
        ],
      },
    }),
  );

  @override
  List<ArticleContentModel>? get opus =>
      fixtureType == ArticleType.opus ? paragraphs : null;

  @override
  void init() {
    id = '42';
    type = fixtureType;
    url = 'https://www.bilibili.com/opus/42';
    commentId = 42;
    commentType = fixtureType.replyType;
    summary.title = 'Article title';
    articleData = ArticleViewData(
      content: List.generate(60, (i) => '<p>Article paragraph $i</p>').join(),
    );
    count.value = 2;
    stats.value = ModuleStatModel(
      forward: DynamicStat(count: 0),
      favorite: DynamicStat(count: 0),
      comment: DynamicStat(count: 2),
      like: DynamicStat(count: 0),
    );
    isEnd = true;
    loadingState.value = Success([
      ReplyInfo(
        id: Int64(1),
        member: Member(name: 'Comment author'),
        content: Content(
          message: List.filled(50, 'Long comment line').join('\n'),
        ),
      ),
      ReplyInfo(
        id: Int64(2),
        member: Member(name: 'Second author'),
        content: Content(message: 'Short comment'),
      ),
    ]);
    isLoaded.value = true;
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {}
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

ScrollPosition _position(WidgetTester tester, Finder view) => tester
    .state<ScrollableState>(
      find.descendant(of: view, matching: find.byType(Scrollable)).first,
    )
    .position;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-article-remote-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.reply = null;
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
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
  });

  tearDown(Get.reset);
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await directory.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, ArticleType type, Size size) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.binding.setSurfaceSize(null);
      tester.view
        ..resetPhysicalSize()
        ..resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      GetMaterialApp(
        defaultTransition: Transition.noTransition,
        home: const Scaffold(body: Text('Feed')),
        getPages: [
          GetPage(
            name: '/articlePage',
            page: () => const ArticlePage(),
            binding: BindingsBuilder(() {
              Get.put<ArticleController>(
                _ArticleFixture(type),
                tag: '${type.name}42',
              );
            }),
          ),
        ],
      ),
    );
    Get.toNamed<void>(
      '/articlePage',
      arguments: {'id': '42', 'type': type},
    );
    await tester.pumpAndSettle();
  }

  for (final type in ArticleType.values) {
    testWidgets('$type landscape reads body and comments independently', (
      tester,
    ) async {
      await open(tester, type, const Size(960, 540));
      final bodyView = find.byType(CustomScrollView).first;
      final repliesView = find.byType(CustomScrollView).last;
      final body = _position(tester, bodyView);
      final replies = _position(tester, repliesView);
      final reading = FocusManager.instance.primaryFocus!;
      expect(find.text('Article title').hitTestable(), findsOneWidget);

      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(body.pixels, greaterThan(0));
      expect(replies.pixels, 0);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(body.pixels, 0);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<BackButton>(),
        isNotNull,
      );
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(reading.hasPrimaryFocus, isTrue);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      final bodyOffset = body.pixels;
      expect(bodyOffset, greaterThan(0));

      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<CustomScrollView>(),
        same(tester.widget(repliesView)),
      );
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(replies.pixels, greaterThan(0));
      expect(body.pixels, bodyOffset);
      final replyOffset = replies.pixels;
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(reading.hasPrimaryFocus, isTrue);
      expect(body.pixels, bodyOffset);
      expect(replies.pixels, replyOffset);

      replies.jumpTo(replies.maxScrollExtent);
      await tester.pumpAndSettle();
      final shortReply = find.ancestor(
        of: find.text('Short comment', findRichText: true),
        matching: find.byType(ReplyItemGrpc),
      );
      expect(shortReply, findsOneWidget);
      Focus.of(tester.element(
        find.text('Short comment', findRichText: true),
      )).requestFocus();
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<ReplyItemGrpc>(),
        same(tester.widget<ReplyItemGrpc>(shortReply)),
      );
      final bottomOffset = replies.pixels;
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(reading.hasPrimaryFocus, isTrue);
      expect(body.pixels, bodyOffset);
      expect(replies.pixels, bottomOffset);
    });

    testWidgets('$type portrait reads below the first screen and returns', (
      tester,
    ) async {
      await open(tester, type, const Size(540, 960));
      final body = _position(tester, find.byType(CustomScrollView));
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(body.pixels, greaterThan(0));
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(body.pixels, 0);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(body.pixels, greaterThan(0));
    });
  }
}
