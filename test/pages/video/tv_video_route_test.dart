import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(Get.reset);

  Future<void> showDetails(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => const TvVideoPanel(
      title: '视频详情',
      child: Text('简介和评论'),
    ),
  );

  Future<void> openVideo(
    WidgetTester tester, {
    required ValueNotifier<bool> controls,
    bool isTv = true,
    bool phoneCanPop = false,
    void Function(bool)? onPop,
  }) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (context) => ValueListenableBuilder<bool>(
                    valueListenable: controls,
                    builder: (context, visible, _) => VideoRouteBackScope(
                      isTv: isTv,
                      controlsVisible: visible,
                      phoneCanPop: phoneCanPop,
                      hideControls: () => controls.value = false,
                      onPopInvokedWithResult: (didPop, _) => onPop?.call(didPop),
                      child: TvVideoSurface(
                        onBack: () => Navigator.of(context).maybePop(),
                        builder: (context, constraints) => Material(
                          color: Colors.black,
                          child: Center(
                            child: TextButton(
                              autofocus: true,
                              onPressed: () => showDetails(context),
                              child: const Text('打开详情'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('视频列表'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('视频列表'));
    await tester.pumpAndSettle();
  }

  testWidgets('hidden controls Back pops fullscreen TV route and cleans up', (
    tester,
  ) async {
    final controls = ValueNotifier(false);
    addTearDown(controls.dispose);
    final pops = <bool>[];
    await openVideo(tester, controls: controls, onPop: pops.add);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('视频列表'), findsOneWidget);
    expect(find.byType(TvVideoSurface), findsNothing);
    expect(pops, [true]);
  });

  testWidgets('visible controls Back hides first without phone fullscreen exit', (
    tester,
  ) async {
    final controls = ValueNotifier(true);
    addTearDown(controls.dispose);
    final pops = <bool>[];
    await openVideo(tester, controls: controls, onPop: pops.add);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controls.value, isFalse);
    expect(find.byType(TvVideoSurface), findsOneWidget);
    expect(pops, isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoSurface), findsNothing);
    expect(pops, [true]);
  });

  testWidgets('modal Back precedes controls and route Back', (tester) async {
    final controls = ValueNotifier(true);
    addTearDown(controls.dispose);
    final pops = <bool>[];
    await openVideo(tester, controls: controls, onPop: pops.add);
    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(controls.value, isTrue);
    expect(pops, isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controls.value, isFalse);
    expect(find.byType(TvVideoSurface), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(pops, [true]);
  });

  testWidgets('remote Back uses the same navigator policy', (tester) async {
    final controls = ValueNotifier(true);
    addTearDown(controls.dispose);
    await openVideo(tester, controls: controls);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controls.value, isFalse);
    expect(find.byType(TvVideoSurface), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('视频列表'), findsOneWidget);
  });

  testWidgets('non-TV fullscreen Back retains delegated phone policy', (
    tester,
  ) async {
    final controls = ValueNotifier(true);
    addTearDown(controls.dispose);
    final pops = <bool>[];
    await openVideo(
      tester,
      controls: controls,
      isTv: false,
      onPop: pops.add,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controls.value, isTrue);
    expect(find.byType(TvVideoSurface), findsOneWidget);
    expect(pops, [false]);
  });

  testWidgets('non-TV normal route may pop even with visible controls', (
    tester,
  ) async {
    final controls = ValueNotifier(true);
    addTearDown(controls.dispose);
    final pops = <bool>[];
    await openVideo(
      tester,
      controls: controls,
      isTv: false,
      phoneCanPop: true,
      onPop: pops.add,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controls.value, isTrue);
    expect(find.byType(TvVideoSurface), findsNothing);
    expect(pops, [true]);
  });

  testWidgets('startup surface fills viewport before any media exists', (
    tester,
  ) async {
    const surface = ValueKey('startup-surface');
    late BoxConstraints viewport;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.all(24),
            viewPadding: EdgeInsets.all(24),
          ),
          child: TvVideoSurface(
            key: surface,
            onBack: () {},
            builder: (context, constraints) {
              viewport = constraints;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    final expected = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getSize(find.byKey(surface)), expected);
    expect(viewport.biggest, expected);
    expect(
      tester.widget<Material>(
        find.descendant(of: find.byKey(surface), matching: find.byType(Material)),
      ).color,
      Colors.black,
    );
  });

  testWidgets('TV panel overrides phone dialog width and keeps actions visible', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        dialogTheme: const DialogThemeData(
          constraints: BoxConstraints(maxWidth: 420),
        ),
      ),
      home: Builder(builder: (context) => TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => TvVideoPanel(
            title: '视频详情',
            actions: [
              for (final label in ['简介', '评论', 'UP 主', '合集'])
                TextButton(onPressed: () {}, child: Text(label)),
            ],
            child: const Text('简介内容'),
          ),
        ),
        child: const Text('打开'),
      )),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final dialog = tester.widget<Dialog>(find.byType(Dialog));
    final panel = tester.getRect(find.byWidget(dialog.child!));
    expect(panel.width, greaterThan(800));
    for (final label in ['简介', '评论', 'UP 主', '合集']) {
      expect(panel.contains(tester.getCenter(find.text(label))), isTrue);
    }
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('简介内容'), findsNothing);
  });

  testWidgets('Menu dismisses an explicitly opened details panel on release', (tester) async {
    final controls = ValueNotifier(false);
    addTearDown(controls.dispose);
    await openVideo(tester, controls: controls);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsOneWidget);
    final panelFocus = tester.widget<Focus>(
      find.descendant(
        of: find.byType(TvVideoPanel),
        matching: find.byType(Focus),
      ).first,
    );
    final focusNode = FocusManager.instance.primaryFocus!;
    const synthesizedMenuUp = KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.contextMenu,
      logicalKey: LogicalKeyboardKey.contextMenu,
      timeStamp: Duration.zero,
      synthesized: true,
    );
    expect(
      panelFocus.onKeyEvent!(focusNode, synthesizedMenuUp),
      KeyEventResult.handled,
    );
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(find.byType(TvVideoSurface), findsOneWidget);
    expect(controls.value, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TvVideoPanel), findsNothing);
    expect(find.byType(TvVideoSurface), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('视频列表'), findsOneWidget);
  });
}
