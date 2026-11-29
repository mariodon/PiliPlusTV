import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Reads oversized content before advancing focus, including lazy-list edges.
class RemoteScrollNavigation extends StatefulWidget {
  const RemoteScrollNavigation({
    super.key,
    required this.child,
    this.readingController,
    this.autofocus = false,
  });

  final Widget child;

  /// Makes a text/image pane itself a bounded remote reading target.
  final ScrollController? readingController;
  final bool autofocus;

  @override
  State<RemoteScrollNavigation> createState() => _RemoteScrollNavigationState();
}

class _RemoteScrollNavigationState extends State<RemoteScrollNavigation> {
  TraversalDirection? _direction;
  late final _policy = _ReadingTraversalPolicy(
    onDirection: (direction) => _direction = direction,
    requestFocusCallback: _requestFocus,
  );

  void _requestFocus(
    FocusNode node, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    final context = node.context;
    final scrollable = context == null
        ? null
        : Scrollable.maybeOf(context, axis: Axis.vertical);
    final position = scrollable?.position;
    final target = context?.findRenderObject();
    if (scrollable != null &&
        position != null &&
        position.hasContentDimensions &&
        target != null &&
        node.rect.height > position.viewportDimension) {
      node.requestFocus();
      final down = _direction == TraversalDirection.down;
      final up = _direction == TraversalDirection.up;
      double? readingEdge = down ? 0 : up ? 1 : null;
      final viewport = scrollable.context.findRenderObject();
      if (readingEdge == null && viewport is RenderBox && viewport.hasSize) {
        final viewportRect = viewport.localToGlobal(Offset.zero) & viewport.size;
        if (node.rect.top >= viewportRect.bottom) {
          readingEdge = 0;
        } else if (node.rect.bottom <= viewportRect.top) {
          readingEdge = 1;
        }
      }
      if (readingEdge != null) {
        // Enter at the reading edge, not the far end of an oversized item.
        unawaited(position.ensureVisible(
          target,
          alignment: readingEdge,
          duration: duration ?? Duration.zero,
          curve: curve ?? Curves.ease,
        ));
      }
      // Horizontal pane changes preserve the current reading position.
      // Only reveal the inner viewport in its ancestors, not the whole item.
      unawaited(Scrollable.ensureVisible(
        scrollable.context,
        alignment: alignment ?? 1,
        alignmentPolicy:
            alignmentPolicy ?? ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: duration ?? Duration.zero,
        curve: curve ?? Curves.ease,
      ));
      return;
    }
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      node,
      alignmentPolicy: alignmentPolicy,
      alignment: alignment,
      duration: duration,
      curve: curve,
    );
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!down && event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    final context = focused?.context;
    if (focused == null || context == null) return KeyEventResult.ignored;
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    final readingController =
        node.hasPrimaryFocus && widget.readingController?.hasClients == true
            ? widget.readingController
            : null;
    final position = readingController?.position ?? scrollable?.position;
    if (position == null || !position.hasContentDimensions) {
      return KeyEventResult.ignored;
    }

    bool scroll(double distance) {
      final target = (position.pixels + (down ? distance : -distance))
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((target - position.pixels).abs() < 1) return false;
      unawaited(position.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      ));
      return true;
    }

    final page = position.viewportDimension * 0.6;
    if (readingController != null) {
      return scroll(page) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    final viewport = scrollable?.context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) {
      return KeyEventResult.ignored;
    }
    final viewportRect = viewport.localToGlobal(Offset.zero) & viewport.size;
    final focusRect = focused.rect;
    final hiddenExtent = down
        ? focusRect.bottom - viewportRect.bottom
        : viewportRect.top - focusRect.top;
    if (hiddenExtent > 1 && scroll(hiddenExtent.clamp(0, page).toDouble())) {
      return KeyEventResult.handled;
    }
    final direction = down ? TraversalDirection.down : TraversalDirection.up;
    if (focused.focusInDirection(direction)) return KeyEventResult.handled;
    // A lazily built next item may not have a focus node yet.
    return scroll(page) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: _policy,
    child: Focus(
      canRequestFocus: widget.readingController != null,
      autofocus: widget.autofocus,
      onKeyEvent: _onKeyEvent,
      child: widget.child,
    ),
  );
}

class _ReadingTraversalPolicy extends ReadingOrderTraversalPolicy {
  _ReadingTraversalPolicy({
    required this.onDirection,
    required super.requestFocusCallback,
  });

  final ValueChanged<TraversalDirection?> onDirection;

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    onDirection(direction);
    try {
      return super.inDirection(currentNode, direction);
    } finally {
      onDirection(null);
    }
  }
}
