import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/refresh.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

LoginAccount _account({
  String? accessKey = 'access-key',
  String? refresh = 'refresh-token',
  int? expiry,
}) => LoginAccount(
  BiliCookieJar.fromJson({
    'DedeUserID': '123',
    'bili_jct': 'csrf',
    'SESSDATA': 'session',
  }),
  accessKey,
  refresh,
  {},
  'test-buvid',
  expiry,
);

RefreshHttp _passport(FutureOr<Map> Function(RequestOptions) respond) {
  final client = Dio();
  addTearDown(client.close);
  client.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: await respond(options),
          ),
        );
      },
    ),
  );
  return RefreshHttp(client);
}

const _renewal = {
  'code': 0,
  'data': {
    'status': 0,
    'token_info': {
      'access_token': 'new-key',
      'refresh_token': 'new-refresh',
      'expires_in': 2592000,
    },
    'cookie_info': {
      'cookies': [
        {'name': 'DedeUserID', 'value': '123'},
        {'name': 'SESSDATA', 'value': 'new-session'},
        {'name': 'bili_jct', 'value': 'new-csrf'},
      ],
    },
  },
};

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-account-test-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    Accounts.account = await Hive.openBox<LoginAccount>('account');
  });

  setUp(() => Accounts.account.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('cookie-only, incomplete and fresh accounts skip Passport', () async {
    var calls = 0;
    final http = _passport((_) => {'code': ++calls});
    for (final account in [
      _account(accessKey: null, refresh: null),
      _account(accessKey: ''),
      _account(refresh: ' '),
      _account(expiry: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 604800),
    ]) {
      await account.onChange();
      await account.refreshTokenIfNeeded(http: http);
    }
    expect(calls, 0);
  });

  test('legacy account refresh rotates cookies and cached credentials', () async {
    final account = _account();
    await account.onChange();
    final before = account.cookieJar.toJson();
    expect(account.csrf, 'csrf');
    expect(account.grpcHeaders['authorization'], 'identify_v1 access-key');
    final requests = <RequestOptions>[];
    final http = _passport((options) {
      requests.add(options);
      return switch (options.path) {
        Api.oauthInfo => {'code': 0, 'data': {'expires_in': 600}},
        Api.refreshToken => _renewal,
        Api.confirmRefresh => {'code': 0},
        _ => {'code': -1},
      };
    });
    await account.refreshTokenIfNeeded(http: http);
    expect(requests.map((r) => r.path), [
      Api.oauthInfo,
      Api.refreshToken,
      Api.confirmRefresh,
    ]);
    final confirm = requests.last;
    expect(confirm.headers['cookie'], contains('SESSDATA=session'));
    expect(confirm.data, containsPair('session', 'new-session'));
    expect(confirm.data, containsPair('refresh_token', 'refresh-token'));
    expect(confirm.uri.query, isEmpty);
    expect(account.grpcHeaders['authorization'], 'identify_v1 new-key');
    expect(account.csrf, 'new-csrf');
    final restored = LoginAccount.fromJson(account.toJson());
    expect(restored.refresh, 'new-refresh');
    expect(restored.cookieJar.toJson()['SESSDATA'], 'new-session');
    expect(restored.cookieJar.toJson()['buvid3'], before['buvid3']);
    expect(
      restored.expiresIn,
      greaterThan(DateTime.now().millisecondsSinceEpoch ~/ 1000 + 604800),
    );
  });

  test('failed confirmation leaves the saved session intact', () async {
    final account = _account(expiry: 1);
    await account.onChange();
    final before = account.toJson();
    final http = _passport(
      (request) => request.path == Api.refreshToken ? _renewal : {'code': -1},
    );
    await account.refreshTokenIfNeeded(http: http);
    expect(Accounts.account.get('123')!.toJson(), before);
  });

  test('late confirmation cannot overwrite a new login for the same mid', () async {
    final account = _account(expiry: 1);
    await account.onChange();
    final replacement = _account(accessKey: 'replacement-key');
    final http = _passport((request) async {
      if (request.path == Api.refreshToken) return _renewal;
      await replacement.onChange();
      return {'code': 0};
    });
    await account.refreshTokenIfNeeded(http: http);
    expect(Accounts.account.get('123'), same(replacement));
    expect(account.accessKey, 'access-key');
  });

  test('deletion during renewal prevents confirmation and persistence', () async {
    final account = _account(expiry: 1);
    await account.onChange();
    final requests = <String>[];
    final http = _passport((request) async {
      requests.add(request.path);
      await account.delete();
      return _renewal;
    });
    await account.refreshTokenIfNeeded(http: http);
    expect(requests, [Api.refreshToken]);
    expect(Accounts.account.containsKey('123'), isFalse);
  });

  test('late account changes cannot recreate a deleted account', () async {
    final account = _account();
    await account.onChange();
    expect(Accounts.account.containsKey('123'), isTrue);

    final lateResponse = Completer<void>();
    final persistLateResponse = lateResponse.future.then((_) {
      account.cookieJar.saveFromResponse(
        Uri.parse('https://www.bilibili.com'),
        [Cookie('SESSDATA', 'late-cookie')..setBiliDomain()],
      );
      return account.onChange();
    });

    await account.delete();
    lateResponse.complete();
    await persistLateResponse;

    expect(Accounts.account.containsKey('123'), isFalse);
  });

  test(
    'delete tombstone is active before asynchronous deletion completes',
    () async {
      final account = _account();
      await account.onChange();

      final deletion = account.delete();
      await account.onChange();
      await deletion;

      expect(Accounts.account.containsKey('123'), isFalse);
    },
  );
}
