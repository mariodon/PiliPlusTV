import 'package:PiliPlus/common/widgets/gesture/tap_gesture_recognizer.dart';
import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps phone tap targets while making detail links actionable on a TV.
class VideoDetailAction extends StatelessWidget {
  const VideoDetailAction({
    super.key,
    required this.onTap,
    required this.child,
    this.onSecondaryTap,
  });

  final VoidCallback onTap;
  final Widget child;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    if (!Pref.tvMode) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onSecondaryTap: onSecondaryTap,
        child: child,
      );
    }
    return RemoteFocusOutline(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          onSecondaryTap: onSecondaryTap,
          child: child,
        ),
      ),
    );
  }
}

InlineSpan videoDescriptionLink({
  required String text,
  required Color color,
  required VoidCallback onTap,
}) {
  final style = TextStyle(color: color);
  if (!Pref.tvMode) {
    return TextSpan(
      text: text,
      style: style,
      recognizer: NoDeadlineTapGestureRecognizer()..onTap = onTap,
    );
  }
  return WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: VideoDetailAction(
      onTap: onTap,
      child: Text(text, style: style),
    ),
  );
}
