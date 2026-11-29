import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/tv_seek_preview.dart';
import 'package:flutter_test/flutter_test.dart';

const _total = Duration(minutes: 10);
const _start = Duration(seconds: 20);

void _preview(
  TvSeekPreview model,
  int seconds, {
  Duration position = _start,
  Duration total = _total,
}) {
  model.preview(Duration(seconds: seconds), position: position, total: total);
}

void main() {
  test('offsets accumulate from the target and clamp in both directions', () {
    final model = TvSeekPreview();
    addTearDown(model.dispose);

    _preview(model, 10);
    expect(model.target.value, const Duration(seconds: 30));
    _preview(model, 30, position: const Duration(seconds: 21));
    expect(model.target.value, const Duration(seconds: 60));
    _preview(model, -10);
    expect(model.target.value, const Duration(seconds: 50));
    _preview(model, 1000);
    expect(model.target.value, _total);
    _preview(model, -1000);
    expect(model.target.value, Duration.zero);
    expect(model.editing.value, isTrue);
  });

  test('unknown or invalid duration cannot start a preview', () {
    final model = TvSeekPreview();
    addTearDown(model.dispose);

    _preview(model, 10, total: Duration.zero);
    _preview(model, 10, total: const Duration(seconds: -1));
    expect(model.target.value, isNull);
    expect(model.editing.value, isFalse);
  });

  testWidgets('a held preview submits only once when committed', (tester) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    final destinations = <Duration>[];
    final completion = Completer<bool>();
    Future<bool> seek(Duration target) {
      destinations.add(target);
      return completion.future;
    }

    _preview(model, 10);
    for (var i = 0; i < 10; i++) {
      _preview(model, 30);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(destinations, isEmpty);
    expect(model.target.value, const Duration(seconds: 330));

    final submission = model.commit(seek);
    await model.commit(seek);
    expect(destinations, [const Duration(seconds: 330)]);
    completion.complete(true);
    await submission;
    await model.commit(seek);
    expect(destinations, hasLength(1));
    model.cancel();
  });

  testWidgets('settled playback retains release feedback for 800ms', (
    tester,
  ) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    _preview(model, 10);
    await model.commit((_) async => true);
    model.updatePlayback(const Duration(seconds: 30), buffering: false);

    await tester.pump(const Duration(milliseconds: 799));
    expect(model.target.value, const Duration(seconds: 30));
    await tester.pump(const Duration(milliseconds: 1));
    expect(model.target.value, isNull);
  });

  testWidgets('command acceptance does not reveal the old timeline', (
    tester,
  ) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    _preview(model, 10);
    await model.commit((_) async => true);
    model.updatePlayback(_start, buffering: false);
    await tester.pump(const Duration(seconds: 2));
    expect(model.target.value, const Duration(seconds: 30));

    model.updatePlayback(const Duration(seconds: 30), buffering: false);
    expect(model.target.value, isNull);
  });

  testWidgets('buffering cannot settle a transient target position', (
    tester,
  ) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    _preview(model, 10);
    await model.commit((_) async => true);
    model
      ..updatePlayback(const Duration(seconds: 30), buffering: false)
      ..updatePlayback(const Duration(seconds: 30), buffering: true);
    await tester.pump(const Duration(seconds: 2));
    expect(model.target.value, const Duration(seconds: 30));

    model.updatePlayback(_start, buffering: false);
    expect(model.target.value, const Duration(seconds: 30));
    model.updatePlayback(const Duration(seconds: 30), buffering: false);
    expect(model.target.value, isNull);
  });

  testWidgets('playback may arrive before a delayed native completion', (
    tester,
  ) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    final completion = Completer<bool>();
    _preview(model, 10);
    final submission = model.commit((_) => completion.future);
    model.updatePlayback(const Duration(seconds: 30), buffering: false);
    await tester.pump(const Duration(seconds: 2));
    expect(model.target.value, const Duration(seconds: 30));

    completion.complete(true);
    await submission;
    expect(model.target.value, isNull);
  });

  for (final oldSuccess in [true, false]) {
    testWidgets('late result ($oldSuccess) cannot clear a newer preview', (
      tester,
    ) async {
      final model = TvSeekPreview();
      addTearDown(model.dispose);
      final completion = Completer<bool>();
      _preview(model, 10);
      final submission = model.commit((_) => completion.future);
      _preview(model, 30);
      expect(model.target.value, const Duration(seconds: 60));

      completion.complete(oldSuccess);
      await submission;
      await tester.pump(const Duration(seconds: 2));
      expect(model.target.value, const Duration(seconds: 60));
      expect(model.editing.value, isTrue);

      final destinations = <Duration>[];
      await model.commit((target) async {
        destinations.add(target);
        return true;
      });
      expect(destinations, [const Duration(seconds: 60)]);
      model.updatePlayback(const Duration(seconds: 60), buffering: false);
      await tester.pump(const Duration(milliseconds: 800));
      expect(model.target.value, isNull);
    });
  }

  testWidgets('cancellation resets the target before replacement media', (
    tester,
  ) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    final completion = Completer<bool>();
    _preview(model, 10);
    final submission = model.commit((_) => completion.future);
    model.cancel();
    expect(model.target.value, isNull);
    expect(model.editing.value, isFalse);

    final destinations = <Duration>[];
    await model.commit((target) async {
      destinations.add(target);
      return true;
    });
    expect(destinations, isEmpty);
    _preview(model, 10, position: const Duration(seconds: 100));
    completion.complete(true);
    await submission;
    await tester.pump(const Duration(seconds: 2));
    expect(model.target.value, const Duration(seconds: 110));
    expect(model.editing.value, isTrue);
  });

  testWidgets('failed seeks clear release feedback immediately', (tester) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    _preview(model, 10);
    await model.commit((_) async => false);
    expect(model.target.value, isNull);
    expect(model.editing.value, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(model.target.value, isNull);
  });

  testWidgets('thrown seeks clear feedback and preserve the error', (
    tester,
  ) async {
    final model = TvSeekPreview();
    addTearDown(model.dispose);
    _preview(model, 10);
    final error = StateError('seek failed');
    await expectLater(
      model.commit((_) async => throw error),
      throwsA(same(error)),
    );
    expect(model.target.value, isNull);
    expect(model.editing.value, isFalse);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('disposed pending seeks cannot revive feedback or submit again', (
    tester,
  ) async {
    final model = TvSeekPreview();
    final completion = Completer<bool>();
    var submissions = 0;
    Future<bool> seek(Duration _) {
      submissions++;
      return completion.future;
    }

    _preview(model, 10);
    final submission = model.commit(seek);
    model.dispose();
    completion.complete(true);
    await submission;
    _preview(model, 30);
    model.updatePlayback(const Duration(seconds: 30), buffering: false);
    await model.commit(seek);
    await tester.pump(const Duration(seconds: 2));
    expect(submissions, 1);
    expect(model.target.value, isNull);
    model.dispose();
  });
}
