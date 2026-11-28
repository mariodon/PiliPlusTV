import 'package:material_ui/material_ui.dart';

/// Highlights a remote target without adding another traversal stop.
class RemoteFocusOutline extends StatefulWidget {
  const RemoteFocusOutline({
    super.key,
    required this.child,
    this.enabled = true,
    this.decoration,
    this.position = DecorationPosition.foreground,
  });

  final Widget child;
  final bool enabled;
  final BoxDecoration? decoration;
  final DecorationPosition position;

  static const playerDecoration = BoxDecoration(
    color: Color(0x554488FF),
    border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 2)),
    borderRadius: BorderRadius.all(Radius.circular(6)),
  );

  @override
  State<RemoteFocusOutline> createState() => _RemoteFocusOutlineState();
}

class _RemoteFocusOutlineState extends State<RemoteFocusOutline> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final primary = Theme.of(context).colorScheme.primary;
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: DecoratedBox(
        position: widget.position,
        decoration: _focused
            ? widget.decoration ??
                  BoxDecoration(
                    color: primary.withValues(alpha: 0.12),
                    border: Border.all(color: primary, width: 2),
                    borderRadius: const BorderRadius.all(Radius.circular(6)),
                  )
            : const BoxDecoration(),
        child: widget.child,
      ),
    );
  }
}
