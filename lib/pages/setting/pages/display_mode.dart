import 'dart:async';

import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class SetDisplayMode extends StatefulWidget {
  const SetDisplayMode({super.key});

  @override
  State<SetDisplayMode> createState() => _SetDisplayModeState();
}

class _SetDisplayModeState extends State<SetDisplayMode> {
  List<DisplayMode> modes = <DisplayMode>[];
  DisplayMode? active;
  DisplayMode? preferred;

  Box setting = GStorage.setting;

  @override
  void initState() {
    super.initState();
    init();
  }

  // 获取所有的mode
  Future<void> fetchAll() async {
    preferred = await FlutterDisplayMode.preferred;
    active = await FlutterDisplayMode.active;
    setting.put(SettingBoxKey.displayMode, preferred.toString());
    if (mounted) {
      setState(() {});
    }
  }

  // 初始化mode/手动设置
  Future<void> init() async {
    try {
      modes = await FlutterDisplayMode.supported;
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint(e.toString());
    }

    final value = setting.get(SettingBoxKey.displayMode);
    if (value != null) {
      preferred = modes.firstWhereOrNull((e) => e.toString() == value);
    }

    preferred ??= DisplayMode.auto;

    FlutterDisplayMode.setPreferredMode(preferred!).whenComplete(() {
      Timer(const Duration(milliseconds: 100), fetchAll);
    });
  }

  void _setPreferredMode(DisplayMode mode) {
    FlutterDisplayMode.setPreferredMode(mode).whenComplete(
      () => Timer(const Duration(milliseconds: 100), fetchAll),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = Pref.tvMode;
    final selectedIndex = isTv ? modes.indexOf(preferred ?? DisplayMode.auto) : -1;
    final options = ListView.builder(
      itemCount: modes.length,
      padding: .only(bottom: MediaQuery.viewPaddingOf(context).bottom),
      itemBuilder: (context, index) {
        final mode = modes[index];
        final title = mode == DisplayMode.auto
            ? const Text('自动')
            : Text('$mode${mode == active ? '  [系统]' : ''}');
        if (isTv) {
          final selected = mode == preferred;
          return RemoteFocusOutline(
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                autofocus: index == (selectedIndex < 0 ? 0 : selectedIndex),
                selected: selected,
                leading: Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: title,
                onTap: () => _setPreferredMode(mode),
              ),
            ),
          );
        }
        return RadioListTile<DisplayMode>(value: mode, title: title);
      },
    );
    return SimpleScaffold(
      appBar: AppBar(title: const Text('屏幕帧率设置')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding:
                MediaQuery.viewPaddingOf(context).copyWith(top: 0, bottom: 0) +
                const EdgeInsets.only(left: 25, top: 10, bottom: 5),
            child: Text(
              '没有生效？重启app试试',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          Expanded(
            child: isTv
                ? Shortcuts(
                    shortcuts: const {
                      SingleActivator(LogicalKeyboardKey.arrowUp):
                          PreviousFocusIntent(),
                      SingleActivator(LogicalKeyboardKey.arrowLeft):
                          PreviousFocusIntent(),
                      SingleActivator(LogicalKeyboardKey.arrowDown):
                          NextFocusIntent(),
                      SingleActivator(LogicalKeyboardKey.arrowRight):
                          NextFocusIntent(),
                      SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                      SingleActivator(LogicalKeyboardKey.select):
                          ActivateIntent(),
                      SingleActivator(LogicalKeyboardKey.gameButtonA):
                          ActivateIntent(),
                    },
                    child: options,
                  )
                : RadioGroup<DisplayMode>(
                    onChanged: (mode) => _setPreferredMode(mode!),
                    groupValue: preferred,
                    child: options,
                  ),
          ),
        ],
      ),
    );
  }
}
