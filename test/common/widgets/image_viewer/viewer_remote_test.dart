import 'dart:io';

import 'package:PiliPlus/common/widgets/gesture/image_horizontal_drag_gesture_recognizer.dart';
import 'package:PiliPlus/common/widgets/image_viewer/viewer.dart';
import 'package:PiliPlus/common/widgets/remote_back_handler.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _ImagePage extends StatefulWidget {
  const _ImagePage({
    super.key,
    this.active = true,
    this.longImage = false,
    this.loaded = true,
    this.onChangePage,
  });

  final bool? active;
  final bool longImage;
  final bool loaded;
  final ValueChanged<int>? onChangePage;

  @override
  State<_ImagePage> createState() => _ImagePageState();
}

class _ImagePageState extends State<_ImagePage> {
  final doubleTap = DoubleTapGestureRecognizer();
  final horizontalDrag = ImageHorizontalDragGestureRecognizer();

  @override
  void dispose() {
    doubleTap.dispose();
    horizontalDrag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 400,
    height: 300,
    child: Viewer(
      minScale: widget.longImage ? 4 : 1,
      maxScale: widget.longImage ? 12 : 8,
      containerSize: const Size(400, 300),
      childSize: !widget.loaded
          ? Size.zero
          : widget.longImage
          ? const Size(400, 1200)
          : const Size(400, 300),
      isLongPic: widget.longImage,
      remoteActive: widget.active,
      onDragStart: null,
      onDragUpdate: null,
      onDragEnd: null,
      onChangePage: widget.onChangePage,
      doubleTapGestureRecognizer: doubleTap,
      horizontalDragGestureRecognizer: horizontalDrag,
      child: const ColoredBox(color: Colors.blue),
    ),
  );
}

Future<void> _mount(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

Matrix4 _matrix(WidgetTester tester, [Finder? page]) {
  final viewer = page == null
      ? find.byType(Viewer)
      : find.descendant(of: page, matching: find.byType(Viewer));
  return tester
      .widget<Transform>(
        find.descendant(of: viewer, matching: find.byType(Transform)).first,
      )
      .transform
      .clone();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'piliplus-viewer-remote-',
    );
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
  });
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  for (final key in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  ]) {
    testWidgets('${key.keyLabel} toggles zoom only on release', (tester) async {
      await _mount(tester, const _ImagePage());
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.pumpAndSettle();
      expect(_matrix(tester)[0], 1);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(_matrix(tester)[0], closeTo(4.8, 1e-9));
      await _press(tester, key);
      expect(_matrix(tester)[0], 1);
      expect(_matrix(tester)[12], 0);
      expect(_matrix(tester)[13], 0);
    });
  }

  testWidgets('zoomed arrows pan to all bounds without changing pages', (
    tester,
  ) async {
    final pages = <int>[];
    await _mount(tester, _ImagePage(onChangePage: pages.add));
    await _press(tester, LogicalKeyboardKey.enter);
    final centered = _matrix(tester);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_matrix(tester)[12], lessThan(centered[12]));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_matrix(tester)[13], lessThan(centered[13]));
    for (final key in [
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 50; i++) {
        await tester.sendKeyRepeatEvent(key);
      }
      await tester.sendKeyUpEvent(key);
    }
    await tester.pump();
    expect(_matrix(tester)[12], closeTo(-1520, 1e-9));
    expect(_matrix(tester)[13], closeTo(-1140, 1e-9));
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 50; i++) {
        await tester.sendKeyRepeatEvent(key);
      }
      await tester.sendKeyUpEvent(key);
    }
    await tester.pump();
    expect(_matrix(tester)[12], closeTo(0, 1e-9));
    expect(_matrix(tester)[13], closeTo(0, 1e-9));
    expect(pages, isEmpty);
  });

  testWidgets('fit arrows page once per press, not on repeats or release', (
    tester,
  ) async {
    final pages = <int>[];
    await _mount(tester, _ImagePage(onChangePage: pages.add));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(pages, [1, -1]);
    expect(_matrix(tester)[0], 1);
  });

  testWidgets('long image reads from top to bottom at its initial scale', (
    tester,
  ) async {
    await _mount(tester, const _ImagePage(longImage: true));
    expect(_matrix(tester)[13], 0);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_matrix(tester)[0], 4);
    expect(_matrix(tester)[13], -900);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(_matrix(tester)[13], 0);
  });

  testWidgets(
    'preloaded neighbors cannot steal focus or duplicate activation',
    (
      tester,
    ) async {
      var current = 0;
      late StateSetter update;
      final controller = PageController(viewportFraction: 0.8);
      addTearDown(controller.dispose);
      await _mount(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return SizedBox(
              width: 500,
              height: 300,
              child: PageView.builder(
                controller: controller,
                itemCount: 3,
                onPageChanged: (index) => update(() => current = index),
                itemBuilder: (context, index) => _ImagePage(
                  key: ValueKey(index),
                  active: current == index,
                  onChangePage: (offset) => controller.jumpToPage(
                    (current + offset).clamp(0, 2),
                  ),
                ),
              ),
            );
          },
        ),
      );
      expect(find.byType(Viewer), findsAtLeastNWidgets(2));
      await _press(tester, LogicalKeyboardKey.enter);
      expect(
        _matrix(tester, find.byKey(const ValueKey(0)))[0],
        closeTo(4.8, 1e-9),
      );
      expect(_matrix(tester, find.byKey(const ValueKey(1)))[0], 1);
      await _press(tester, LogicalKeyboardKey.enter);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(current, 1);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(current, 1);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(
        _matrix(tester, find.byKey(const ValueKey(1)))[0],
        closeTo(4.8, 1e-9),
      );
      expect(_matrix(tester, find.byKey(const ValueKey(2)))[0], 1);
    },
  );

  testWidgets('loading image ignores zoom, then keeps one activation target', (
    tester,
  ) async {
    var loaded = false;
    late StateSetter update;
    await _mount(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return _ImagePage(loaded: loaded);
        },
      ),
    );
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_matrix(tester)[0], 1);
    update(() => loaded = true);
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_matrix(tester)[0], closeTo(4.8, 1e-9));
  });

  testWidgets('touch-only viewer adds no keyboard target', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final pages = <int>[];
    await _mount(
      tester,
      Focus(
        focusNode: focus,
        autofocus: true,
        child: _ImagePage(active: null, onChangePage: pages.add),
      ),
    );
    await _press(tester, LogicalKeyboardKey.enter);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(focus.hasPrimaryFocus, isTrue);
    expect(_matrix(tester)[0], 1);
    expect(pages, isEmpty);
  });

  testWidgets('dialog input is isolated and Back restores the opener once', (
    tester,
  ) async {
    final opener = FocusNode();
    addTearDown(opener.dispose);
    late BuildContext galleryContext;
    late StateSetter updateImage;
    var imageVersion = 0;
    var backCount = 0;
    await _mount(
      tester,
      Builder(
        builder: (context) {
          return TextButton(
            focusNode: opener,
            autofocus: true,
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (context) {
                  galleryContext = context;
                  return Scaffold(
                    body: RemoteBackHandler(
                      onBack: () {
                        backCount++;
                        Navigator.of(context).pop();
                      },
                      child: Center(
                        child: StatefulBuilder(
                          builder: (context, setState) {
                            updateImage = setState;
                            return _ImagePage(key: ValueKey(imageVersion));
                          },
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            child: const Text('Open'),
          );
        },
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_matrix(tester)[0], 1);
    showDialog<void>(
      context: galleryContext,
      builder: (context) => AlertDialog(
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close dialog'),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    // A full-resolution image replacing its fallback behind a dialog must
    // neither steal that dialog's focus nor lose remote input on returning.
    updateImage(() => imageVersion++);
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Close dialog'), findsNothing);
    expect(_matrix(tester)[0], 1);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_matrix(tester)[0], closeTo(4.8, 1e-9));
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.sendKeyRepeatEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pumpAndSettle();
    expect(backCount, 0);
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pumpAndSettle();
    expect(backCount, 1);
    expect(opener.hasFocus, isTrue);
  });
}
