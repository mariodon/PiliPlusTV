import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class CastDiscoveryDialog extends StatelessWidget {
  const CastDiscoveryDialog({
    super.key,
    required this.status,
    required this.onRefresh,
  });

  final ValueListenable<String> status;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('手机发现状态'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('手机和电视需在同一局域网。'),
            const SizedBox(height: 16),
            ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (context, value, child) => Text(value),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: onRefresh, child: const Text('重新检测')),
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('关闭'),
      ),
    ],
  );
}
