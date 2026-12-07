import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/services/cast/app_cast_player.dart';
import 'package:PiliPlus/services/cast/cast_player.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:flutter_test/flutter_test.dart';

const _qualities = [
  {'quality': 80, 'description': '1080P', 'needLogin': false, 'needVip': false},
  {'quality': 64, 'description': '720P', 'needLogin': false, 'needVip': false},
];

class _Resolver implements CastSourceResolver {
  final requests = <CastMediaRequest>[];
  Completer<CastMediaSource>? pending;
  int? resolvedQuality;
  bool disposed = false;

  @override
  Future<CastMediaSource> resolve(
    CastMediaRequest request, {
    int? quality,
  }) async {
    requests.add(request);
    return pending?.future ??
        CastMediaSource(
          url: request.url ?? 'https://media.example/video',
          quality: resolvedQuality ?? quality ?? 80,
          qualities: _qualities,
        );
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _Controller implements CastPlaybackController {
  final bus = StreamController<CastPlaybackSnapshot>.broadcast(sync: true);
  @override
  CastPlaybackSnapshot snapshot = const CastPlaybackSnapshot();
  @override
  Stream<CastPlaybackSnapshot> get changes => bus.stream;
  final opened = <CastMediaRequest>[];
  final receivedDanmaku = <CastRemoteDanmaku>[];
  Duration? openedPosition;
  Duration? sought;
  bool? openedPlaying;
  bool disposed = false;

  void emit(CastPlaybackSnapshot state) {
    snapshot = state;
    bus.add(state);
  }

  @override
  Future<void> open(
    CastMediaSource source,
    CastMediaRequest request, {
    required Duration position,
    required bool play,
  }) async {
    opened.add(request);
    openedPosition = position;
    openedPlaying = play;
    emit(
      CastPlaybackSnapshot(
        playState: play ? 4 : 5,
        position: position,
        duration: const Duration(seconds: 300),
        speed: request.speed,
        danmaku: request.danmakuEnabled,
      ),
    );
  }

  @override
  Future<void> pause() async => emit(const CastPlaybackSnapshot(playState: 5));
  @override
  Future<void> resume() async => emit(const CastPlaybackSnapshot(playState: 4));
  @override
  Future<void> stop() async => emit(const CastPlaybackSnapshot(playState: 7));
  @override
  Future<void> seek(Duration position) async => sought = position;
  @override
  Future<double> getVolume() async => snapshot.volume;
  @override
  Future<void> setVolume(double volume) async => emit(
    CastPlaybackSnapshot(
      playState: snapshot.playState,
      position: snapshot.position,
      duration: snapshot.duration,
      volume: volume,
      speed: snapshot.speed,
      danmaku: snapshot.danmaku,
    ),
  );
  @override
  Future<void> setSpeed(double speed) async =>
      emit(CastPlaybackSnapshot(speed: speed));

  @override
  Future<void> setDanmaku(bool open) async {
    emit(
      CastPlaybackSnapshot(
        playState: snapshot.playState,
        position: snapshot.position,
        duration: snapshot.duration,
        volume: snapshot.volume,
        speed: snapshot.speed,
        danmaku: open,
      ),
    );
  }

  @override
  Future<void> appendDanmaku(CastRemoteDanmaku danmaku) async {
    receivedDanmaku.add(danmaku);
  }

  @override
  Future<void> setConnection(bool connected, String name) async {}

  @override
  Future<void> dispose() async {
    disposed = true;
    await bus.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Resolver resolver;
  late _Controller controller;
  late CastSessionPlayer player;
  late List<CastPlayerEvent> events;
  late StreamSubscription<CastPlayerEvent> subscription;

  setUp(() {
    resolver = _Resolver();
    controller = _Controller();
    player = CastSessionPlayer(
      resolver: resolver,
      createController: () => controller,
    );
    events = [];
    subscription = player.events.listen(events.add);
  });

  tearDown(() async {
    await player.dispose();
    if (!controller.disposed) await controller.dispose();
    await subscription.cancel();
  });

  test('app reports the current main account across login, switch, and logout', () async {
    final previous = List<Account>.of(Accounts.accountMode);
    addTearDown(() => Accounts.accountMode.setAll(0, previous));
    LoginAccount account(String mid) => LoginAccount(
      BiliCookieJar.fromJson({'DedeUserID': mid, 'bili_jct': 'test-csrf'}),
      'test-access',
      'test-refresh',
      {},
      'test-buvid',
    );
    final first = account('1001');
    final second = account('1002');
    final anonymous = AnonymousAccount();
    Accounts.accountMode[AccountType.main.index] = anonymous;
    Accounts.accountMode[AccountType.video.index] = second;
    final app = AppCastPlayer(
      resolver: resolver,
      createController: () => controller,
    );
    addTearDown(app.dispose);
    await app.handle('Play', {
      'aid': 123,
      'cid': 456,
      'contentType': 0,
      'accessKey': 'phone-only',
    });
    for (final (current, mid) in <(Account, int)>[
      (anonymous, 0),
      (first, 1001),
      (second, 1002),
      (anonymous, 0),
    ]) {
      Accounts.accountMode[AccountType.main.index] = current;
      expect(await app.handle('GetTvInfo', {}), {
        'tvMid': mid,
        'tvVipInfo': mid == 0 ? -1 : 0,
      });
    }
  });

  test('normalizes aliases, seek units, and hides credentials from playInfo', () async {
    await player.handle('Play', {
      'aid': '123',
      'cid': 456,
      'ct': 1,
      'eid': '789',
      'sid': 99,
      'key': 'phone-only',
      'mv': 6239999,
      'sk': '12345.9',
      'io': true,
      'userDesireQn': 80,
    });
    expect(controller.openedPosition, const Duration(seconds: 12));
    final info = (await player.handle('GetPlayInfo', {}))!;
    expect(info['playItem'], {
      'aid': 123,
      'cid': 456,
      'epId': 789,
      'seasonId': 99,
      'contentType': 2,
    });
    expect(info['position'], 12000);
    expect(info.toString(), isNot(contains('phone-only')));
  });

  test('live room IDs and danmaku preference handle native and legacy requests', () {
    for (final (body, expected) in <(Map<String, dynamic>, int?)>[
      ({'contentType': 3, 'roomId': 123, 'cid': 456}, 123),
      ({'contentType': 3, 'cid': 456}, 456),
      ({'roomId': 123}, 123),
      ({'contentType': 0, 'cid': 456}, null),
      ({'contentType': 3, 'roomId': 0}, null),
    ]) {
      expect(CastMediaRequest.play(body).liveRoomId, expected);
    }
    final legacy = CastMediaRequest.playUrl({
      'url': 'https://media.example/live.flv?bili_room_id=987',
    });
    expect(legacy.liveRoomId, 987);
    expect(legacy.danmakuPreference, isNull);
    expect(CastMediaRequest.play({'io': true}).danmakuPreference, isTrue);
    expect(CastMediaRequest.play({'io': false}).danmakuPreference, isFalse);
  });

  test('PlayUrl extracts projection metadata while keeping signed URL intact', () async {
    final extension = Uri.encodeQueryComponent(
      jsonEncode({
        'ver': 2,
        'content': {
          'aid': 123,
          'cid': 456,
          'ct': 0,
          'io': true,
          'mv': 6240000,
          'sk': 20,
        },
      }),
    );
    const media = 'https://media.example/video?signature=a%2fb%2B%2b';
    await player.handle('PlayUrl', {
      'url': '$media&nva_ext=$extension',
      'title': 'Phone video',
    });
    expect(resolver.requests.single.url, media);
    expect(controller.openedPosition, const Duration(seconds: 20));
    final info = (await player.handle('GetPlayInfo', {}))!;
    expect(info['url'], media);
    expect(info['danmakuState'], {'open': true});
  });

  test('maps progress units, danmaku switch, volume clamping, and quality fallback', () async {
    await player.handle('Play', {'aid': 123, 'cid': 456, 'contentType': 0});
    controller.emit(
      const CastPlaybackSnapshot(
        playState: 5,
        position: Duration(milliseconds: 23456),
        duration: Duration(milliseconds: 300999),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(events.where((e) => e.command == 'OnProgress').last.body, {
      'position': 23,
      'duration': 300,
    });
    expect((await player.handle('GetPlayInfo', {}))!['position'], 23456);

    await player.handle('SetVolume', {'volume': 140});
    expect(await player.handle('GetVolume', {}), {'volume': 100});

    await player.handle('SwitchDanmaku', {'open': true});
    expect((await player.handle('GetPlayInfo', {}))!['danmakuState'], {
      'open': true,
    });
    await Future<void>.delayed(Duration.zero);
    expect(
      events.where((event) => event.command == 'OnDanmakuSwitch').last.body,
      {'open': true},
    );
    await player.handle('SwitchDanmaku', {'open': false});
    await Future<void>.delayed(Duration.zero);
    expect((await player.handle('GetPlayInfo', {}))!['danmakuState'], {
      'open': false,
    });
    expect(
      events.where((event) => event.command == 'OnDanmakuSwitch').last.body,
      {'open': false},
    );

    // When upstream falls back to another quality, SwitchQn still applies it
    // and reports actual curQn alongside requested userDesireQn.
    resolver.resolvedQuality = 64;
    await player.handle('SwitchQn', {'qn': 112});
    expect(controller.openedPosition, const Duration(milliseconds: 23456));
    expect(controller.openedPlaying, false);
    final info = (await player.handle('GetPlayInfo', {}))!;
    expect(info['qn']['curQn'], 64);
    expect(info['qn']['userDesireQn'], 112);
  });

  test('phone danmaku preserves payload and rejects inactive or live media', () async {
    final body = <String, dynamic>{
      'content': '手机 <弹幕> & TV',
      'size': 25,
      'type': 5,
      'color': 0x12abcd,
      'mRemoteDmId': '987654321012345678',
      'action': 'test-action',
    };
    await expectLater(
      player.handle('SendDanmaku', body),
      throwsA(isA<UnsupportedError>()),
    );
    await player.handle('Play', {'aid': 1, 'cid': 2, 'contentType': 0});
    await player.handle('SendDanmaku', body);
    final danmaku = controller.receivedDanmaku.single;
    expect(danmaku.content, '手机 <弹幕> & TV');
    expect(danmaku.size, 25);
    expect(danmaku.type, 5);
    expect(danmaku.color, 0x12abcd);
    expect(danmaku.remoteId, '987654321012345678');
    expect(danmaku.action, 'test-action');
    await expectLater(
      player.handle('SendDanmaku', {...body, 'type': 1.5}),
      throwsA(isA<FormatException>()),
    );
    await expectLater(
      player.handle('SendDanmaku', {...body, 'size': 0x80000000}),
      throwsA(isA<FormatException>()),
    );
    await player.handle('SendDanmaku', {...body, 'color': -1});
    final signedColor = controller.receivedDanmaku.last;
    expect(signedColor.color, 0xffffffff);
    await player.handle('Play', {'roomId': 2, 'cid': 2, 'contentType': 3});
    await expectLater(
      player.handle('SendDanmaku', body),
      throwsA(isA<UnsupportedError>()),
    );
    await player.handle('Stop', {});
    await expectLater(
      player.handle('SendDanmaku', body),
      throwsA(isA<UnsupportedError>()),
    );
    expect(controller.receivedDanmaku, [danmaku, signedColor]);
  });

  test('superseding Play, Stop, and dispose cancel pending resolution cleanly', () async {
    final pending = resolver.pending = Completer<CastMediaSource>();
    final oldPlay = player.handle('PlayUrl', {'url': 'https://media.example/old'});
    resolver.pending = null;
    await player.handle('PlayUrl', {'url': 'https://media.example/new'});
    pending.complete(const CastMediaSource(url: 'https://media.example/old'));
    await expectLater(oldPlay, throwsA(isA<CastPlaybackCancelled>()));
    expect((await player.handle('GetPlayInfo', {}))!['url'], 'https://media.example/new');

    final pending2 = resolver.pending = Completer<CastMediaSource>();
    final stoppedPlay = player.handle('Play', {'aid': 1, 'cid': 2, 'contentType': 0});
    await player.handle('Stop', {});
    pending2.complete(const CastMediaSource(url: 'https://media.example/late'));
    await expectLater(stoppedPlay, throwsA(isA<CastPlaybackCancelled>()));
    expect((await player.handle('GetPlayInfo', {}))!['playState'], 7);

    final pending3 = resolver.pending = Completer<CastMediaSource>();
    final disposedPlay = player.handle('Play', {'aid': 1, 'cid': 2, 'contentType': 0});
    await player.dispose();
    pending3.completeError(StateError('aborted'));
    await expectLater(disposedPlay, throwsA(isA<CastPlaybackCancelled>()));
    expect(resolver.disposed, true);
  });
}
