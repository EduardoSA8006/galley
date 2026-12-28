import 'dart:convert';

/// Caminho resolvido dentro do zip, com o fragmento (sem `#`) se houver.
typedef ResolvedHref = ({String path, String? fragment});

/// Se [s] começa com um esquema: `^[a-zA-Z][a-zA-Z0-9+.\-]*:`.
///
/// Lido à mão, como o resto da abertura do livro: compilar um regex no
/// primeiro uso custa mais que ler os poucos caracteres dele.
bool _hasScheme(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    final letter = (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A;
    if (letter) continue;
    if (i == 0) return false;
    if (c == 0x3A) return true;
    final other =
        (c >= 0x30 && c <= 0x39) || c == 0x2B || c == 0x2D || c == 0x2E;
    if (!other) return false;
  }
  return false;
}

/// Resolve [href] relativo ao arquivo [baseFilePath] (caminho na raiz do zip).
///
/// Devolve `null` para hrefs com esquema (`http:`, `mailto:`...) ou que
/// escapam da raiz. Separa o `#fragmento`, descarta a `?query` e aplica
/// percent-decoding (UTF-8) em seguida; sequências malformadas mantêm o texto
/// cru. Uma `/` inicial é tratada como relativa à raiz do zip. [href] vazio
/// (ou só fragmento) aponta para o próprio [baseFilePath]. O resultado nunca
/// começa com `/`.
ResolvedHref? resolveHref(String baseFilePath, String href) {
  if (_hasScheme(href)) return null;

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
