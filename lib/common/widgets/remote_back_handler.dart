import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Consume the complete key gesture before removing its route. Otherwise the
/// release can reach the underlying page or Android's native Back fallback.
class RemoteBackHandler extends StatelessWidget {
  const RemoteBackHandler({
    super.key,
    required this.onBack,
    required this.child,
  });

  final VoidCallback onBack;
  final Widget child;

  static KeyEventResult handle(KeyEvent event, VoidCallback onBack) {
    if (event.logicalKey != LogicalKeyboardKey.goBack &&
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent && !event.synthesized) onBack();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) => handle(event, onBack),
    child: child,
  );
}
