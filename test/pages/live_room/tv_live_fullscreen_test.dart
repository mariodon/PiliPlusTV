import 'package:PiliPlus/pages/live_room/widgets/live_room_layout.dart';
import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/tv_player_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _LiveRoute extends StatefulWidget {
  const _LiveRoute({
    super.key,
    required this.pops,
    this.isTv = true,
    this.phoneCanPop = false,
  });

  final List<bool> pops;
  final bool isTv;
  final bool phoneCanPop;

  @override
  State<_LiveRoute> createState() => _LiveRouteState();
}

class _LiveRouteState extends State<_LiveRoute> {
  bool loaded = false;
  bool controlsVisible = false;
  bool playing = true;
  bool controlsActive = false;
  late BoxConstraints viewport;

  void load() => setState(() => loaded = true);
  void hideControls() => setState(() => controlsVisible = false);
  void back() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) => LiveRoomLayout(
    isTv: widget.isTv,
    controlsVisible: controlsVisible,
    phoneCanPop: widget.phoneCanPop,
    hideControls: hideControls,
    onPopInvokedWithResult: (didPop, _) => widget.pops.add(didPop),
    onBack: back,
    phoneBuilder: (_) => const Material(
      child: Center(
        child: SizedBox(
          key: ValueKey('phone-panel'),
          width: 320,
          height: 180,
          child: Text('手机直播布局'),
        ),
      ),
    ),
    playerBuilder: (context, constraints) {
      viewport = constraints;
      if (!loaded) return const SizedBox.shrink();
      return TvPlayerControls(
        visible: controlsVisible,
        onShow: () => setState(() => controlsVisible = true),
        onHide: hideControls,
        onTogglePlay: () => setState(() => playing = !playing),
        onActiveChanged: (active) => controlsActive = active,
        onBack: back,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(child: Text(playing ? '直播画面' : '暂停')),
            Offstage(
              offstage: !controlsVisible,
              child: Align(
                alignment: Alignment.bottomRight,
                child: PopupMenuButton<String>(
                  tooltip: '画质',
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: '原画', child: Text('原画')),
                  ],
                  child: const Text('画质'),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

void main() {
  tearDown(Get.reset);

  Future<({GlobalKey<_LiveRouteState> route, List<bool> pops})> openLive(
    WidgetTester tester, {
    bool isTv = true,
    bool phoneCanPop = false,
  }) async {
    final route = GlobalKey<_LiveRouteState>();
    final pops = <bool>[];
    await tester.pumpWidget(
      GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      padding: const EdgeInsets.all(24),
                      viewPadding: const EdgeInsets.all(24),
                    ),
                    child: _LiveRoute(
                      key: route,
                      pops: pops,
                      isTv: isTv,
                      phoneCanPop: phoneCanPop,
                    ),
                  ),
                ),
              ),
              child: const Text('直播列表'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('直播列表'));
    await tester.pumpAndSettle();
    return (route: route, pops: pops);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('live loading owns the black viewport and Back exits directly', (
    tester,
  ) async {
    final app = await openLive(tester);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getSize(find.byType(TvVideoSurface)), size);
    expect(app.route.currentState!.viewport.biggest, size);
    expect(find.text('手机直播布局'), findsNothing);
    expect(find.byType(TvPlayerControls), findsNothing);
    expect(
      tester.widget<Material>(
        find.descendant(
          of: find.byType(TvVideoSurface),
          matching: find.byType(Material),
        ),
      ).color,
      Colors.black,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('直播列表'), findsOneWidget);
    expect(find.byType(LiveRoomLayout), findsNothing);
    expect(app.pops, [true]);
  });

  testWidgets('loaded hidden controls Back exits without a phone player phase', (
    tester,
  ) async {
    final app = await openLive(tester);
    app.route.currentState!.load();
    await tester.pumpAndSettle();
    expect(find.text('直播画面'), findsOneWidget);
    expect(find.text('画质'), findsNothing);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getSize(find.byType(TvPlayerControls)), size);

    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('直播列表'), findsOneWidget);
    expect(find.byType(LiveRoomLayout), findsNothing);
    expect(find.text('手机直播布局'), findsNothing);
    expect(app.pops, [true]);
  });

  testWidgets('quality popup Back precedes live controls and route Back', (
    tester,
  ) async {
    final app = await openLive(tester);
    final live = app.route.currentState!..load();
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.contextMenu);
    await tester.tap(find.text('画质'));
    await tester.pumpAndSettle();
    expect(find.text('原画'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('原画'), findsNothing);
    expect(find.text('画质'), findsOneWidget);
    expect(live.controlsVisible, isTrue);
    expect(app.pops, isEmpty);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('画质'), findsNothing);
    expect(find.byType(TvVideoSurface), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('直播列表'), findsOneWidget);
    expect(app.pops, [true]);
  });

  for (final canPop in [false, true]) {
    testWidgets('non-TV layout preserves phone Back policy: $canPop', (
      tester,
    ) async {
      final app = await openLive(tester, isTv: false, phoneCanPop: canPop);
      expect(find.byType(TvVideoSurface), findsNothing);
      expect(find.text('手机直播布局'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('phone-panel'))),
        const Size(320, 180),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(app.pops, [canPop]);
      expect(
        find.byType(LiveRoomLayout),
        canPop ? findsNothing : findsOneWidget,
      );
    });
  }
}
