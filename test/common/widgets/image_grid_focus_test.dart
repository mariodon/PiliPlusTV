import 'dart:io';

import 'package:PiliPlus/common/widgets/image_grid/image_grid_view.dart';
import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Finder _thumbnail(int index) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics && widget.properties.label == '图片，第 $index 张，共 2 张',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('piliplus-grid-focus-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    await GStorage.setting.put(SettingBoxKey.tvMode, true);
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  testWidgets('TV arrows select individual thumbnails without tinting images', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 600,
              child: ImageGridView(
                picArr: [
                  // Empty sources exercise the real grid's offline placeholders.
                  ImageModel(width: 200, height: 2000, url: ''),
                  ImageModel(width: 200, height: 2000, url: ''),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final first = Focus.of(tester.element(_thumbnail(1)));
    final second = Focus.of(tester.element(_thumbnail(2)));
    first.requestFocus();
    await tester.pumpAndSettle();

    Future<void> expectFocus(int selected) async {
      expect(first.hasPrimaryFocus, selected == 1);
      expect(second.hasPrimaryFocus, selected == 2);
      for (var index = 1; index <= 2; index++) {
        final outline = find.ancestor(
          of: _thumbnail(index),
          matching: find.byType(RemoteFocusOutline),
        );
        final decoration =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: outline,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect(decoration.color, isNull);
        expect(decoration.border, index == selected ? isNotNull : isNull);
      }
    }

    await expectFocus(1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await expectFocus(2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await expectFocus(1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
