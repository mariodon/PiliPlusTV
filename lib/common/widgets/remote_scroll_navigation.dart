import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Reads oversized content before advancing focus, including lazy-list edges.
class RemoteScrollNavigation extends StatefulWidget {
  const RemoteScrollNavigation({
    super.key,
    required this.child,
    this.readingController,
    this.autofocus = false,
    this.readingTarget = false,
  });

  final Widget child;

  /// Makes a text/image pane itself a bounded remote reading target.
  final ScrollController? readingController;

  /// Reads an item using its ancestor scrollable before entering its controls.
  final bool readingTarget;
  final bool autofocus;

  @override
  State<RemoteScrollNavigation> createState() => _RemoteScrollNavigationState();
}

class _RemoteScrollNavigationState extends State<RemoteScrollNavigation> {
  TraversalDirection? _direction;
  LogicalKeyboardKey? _activationKey;
  bool get _isReadingTarget =>
      widget.readingController != null || widget.readingTarget;

  late final _focusNode = FocusNode(
    canRequestFocus: _isReadingTarget,
    descendantsAreTraversable: !_isReadingTarget,
    onKeyEvent: _onKeyEvent,
  )..addListener(_updateTraversal);
  late final _policy = _ReadingTraversalPolicy(
    onDirection: (direction) => _direction = direction,
    requestFocusCallback: _requestFocus,
  );

  void _updateTraversal() {
    if (!_focusNode.hasPrimaryFocus) _activationKey = null;
    // An inactive pane is one reading stop, not its offscreen controls.
    // Direct focus restoration (for example after a dialog) still works.
    final interacting = _focusNode.hasFocus && !_focusNode.hasPrimaryFocus;
    _focusNode.skipTraversal = _isReadingTarget && interacting;
    _focusNode.descendantsAreTraversable = !_isReadingTarget || interacting;
  }

  @override
  void didUpdateWidget(covariant RemoteScrollNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    _focusNode.canRequestFocus = _isReadingTarget;
    _updateTraversal();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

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
      double? readingEdge = down
          ? 0
          : up
          ? 1
          : null;
      final viewport = scrollable.context.findRenderObject();
      if (readingEdge == null && viewport is RenderBox && viewport.hasSize) {
        final viewportRect =
            viewport.localToGlobal(Offset.zero) & viewport.size;
        if (node.rect.top >= viewportRect.bottom) {
          readingEdge = 0;
        } else if (node.rect.bottom <= viewportRect.top) {
          readingEdge = 1;
        }
      }
      if (readingEdge != null) {
        // Enter at the reading edge, not the far end of an oversized item.
        unawaited(
          position.ensureVisible(
            target,
            alignment: readingEdge,
            duration: duration ?? Duration.zero,
            curve: curve ?? Curves.ease,
          ),
        );
      }
      // Horizontal pane changes preserve the current reading position.
      // Only reveal the inner viewport in its ancestors, not the whole item.
      unawaited(
        Scrollable.ensureVisible(
          scrollable.context,
          alignment: alignment ?? 1,
          alignmentPolicy:
              alignmentPolicy ?? ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: duration ?? Duration.zero,
          curve: curve ?? Curves.ease,
        ),
      );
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

  void _focusVisibleDescendant(FocusNode node) {
    final controller = widget.readingController;
    if (controller != null && !controller.hasClients) return;
    final position = controller?.position ??
        Scrollable.maybeOf(node.context!, axis: Axis.vertical)?.position;
    final viewport = position?.context.notificationContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    if (!viewport.attached) return;
    final visibleRect = (viewport.localToGlobal(Offset.zero) & viewport.size)
        .intersect(node.rect);
    if (visibleRect.isEmpty) return;
    // Enable only for explicit entry; the focus listener keeps traversal open
    // while a child owns focus and closes it again when the pane is left.
    node.descendantsAreTraversable = true;
    final candidates = node.traversalDescendants.where((candidate) {
      final target = candidate.context?.findRenderObject();
      return target is RenderBox &&
          target.attached &&
          target.hasSize &&
          !target.size.isEmpty &&
          candidate.rect.overlaps(visibleRect);
    });
    final ordered = _policy.sortDescendants(candidates, node);
    if (ordered.isNotEmpty) {
      // Explicit entry starts a new directional path, not a reversal of the
      // previous pane switch.
      _policy.invalidateScopeData(node.nearestScope!);
      // Do not ensureVisible: entering a control must preserve the reading page.
      ordered.first.requestFocus();
    } else {
      node.descendantsAreTraversable = false;
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (ModalRoute.of(node.context!)?.isCurrent == false ||
        SmartDialog.checkExist()) {
      _activationKey = null;
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (node.hasPrimaryFocus &&
        _isReadingTarget &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.select)) {
      if (event.synthesized) return KeyEventResult.handled;
      if (event is KeyDownEvent) {
        _activationKey = key;
      } else if (event is KeyUpEvent && _activationKey == key) {
        _activationKey = null;
        // Wait for release so this press cannot activate the newly focused child.
        _focusVisibleDescendant(node);
      }
      return KeyEventResult.handled;
    }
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
      unawaited(
        position.animateTo(
          target,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
        ),
      );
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
    child: Focus.withExternalFocusNode(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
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
