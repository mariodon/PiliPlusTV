import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
import 'package:media_kit/media_kit.dart';

enum CastNativePlaybackEventType {
  started,
  loaded,
  restarted,
  completed,
  failed,
}

class CastNativePlaybackEvent {
  const CastNativePlaybackEvent(this.type, this.entryId, {this.errorCode = 0});

  final CastNativePlaybackEventType type;
  final int entryId;
  final int errorCode;
}

/// A separate client receives lifecycle events without consuming media_kit's queue.
class CastNativePlaybackEvents {
  CastNativePlaybackEvents(Player player, this.onEvent) {
    final name = 'piliplus_cast_events'.toNativeUtf8();
    try {
      _client = NativePlayer.mpv.mpv_create_client(player.ctx, name.cast());
    } finally {
      calloc.free(name);
    }
    if (_client == nullptr) {
      throw StateError('Unable to observe cast playback');
    }
    NativeCallable<Void Function(Pointer<Void>)>? wakeup;
    try {
      wakeup = NativeCallable<Void Function(Pointer<Void>)>.listener(
        (Pointer<Void> _) => drain(),
      );
      _wakeup = wakeup;
      NativePlayer.mpv.mpv_set_wakeup_callback(
        _client,
        wakeup.nativeFunction,
        nullptr,
      );
      // Arm libmpv's edge-triggered wakeup by draining to MPV_EVENT_NONE.
      drain();
    } catch (_) {
      if (!_disposed) {
        _disposed = true;
        NativePlayer.mpv.mpv_set_wakeup_callback(_client, nullptr, nullptr);
        NativePlayer.mpv.mpv_destroy(_client);
        wakeup?.close();
      }
      rethrow;
    }
  }

  final void Function(CastNativePlaybackEvent) onEvent;
  late final Pointer<mpv.mpv_handle> _client;
  late final NativeCallable<Void Function(Pointer<Void>)> _wakeup;
  int? _entryId;
  bool _disposed = false;

  void drain() {
    while (!_disposed) {
      final event = NativePlayer.mpv.mpv_wait_event(_client, 0).ref;
      switch (event.event_id) {
        case mpv.mpv_event_id.MPV_EVENT_NONE:
          return;
        case mpv.mpv_event_id.MPV_EVENT_START_FILE:
          final id = event.data
              .cast<mpv.mpv_event_start_file>()
              .ref
              .playlist_entry_id;
          _entryId = id;
          onEvent(
            CastNativePlaybackEvent(CastNativePlaybackEventType.started, id),
          );
        case mpv.mpv_event_id.MPV_EVENT_FILE_LOADED:
          if (_entryId case final id?) {
            onEvent(
              CastNativePlaybackEvent(CastNativePlaybackEventType.loaded, id),
            );
          }
        case mpv.mpv_event_id.MPV_EVENT_PLAYBACK_RESTART:
          if (_entryId case final id?) {
            onEvent(
              CastNativePlaybackEvent(
                CastNativePlaybackEventType.restarted,
                id,
              ),
            );
          }
        case mpv.mpv_event_id.MPV_EVENT_END_FILE:
          final end = event.data.cast<mpv.mpv_event_end_file>().ref;
          final id = end.playlist_entry_id;
          final reason = end.reason;
          final errorCode = end.error;
          if (_entryId == id) _entryId = null;
          if (reason == mpv.mpv_end_file_reason.MPV_END_FILE_REASON_ERROR) {
            onEvent(
              CastNativePlaybackEvent(
                CastNativePlaybackEventType.failed,
                id,
                errorCode: errorCode,
              ),
            );
          } else if (reason ==
              mpv.mpv_end_file_reason.MPV_END_FILE_REASON_EOF) {
            onEvent(
              CastNativePlaybackEvent(
                CastNativePlaybackEventType.completed,
                id,
              ),
            );
          }
        case mpv.mpv_event_id.MPV_EVENT_SHUTDOWN:
          dispose();
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    NativePlayer.mpv.mpv_set_wakeup_callback(_client, nullptr, nullptr);
    NativePlayer.mpv.mpv_destroy(_client);
    _wakeup.close();
  }
}
