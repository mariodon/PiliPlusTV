part of 'cast_tcp_server.dart';

/// Native header: begin/end/request, four-bit operation, attributes/body.
class _NvaFrame {
  const _NvaFrame(this.header, this.sequence, this.attributes, this.body);

  final int header;
  final int sequence;
  final Map<String, String> attributes;
  final Uint8List body;

  bool get begin => header & 0x8000 != 0;
  bool get end => header & 0x4000 != 0;
  bool get request => header & 0x2000 != 0;
  int get operation => (header >> 8) & 15;

  static Future<_NvaFrame> read(_SocketInput input) async {
    final headerBytes = await input.bytes(2);
    final header = ByteData.sublistView(headerBytes).getUint16(0);
    if (header & 0x10fc != 0 || ((header >> 8) & 15) > 4) {
      throw const FormatException('Invalid NVA header');
    }
    final sequenceBytes = await input.bytes(4);
    final sequence = ByteData.sublistView(sequenceBytes).getUint32(0);
    final attributes = <String, String>{};
    if (header & 2 != 0) {
      final count = (await input.bytes(1))[0];
      if (count == 0) throw const FormatException('Empty NVA attribute block');
      for (var i = 0; i < count; i++) {
        final keyLength = (await input.bytes(1))[0];
        final key = utf8.decode(
          await input.bytes(keyLength),
          allowMalformed: true,
        );
        final valueLength = (await input.bytes(1))[0];
        final value = utf8.decode(
          await input.bytes(valueLength),
          allowMalformed: true,
        );
        attributes[key] = value;
      }
    }
    var body = _emptyBytes;
    if (header & 1 != 0) {
      final lengthBytes = await input.bytes(4);
      final length = ByteData.sublistView(lengthBytes).getUint32(0);
      body = await input.bytes(length);
    }
    return _NvaFrame(header, sequence, Map.unmodifiable(attributes), body);
  }

  static Uint8List encode({
    required int sequence,
    required bool request,
    int operation = 0,
    Map<String, String> attributes = const {},
    Uint8List? body,
  }) {
    if ((body?.length ?? 0) > _maxBody) {
      throw const FormatException('NVA body limit');
    }
    final header =
        0xc000 |
        (request ? 0x2000 : 0) |
        (operation << 8) |
        (attributes.isNotEmpty ? 2 : 0) |
        (body != null && body.isNotEmpty ? 1 : 0);
    final prefix = Uint8List(6);
    ByteData.sublistView(prefix)
      ..setUint16(0, header)
      ..setUint32(2, sequence);
    final output = BytesBuilder(copy: false)..add(prefix);
    if (attributes.isNotEmpty) {
      final count = attributes.length > 255 ? 255 : attributes.length;
      output.addByte(count);
      for (final entry in attributes.entries.take(count)) {
        for (final value in [entry.key, entry.value]) {
          final bytes = utf8.encode(
            value.length > 256 ? value.substring(0, 256) : value,
          );
          final length = bytes.length > 255 ? 255 : bytes.length;
          output
            ..addByte(length)
            ..add(Uint8List.sublistView(bytes, 0, length));
        }
      }
    }
    if (body != null && body.isNotEmpty) {
      final length = Uint8List(4);
      ByteData.sublistView(length).setUint32(0, body.length);
      output
        ..add(length)
        ..add(body);
    }
    return output.takeBytes();
  }
}
