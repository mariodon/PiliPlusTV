import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Int32List;

import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

bool supportsSurfaceOutput(String? hwdec) => switch (hwdec?.split(',').first) {
  'mediacodec' || 'auto' || 'auto-safe' => true,
  _ => false,
};

Future<VideoController> createVideoOutput(
  Player player, {
  required String? hwdec,
  required bool surfaceView,
  bool Function()? audioOnly,
}) async {
  if (Platform.isAndroid && surfaceView && supportsSurfaceOutput(hwdec)) {
    return AndroidSurfaceController(player, audioOnly: audioOnly);
  }
  return VideoController.create(
    player,
    configuration: VideoControllerConfiguration(
      enableHardwareAcceleration: hwdec != null,
      androidAttachSurfaceAfterVideoParameters: false,
      hwdec: hwdec,
    ),
  );
}

const _viewType = 'com.example.piliplus/video-surface';
const _surfaceChannel = BasicMessageChannel<Object?>(
  _viewType,
  StandardMessageCodec(),
);

/// Several routes can briefly own a view for the same player during navigation.
/// Only the foremost live view may receive decoded frames.
class SurfaceBinding {
  SurfaceBinding(this._set, {this.audioOnly});

  final void Function(String, String) _set;
  final bool Function()? audioOnly;
  final _surfaces = <int>[];

  void update(int wid, {required bool attached}) {
    final previous = _surfaces.lastOrNull;
    if (attached) {
      _surfaces.add(wid);
    } else {
      _surfaces.remove(wid);
    }
    final next = _surfaces.lastOrNull;
    if (previous == next) return;

    // Stop the decoder before switching its native window, not just the VO.
    _set('vid', 'no');
    _set('vo', 'null');
    _set('wid', (next ?? 0).toString());
    if (next != null) {
      _set('vo', 'mediacodec_embed');
      if (audioOnly?.call() != true) _set('vid', 'auto');
    }
  }
}

class AndroidSurfaceController extends PlatformVideoController {
  static int _nextId = 0;
  final int _outputId = _nextId++;
  static final _outputs = <int, SurfaceBinding>{};

  // Keep acknowledging destruction even after the player has been disposed:
  // Android frees the global reference only when this reply arrives.
  static Future<Object?> _onSurface(Object? message) async {
    if (message case [final int id, final int wid, final bool attached]) {
      _outputs[id]?.update(wid, attached: attached);
    }
    return null;
  }

  AndroidSurfaceController(Player player, {bool Function()? audioOnly})
    : super(
        player,
        const VideoControllerConfiguration(
          vo: 'mediacodec_embed',
          hwdec: 'mediacodec',
        ),
      ) {
    if (_outputs.isEmpty) {
      _surfaceChannel.setMessageHandler(_onSurface);
    }
    _outputs[_outputId] = SurfaceBinding(
      player.setProperty,
      audioOnly: audioOnly,
    );
    // A preloaded player can open a file before its page mounts. Never use
    // mediacodec_embed with an invalid JNI reference or wait on the UI in mpv.
    player
      ..setProperty('vo', 'null')
      ..setProperty('hwdec', 'mediacodec')
      ..setProperty('hwdec-codecs', 'h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1')
      ..setProperty('vid', 'auto');
    final subscription = player.stream.size.listen((size) {
      final (width, height) = size;
      if (width > 0 && height > 0) {
        rect.value = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
      }
    });
    player.release.add(() async {
      _outputs.remove(_outputId);
      await subscription.cancel();
      rect.dispose();
      id.dispose();
    });
  }

  @override
  Future<void> setSize({int? width, int? height}) =>
      throw UnsupportedError('SurfaceView is sized by Android layout');
}

/// Mount before the first frame and lay out the actual surface, rather than
/// scaling a texture. Keep the same view alive when the video size changes.
class SurfaceViewport extends StatelessWidget {
  const SurfaceViewport({
    super.key,
    required this.videoSize,
    required this.fit,
    required this.alignment,
    this.aspectRatio,
    required this.child,
  });

  final Size? videoSize;
  final BoxFit fit;
  final Alignment alignment;
  final double? aspectRatio;
  final Widget child;

  @override
  Widget build(BuildContext context) => FutureBuilder<Object?>(
    // A popped route stays mounted for its reverse transition. Remove the
    // independent Android layer before that transition reveals the page below.
    // A dialog or a Back event consumed by the controls doesn't pop this route.
    future: ModalRoute.of(context)?.popped,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done) {
        return const SizedBox.expand();
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final bounds = constraints.biggest;
          var size = bounds;
          if (videoSize case final video? when !bounds.isEmpty) {
            final natural = video / MediaQuery.devicePixelRatioOf(context);
            final source = aspectRatio == null
                ? natural
                : Size(natural.height * aspectRatio!, natural.height);
            final fitted = applyBoxFit(fit, source, bounds);
            size = Size(
              source.width * fitted.destination.width / fitted.source.width,
              source.height * fitted.destination.height / fitted.source.height,
            );
          }
          return ClipRect(
            child: OverflowBox(
              alignment: alignment,
              minWidth: size.width,
              maxWidth: size.width,
              minHeight: size.height,
              maxHeight: size.height,
              child: child,
            ),
          );
        },
      );
    },
  );
}

// In TV fullscreen, Flutter draws controls and danmaku directly over the
// decoder. A platform view here would switch Flutter to image composition.
class _TvVideoSurface extends StatefulWidget {
  const _TvVideoSurface(this.output, {super.key});

  final int output;

  @override
  State<_TvVideoSurface> createState() => _TvVideoSurfaceState();
}

class _TvVideoSurfaceState extends State<_TvVideoSurface> {
  static int _nextToken = 0;
  final int _token = _nextToken++;
  late final _painter = _VideoWindowPainter(_place);
  (int, int, int, int)? _bounds;

  void _place(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject()! as RenderBox;
    // The app's scaled binding can use logical pixels different from the
    // engine's default. Round edges together to avoid a one-pixel seam.
    final scale =
        View.of(context).physicalSize.width / MediaQuery.sizeOf(context).width;
    final rect = Rect.fromPoints(
      box.localToGlobal(Offset.zero) * scale,
      box.localToGlobal(box.size.bottomRight(Offset.zero)) * scale,
    );
    if (!rect.isFinite || rect.isEmpty) return;
    final left = rect.left.round();
    final top = rect.top.round();
    final width = rect.right.round() - left;
    final height = rect.bottom.round() - top;
    final bounds = (left, top, width, height);
    if (_bounds == bounds || width == 0 || height == 0) return;
    _bounds = bounds;
    unawaited(
      _surfaceChannel.send(
        Int32List.fromList([_token, widget.output, left, top, width, height]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _painter,
    size: Size.infinite,
    willChange: true,
  );

  @override
  void dispose() {
    if (_bounds != null) {
      unawaited(_surfaceChannel.send(Int32List.fromList([_token])));
    }
    super.dispose();
  }
}

class _VideoWindowPainter extends CustomPainter {
  _VideoWindowPainter(this.place);

  final void Function(Duration) place;
  final Paint _clear = Paint()..blendMode = BlendMode.clear;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, _clear);
    WidgetsBinding.instance.addPostFrameCallback(place);
  }

  @override
  bool shouldRepaint(_VideoWindowPainter old) => old.place != place;
}

class PlayerVideo extends StatelessWidget {
  const PlayerVideo({
    super.key,
    required this.controller,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.aspectRatio,
    this.fill = const Color(0xff000000),
  });

  final VideoController controller;
  final BoxFit fit;
  final Alignment alignment;
  final double? aspectRatio;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final output = controller;
    if (output is! AndroidSurfaceController) {
      return FittedBox(
        fit: fit,
        alignment: alignment,
        child: SimpleVideo(
          controller: output,
          fill: fill,
          aspectRatio: aspectRatio,
        ),
      );
    }
    return ValueListenableBuilder(
      valueListenable: output.rect,
      child: DeviceUtils.isTV && Pref.tvMode
          ? _TvVideoSurface(output._outputId, key: ObjectKey(output))
          : ExcludeFocus(
              child: PlatformViewLink(
                key: ObjectKey(output),
                viewType: _viewType,
                onCreatePlatformView: (params) =>
                    PlatformViewsService.initExpensiveAndroidView(
                      id: params.id,
                      viewType: params.viewType,
                      layoutDirection: TextDirection.ltr,
                      creationParams: output._outputId,
                      creationParamsCodec: const StandardMessageCodec(),
                    )..addOnPlatformViewCreatedListener(
                      params.onPlatformViewCreated,
                    ),
                surfaceFactory: (_, view) => AndroidViewSurface(
                  controller: view as AndroidViewController,
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                  gestureRecognizers: const {},
                ),
              ),
            ),
      builder: (context, rect, child) => SurfaceViewport(
        videoSize: rect?.size,
        fit: fit,
        alignment: alignment,
        aspectRatio: aspectRatio,
        child: child!,
      ),
    );
  }
}
