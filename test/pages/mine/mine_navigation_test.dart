import 'package:PiliPlus/common/widgets/main_layout.dart';
import 'package:PiliPlus/pages/main/widgets/home_navigation.dart';
import 'package:PiliPlus/pages/mine/widgets/mine_navigation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

class _MineFixture {
  final nodes = <String, FocusNode>{};
  final vertical = ScrollController();
  final horizontal = ScrollController();
  bool active = true;
  bool showOffline = true;
  bool hideStats = false;
  bool enableStats = true;

  FocusNode node(String name) =>
      nodes.putIfAbsent(name, () => FocusNode(debugLabel: name));

  Widget button(String name, {bool enabled = true}) => TextButton(
    focusNode: node(name),
    onPressed: enabled ? () {} : null,
    child: Text(name),
  );

  Widget row(int order, Widget child) =>
      MineNavigationRow(order: order, child: child);

  Widget buttons(int order, List<String> names, {bool enabled = true}) => row(
    order,
    SizedBox(
      height: 56,
      child: Row(
        children: [
          for (final name in names)
            Expanded(child: button(name, enabled: enabled)),
        ],
      ),
    ),
  );

  Widget heading(int order, String name) => row(
    order,
    Focus(
      canRequestFocus: false,
      child: InkWell(
        focusNode: node(name),
        onTap: () {},
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              Expanded(child: Text(name)),
              IconButton(
                focusNode: node('$name-refresh'),
                onPressed: () {},
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget cards(int order, String name, {ScrollController? controller}) => row(
    order,
    SizedBox(
      height: 180,
      child: ListView.separated(
        controller: controller,
        scrollDirection: Axis.horizontal,
        itemCount: 16,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, index) => SizedBox(
          width: 180,
          child: button('$name-$index'),
        ),
      ),
    ),
  );

  Widget app() {
    final content = SingleChildScrollView(
      controller: vertical,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buttons(0, ['tool']),
          row(
            1,
            Focus(
              canRequestFocus: false,
              child: SizedBox(height: 64, child: button('account')),
            ),
          ),
          Offstage(
            offstage: hideStats,
            child: buttons(2, [
              'following',
              'fans',
              'posts',
            ], enabled: enableStats),
          ),
          buttons(3, [
            if (showOffline) 'offline',
            'history',
            'subscriptions',
            'later',
          ]),
          heading(4, 'favorites'),
          cards(5, 'favorite', controller: horizontal),
          heading(6, 'collection'),
          cards(7, 'collection'),
          heading(8, 'last'),
          cards(9, 'last'),
        ],
      ),
    );
    return MaterialApp(
      builder: FlutterSmartDialog.init(),
      navigatorObservers: [FlutterSmartDialog.observer],
      home: Scaffold(
        body: HomeNavigation(
          child: MainLayout(
            bottomNav: null,
            sideBar: SizedBox(
              width: 96,
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 60),
                  child: button('sidebar'),
                ),
              ),
            ),
            body: HomeNavigationPage(
              active: active,
              child: MineNavigation(child: content),
            ),
          ),
        ),
      ),
    );
  }

  void dispose() {
    for (final node in nodes.values) {
      node.dispose();
    }
    vertical.dispose();
    horizontal.dispose();
  }
}

Future<_MineFixture> _mount(WidgetTester tester) async {
  tester.view.physicalSize = const Size(960, 540);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final fixture = _MineFixture();
  addTearDown(fixture.dispose);
  await tester.pumpWidget(fixture.app());
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> _focus(WidgetTester tester, FocusNode node) async {
  node.requestFocus();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('three statistics and four shortcuts never skip a vertical row', (
    tester,
  ) async {
    final mine = await _mount(tester);
    for (final name in ['offline', 'history', 'subscriptions', 'later']) {
      await _focus(tester, mine.node(name));
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        ['following', 'fans', 'posts'].any(
          (name) => mine.node(name).hasPrimaryFocus,
        ),
        isTrue,
      );
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(mine.node(name).hasPrimaryFocus, isTrue);
    }
    await _focus(tester, mine.node('following'));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(mine.node('offline').hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'horizontal movement stays in the four-entry row at its right edge',
    (
      tester,
    ) async {
      final mine = await _mount(tester);
      final names = ['offline', 'history', 'subscriptions', 'later'];
      await _focus(tester, mine.node(names.first));
      for (final name in names.skip(1)) {
        await _press(tester, LogicalKeyboardKey.arrowRight);
        expect(mine.node(name).hasPrimaryFocus, isTrue);
      }
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(mine.node('later').hasPrimaryFocus, isTrue);
      expect(mine.node('favorites-refresh').hasFocus, isFalse);
      for (final name in names.reversed.skip(1)) {
        await _press(tester, LogicalKeyboardKey.arrowLeft);
        expect(mine.node(name).hasPrimaryFocus, isTrue);
      }
    },
  );

  testWidgets(
    'full-width account and heading retain the vertical column intent',
    (
      tester,
    ) async {
      final mine = await _mount(tester);
      await _focus(tester, mine.node('offline'));
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(mine.node('favorites').hasPrimaryFocus, isTrue);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(mine.node('offline').hasPrimaryFocus, isTrue);
      await _focus(tester, mine.node('history'));
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(mine.node('account').hasPrimaryFocus, isTrue);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(mine.node('history').hasPrimaryFocus, isTrue);
      // A deliberate horizontal move starts a new column, not the old anchor.
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(mine.node('subscriptions').hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('left exits to sidebar and right returns to the exact shortcut', (
    tester,
  ) async {
    final mine = await _mount(tester);
    await _focus(tester, mine.node('offline'));
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(mine.node('sidebar').hasPrimaryFocus, isTrue);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(mine.node('offline').hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'account and nested heading refresh have no wrapper focus stops',
    (
      tester,
    ) async {
      final mine = await _mount(tester);
      await _focus(tester, mine.node('account'));
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(mine.node('account').hasPrimaryFocus, isTrue);
      await _focus(tester, mine.node('favorites'));
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(mine.node('favorites-refresh').hasPrimaryFocus, isTrue);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(mine.node('favorites-refresh').hasPrimaryFocus, isTrue);
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(mine.node('favorites').hasPrimaryFocus, isTrue);
    },
  );

  testWidgets(
    'lazy horizontal cards remain reachable and vertical rows scroll',
    (
      tester,
    ) async {
      final mine = await _mount(tester);
      await _focus(tester, mine.node('favorite-0'));
      for (var index = 1; index <= 11; index++) {
        await _press(tester, LogicalKeyboardKey.arrowRight);
        expect(mine.node('favorite-$index').hasPrimaryFocus, isTrue);
        expect(
          tester.getBottomRight(find.text('favorite-$index')).dx,
          lessThanOrEqualTo(960),
        );
      }
      expect(mine.horizontal.offset, greaterThan(0));
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        mine.node('collection').hasPrimaryFocus ||
            mine.node('collection-refresh').hasPrimaryFocus,
        isTrue,
      );
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        mine.nodes.entries.any(
          (entry) =>
              entry.key.startsWith('collection-') &&
              entry.key != 'collection-refresh' &&
              entry.value.hasPrimaryFocus,
        ),
        isTrue,
      );
      expect(mine.vertical.offset, greaterThan(0));
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(mine.node('favorite-11').hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('hidden and disabled rows are skipped, not focused', (
    tester,
  ) async {
    final mine = await _mount(tester);
    for (final hidden in [true, false]) {
      mine
        ..hideStats = hidden
        ..enableStats = hidden;
      await tester.pumpWidget(mine.app());
      await tester.pumpAndSettle();
      await _focus(tester, mine.node('offline'));
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(mine.node('account').hasPrimaryFocus, isTrue);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(mine.node('offline').hasPrimaryFocus, isTrue);
    }
  });

  testWidgets('removed return targets and inactive pages never reclaim focus', (
    tester,
  ) async {
    final mine = await _mount(tester);
    await _focus(tester, mine.node('offline'));
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    mine.showOffline = false;
    await tester.pumpWidget(mine.app());
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(mine.node('offline').hasFocus, isFalse);
    expect(tester.takeException(), isNull);
    await _focus(tester, mine.node('history'));
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    mine.active = false;
    await tester.pumpWidget(mine.app());
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(mine.node('sidebar').hasPrimaryFocus, isTrue);
  });

  testWidgets('native modal keeps its own focus above the Mine route', (
    tester,
  ) async {
    final mine = await _mount(tester);
    await _focus(tester, mine.node('offline'));
    showDialog<void>(
      context: tester.element(find.text('offline')),
      builder: (_) => AlertDialog(
        content: TextButton(
          focusNode: mine.node('dialog'),
          autofocus: true,
          onPressed: () {},
          child: const Text('dialog'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(mine.node('dialog').hasPrimaryFocus, isTrue);
    expect(mine.node('favorites').hasFocus, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('non-focusing SmartDialog blocks navigation behind the overlay', (
    tester,
  ) async {
    final mine = await _mount(tester);
    await _focus(tester, mine.node('offline'));
    SmartDialog.show(
      builder: (_) => const Material(child: Text('cover')),
    );
    await tester.pumpAndSettle();
    final before = FocusManager.instance.primaryFocus;
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(FocusManager.instance.primaryFocus, same(before));
    expect(mine.node('favorites').hasFocus, isFalse);
    final dismissal = SmartDialog.dismiss(force: true);
    await tester.pumpAndSettle();
    await dismissal;
  });

  testWidgets('a standalone page with no sidebar stops at its left boundary', (
    tester,
  ) async {
    final target = FocusNode();
    addTearDown(target.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MineNavigation(
            child: MineNavigationRow(
              order: 3,
              child: TextButton(
                focusNode: target,
                autofocus: true,
                onPressed: () {},
                child: const Text('offline'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(target.hasPrimaryFocus, isTrue);
  });
}
