import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final shown = <String>[];
  final comments = <int, List<DanmakuElem>>{
    0: [
      DanmakuElem(progress: 90, content: 'end'),
      DanmakuElem(progress: 12, content: 'start'),
    ],
    100: [
      DanmakuElem(progress: 100, content: 'boundary'),
      DanmakuElem(progress: 150, content: 'later'),
      DanmakuElem(progress: 150, content: 'also later'),
    ],
    800: [DanmakuElem(progress: 810, content: 'target')],
  };
  late DanmakuReleaseClock clock;
  setUp(() {
    shown.clear();
    clock = DanmakuReleaseClock(
      (bucket) => comments[bucket],
      (item) => shown.add(item.content),
    );
  });

  test('spreads one bucket across frames without losing its tail', () {
    clock.advance(33);
    expect(shown, ['start']);
    clock
      ..advance(66)
      ..advance(100)
      ..advance(100);
    expect(shown, ['start', 'end', 'boundary']);
    clock.advance(150);
    expect(shown, ['start', 'end', 'boundary', 'later', 'also later']);
  });

  test('seek skips the backlog and rewinding permits another pass', () {
    clock
      ..advance(12)
      ..advance(810);
    expect(shown, ['start', 'target']);
    clock
      ..advance(0)
      ..advance(12);
    expect(shown, ['start', 'target', 'start']);
  });
}
