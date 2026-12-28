// Funções lidas à mão contra cópias congeladas das versões por regex, anteriores
// a 2026-12-24: têm de dar o mesmo resultado em qualquer texto.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/path/epub_path.dart';

final RegExp _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:');

/// O `resolveHref` por regex.
ResolvedHref? _legacyResolveHref(String baseFilePath, String href) {
  if (_scheme.hasMatch(href)) return null;

  String? fragment;
  var rest = href;
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    fragment = _decode(rest.substring(hash + 1));
    rest = rest.substring(0, hash);
  }
  final query = rest.indexOf('?');
  if (query >= 0) rest = rest.substring(0, query);

  if (rest.isEmpty) return (path: baseFilePath, fragment: fragment);

  rest = _decode(rest);
  final segments = <String>[];
  if (!rest.startsWith('/')) {
    final slash = baseFilePath.lastIndexOf('/');
    if (slash >= 0) {
      segments.addAll(baseFilePath.substring(0, slash).split('/'));
    }
  }
  for (final part in rest.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (segments.isEmpty) return null;
      segments.removeLast();
    } else {
      segments.add(part);
    }
  }
  return (path: segments.join('/'), fragment: fragment);
}

final RegExp _hexPair = RegExp(r'^[0-9a-fA-F]{2}$');

String _decode(String s) {
  if (!s.contains('%')) return s;
  final out = <int>[];
  final runes = s.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    if (runes[i] != 0x25) {
      out.addAll(utf8.encode(String.fromCharCode(runes[i])));
      continue;
    }
    if (i + 2 >= runes.length) return s;
    final pair = String.fromCharCodes(runes.sublist(i + 1, i + 3));
    if (!_hexPair.hasMatch(pair)) return s;
    out.add(int.parse(pair, radix: 16));
    i += 2;
  }
  try {
    return utf8.decode(out);
  } on FormatException {
    return s;
  }
}

void main() {
  void same(String href) => expect(
    resolveHref('OEBPS/t/c.xhtml', href),
    _legacyResolveHref('OEBPS/t/c.xhtml', href),
    reason: jsonEncode(href),
  );

  test('casos', () {
    final long = 'a' * 100000;
    for (final href in [
      '', ':', ':a', 'a:', 'A:', 'Z9+.-:x', '9a:', '+a:', 'a_b:', 'a/b:c', //
      'http://x', 'HTTP://x', 'mailto:a@b', 'data:,', ' http://x', '\nhttp:',
      '\uFEFFhttp:', 'http\u00A0:', 'é:', 'aé:', '\u212Aa:', 'a\u0130:',
      '@:', '[:', '`:', '{:', 'a@:', 'a[:', 'a`:', 'a{:', 'a/:', 'a,:', 'a;:',
      'a', 'a#b:c', 'a?b:c', 'a%3Ab', '\u{1F600}:', long, '$long:', ':$long',
      '$long/:',
    ]) {
      same(href);
    }
  });

  test('sorteados', () {
    const alphabet = 'abzAZ09+.-:::/#?%é_ \u00A0\uFEFF\n@[`{';
    final random = Random(1);
    var absolute = 0;
    for (var i = 0; i < 20000; i++) {
      final href = [
        for (var n = random.nextInt(9); n > 0; n--)
          alphabet[random.nextInt(alphabet.length)],
      ].join();
      same(href);
      if (_scheme.hasMatch(href)) absolute++;
    }
    expect(absolute, inInclusiveRange(200, 10000));
  });
}
