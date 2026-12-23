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

  test('TV changes only unset fullscreen danmaku size and area', () async {
    await GStorage.setting.put(SettingBoxKey.tvMode, false);
    final originalSize = Pref.danmakuFontScaleFS;
    final originalArea = Pref.danmakuShowArea;
    final windowedSize = Pref.danmakuFontScale;

    await GStorage.setting.put(SettingBoxKey.tvMode, true);
    expect(Pref.danmakuFontScaleFS, 1.53);
    expect(Pref.danmakuShowArea, 0.25);
    expect(Pref.danmakuFontScale, windowedSize);

    await GStorage.setting.put(SettingBoxKey.tvMode, false);
    expect(Pref.danmakuFontScaleFS, originalSize);
    expect(Pref.danmakuShowArea, originalArea);

    await GStorage.setting.putAll({
      SettingBoxKey.tvMode: true,
      SettingBoxKey.danmakuFontScaleFS: 1.2,
      SettingBoxKey.danmakuShowArea: 0.5,
    });
    expect(Pref.danmakuFontScaleFS, 1.2);
    expect(Pref.danmakuShowArea, 0.5);
  });

  test(
    'continuous refill preserves byte limits and speed-scaled cache',
    () async {
      await GStorage.setting.putAll({
        SettingBoxKey.bufferSize: 6.0,
        SettingBoxKey.bufferSec: 12.0,
      });
      final batched = Pref.initBuffer(playbackSpeed: 1.5);
      final continuous = Pref.initBuffer(playbackSpeed: 1.5, continuous: true);
      expect(batched['demuxer-hysteresis-secs'], '12.000');
      expect(continuous, {...batched, 'demuxer-hysteresis-secs': '0'});
      expect(continuous['cache-secs'], '18.000');
      for (final key in ['demuxer-max-bytes', 'demuxer-max-back-bytes']) {
        expect(continuous[key], '${6 * 1024 * 1024}', reason: key);
      }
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
