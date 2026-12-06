import 'dart:convert';
import 'dart:io';

import 'package:encrypt/encrypt.dart' as encrypt;

/// Legacy extension cipher separate from the NVA session protocol.
final _cipher = encrypt.Encrypter(
  encrypt.AES(
    encrypt.Key.fromUtf8('1pzhA828t4i.6Oq@'),
    mode: encrypt.AESMode.cbc,
  ),
);
final _iv = encrypt.IV.fromUtf8('1pzhA828t4i.6Oq@');
const _maximumExtension = 256 * 1024;

class CastProjectionUri {
  const CastProjectionUri(this.url, this.content);

  final String url;
  final Map<String, dynamic>? content;

  /// Plain extensions wrap content in {ver,content}; encrypted extensions
  /// contain the content DTO itself, compressed with raw DEFLATE.
  factory CastProjectionUri.parse(String value, {String? longDescription}) {
    final uri = Uri.parse(value);
    final query = uri.queryParameters;
    Map<String, dynamic>? content;
    if (longDescription?.isNotEmpty == true) {
      // Ordinary DIDL descriptions are not extensions; fall back to the URI.
      try {
        content = _decodeEncrypted(longDescription!);
      } on Exception {
        content = null;
      } on ArgumentError {
        content = null;
      }
    }
    final encrypted = query['_nva_ext_'];
    if (content == null && encrypted != null) {
      content = _decodeEncrypted(encrypted);
    }
    final plain = query['nva_ext'];
    if (content == null && plain != null) {
      if (plain.length > _maximumExtension) {
        throw const FormatException('Projection extension too large');
      }
      content = _object(_object(jsonDecode(plain))['content']);
    }
    final biliRoomId = query['bili_room_id'];
    if (content == null && biliRoomId != null) {
      final roomId = int.tryParse(biliRoomId);
      if (roomId != null && roomId > 0) {
        content = {'roomId': roomId, 'contentType': 3};
      }
    }
    final synthetic = uri.scheme == 'bilibili' && uri.host == 'projection';
    if (encrypted == null && plain == null) {
      return CastProjectionUri(synthetic ? '' : value, content);
    }
    // Strip only our extension fields from the original query so signed URLs
    // keep their exact percent-encoding.
    final fragmentAt = value.indexOf('#');
    final beforeFragment = fragmentAt < 0
        ? value
        : value.substring(0, fragmentAt);
    final queryAt = beforeFragment.indexOf('?');
    final rawQuery = queryAt < 0 ? '' : beforeFragment.substring(queryAt + 1);
    final retained = rawQuery
        .split('&')
        .where((part) {
          final key = Uri.decodeQueryComponent(part.split('=').first);
          return key != 'nva_ext' && key != '_nva_ext_';
        })
        .join('&');
    final base = queryAt < 0
        ? beforeFragment
        : beforeFragment.substring(0, queryAt);
    final url = synthetic
        ? ''
        : '$base${retained.isEmpty ? '' : '?$retained'}'
              '${fragmentAt < 0 ? '' : value.substring(fragmentAt)}';
    return CastProjectionUri(url, content);
  }

  static Map<String, dynamic> _decodeEncrypted(String value) {
    if (value.length > _maximumExtension) {
      throw const FormatException('Projection extension too large');
    }
    final compressed = _cipher.decryptBytes(
      encrypt.Encrypted.fromBase64(value),
      iv: _iv,
    );
    final inflated = ZLibDecoder(raw: true).convert(compressed);
    return _object(jsonDecode(utf8.decode(inflated)));
  }

  static Map<String, dynamic> _object(dynamic value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected projection object');
    }
    return value;
  }
}

String encodeCastLinkReply(Map<String, dynamic> metadata) =>
    _cipher.encrypt(jsonEncode(metadata), iv: _iv).base16;

/// Accepts only literal same-peer HTTP callback URLs.
Uri? castPeerCallback(String value, InternetAddress peer) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'http' ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  final address = InternetAddress.tryParse(uri.host);
  if (address == null || address != peer) return null;
  return uri;
}
