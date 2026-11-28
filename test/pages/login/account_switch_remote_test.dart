import 'dart:io';

import 'package:PiliPlus/common/widgets/radio_widget.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/pages/login/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  // Confirm persists account modes; keep Hive's asynchronous writes outside
  // the fake clock, including the continuation after the dialog closes.
  await tester.runAsync(() => tester.sendKeyEvent(key));
  await tester.pumpAndSettle();
}

bool _focused(WidgetTester tester, String text) =>
    Focus.of(tester.element(find.text(text))).hasPrimaryFocus;

RadioWidget<Account>? get _radio => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<RadioWidget<Account>>();

String? get _group => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<WrapRadioOptionsGroup<Account>>()?.groupTitle;

Future<void> _open(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(960, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(GetMaterialApp(
    defaultTransition: Transition.noTransition,
    builder: (_, child) => Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      },
      child: child!,
    ),
    home: Scaffold(body: Builder(builder: (context) => Center(
      child: TextButton(
        autofocus: true,
        onPressed: () => LoginPageController.switchAccountDialog(context),
        child: const Text('切换账号'),
      ),
    ))),
  ));
  await tester.pumpAndSettle();
  await _press(tester, LogicalKeyboardKey.enter);
  expect(find.byType(AlertDialog), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LoginAccount first;
  late LoginAccount second;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-account-remote-');
    Hive.init(directory.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    await Accounts.init();
  });

  setUp(() async {
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
    await Accounts.account.clear();
    final anonymous = AnonymousAccount();
    anonymous.type
      ..clear()
      ..addAll(AccountType.values);
    Accounts.accountMode.fillRange(0, Accounts.accountMode.length, anonymous);
    LoginAccount account(String id) => LoginAccount(
      BiliCookieJar.fromJson({'DedeUserID': id, 'bili_jct': 'test-csrf'}),
      'test-access', 'test-refresh', {}, 'test-buvid',
    )..activated = true;
    first = account('1001');
    second = account('1002');
    await Accounts.account.putAll({'1001': first, '1002': second});
  });

  tearDown(Get.reset);
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets('quick mode arrows reach Cancel and Confirm without applying changes', (
    tester,
  ) async {
    await _open(tester);
    expect(_focused(tester, '取消'), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_radio, isNotNull);
    for (var i = 0; i < 3; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
      if (_radio?.value == first) break;
    }
    final selected = FocusManager.instance.primaryFocus!.context!
        .findAncestorWidgetOfExactType<RadioGroup<Account>>()!.groupValue;
    expect(selected, first);
    expect(Accounts.main, isA<AnonymousAccount>());
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, '取消'), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, '确定'), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(tester, '取消'), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsNothing);
    expect(Accounts.accountMode.every((a) => a is AnonymousAccount), isTrue);
    expect(_focused(tester, '切换账号'), isTrue);
  });

  group('detailed mode', () {
    setUp(() {
      Accounts.accountMode[AccountType.video.index] = first;
      first.type.add(AccountType.video);
      AnonymousAccount().type.remove(AccountType.video);
    });

    testWidgets('horizontal navigation reaches Confirm and applies selected role', (
      tester,
    ) async {
      await _open(tester);
      expect(find.text('视频取流'), findsOneWidget);
      expect(_focused(tester, '取消'), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_group, AccountType.video.title);
      for (var i = 0; i < 3 && _radio?.value != second; i++) {
        await _press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(_radio?.value, second);
      await _press(tester, LogicalKeyboardKey.select);
      expect(Accounts.video, first);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focused(tester, '取消'), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focused(tester, '确定'), isTrue);
      await _press(tester, LogicalKeyboardKey.enter);
      expect(find.byType(AlertDialog), findsNothing);
      expect(Accounts.video, second);
      expect(Accounts.main, isA<AnonymousAccount>());
      await tester.runAsync(() => Accounts.account.flush());
      expect(Accounts.account.get('1002')!.type, contains(AccountType.video));
      expect(Accounts.account.get('1001')!.type, isNot(contains(AccountType.video)));
      expect(_focused(tester, '切换账号'), isTrue);
    });
  });

  group('no saved accounts', () {
    setUp(() => Accounts.account.clear());
    testWidgets('a single radio cannot trap the remote away from the actions', (
      tester,
    ) async {
      await _open(tester);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_radio?.value, isA<AnonymousAccount>());
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focused(tester, '取消'), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focused(tester, '确定'), isTrue);
      await _press(tester, LogicalKeyboardKey.select);
      expect(find.byType(AlertDialog), findsNothing);
      expect(_focused(tester, '切换账号'), isTrue);
    });
  });

  group('phone', () {
    setUp(() => GStorage.setting.put(SettingBoxKey.tvMode, false));
    testWidgets('radio Left and Right still change the account selection', (
      tester,
    ) async {
      await _open(tester);
      final anonymousRadio = find.byWidgetPredicate(
        (widget) => widget is RadioWidget<Account> && widget.value is AnonymousAccount,
      );
      tester.state<RadioWidgetState<Account>>(anonymousRadio).focusNode.requestFocus();
      await tester.pumpAndSettle();
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_radio?.value, first);
      expect(_focused(tester, '取消'), isFalse);
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(_radio?.value, isA<AnonymousAccount>());
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(Accounts.main, isA<AnonymousAccount>());
    });
  });
}
