import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  List<dynamic>? orientation;
  String? systemUiMode;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-tv-mode-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.setting.clear();
    orientation = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientation = call.arguments as List<dynamic>;
        }
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
          systemUiMode = call.arguments as String;
        }
        return null;
      },
    );
    // Reset the orientation cache through the production non-TV path.
    await fullMode();
    await showSystemBar();
    systemUiMode = null;
    orientation = null;
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test(
    'TV mode overrides old phone preferences without overwriting them',
    () async {
      await GStorage.setting.putAll({
        SettingBoxKey.tvMode: true,
        SettingBoxKey.horizontalScreen: false,
        SettingBoxKey.fullScreenMode: FullScreenMode.auto.index,
      });

      expect(Pref.horizontalScreen, isTrue);
      expect(Pref.fullScreenMode, FullScreenMode.none);
      await portraitUpMode();
      expect(orientation, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
      expect(GStorage.setting.get(SettingBoxKey.horizontalScreen), isFalse);
      expect(
        GStorage.setting.get(SettingBoxKey.fullScreenMode),
        FullScreenMode.auto.index,
      );
    },
  );

  test(
    'leaving fullscreen cannot restore portrait while TV mode is enabled',
    () async {
      await GStorage.setting.put(SettingBoxKey.tvMode, true);
      await landscapeLeftMode();
      await fullMode();
      await portraitUpMode();
      expect(orientation, [
        'DeviceOrientation.landscapeLeft',
        'DeviceOrientation.landscapeRight',
      ]);
    },
  );

  test(
    'turning off TV mode restores the saved phone orientation preference',
    () async {
      await GStorage.setting.putAll({
        SettingBoxKey.tvMode: true,
        SettingBoxKey.horizontalScreen: false,
      });
      await landscapeLeftMode();
      await GStorage.setting.put(SettingBoxKey.tvMode, false);

      expect(Pref.horizontalScreen, isFalse);
      await portraitUpMode();
      expect(orientation, ['DeviceOrientation.portraitUp']);
    },
  );

  test('TV stays immersive when a video route restores system bars', () async {
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
    await showSystemBar();
    expect(systemUiMode, 'SystemUiMode.immersiveSticky');
    expect(showSystemBar_, isFalse);
    systemUiMode = null;
    await showSystemBar();
    expect(systemUiMode, isNull);
    expect(showSystemBar_, isFalse);

    await GStorage.setting.put(SettingBoxKey.tvMode, false);
    await showSystemBar();
    expect(systemUiMode, 'SystemUiMode.edgeToEdge');
    expect(showSystemBar_, isTrue);
  });
}
