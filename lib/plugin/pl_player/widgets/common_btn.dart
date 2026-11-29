import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

class ComBtn extends StatefulWidget {
  final Widget icon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final double width;
  final double height;
  final String? tooltip;

  final bool autofocus;
  final String? focusLabel;
  final bool keyboardActivation;
  const ComBtn({
    super.key,
    required this.icon,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.width = 34,
    this.height = 34,
    this.tooltip,
    this.autofocus = false,
    this.focusLabel,
    this.keyboardActivation = true,
  });

  @override
  State<ComBtn> createState() => _ComBtnState();
}

class _ComBtnState extends State<ComBtn> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final child = Focus(
      autofocus: widget.autofocus,
      debugLabel: widget.focusLabel,
      canRequestFocus: widget.onTap != null,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: (_, event) {
        if (!widget.keyboardActivation) return KeyEventResult.ignored;
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: _focused
            ? RemoteFocusOutline.playerDecoration
            : null,
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onSecondaryTap: widget.onSecondaryTap,
          behavior: HitTestBehavior.opaque,
          child: Center(child: widget.icon),
        ),
      ),
    );
    if (widget.tooltip != null) {
      return Tooltip(message: widget.tooltip!, child: child);
    }
    return child;
  }
}
