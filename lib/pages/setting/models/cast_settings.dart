import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/pages/setting/models/model.dart';
import 'package:PiliPlus/pages/setting/widgets/cast_discovery_dialog.dart';
import 'package:PiliPlus/services/cast/cast_discovery_service.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

List<SettingsModel> get castSettings => [
  if (Platform.isAndroid && Pref.tvMode) ...[
    SwitchModel(
      title: '允许手机投屏',
      subtitle: '应用在前台时接收同一局域网手机的投屏',
      leading: const Icon(Icons.cast),
      setKey: SettingBoxKey.castDiscoveryEnabled,
      defaultVal: true,
      onChanged: (_) => unawaited(
        CastDiscoveryService.instance.refresh(requestPermission: true),
      ),
    ),
    NormalModel(
      title: '投屏接收状态',
      subtitle: '查看设备名称、局域网地址或启动失败原因',
      leading: const Icon(Icons.info_outline),
      onTap: (context, _) => showDialog<void>(
        context: context,
        builder: (context) => CastDiscoveryDialog(
          status: CastDiscoveryService.instance.status,
          onRefresh: () => unawaited(
            CastDiscoveryService.instance.refresh(requestPermission: true),
          ),
        ),
      ),
    ),
    NormalModel(
      title: '重置投屏设备标识',
      subtitle: '重新生成投屏 UUID',
      leading: const Icon(Icons.refresh),
      onTap: (context, _) async {
        if (!await showConfirmDialog(
          context: context,
          title: const Text('重置投屏设备标识？'),
          content: const Text('会断开当前投屏并重新生成设备标识，手机端需重新搜索设备。'),
        )) {
          return;
        }
        final service = CastDiscoveryService.instance;
        final success = await service.resetDeviceIdentity();
        SmartDialog.showToast(
          success ? '已重置投屏设备标识' : service.status.value,
        );
      },
    ),
  ],
];
