import 'package:PiliPlus/plugin/pl_player/playback_wakelock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('releases wakelock only after the last active owner stops', () async {
    final transitions = <bool>[];
    final lock = PlaybackWakeLock(
      toggle: (value) async => transitions.add(value),
    );
    final normal = Object();
    final cast = Object();

    await lock.set(normal, true);
    await lock.set(cast, true);
    await lock.set(normal, false);
    expect(transitions, [true]);

    // Releasing a non-owner is a no-op.
    await lock.set(Object(), false);
    expect(transitions, [true]);

    await lock.set(cast, false);
    expect(transitions, [true, false]);
  });
}
