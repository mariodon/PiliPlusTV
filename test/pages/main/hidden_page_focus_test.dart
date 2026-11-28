import 'package:PiliPlus/pages/main/widgets/home_navigation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _CachedFeed extends StatefulWidget {
  const _CachedFeed({super.key, required this.scroll});
  final ScrollController scroll;

  @override
  State<_CachedFeed> createState() => _CachedFeedState();
}

class _CachedFeedState extends State<_CachedFeed>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView.builder(
      controller: widget.scroll,
      itemExtent: 70,
      itemCount: 30,
      itemBuilder: (_, index) => index == 10
          ? Center(child: PopupMenuButton<String>(
              requestFocus: true,
              itemBuilder: (_) => [
                for (final action in ['保存', '分享', '屏蔽'])
                  PopupMenuItem(value: action, child: Text(action)),
              ],
              child: const Text('动态更多'),
            ))
          : Text('动态 $index'),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({super.key, required this.tabbed});
  final bool tabbed;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with SingleTickerProviderStateMixin {
  final settings = FocusNode();
  final scroll = ScrollController();
  final feedKey = GlobalKey<_CachedFeedState>();
  final page = PageController();
  late final tabs = TabController(length: 2, vsync: this);
  int selected = 0;

  void select(int index) {
    setState(() => selected = index);
    if (widget.tabbed) {
      tabs.animateTo(index);
    } else {
      page.jumpToPage(index);
    }
  }

  @override
  void dispose() {
    settings.dispose();
    scroll.dispose();
    page.dispose();
    if (widget.tabbed) tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeNavigationPage(
        active: selected == 0,
        child: Center(child: TextButton(
          onPressed: () {},
          child: const Text('推荐视频'),
        )),
      ),
      HomeNavigationPage(
        active: selected == 1,
        child: _CachedFeed(key: feedKey, scroll: scroll),
      ),
    ];
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selected != 0) select(0);
      },
      child: Scaffold(
        body: HomeNavigation(
          fallbackFocusNode: settings,
          child: Row(children: [
            HomeSettingsButton(focusNode: settings),
            Expanded(child: widget.tabbed
                ? TabBarView(controller: tabs, children: pages)
                : PageView(controller: page, children: pages)),
          ]),
        ),
      ),
    );
  }
}

void main() {
  tearDown(Get.reset);
  for (final tabbed in [false, true]) {
    testWidgets('cached dynamics cannot activate after Back with tabbed=$tabbed', (
      tester,
    ) async {
      final shellKey = GlobalKey<_ShellState>();
      await tester.pumpWidget(GetMaterialApp(
        defaultTransition: Transition.noTransition,
        home: _Shell(key: shellKey, tabbed: tabbed),
        getPages: [GetPage(
          name: '/setting',
          page: () => const Scaffold(body: Text('设置页面')),
        )],
      ));
      await tester.pumpAndSettle();
      final shell = shellKey.currentState!..select(1);
      await tester.pumpAndSettle();
      shell.scroll.jumpTo(650);
      await tester.pumpAndSettle();
      final feed = shell.feedKey.currentState!;
      final menuFocus = Focus.of(tester.element(find.text('动态更多')))
        ..requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('屏蔽'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(menuFocus.hasPrimaryFocus, isTrue);
      final offset = shell.scroll.offset;

      // This is MainApp's Back policy: switch to page zero, not a route pop.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(shell.selected, 0);
      expect(shell.feedKey.currentState, same(feed));
      expect(shell.scroll.offset, offset);
      expect(menuFocus.hasFocus, isFalse);
      expect(menuFocus.canRequestFocus, isFalse);
      expect(shell.settings.hasPrimaryFocus, isTrue);
      // Even a late callback on the kept-alive feed cannot reclaim focus.
      menuFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(shell.settings.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('设置页面'), findsOneWidget);
      expect(find.text('保存'), findsNothing);
      expect(find.text('分享'), findsNothing);
      expect(find.text('屏蔽'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Returning to dynamics re-enables its controls without discarding feed state.
      shell.select(1);
      await tester.pumpAndSettle();
      expect(shell.feedKey.currentState, same(feed));
      expect(shell.scroll.offset, offset);
      menuFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('保存'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
