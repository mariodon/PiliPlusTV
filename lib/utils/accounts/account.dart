import 'dart:io' show FileSystemException;

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/refresh.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/grpc_headers.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/login_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart' show Options;
import 'package:flutter/services.dart' show PlatformException;
import 'package:hive_ce/hive.dart';

sealed class Account {
  Map<String, dynamic>? toJson() => null;

  Future<void>? onChange() => null;

  Set<AccountType> get type => const {};

  bool get activated => false;

  set activated(bool value) => throw UnimplementedError();

  String? get accessKey => throw UnimplementedError();

  DefaultCookieJar get cookieJar => throw UnimplementedError();

  String get csrf => throw UnimplementedError();

  Future<void> delete() => throw UnimplementedError();

  Map<String, String> get headers => throw UnimplementedError();

  Map<String, String> get grpcHeaders => throw UnimplementedError();

  bool get isLogin => throw UnimplementedError();

  int get mid => throw UnimplementedError();

  String? get refresh => throw UnimplementedError();

  // Absolute Unix timestamp in seconds, also used in account backups.
  int? get expiresIn => null;

  set buvid(String value) => throw UnimplementedError();
  String get buvid => throw UnimplementedError();

  const Account();
}

@HiveType(typeId: 9)
class LoginAccount extends Account {
  @override
  final bool isLogin = true;
  @override
  @HiveField(0)
  final DefaultCookieJar cookieJar;
  String? _accessKey;
  @override
  @HiveField(1)
  String? get accessKey => _accessKey;
  String? _refresh;
  @override
  @HiveField(2)
  String? get refresh => _refresh;
  @override
  @HiveField(3)
  final Set<AccountType> type;

  late String _buvid = AnonymousAccount()._buvid;
  @override
  @HiveField(4)
  String get buvid => _buvid;
  @override
  set buvid(String value) {
    if (_buvid == value) return;
    _buvid = value;
    _grpcHeaders = null;
    onChange();
  }

  int? _expiresIn;
  @override
  @HiveField(5)
  int? get expiresIn => _expiresIn;

  @override
  bool activated = false;

  @override
  late final int mid = int.parse(_midStr);

  @override
  late final Map<String, String> headers = {
    ...Constants.baseHeaders,
    'x-bili-mid': _midStr,
    'x-bili-aurora-eid': IdUtils.genAuroraEid(mid),
  };

  Map<String, String>? _grpcHeaders;
  @override
  Map<String, String> get grpcHeaders =>
      _grpcHeaders ??= GrpcHeaders.newHeaders(this);

  @override
  String get csrf =>
      cookieJar.domainCookies['bilibili.com']!['/']!['bili_jct']!.cookie.value;

  bool _hasDelete = false;

  @override
  Future<void> delete() {
    _hasDelete = true;
    return Future.wait([cookieJar.deleteAll(), _box.delete(_midStr)]);
  }

  @override
  Future<void>? onChange() {
    if (_hasDelete) return null;
    return _box.put(_midStr, this);
  }

  @override
  Map<String, dynamic> toJson() => {
    'cookies': cookieJar.toJson(),
    'accessKey': accessKey,
    'refresh': refresh,
    'buvid': buvid,
    'type': type.map((i) => i.index).toList(),
    'expires_in': ?expiresIn,
  };

  late final String _midStr = cookieJar
      .domainCookies['bilibili.com']!['/']!['DedeUserID']!
      .cookie
      .value;

  late final Box<LoginAccount> _box = Accounts.account;

  LoginAccount(
    this.cookieJar,
    this._accessKey,
    this._refresh, [
    Set<AccountType>? type,
    String? buvid,
    this._expiresIn,
  ]) : type = type ?? {} {
    if (buvid != null) _buvid = buvid;
    cookieJar.setBuvid3();
  }

  factory LoginAccount.fromJson(Map json) => LoginAccount(
    BiliCookieJar.fromJson(json['cookies']),
    json['accessKey'],
    json['refresh'],
    (json['type'] as Iterable?)?.map((i) => AccountType.values[i]).toSet(),
    json['buvid'],
    json['expires_in'],
  );

  factory LoginAccount.fromLogin(Map tokenInfo, List cookieInfo) {
    final account = LoginAccount(
      BiliCookieJar.fromList(cookieInfo),
      tokenInfo['access_token'],
      tokenInfo['refresh_token'],
    );
    final lifetime = tokenInfo['expires_in'];
    if (account._canRefresh && lifetime is int && lifetime > 0) {
      account._expiresIn = _nowInSeconds + lifetime;
    }
    return account;
  }

  static int get _nowInSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  bool get _canRefresh =>
      _accessKey?.trim().isNotEmpty == true &&
      _refresh?.trim().isNotEmpty == true;

  // The same mid can be removed, imported or signed in again during a request.
  bool get _isCurrent =>
      !_hasDelete && _box.isOpen && identical(_box.get(_midStr), this);

  bool _refreshing = false;

  Future<void> refreshTokenIfNeeded({RefreshHttp? http}) async {
    if (_refreshing || !_canRefresh || !_isCurrent) return;
    _refreshing = true;
    try {
      var expiry = _expiresIn;
      if (expiry == null) {
        final info = await (http ??= RefreshHttp.instance).oauthInfo(this);
        if (!_isCurrent || info == null) return;
        final lifetime = info['expires_in'];
        if (lifetime is! int ||
            (info['mid'] != null && info['mid'].toString() != _midStr)) {
          return;
        }
        _expiresIn = expiry = _nowInSeconds + lifetime;
        await onChange();
      }
      if (expiry - _nowInSeconds >= 5 * Duration.secondsPerDay || !_isCurrent) {
        return;
      }

      http ??= RefreshHttp.instance;
      final data = await http.refreshToken(this);
      if (!_isCurrent || data == null || data['status'] != 0) return;
      final token = data['token_info'];
      final cookieInfo = data['cookie_info'];
      if (token is! Map || cookieInfo is! Map) return;
      final key = token['access_token'];
      final refresh = token['refresh_token'];
      final lifetime = token['expires_in'];
      final cookies = cookieInfo['cookies'];
      if (key is! String ||
          key.trim().isEmpty ||
          refresh is! String ||
          refresh.trim().isEmpty ||
          lifetime is! int ||
          lifetime <= 0 ||
          (token['mid'] != null && token['mid'].toString() != _midStr) ||
          cookies is! List) {
        return;
      }

      // Stage all session cookies before confirming, keeping device cookies.
      final updates = <String, SerializableCookie>{};
      for (final cookie in cookies) {
        if (cookie is! Map) return;
        final name = cookie['name'];
        const names = {
          'SESSDATA',
          'bili_jct',
          'DedeUserID',
          'DedeUserID__ckMd5',
          'sid',
        };
        if (name is! String || !names.contains(name)) continue;
        final value = cookie['value'];
        if (value is! String || value.isEmpty) return;
        if (name == 'DedeUserID' && value != _midStr) return;
        updates[name] = SerializableCookie(Cookie(name, value)..setBiliDomain());
      }
      final session = updates['SESSDATA']?.cookie.value;
      if (session == null || !updates.containsKey('bili_jct')) return;

      final confirmed = await http.confirmRefresh(this, session: session);
      if (!confirmed || !_isCurrent) return;
      final now = _nowInSeconds;
      updates['b_nut'] = SerializableCookie(
        Cookie('b_nut', now.toString())..setBiliDomain(),
      );
      cookieJar.domainCookies['bilibili.com']!['/']!.addAll(updates);
      _accessKey = key;
      _refresh = refresh;
      _expiresIn = now + lifetime;
      _grpcHeaders = null;
      await onChange();

      if (_isCurrent &&
          type.contains(AccountType.main) &&
          identical(Accounts.main, this)) {
        await LoginUtils.setWebCookie(this);
      }
    } on FormatException {
      // Invalid cookie from Passport; do not confirm a partial session.
      return;
    } on FileSystemException {
      // Storage may be unavailable during shutdown.
      return;
    } on PlatformException {
      // WebView sync is best-effort after saving the new session.
      return;
    } finally {
      _refreshing = false;
    }
  }

  @override
  int get hashCode => mid.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is LoginAccount && mid == other.mid);
}

class AnonymousAccount extends Account {
  @override
  final bool isLogin = false;
  @override
  final DefaultCookieJar cookieJar = DefaultCookieJar();
  @override
  final String? accessKey = null;
  @override
  final String? refresh = null;
  @override
  final Set<AccountType> type = {};
  @override
  final int mid = 0;
  @override
  final String csrf = '';
  @override
  final Map<String, String> headers = Constants.baseHeaders;

  @override
  late final Map<String, String> grpcHeaders = GrpcHeaders.newHeaders(this);

  @override
  bool activated = true;

  late String _buvid = Pref.buvid;
  @override
  String get buvid => _buvid;
  @override
  set buvid(String value) {
    if (_buvid == value) return;
    _buvid = value;
    grpcHeaders.addAll(GrpcHeaders.newHeaders(this));
    GStorage.setting.put(SettingBoxKey.buvid, value);
  }

  @override
  Future<void> delete() {
    grpcHeaders['x-bili-fawkes-req-bin'] = GrpcHeaders.fawkes;
    return cookieJar.deleteAll().whenComplete(_getBuvid);
  }

  static final _instance = AnonymousAccount._();

  AnonymousAccount._() {
    _getBuvid();
  }

  Future<void> _getBuvid() async {
    try {
      final res = await Request().get(
        '/x/frontend/finger/spi',
        options: Options(extra: {'account': const NoAccount()}),
      );
      final resData = res.data;
      if (resData['code'] == 0) {
        final data = resData['data'];
        final String b3 = data['b_3'];
        final String b4 = data['b_4'];
        final bnut = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
        (cookieJar.domainCookies['bilibili.com'] ??= {
            '/': {},
          })['/']!
          ..['buvid3'] = SerializableCookie(
            Cookie('buvid3', b3)..setBiliDomain(),
          )
          ..['b_nut'] = SerializableCookie(
            Cookie('b_nut', bnut)..setBiliDomain(),
          )
          ..['buvid4'] = SerializableCookie(
            Cookie('buvid4', b4)..setBiliDomain(),
          );
      } else {
        throw resData;
      }
    } catch (_) {
      cookieJar.setBuvid3();
    }
  }

  factory AnonymousAccount() => _instance;

  @override
  int get hashCode => cookieJar.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AnonymousAccount && cookieJar == other.cookieJar);
}

extension BiliCookie on Cookie {
  void setBiliDomain([String domain = '.bilibili.com']) {
    this.domain = domain;
    httpOnly = false;
    path = '/';
  }
}

extension BiliCookieJar on DefaultCookieJar {
  Map<String, String> toJson() {
    final cookies = domainCookies['bilibili.com']?['/'] ?? const {};
    return {for (final i in cookies.values) i.cookie.name: i.cookie.value};
  }

  List<Cookie> toList() =>
      domainCookies['bilibili.com']?['/']?.entries
          .map((i) => i.value.cookie)
          .toList() ??
      [];

  void setBuvid3() {
    (domainCookies['bilibili.com'] ??= {
      '/': {},
    })['/']!['buvid3'] ??= SerializableCookie(
      Cookie('buvid3', IdUtils.genBuvid3())..setBiliDomain(),
    );
  }

  static DefaultCookieJar fromJson(Map json) =>
      DefaultCookieJar(ignoreExpires: true)
        ..domainCookies['bilibili.com'] = {
          '/': {
            for (final i in json.entries)
              i.key: SerializableCookie(
                Cookie(i.key, i.value)..setBiliDomain(),
              ),
          },
        };

  static DefaultCookieJar fromList(List cookies) =>
      DefaultCookieJar(ignoreExpires: true)
        ..domainCookies['bilibili.com'] = {
          '/': {
            for (final i in cookies)
              i['name']!: SerializableCookie(
                Cookie(i['name']!, i['value']!)..setBiliDomain(),
              ),
          },
        };
}

final class NoAccount extends Account {
  const NoAccount();
}
