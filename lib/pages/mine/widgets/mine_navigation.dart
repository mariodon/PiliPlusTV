import 'package:flutter/rendering.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// A layout row, not an additional remote-control focus stop.
class MineNavigationRow extends InheritedWidget {
  const MineNavigationRow({
    super.key,
    required this.order,
    required super.child,
  });

  final int order;

  @override
  bool updateShouldNotify(MineNavigationRow oldWidget) =>
      order != oldWidget.order;
}

/// Keeps directional traversal within the visible Mine page's logical rows.
class MineNavigation extends StatefulWidget {
  const MineNavigation({super.key, required this.child});

  final Widget child;

  @override
  State<MineNavigation> createState() => _MineNavigationState();
}

class _MineNavigationState extends State<MineNavigation> {
  final _root = FocusNode(debugLabel: 'mine-navigation', skipTraversal: true);
  late final _policy = _MineTraversalPolicy(this);
  FocusNode? _returnTarget;
  FocusNode? _verticalTarget;
  double? _anchorX;

  bool get _available =>
      mounted &&
      ModalRoute.of(context)?.isCurrent != false &&
      !SmartDialog.checkExist();

  bool _usable(FocusNode node) {
    if (node is FocusScopeNode ||
        node.skipTraversal ||
        !node.canRequestFocus ||
        node.context == null) {
      return false;
    }
    final render = node.context!.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) {
      return false;
    }
    RenderObject? ancestor = render;
    while (ancestor != null) {
      if (ancestor is RenderOffstage && ancestor.offstage) return false;
      ancestor = ancestor.parent;
    }
    return !node.rect.isEmpty;
  }

  MineNavigationRow? _row(FocusNode node) {
    if (!_usable(node) || !node.ancestors.contains(_root)) {
      return null;
    }
    return node.context!.findAncestorWidgetOfExactType<MineNavigationRow>();
  }

  void _request(FocusNode node, TraversalDirection direction) {
    _policy.requestFocusCallback(
      node,
      alignmentPolicy:
          direction == TraversalDirection.up ||
              direction == TraversalDirection.left
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  void _focusChanged(bool focused) {
    _verticalTarget = null;
    _anchorX = null;
    if (!focused || _returnTarget == null) return;
    final target = _returnTarget!;
    _returnTarget = null;
    // Let the sidebar's traversal finish before replacing its geometric choice.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_available || !_root.hasFocus || _row(target) == null) return;
      _request(target, TraversalDirection.right);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  FocusNode? _sidebar(FocusNode current) {
    final route = ModalRoute.of(context);
    final left = _root.rect.left;
    final origin = current.rect.center;
    for (final scope in _root.ancestors.whereType<FocusScopeNode>()) {
      FocusNode? closest;
      var distance = double.infinity;
      for (final node in scope.traversalDescendants) {
        if (!_usable(node) ||
            node.ancestors.contains(_root) ||
            ModalRoute.of(node.context!) != route ||
            node.rect.right > left + 0.5) {
          continue;
        }
        final candidateDistance = (node.rect.center - origin).distanceSquared;
        if (candidateDistance < distance) {
          closest = node;
          distance = candidateDistance;
        }
      }
      if (closest != null) return closest;
    }
    return null;
  }

  bool _move(FocusNode current, TraversalDirection direction) {
    // SmartDialog may leave focus on its underlying route. Never move that
    // route's focus while either kind of dialog covers it.
    if (!_available) return true;
    final currentRow = _row(current);
    if (currentRow == null) {
      final first = _policy.findFirstFocusInDirection(current, direction);
      if (first != null) _request(first, direction);
      return true;
    }
    final horizontal =
        direction == TraversalDirection.left ||
        direction == TraversalDirection.right;
    final backwards =
        direction == TraversalDirection.left ||
        direction == TraversalDirection.up;
    if (horizontal) {
      _verticalTarget = null;
      _anchorX = null;
    } else if (_verticalTarget != current) {
      _anchorX = current.rect.center.dx;
    }
    final originX = horizontal ? current.rect.center.dx : _anchorX!;
    FocusNode? target;
    int? targetOrder;
    var distance = double.infinity;
    for (final node in _root.traversalDescendants) {
      if (node == current) continue;
      final row = _row(node);
      if (row == null) continue;
      if (horizontal) {
        if (row.order != currentRow.order) continue;
        final delta = node.rect.center.dx - originX;
        if (backwards ? delta >= 0 : delta <= 0) continue;
        if (delta.abs() < distance) {
          target = node;
          distance = delta.abs();
        }
      } else {
        if (backwards
            ? row.order >= currentRow.order
            : row.order <= currentRow.order) {
          continue;
        }
        final nearerRow =
            targetOrder == null ||
            (backwards ? row.order > targetOrder : row.order < targetOrder);
        if (!nearerRow && row.order != targetOrder) continue;
        final candidateDistance = (node.rect.center.dx - originX).abs();
        if (nearerRow || candidateDistance < distance) {
          target = node;
          targetOrder = row.order;
          distance = candidateDistance;
        }
      }
    }
    if (target != null) {
      // Preserve the intended column across full-width account/title controls.
      if (!horizontal) _verticalTarget = target;
      _request(target, direction);
    } else if (direction == TraversalDirection.left) {
      final sidebar = _sidebar(current);
      if (sidebar != null) {
        _returnTarget = current;
        _request(sidebar, direction);
      }
    }
    return true;
  }

  @override
  void dispose() {
    _root.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: _policy,
    child: Focus(
      focusNode: _root,
      canRequestFocus: false,
      onFocusChange: _focusChanged,
      child: widget.child,
    ),
  );
}

class _MineTraversalPolicy extends FocusTraversalPolicy {
  const _MineTraversalPolicy(this.owner);

  final _MineNavigationState owner;

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) => descendants;

  @override
  FocusNode? findFirstFocusInDirection(
    FocusNode currentNode,
    TraversalDirection direction,
  ) {
    if (!owner._available) return null;
    FocusNode? target;
    var edge = double.infinity;
    for (final node in owner._root.traversalDescendants) {
      if (owner._row(node) == null) continue;
      final rect = node.rect;
      final candidate = switch (direction) {
        TraversalDirection.up => -rect.bottom,
        TraversalDirection.down => rect.top,
        TraversalDirection.left => -rect.right,
        TraversalDirection.right => rect.left,
      };
      if (candidate < edge) {
        target = node;
        edge = candidate;
      }
    }
    return target;
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) =>
      owner._move(currentNode, direction);
}
