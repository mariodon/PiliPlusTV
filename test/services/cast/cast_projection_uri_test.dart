import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/services/cast/cast_projection_uri.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter_test/flutter_test.dart';

String _encrypted(Object content) {
  final bytes = ZLibEncoder(raw: true).convert(utf8.encode(jsonEncode(content)));
  return encrypt.Encrypter(
    encrypt.AES(
      encrypt.Key.fromUtf8('1pzhA828t4i.6Oq@'),
      mode: encrypt.AESMode.cbc,
    ),
  ).encryptBytes(bytes, iv: encrypt.IV.fromUtf8('1pzhA828t4i.6Oq@')).base64;
}

void main() {
  test('plain wrapper preserves signed URL encoding and content aliases', () {
    final content = {'aid': 123, 'cid': 456, 'ct': 0, 'sk': '12345'};
    final extension = Uri.encodeQueryComponent(
      jsonEncode({'ver': 0, 'content': content}),
    );
    final projection = CastProjectionUri.parse(
      'https://media.invalid/v%2ff?sig=a%2fb+z&nva_ext=$extension&v=2#t%2ff',
    );
    expect(
      projection.url,
      'https://media.invalid/v%2ff?sig=a%2fb+z&v=2#t%2ff',
    );
    expect(projection.content, content);
  });

  test('encrypted URI decodes raw-deflated content and strips synthetic URL', () {
    final content = {
      'aid': 123,
      'cid': 456,
      'nl': {'cb': 'http://127.0.0.1:1234/link', 'cd': 'phone-code'},
    };
    final projection = CastProjectionUri.parse(
      'bilibili://projection?_nva_ext_=${Uri.encodeQueryComponent(_encrypted(content))}',
    );
    expect(projection.url, isEmpty);
    expect(projection.content, content);
  });

  test('DIDL encrypted description takes precedence and ignores plain text', () {
    final plain = Uri.encodeQueryComponent(
      jsonEncode({
        'ver': 0,
        'content': {'aid': 10},
      }),
    );
    final uri = 'https://media.invalid/video?nva_ext=$plain';
    expect(
      CastProjectionUri.parse(
        uri,
        longDescription: _encrypted({'aid': 20}),
      ).content,
      {'aid': 20},
    );
    expect(
      CastProjectionUri.parse(
        uri,
        longDescription: 'A normal movie description',
      ).content,
      {'aid': 10},
    );
  });

  test('bili_room_id query yields live content when no extension is present', () {
    final projection = CastProjectionUri.parse(
      'https://live.invalid/stream.flv?bili_room_id=7734200&token=abc',
    );
    expect(projection.content, {'roomId': 7734200, 'contentType': 3});
    expect(
      projection.url,
      'https://live.invalid/stream.flv?bili_room_id=7734200&token=abc',
    );
  });

  test('callbacks must be literal same-peer HTTP addresses', () {
    final peer = InternetAddress.loopbackIPv4;
    expect(
      castPeerCallback('http://127.0.0.1:3210/link?token=a', peer)?.port,
      3210,
    );
    for (final address in [
      'http://localhost/link',
      'http://127.0.0.2/link',
      'https://127.0.0.1/link',
      'http://user@127.0.0.1/link',
      'http://127.0.0.1/link#fragment',
    ]) {
      expect(castPeerCallback(address, peer), isNull, reason: address);
    }
  });
}
