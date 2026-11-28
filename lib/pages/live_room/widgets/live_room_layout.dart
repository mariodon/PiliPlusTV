import 'package:PiliPlus/pages/video/widgets/tv_video_route.dart';
import 'package:material_ui/material_ui.dart';

/// TV owns the viewport before media loads, without entering phone fullscreen.
class LiveRoomLayout extends StatelessWidget {
  const LiveRoomLayout({
    super.key,
    required this.isTv,
    required this.controlsVisible,
    required this.phoneCanPop,
    required this.hideControls,
    required this.onPopInvokedWithResult,
    required this.onBack,
    required this.playerBuilder,
    required this.phoneBuilder,
  });

  final bool isTv;
  final bool controlsVisible;
  final bool phoneCanPop;
  final VoidCallback hideControls;
  final PopInvokedWithResultCallback<Object?> onPopInvokedWithResult;
  final VoidCallback onBack;
  final LayoutWidgetBuilder playerBuilder;
  final WidgetBuilder phoneBuilder;

  @override
  Widget build(BuildContext context) => VideoRouteBackScope(
    isTv: isTv,
    controlsVisible: controlsVisible,
    phoneCanPop: phoneCanPop,
    hideControls: hideControls,
    onPopInvokedWithResult: onPopInvokedWithResult,
    child: isTv
        ? TvVideoSurface(onBack: onBack, builder: playerBuilder)
        : phoneBuilder(context),
  );
}
