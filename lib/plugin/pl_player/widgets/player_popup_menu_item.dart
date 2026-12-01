import 'package:PiliPlus/common/widgets/remote_back_handler.dart';
import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:material_ui/material_ui.dart';

class PlayerPopupMenuItem<T> extends PopupMenuItem<T> {
  const PlayerPopupMenuItem({
    super.key,
    required this.isTv,
    super.value,
    super.onTap,
    super.enabled,
    super.height,
    super.padding,
    required super.child,
  });

  final bool isTv;

  @override
  PopupMenuItemState<T, PlayerPopupMenuItem<T>> createState() =>
      _PlayerPopupMenuItemState<T>();
}

class _PlayerPopupMenuItemState<T>
    extends PopupMenuItemState<T, PlayerPopupMenuItem<T>> {
  @override
  Widget build(BuildContext context) {
    final child = super.build(context);
    if (!widget.isTv) return child;
    return RemoteBackHandler(
      // Dismiss on release so Back cannot also hide the underlying controls.
      onBack: () => Navigator.of(context).maybePop(),
      child: RemoteFocusOutline(
        decoration: RemoteFocusOutline.playerDecoration,
        position: DecorationPosition.background,
        child: child,
      ),
    );
  }
}
