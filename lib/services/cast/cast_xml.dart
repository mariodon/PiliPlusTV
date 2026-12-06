/// Minimal non-resolving XML reader for UPnP SOAP and DIDL payloads.
class CastXmlElement {
  CastXmlElement(this.name, this.namespace, this.qualifiedName);
  final String name;
  final String namespace;
  final String qualifiedName;
  final children = <CastXmlElement>[];
  final _text = StringBuffer();
  String get text => _text.toString();

  Iterable<CastXmlElement> descendants(String localName) sync* {
    for (final child in children) {
      if (child.name == localName) yield child;
      yield* child.descendants(localName);
    }
  }
}

String castXmlEscape(Object? value) => (value?.toString() ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String _decode(String value) => value.replaceAllMapped(
  RegExp(r'&([^;]+);'),
  (match) {
    final entity = match[1]!;
    const named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};
    if (named[entity] case final String result) return result;
    final number = entity.startsWith('#x')
        ? int.tryParse(entity.substring(2), radix: 16)
        : entity.startsWith('#')
        ? int.tryParse(entity.substring(1))
        : null;
    if (number == null || number < 0 || number > 0x10ffff) {
      throw const FormatException('Invalid XML entity');
    }
    return String.fromCharCode(number);
  },
);

CastXmlElement parseCastXml(String xml) {
  if (xml.length > 1024 * 1024) {
    throw const FormatException('XML too large');
  }
  final tokens = RegExp(
    r'''<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<\?[\s\S]*?\?>|</?[A-Za-z_](?:"[^"<]*"|'[^'<]*'|[^<>"'])*>|[^<]+''',
  );
  final namePattern = RegExp(r'^[A-Za-z_][\w.:-]*');
  final attributePattern = RegExp(
    r'''\s+([A-Za-z_][\w.:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  final stack = <CastXmlElement>[];
  final namespaces = <Map<String, String>>[];
  CastXmlElement? root;
  var offset = 0;
  for (final token in tokens.allMatches(xml)) {
    if (token.start != offset) throw const FormatException('Invalid XML');
    offset = token.end;
    final value = token[0]!;
    if (value.startsWith('<!--') || value.startsWith('<?')) continue;
    if (value.startsWith('<![CDATA[')) {
      if (stack.isEmpty) throw const FormatException('Unexpected CDATA');
      stack.last._text.write(value.substring(9, value.length - 3));
    } else if (value.startsWith('</')) {
      final name = value.substring(2, value.length - 1).trim();
      if (stack.isEmpty || stack.last.qualifiedName != name) {
        throw const FormatException('Unmatched XML closing tag');
      }
      final closed = stack.removeLast();
      namespaces.removeLast();
      if (stack.isNotEmpty) stack.last._text.write(closed.text);
    } else if (value.startsWith('<')) {
      if (stack.length >= 32) throw const FormatException('XML nesting limit');
      final empty = value.endsWith('/>');
      final body = value.substring(1, value.length - (empty ? 2 : 1));
      final name = namePattern.firstMatch(body)?.group(0);
      if (name == null) throw const FormatException('Invalid XML name');
      final ns = namespaces.isEmpty
          ? <String, String>{}
          : Map.of(namespaces.last);
      for (final attr in attributePattern.allMatches(body, name.length)) {
        final key = attr[1]!;
        final text = _decode(attr[2] ?? attr[3]!);
        if (key == 'xmlns') ns[''] = text;
        if (key.startsWith('xmlns:')) ns[key.substring(6)] = text;
      }
      final parts = name.split(':');
      final element = CastXmlElement(
        parts.last,
        ns[parts.length == 2 ? parts.first : ''] ?? '',
        name,
      );
      if (stack.isEmpty) {
        if (root != null) throw const FormatException('Multiple XML roots');
        root = element;
      } else {
        stack.last.children.add(element);
      }
      if (!empty) {
        stack.add(element);
        namespaces.add(ns);
      }
    } else if (stack.isNotEmpty) {
      stack.last._text.write(_decode(value));
    } else if (value.trim().isNotEmpty) {
      throw const FormatException('Text outside XML root');
    }
  }
  if (offset != xml.length || stack.isNotEmpty || root == null) {
    throw const FormatException('Incomplete XML');
  }
  return root;
}
