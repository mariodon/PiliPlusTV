import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:material_ui/material_ui.dart';

class FullscreenButton extends StatelessWidget {
  const FullscreenButton({
    super.key,
    required this.isFullScreen,
    required this.onChanged,
    this.onSecondaryTap,
    this.width = 35,
  });

  final bool isFullScreen;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onSecondaryTap;
  final double width;

  @override
  Widget build(BuildContext context) => ComBtn(
    focusLabel: 'player-fullscreen',
    width: width,
    height: 30,
    tooltip: isFullScreen ? '退出全屏' : '全屏',
    icon: Icon(
      isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
      size: 24,
      color: Colors.white,
    ),
    onTap: () => onChanged(!isFullScreen),
    onSecondaryTap: onSecondaryTap,
  );
}
