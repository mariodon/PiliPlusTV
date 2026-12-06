import 'package:wakelock_plus/wakelock_plus.dart';

/// Coordinates wakelock ownership between normal playback and cast playback.
class PlaybackWakeLock {
  PlaybackWakeLock({required this._toggle});

  static final instance = PlaybackWakeLock(
    toggle: (enabled) => WakelockPlus.toggle(enable: enabled),
  );

  final Future<void> Function(bool enabled) _toggle;
  final Set<Object> _owners = Set.identity();

  Future<void> set(Object owner, bool enabled) async {
    if (enabled) {
      if (!_owners.add(owner) || _owners.length > 1) return;
      try {
        await _toggle(true);
      } catch (_) {
        _owners.remove(owner);
        rethrow;
      }
    } else {
      if (!_owners.remove(owner) || _owners.isNotEmpty) return;
      await _toggle(false);
    }
  }
}
