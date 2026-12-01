import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/common/widgets/remote_scroll_navigation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('long comments scroll for reading before advancing focus', (
    tester,
  ) async {
    final scroll = ScrollController();
    final comment = FocusNode();
    final next = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(comment.dispose);
    addTearDown(next.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 500,
              height: 300,
              child: RemoteScrollNavigation(
                child: ListView(
                  controller: scroll,
                  padding: EdgeInsets.zero,
                  children: [
                    RemoteFocusOutline(
                      child: InkWell(
                        focusNode: comment,
                        autofocus: true,
                        onTap: () => opened++,
                        child: const SizedBox(
                          height: 800,
                          child: Text('长评论'),
                        ),
                      ),
                    ),
                    RemoteFocusOutline(
                      child: TextButton(
                        focusNode: next,
                        onPressed: () {},
                        child: const Text('下一条评论'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(comment.hasPrimaryFocus, isTrue);
    expect(scroll.offset, 0);

    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0));
    expect(comment.hasPrimaryFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(opened, 1);

    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(scroll.offset, 0);
    expect(comment.hasPrimaryFocus, isTrue);

    for (var i = 0; i < 4; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(next.hasPrimaryFocus, isTrue);
    expect(
      tester.getBottomRight(find.text('下一条评论')).dy,
      lessThanOrEqualTo(
        tester.getBottomRight(find.byType(RemoteScrollNavigation)).dy,
      ),
    );
  });

  testWidgets('reading and outline wrappers add no traversal stops', (
    tester,
  ) async {
    final first = FocusNode();
    final second = FocusNode();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteScrollNavigation(
            child: ListView(
              children: [
                RemoteFocusOutline(
                  child: TextButton(
                    focusNode: first,
                    autofocus: true,
                    onPressed: () {},
                    child: const Text('回复'),
                  ),
                ),
                RemoteFocusOutline(
                  child: TextButton(
                    focusNode: second,
                    onPressed: () {},
                    child: const Text('点赞'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(first.hasPrimaryFocus, isTrue);
    final decoration =
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: find.byType(RemoteFocusOutline).first,
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(decoration.border, isNotNull);
    await _press(tester, LogicalKeyboardKey.tab);
    expect(second.hasPrimaryFocus, isTrue);
  });

  testWidgets('long feed reads to its end before leaving for the action bar', (
    tester,
  ) async {
    final scroll = ScrollController();
    final article = FocusNode();
    final action = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(article.dispose);
    addTearDown(action.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 300,
                child: RemoteScrollNavigation(
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.zero,
                    children: [
                      Focus(
                        focusNode: article,
                        autofocus: true,
                        child: const SizedBox(
                          height: 1000,
                          child: Text('动态正文'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              TextButton(
                focusNode: action,
                onPressed: () {},
                child: const Text('评论'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0));
    expect(article.hasPrimaryFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(scroll.offset, 0);
    for (var i = 0; i < 4; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(scroll.offset, scroll.position.maxScrollExtent);
    expect(article.hasPrimaryFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(action.hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'reading scrolls only the focused pane, not its primary sibling',
    (
      tester,
    ) async {
      final contentScroll = ScrollController();
      final repliesScroll = ScrollController();
      final content = FocusNode();
      final reply = FocusNode();
      addTearDown(contentScroll.dispose);
      addTearDown(repliesScroll.dispose);
      addTearDown(content.dispose);
      addTearDown(reply.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrimaryScrollController(
              controller: repliesScroll,
              child: RemoteScrollNavigation(
                child: SizedBox(
                  height: 300,
                  child: Row(
                    children: [
                      Expanded(
                        child: ListView(
                          controller: contentScroll,
                          primary: false,
                          padding: EdgeInsets.zero,
                          children: [
                            Focus(
                              focusNode: content,
                              autofocus: true,
                              child: const SizedBox(
                                height: 1000,
                                child: Text('正文'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          primary: true,
                          padding: EdgeInsets.zero,
                          children: [
                            Focus(
                              focusNode: reply,
                              child: const SizedBox(
                                height: 1000,
                                child: Text('评论'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(contentScroll.offset, greaterThan(0));
      expect(repliesScroll.offset, 0);
      final contentOffset = contentScroll.offset;
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(reply.hasPrimaryFocus, isTrue);
      expect(repliesScroll.offset, 0);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(repliesScroll.offset, greaterThan(0));
      expect(contentScroll.offset, contentOffset);
      expect(reply.hasPrimaryFocus, isTrue);
      final replyOffset = repliesScroll.offset;
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(content.hasPrimaryFocus, isTrue);
      expect(contentScroll.offset, contentOffset);
      expect(repliesScroll.offset, replyOffset);
    },
  );

  testWidgets('entering a long item starts at the appropriate reading edge', (
    tester,
  ) async {
    final scroll = ScrollController();
    final first = FocusNode();
    final long = FocusNode();
    final last = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(first.dispose);
    addTearDown(long.dispose);
    addTearDown(last.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteScrollNavigation(
            child: SizedBox(
              height: 300,
              child: ListView(
                controller: scroll,
                padding: EdgeInsets.zero,
                children: [
                  Focus(
                    focusNode: first,
                    autofocus: true,
                    child: const SizedBox(height: 60, child: Text('上一条')),
                  ),
                  Focus(
                    focusNode: long,
                    child: const SizedBox(height: 900, child: Text('长评论')),
                  ),
                  Focus(
                    focusNode: last,
                    child: const SizedBox(height: 60, child: Text('下一条')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(long.hasPrimaryFocus, isTrue);
    expect(scroll.offset, closeTo(60, 1));
    for (var i = 0; i < 4; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(long.hasPrimaryFocus, isTrue);
    expect(scroll.offset, closeTo(660, 1));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(last.hasPrimaryFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(long.hasPrimaryFocus, isTrue);
    expect(scroll.offset, closeTo(660, 1));
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(long.hasPrimaryFocus, isTrue);
    expect(scroll.offset, lessThan(660));
  });

  testWidgets('header can enter a long first item without skipping its start', (
    tester,
  ) async {
    final scroll = ScrollController();
    final header = FocusNode();
    final article = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(header.dispose);
    addTearDown(article.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteScrollNavigation(
            child: Column(
              children: [
                TextButton(
                  focusNode: header,
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('简介'),
                ),
                SizedBox(
                  height: 300,
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.zero,
                    children: [
                      Focus(
                        focusNode: article,
                        child: const SizedBox(
                          height: 1000,
                          child: Text('正文开头'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(article.hasPrimaryFocus, isTrue);
    expect(scroll.offset, 0);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0));
    expect(article.hasPrimaryFocus, isTrue);
  });

  testWidgets('entering a long nested item does not reposition its viewport', (
    tester,
  ) async {
    final outer = ScrollController();
    final inner = ScrollController();
    final first = FocusNode();
    final long = FocusNode();
    addTearDown(outer.dispose);
    addTearDown(inner.dispose);
    addTearDown(first.dispose);
    addTearDown(long.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteScrollNavigation(
            child: SizedBox(
              height: 500,
              child: SingleChildScrollView(
                controller: outer,
                child: Column(
                  children: [
                    const SizedBox(height: 120),
                    SizedBox(
                      height: 300,
                      child: ListView(
                        controller: inner,
                        padding: EdgeInsets.zero,
                        children: [
                          Focus(
                            focusNode: first,
                            autofocus: true,
                            child: const SizedBox(
                              height: 60,
                              child: Text('上一条'),
                            ),
                          ),
                          Focus(
                            focusNode: long,
                            child: const SizedBox(
                              height: 1000,
                              child: Text('长正文'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 700),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(long.hasPrimaryFocus, isTrue);
    expect(inner.offset, closeTo(60, 1));
    expect(outer.offset, 0);
  });

  testWidgets('Tab reveals an offscreen long item at its beginning', (
    tester,
  ) async {
    final scroll = ScrollController();
    final first = FocusNode();
    final long = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(first.dispose);
    addTearDown(long.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteScrollNavigation(
            child: SizedBox(
              height: 300,
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(
                  children: [
                    Focus(
                      focusNode: first,
                      autofocus: true,
                      child: const SizedBox(height: 60, child: Text('上一条')),
                    ),
                    const SizedBox(height: 300),
                    Focus(
                      focusNode: long,
                      child: const SizedBox(height: 900, child: Text('长正文开头')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.tab);
    expect(long.hasPrimaryFocus, isTrue);
    expect(scroll.offset, closeTo(360, 1));
  });

  testWidgets('a tall feed remains reachable between header and footer', (
    tester,
  ) async {
    final scroll = ScrollController();
    final header = FocusNode();
    final footer = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(header.dispose);
    addTearDown(footer.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteScrollNavigation(
            child: Column(
              children: [
                TextButton(
                  focusNode: header,
                  onPressed: () {},
                  child: const Text('返回'),
                ),
                SizedBox(
                  height: 300,
                  child: RemoteScrollNavigation(
                    readingController: scroll,
                    autofocus: true,
                    child: ListView(
                      controller: scroll,
                      padding: EdgeInsets.zero,
                      children: const [
                        SizedBox(height: 2000, child: Text('动态正文')),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  focusNode: footer,
                  onPressed: () {},
                  child: const Text('转发'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0));
    expect(footer.hasPrimaryFocus, isFalse);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(scroll.offset, 0);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(header.hasPrimaryFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(footer.hasPrimaryFocus, isFalse);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0));
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.select,
  ]) {
    testWidgets(
      'reading pane enters visible image on ${key.keyLabel} release',
      (
        tester,
      ) async {
        final scroll = ScrollController();
        final image = FocusNode();
        final secondImage = FocusNode();
        final reply = FocusNode();
        final skipped = FocusNode(skipTraversal: true);
        final disabled = FocusNode(canRequestFocus: false);
        addTearDown(scroll.dispose);
        for (final node in [image, secondImage, reply, skipped, disabled]) {
          addTearDown(node.dispose);
        }
        var opened = 0;
        var unrelatedOpened = 0;
        Widget thumbnail(FocusNode node, String label) => RemoteFocusOutline(
          child: FocusableActionDetector(
            focusNode: node,
            shortcuts: {
              SingleActivator(key): const ActivateIntent(),
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  opened++;
                  return null;
                },
              ),
            },
            child: SizedBox(height: 60, width: 100, child: Text(label)),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RemoteScrollNavigation(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    height: 300,
                    child: Row(
                      children: [
                        Expanded(
                          child: RemoteScrollNavigation(
                            readingController: scroll,
                            autofocus: true,
                            child: SingleChildScrollView(
                              controller: scroll,
                              child: Column(
                                children: [
                                  SizedBox(
                                    height: 60,
                                    child: TextButton(
                                      onPressed: () => unrelatedOpened++,
                                      child: const Text('Offscreen author'),
                                    ),
                                  ),
                                  const SizedBox(
                                    height: 520,
                                    child: Text('Long reading content'),
                                  ),
                                  Focus(
                                    focusNode: skipped,
                                    child: const SizedBox(height: 20),
                                  ),
                                  Focus(
                                    focusNode: disabled,
                                    child: const SizedBox(height: 20),
                                  ),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      thumbnail(image, 'First image'),
                                      thumbnail(secondImage, 'Second image'),
                                    ],
                                  ),
                                  const SizedBox(height: 1000),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: TextButton(
                            focusNode: reply,
                            onPressed: () => unrelatedOpened++,
                            child: const Text('Reply pane'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final reading = FocusManager.instance.primaryFocus!;
        for (var i = 0; i < 3; i++) {
          await _press(tester, LogicalKeyboardKey.arrowDown);
        }
        final offset = scroll.offset;
        expect(offset, 540);
        expect(reading.hasPrimaryFocus, isTrue);

        await _press(tester, LogicalKeyboardKey.arrowRight);
        expect(reply.hasPrimaryFocus, isTrue);
        expect(scroll.offset, offset);
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        expect(reading.hasPrimaryFocus, isTrue);
        expect(scroll.offset, offset);

        await tester.sendKeyDownEvent(key);
        await tester.sendKeyRepeatEvent(key);
        await tester.pump();
        expect(reading.hasPrimaryFocus, isTrue);
        expect(opened, 0);
        await tester.sendKeyUpEvent(key);
        await tester.pumpAndSettle();
        expect(image.hasPrimaryFocus, isTrue);
        expect(opened, 0);
        expect(unrelatedOpened, 0);
        expect(scroll.offset, offset);

        await _press(tester, key);
        expect(opened, 1);
        expect(scroll.offset, offset);
        await _press(tester, LogicalKeyboardKey.arrowRight);
        expect(secondImage.hasPrimaryFocus, isTrue);
        expect(scroll.offset, offset);

        showDialog<void>(
          context: secondImage.context!,
          builder: (_) => const AlertDialog(content: Text('Image dialog')),
        );
        await tester.pumpAndSettle();
        expect(secondImage.hasFocus, isFalse);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(secondImage.hasPrimaryFocus, isTrue);
        expect(scroll.offset, offset);
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        expect(image.hasPrimaryFocus, isTrue);
        await _press(tester, LogicalKeyboardKey.arrowRight);
        expect(secondImage.hasPrimaryFocus, isTrue);

        await _press(tester, LogicalKeyboardKey.arrowRight);
        expect(reply.hasPrimaryFocus, isTrue);
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        expect(reading.hasPrimaryFocus, isTrue);
        expect(scroll.offset, offset);
        await _press(tester, key);
        expect(image.hasPrimaryFocus, isTrue);
        expect(opened, 1);
        expect(unrelatedOpened, 0);
        expect(scroll.offset, offset);
      },
    );
  }

  testWidgets('reading confirm without visible targets stays in its pane', (
    tester,
  ) async {
    final scroll = ScrollController();
    final skipped = FocusNode(skipTraversal: true);
    final disabled = FocusNode(canRequestFocus: false);
    addTearDown(scroll.dispose);
    addTearDown(skipped.dispose);
    addTearDown(disabled.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 300,
                child: RemoteScrollNavigation(
                  readingController: scroll,
                  autofocus: true,
                  child: SingleChildScrollView(
                    controller: scroll,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 60,
                          child: TextButton(
                            onPressed: () => opened++,
                            child: const Text('Offscreen author'),
                          ),
                        ),
                        const SizedBox(height: 520, child: Text('Long text')),
                        Focus(
                          focusNode: skipped,
                          child: const SizedBox(height: 20),
                        ),
                        Focus(
                          focusNode: disabled,
                          child: const SizedBox(height: 20),
                        ),
                        const SizedBox(height: 1000, child: Text('More text')),
                        TextButton(
                          onPressed: () => opened++,
                          child: const Text('Offscreen footer'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: () => opened++,
                child: const Text('Outside pane'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final reading = FocusManager.instance.primaryFocus!;
    for (var i = 0; i < 3; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    final offset = scroll.offset;
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.select,
    ]) {
      await _press(tester, key);
      expect(reading.hasPrimaryFocus, isTrue);
      expect(scroll.offset, offset);
      expect(opened, 0);
    }
  });
}
