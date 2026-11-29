import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/duration.dart';
import 'package:get/get.dart';

/// Remote input edits a visible target; only release submits a native seek.
/// Command acceptance alone must not reveal the old playback timeline.
class TvSeekPreview {
  final target = Rxn<Duration>();
  final editing = false.obs;
  Duration _position = Duration.zero;
  bool _buffering = false;
  bool _submitted = false;
  bool _reached = false;
  bool _minimumVisibleElapsed = false;
  bool _disposed = false;
  int _generation = 0;
  Timer? _hideTimer;

  void preview(
    Duration offset, {
    required Duration position,
    required Duration total,
  }) {
    if (_disposed || total <= Duration.zero) return;
    final next = ((target.value ?? position) + offset).clamp(
      Duration.zero,
      total,
    );
    _generation++;
    _hideTimer?.cancel();
    _position = position;
    _submitted = false;
    _reached = false;
    _minimumVisibleElapsed = false;
    editing.value = true;
    target.value = next;
  }

  Future<void> commit(Future<bool> Function(Duration) seek) async {
    if (_disposed) return;
    final destination = target.value;
    if (!editing.value || destination == null) return;
    final generation = ++_generation;
    editing.value = false;
    _submitted = false;
    _reached = false;
    _minimumVisibleElapsed = false;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 800), () {
      if (generation != _generation) return;
      _minimumVisibleElapsed = true;
      _maybeHide();
    });
    try {
      final success = await seek(destination);
      if (generation != _generation) return;
      if (!success) {
        cancel();
        return;
      }
      _submitted = true;
      _observePosition();
      _maybeHide();
    } catch (_) {
      if (generation == _generation) cancel();
      rethrow;
    }
  }

  void updatePlayback(Duration position, {required bool buffering}) {
    if (_disposed) return;
    _position = position;
    _buffering = buffering;
    _observePosition();
    _maybeHide();
  }

  void _observePosition() {
    // A transient target position while buffering is not settled playback.
    if (_buffering) {
      _reached = false;
      return;
    }
    final destination = target.value;
    if (!editing.value &&
        destination != null &&
        (_position - destination).abs() <= const Duration(seconds: 1)) {
      _reached = true;
    }
  }

  void _maybeHide() {
    if (!editing.value &&
        _submitted &&
        _reached &&
        !_buffering &&
        _minimumVisibleElapsed) {
      cancel();
    }
  }

  void cancel() {
    if (_disposed) return;
    _generation++;
    _hideTimer?.cancel();
    _hideTimer = null;
    _submitted = false;
    _reached = false;
    _minimumVisibleElapsed = false;
    editing.value = false;
    target.value = null;
  }

  void dispose() {
    if (_disposed) return;
    cancel();
    _disposed = true;
    target.close();
    editing.close();
  }
}
