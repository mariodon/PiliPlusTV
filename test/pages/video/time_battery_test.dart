import 'dart:io';

import 'package:PiliPlus/pages/video/widgets/header_control.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _Header extends StatefulWidget {
  const _Header();

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> with TimeBatteryMixin {
  @override
  PlPlayerController get plPlayerController => throw UnimplementedError();

  @override
  bool get isPortrait => false;

  @override
  bool get isFullScreen => true;

  @override
  bool get horizontalScreen => true;

  @override
  void initState() {
    super.initState();
    now.value = '23:30';
    showCurrTimeIfNeeded(isFullScreen);
    getBatteryLevelIfNeeded();
  }

  @override
  Widget build(BuildContext context) => Row(children: timeBatteryWidgets!);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.fluttercommunity.plus/battery');
  late Directory directory;
  var batteryReads = 0;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-time-battery-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.setting.clear();
    batteryReads = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'getBatteryLevel') {
        batteryReads++;
        return 75;
      }
      throw PlatformException(code: 'unexpected_method', message: call.method);
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets('TV hides battery and preserves the clock even when enabled', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await GStorage.setting.put(SettingBoxKey.tvMode, true);
      await GStorage.setting.put(SettingBoxKey.showBatteryLevel, true);
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Header())));
    await tester.pump();

    expect(find.text('23:30'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(batteryReads, 0);
  });

  testWidgets('non-TV retains enabled battery display and clock', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await GStorage.setting.put(SettingBoxKey.tvMode, false);
      await GStorage.setting.put(SettingBoxKey.showBatteryLevel, true);
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Header())));
    await tester.pump();

    expect(find.text('23:30'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(batteryReads, 1);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('non-TV respects the disabled battery preference', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await GStorage.setting.put(SettingBoxKey.tvMode, false);
      await GStorage.setting.put(SettingBoxKey.showBatteryLevel, false);
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Header())));
    await tester.pump();

    expect(find.text('23:30'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    expect(batteryReads, 0);
  });
}
