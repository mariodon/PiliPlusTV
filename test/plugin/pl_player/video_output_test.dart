import 'package:PiliPlus/plugin/pl_player/video_output.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('direct output respects disabled, software and copy-first decoding', () {
    for (final mode in [
      null,
      'no',
      'no,mediacodec',
      'mediacodec-copy,auto-safe',
      'auto-copy',
    ]) {
      expect(supportsSurfaceOutput(mode), isFalse, reason: mode);
    }
    for (final mode in ['auto', 'auto-safe', 'mediacodec,auto-safe']) {
      expect(supportsSurfaceOutput(mode), isTrue, reason: mode);
    }
  });

  test('a late destruction cannot switch off the replacement surface', () {
    final state = <String, String>{};
    final binding =
        SurfaceBinding((name, value) {
            if (name == 'wid') {
              expect(state['vid'], 'no');
              expect(state['vo'], 'null');
            }
            if (name == 'vid' && value == 'auto') {
              expect(state['wid'], isNot('0'));
              expect(state['vo'], 'mediacodec_embed');
            }
            state[name] = value;
          })
          ..update(11, attached: true)
          ..update(12, attached: true)
          ..update(11, attached: false);
    expect(state, {'vid': 'auto', 'vo': 'mediacodec_embed', 'wid': '12'});
    binding.update(12, attached: false);
    expect(state, {'vid': 'no', 'vo': 'null', 'wid': '0'});
  });

  test('returning from another view respects audio-only playback', () {
    var audioOnly = false;
    final state = <String, String>{};
    final binding =
        SurfaceBinding(
            (name, value) => state[name] = value,
            audioOnly: () => audioOnly,
          )
          ..update(1, attached: true)
          ..update(2, attached: true);
    audioOnly = true;
    binding.update(2, attached: false);
    expect(state['wid'], '1');
    expect(state['vid'], 'no');
    audioOnly = false;
    binding
      ..update(1, attached: false)
      ..update(3, attached: true);
    expect(state['vid'], 'auto');
    expect(state['wid'], '3');
  });

  testWidgets(
    'only a committed pop removes the surface before the exit animation',
    (tester) async {
      final nav = GlobalKey<NavigatorState>();
      const surface = ValueKey('native video');
      final target = find.byKey(surface, skipOffstage: false);
      await tester.pumpWidget(
        WidgetsApp(
          navigatorKey: nav,
          color: const Color(0xff000000),
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => const SizedBox.expand(),
          ),
        ),
      );
      final navigator = nav.currentState!;
      final controlsVisible = ValueNotifier(true);
      addTearDown(controlsVisible.dispose);
      final route = PageRouteBuilder<void>(
        reverseTransitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (_, _, _) => ValueListenableBuilder(
          valueListenable: controlsVisible,
          builder: (_, visible, child) => PopScope<void>(
            canPop: !visible,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) controlsVisible.value = false;
            },
            child: child!,
          ),
          child: const SurfaceViewport(
            videoSize: Size(1080, 1920),
            fit: BoxFit.contain,
            alignment: Alignment.center,
            child: SizedBox.expand(key: surface),
          ),
        ),
      );
      navigator.push(route);
      await tester.pumpAndSettle();
      final original = tester.element(target);
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(controlsVisible.value, isFalse);
      expect(tester.element(target), same(original));
      navigator.push(
        PageRouteBuilder<void>(
          opaque: false,
          pageBuilder: (_, _, _) => const SizedBox.expand(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.element(target), same(original));
      navigator.pop();
      await tester.pumpAndSettle();
      expect(tester.element(target), same(original));
      await navigator.maybePop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(route.animation!.status, AnimationStatus.reverse);
      expect(target, findsNothing);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'surface mounts before video size and stays mounted across aspect changes',
    (tester) async {
      const surface = ValueKey('surface');
      final target = find.byKey(surface);
      Future<void> show(Size? video, {BoxFit fit = BoxFit.contain}) =>
          tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(devicePixelRatio: 2),
              child: Center(
                child: SizedBox(
                  width: 640,
                  height: 360,
                  child: SurfaceViewport(
                    videoSize: video,
                    fit: fit,
                    alignment: Alignment.center,
                    child: const ColoredBox(
                      key: surface,
                      color: Color(0xff314582),
                    ),
                  ),
                ),
              ),
            ),
          );
      await show(null);
      final mounted = tester.element(target);
      expect(tester.getSize(target), const Size(640, 360));
      await show(const Size(1080, 1920));
      expect(tester.getSize(target), const Size(202.5, 360));
      expect(
        tester.getCenter(target),
        tester.getCenter(find.byType(SurfaceViewport)),
      );
      await show(const Size(1920, 1080));
      expect(tester.getSize(target), const Size(640, 360));
      await show(const Size(1080, 1920), fit: BoxFit.cover);
      expect(tester.getSize(target).width, closeTo(640, 0.001));
      expect(tester.getSize(target).height, closeTo(640 * 16 / 9, 0.001));
      expect(tester.element(target), same(mounted));
    },
  );
}
