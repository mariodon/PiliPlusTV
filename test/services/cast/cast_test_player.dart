import 'dart:async';

import 'package:PiliPlus/services/cast/cast_player.dart';

class TestCastPlayer implements CastPlayer {
  final notifications = StreamController<CastPlayerEvent>.broadcast(sync: true);
  final commands = <(String, Map<String, dynamic>)>[];
  Future<void> Function(String, Map<String, dynamic>)? beforeHandle;
  bool disposed = false;
  int playState = 7;
  int volume = 40;
  int position = 0;
  int duration = 300000;
  double speed = 1;
  String title = '';

  @override
  Stream<CastPlayerEvent> get events => notifications.stream;

  @override
  Future<Map<String, dynamic>?> handle(
    String command,
    Map<String, dynamic> body,
  ) async {
    await beforeHandle?.call(command, body);
    if (disposed) throw StateError('Player disposed');
    commands.add((command, body));
    switch (command) {
      case 'Play':
      case 'PlayUrl':
        title = body['title'] as String? ?? '';
        playState = 4;
      case 'Pause':
        playState = 5;
      case 'Resume':
        playState = 4;
      case 'Stop':
        playState = 7;
      case 'Seek':
        position = (body['seekTs'] as num).toInt() * 1000;
      case 'SetVolume':
        volume = (body['volume'] as num).toInt().clamp(0, 100);
      case 'GetVolume':
        return {'volume': volume};
      case 'GetTvInfo':
        return {'tvVipInfo': -1, 'tvMid': 0};
      case 'SwitchSpeed':
        speed = (body['speed'] as num).toDouble();
      case 'GetPlayInfo':
        return {
          'playState': playState,
          'position': position,
          'duration': duration,
          'title': title,
          'volume': volume,
          'playItem': <String, dynamic>{},
          'speedInfo': {'currSpeed': speed},
        };
      default:
        throw UnsupportedError(command);
    }
    return null;
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await notifications.close();
  }
}
