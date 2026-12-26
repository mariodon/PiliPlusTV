import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:dio/dio.dart';

final class RefreshHttp {
  const RefreshHttp(this._client);

  final Dio _client;

  // Reuse the transport, not the URL logger, retry or cookie interceptors.
  // Passport's Set-Cookie must not change any account before confirmation.
  static final instance = RefreshHttp(
    Dio(Request.dio.options)..httpClientAdapter = Request.dio.httpClientAdapter,
  );

  Future<Map?> oauthInfo(LoginAccount account) async {
    final res = await _request(account, Api.oauthInfo, {
      'access_key': account.accessKey,
    }, get: true);
    final data = res?['data'];
    return data is Map ? data : null;
  }

  Future<Map?> refreshToken(LoginAccount account) async {
    final res = await _request(account, Api.refreshToken, {
      'access_key': account.accessKey,
      'refresh_token': account.refresh,
    });
    final data = res?['data'];
    return data is Map ? data : null;
  }

  Future<bool> confirmRefresh(
    LoginAccount account, {
    required String session,
  }) async {
    final res = await _request(account, Api.confirmRefresh, {
      'access_key': account.accessKey,
      'refresh_token': account.refresh,
      'mid': account.mid,
      'session': session,
    });
    return res != null;
  }

  Future<Map?> _request(
    LoginAccount account,
    String url,
    Map<String, dynamic> params, {
    bool get = false,
  }) async {
    AppSign.appSign(params);
    try {
      final res = await _client.request(
        url,
        queryParameters: get ? params : null,
        data: get ? null : params,
        options: Options(
          method: get ? 'GET' : 'POST',
          contentType: get ? null : Headers.formUrlEncodedContentType,
          followRedirects: false,
          headers: {
            ...account.headers,
            'referer': HttpString.baseUrl,
            'cookie': AccountManager.getCookies(account.cookieJar.toList()),
          },
        ),
      );
      final body = res.data;
      return body is Map && body['code'] == 0 ? body : null;
    } on DioException {
      // Network errors can contain credentials in the URI and response body.
      return null;
    }
  }
}
