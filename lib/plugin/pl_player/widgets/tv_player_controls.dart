import 'dart:async';

import 'package:PiliPlus/common/widgets/remote_back_handler.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/common_btn.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Hidden controls use playback shortcuts; visible controls use directional
/// focus navigation. Visibility and player lifetime remain with the caller.
class TvPlayerControls extends StatefulWidget {
  const TvPlayerControls({
    super.key,
    required this.visible,
    required this.onShow,
    required this.onHide,
    required this.onTogglePlay,
    required this.onActiveChanged,
    required this.child,
    this.onBack,
    this.onSeekBackward,
    this.onSeekForward,
    this.onBoost,
  });

  final bool visible;
  final VoidCallback onShow;
  final VoidCallback onHide;
  final VoidCallback onTogglePlay;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback? onBack;
  final VoidCallback? onSeekBackward;
  final VoidCallback? onSeekForward;
  final ValueChanged<bool>? onBoost;
  final Widget child;

  @override
  State<TvPlayerControls> createState() => _TvPlayerControlsState();
}

class _TvPlayerControlsState extends State<TvPlayerControls>
    with WidgetsBindingObserver {
  final _focus = FocusNode(debugLabel: 'player-remote');
  bool _active = false;
  bool _routeCurrent = false;
  Timer? _holdTimer;
  Timer? _hideTimer;
  bool _resumed = true;
  LogicalKeyboardKey? _confirmKey;
  FocusNode? _confirmFocus;
  bool _boosting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_updateActive);
    HardwareKeyboard.instance.addHandler(_onActivity);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context)?.isCurrent != false;
    if (current && !_routeCurrent) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        // The loading button/outer page may already own this route's focus.
        // Autofocus alone does not transfer it when the media widget arrives.
        if (!_focus.hasFocus) _focus.requestFocus();
        if (widget.visible && (_focus.hasPrimaryFocus || !_focus.hasFocus)) {
          _showAndFocus();
        }
        _restartHideTimer();
      });
    } else if (!current) {
      _hideTimer?.cancel();
      _cancelConfirmAfterFrame();
    }
    _routeCurrent = current;
  }

  void _cancelConfirmAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cancelConfirm();
    });
  }

  void _cancelConfirm() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _confirmKey = null;
    _confirmFocus?.removeListener(_onConfirmFocusChanged);
    _confirmFocus = null;
    if (_boosting) {
      _boosting = false;
      widget.onBoost?.call(false);
    }
  }

  void _onConfirmFocusChanged() {
    if (_confirmFocus?.hasPrimaryFocus != true) _cancelConfirm();
  }

  void _handleConfirm(KeyEvent event) {
    if (event is KeyDownEvent && _confirmKey == null) {
      _confirmKey = event.logicalKey;
      _confirmFocus = FocusManager.instance.primaryFocus;
      _confirmFocus?.addListener(_onConfirmFocusChanged);
      if (widget.onBoost != null) {
        _holdTimer = Timer(const Duration(milliseconds: 400), () {
          if (!mounted ||
              _confirmFocus?.hasPrimaryFocus != true ||
              !_routeCurrent) {
            return;
          }
          _boosting = true;
          widget.onBoost?.call(true);
        });
      }
    } else if (event is KeyUpEvent && event.logicalKey == _confirmKey) {
      final toggle = !_boosting && !event.synthesized;
      _cancelConfirm();
      if (toggle) widget.onTogglePlay();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (!_resumed) {
      _cancelConfirm();
    }
    _restartHideTimer();
  }

  void _updateActive() {
    if (!_focus.hasFocus) {
      _cancelConfirm();
    }
    final active = widget.visible && _focus.hasFocus;
    if (_active != active) {
      _active = active;
      widget.onActiveChanged(active);
      _restartHideTimer();
    }
  }

  @override
  void didUpdateWidget(TvPlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      _cancelConfirmAfterFrame();
    }
    if (!widget.visible) _hideTimer?.cancel();
    if (!widget.visible && oldWidget.visible && _focus.hasFocus) {
      _focus.requestFocus();
    }
    if (widget.visible && !oldWidget.visible && _focus.hasPrimaryFocus) {
      _focusFirstControl();
    }
    _updateActive();
  }

  void _showAndFocus() {
    widget.onShow();
    _focusFirstControl();
  }

  void _focusFirstControl() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focus.hasFocus || !widget.visible) return;
      final candidates = _focus.traversalDescendants;
      FocusNode? first;
      for (final node in candidates) {
        first ??= node;
        if (node.context?.findAncestorWidgetOfExactType<ComBtn>()?.focusLabel ==
            'player-play') {
          first = node;
          break;
        }
      }
      first?.requestFocus();
    });
  }

  static bool _isConfirmKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;

  bool get _canAutoHide =>
      widget.visible &&
      _focus.hasFocus &&
      _routeCurrent &&
      _resumed &&
      !HardwareKeyboard.instance.logicalKeysPressed.any(_isConfirmKey);

  // Observe activity even when a child button consumes the key event.
  bool _onActivity(KeyEvent event) {
    if (_focus.hasFocus && _routeCurrent && !event.synthesized) {
      _restartHideTimer();
    }
    return false;
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!_canAutoHide) return;
    _hideTimer = Timer(const Duration(seconds: 5), () {
      _hideTimer = null;
      if (mounted && _canAutoHide) _hideControls();
    });
  }

  void _hideControls() {
    _hideTimer?.cancel();
    _cancelConfirm();
    if (_active) {
      _active = false;
      widget.onActiveChanged(false);
    }
    _focus.requestFocus();
    widget.onHide();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // A popup owns its own navigation, even while a transition retains focus.
    if (!_resumed || ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu) {
      _cancelConfirm();
      if (event is KeyUpEvent && !event.synthesized) {
        if (widget.visible) {
          _hideControls();
        } else {
          _showAndFocus();
        }
      }
      return KeyEventResult.handled;
    }
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    if (direction != null) {
      _cancelConfirm();
      if (!widget.visible &&
          (direction == TraversalDirection.left ||
              direction == TraversalDirection.right)) {
        if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
            !event.synthesized) {
          if (direction == TraversalDirection.left) {
            widget.onSeekBackward?.call();
          } else {
            widget.onSeekForward?.call();
          }
        }
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        if (!widget.visible || node.hasPrimaryFocus) {
          _showAndFocus();
        } else {
          FocusManager.instance.primaryFocus?.focusInDirection(direction);
        }
      }
      return KeyEventResult.handled;
    }
    if (_isConfirmKey(key)) {
      final playButton = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<ComBtn>();
      if (!widget.visible || playButton?.focusLabel == 'player-play') {
        _handleConfirm(event);
        return KeyEventResult.handled;
      }
      if (node.hasPrimaryFocus) {
        if (event is KeyDownEvent) _showAndFocus();
        return KeyEventResult.handled;
      }
      // Material buttons handle ActivateIntent; custom player buttons consume
      // confirm themselves. Never turn an unhandled confirm into danmaku input.
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack) {
      _cancelConfirm();
      if (!widget.visible && widget.onBack == null) {
        return KeyEventResult.ignored;
      }
      return RemoteBackHandler.handle(event, () {
        if (widget.visible) {
          _hideControls();
        } else {
          widget.onBack?.call();
        }
      });
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onActivity);
    _cancelConfirm();
    WidgetsBinding.instance.removeObserver(this);
    _focus.dispose();
    if (_active) widget.onActiveChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const <ShortcutActivator, Intent>{
      SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
    },
    child: FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: Focus(
        focusNode: _focus,
        skipTraversal: widget.visible,
        onKeyEvent: _onKey,
        child: ExcludeFocus(
          excluding: !widget.visible,
          child: widget.child,
        ),
      ),
    ),
  );
}
