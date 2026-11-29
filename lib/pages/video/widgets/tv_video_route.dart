import 'package:PiliPlus/common/widgets/remote_back_handler.dart';
import 'package:PiliPlus/common/widgets/remote_focus_outline.dart';
import 'package:PiliPlus/common/widgets/remote_scroll_navigation.dart';
import 'package:PiliPlus/common/widgets/flutter/pop_scope.dart' show popScope;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Fullscreen TV routes pop directly; phone fullscreen keeps its existing policy.
class VideoRouteBackScope extends StatelessWidget {
  const VideoRouteBackScope({
    super.key,
    required this.isTv,
    required this.controlsVisible,
    required this.phoneCanPop,
    required this.hideControls,
    required this.onPopInvokedWithResult,
    required this.child,
  });

  final bool isTv;
  final bool controlsVisible;
  final bool phoneCanPop;
  final VoidCallback hideControls;
  final PopInvokedWithResultCallback<Object?> onPopInvokedWithResult;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isTv) {
      return popScope(
        canPop: phoneCanPop,
        onPopInvokedWithResult: onPopInvokedWithResult,
        child: child,
      );
    }
    return PopScope<Object?>(
      canPop: !controlsVisible,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          if (controlsVisible) hideControls();
          return;
        }
        onPopInvokedWithResult(didPop, result);
      },
      child: child,
    );
  }
}

/// Owns the entire viewport even before the media backend has initialized.
class TvVideoSurface extends StatelessWidget {
  const TvVideoSurface({
    super.key,
    required this.onBack,
    required this.builder,
  });

  final VoidCallback onBack;
  final Widget Function(BuildContext, BoxConstraints) builder;

  @override
  Widget build(BuildContext context) => RemoteBackHandler(
    onBack: onBack,
    child: Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      child: Material(
        color: Colors.black,
        child: SizedBox.expand(child: LayoutBuilder(builder: builder)),
      ),
    ),
  );
}

/// A navigator modal, so Back dismisses it before reaching the player route.
class TvVideoPanel extends StatelessWidget {
  const TvVideoPanel({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.scrollController,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final ScrollController? scrollController;

  void _scroll(double direction) {
    final controller = scrollController;
    if (controller == null || !controller.hasClients) return;
    final position = controller.position;
    controller.animateTo(
      (position.pixels + direction * position.viewportDimension * 0.8)
          .clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (ModalRoute.of(context)?.isCurrent == false) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.contextMenu) {
        if (event is KeyUpEvent && !event.synthesized) {
          Navigator.of(context).maybePop();
        }
        return KeyEventResult.handled;
      }
      final back = RemoteBackHandler.handle(
        event,
        () => Navigator.of(context).maybePop(),
      );
      if (back == KeyEventResult.handled) return back;
      final direction = switch (event.logicalKey) {
        LogicalKeyboardKey.pageUp => -1.0,
        LogicalKeyboardKey.pageDown => 1.0,
        _ => 0.0,
      };
      if (direction == 0) return KeyEventResult.ignored;
      if (event is KeyDownEvent || event is KeyRepeatEvent) _scroll(direction);
      return KeyEventResult.handled;
    },
    child: Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      child: RemoteScrollNavigation(
        child: Dialog(
          insetPadding: const EdgeInsets.all(24),
          constraints: const BoxConstraints(maxWidth: 1000),
          child: SizedBox(
            width: 1000,
            height: MediaQuery.sizeOf(context).height * 0.9,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(title, style: Theme.of(context).textTheme.titleLarge),
                      ),
                      if (scrollController != null) ...[
                        RemoteFocusOutline(
                          child: IconButton(
                            tooltip: '向上翻页',
                            onPressed: () => _scroll(-1),
                            icon: const Icon(Icons.keyboard_double_arrow_up),
                          ),
                        ),
                        RemoteFocusOutline(
                          child: IconButton(
                            tooltip: '向下翻页',
                            onPressed: () => _scroll(1),
                            icon: const Icon(Icons.keyboard_double_arrow_down),
                          ),
                        ),
                      ],
                      RemoteFocusOutline(
                        child: IconButton(
                          autofocus: actions.isEmpty,
                          tooltip: '关闭',
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ],
                  ),
                  if (actions.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final action in actions)
                          RemoteFocusOutline(child: action),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Expanded(child: child),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
