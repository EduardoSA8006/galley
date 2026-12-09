// Manifesto do site (`docs/manifest.json`, formato `v: 1`): o que o gerador
// publica e o que o verificador espera.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'files.dart';

/// Versão do formato do manifesto.
const int manifestVersion = 1;

/// Páginas ausentes no site, sobrando no site e com hash diferente, como
/// `'<língua>/<arquivo>'`, em ordem.
typedef ManifestDiff = ({
  List<String> missing,
  List<String> extra,
  List<String> changed,
});

/// Manifesto esperado para a pasta `doc/` [docRoot] no [commit]: o sha256
/// de cada `.md` de `en/` e `pt-BR/` (UTF-8 com fins de linha LF), com
/// caminho relativo à pasta da língua.
///
/// Lista as pastas por conta própria, sem `docsMarkdownFiles`: o manifesto
/// cobre só os guias.
Map<String, Object> buildManifest(Directory docRoot, {required String commit}) {
  return {
    'v': manifestVersion,
    'commit': commit,
    'pages': {
      for (final lang in docLanguages)
        lang: {
          for (final path in markdownPathsIn(
            Directory('${docRoot.path}/$lang'),
          ))
            path: pageHash(
              File('${docRoot.path}/$lang/$path').readAsBytesSync(),
            ),
        },
    },
  };
}

/// sha256 em hexadecimal de [bytes] com CRLF trocado por LF.
String pageHash(List<int> bytes) {
  final lf = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    if (bytes[i] == 0x0D && i + 1 < bytes.length && bytes[i + 1] == 0x0A) {
      continue;
    }
    lf.add(bytes[i]);
  }
  return sha256.convert(lf).toString();
}

/// Texto canônico de [manifest]: chaves em ordem, indentação de 2 espaços e
/// `\n` final.
String encodeManifest(Map<String, Object> manifest) =>
    '${const JsonEncoder.withIndent('  ').convert(_sorted(manifest))}\n';

/// Diferença entre o manifesto [expected] e o [published], página a página.
/// Uma língua que falta em `pages` conta como todas as páginas dela
/// ausentes.
ManifestDiff diffManifest(
  Map<String, Object> expected,
  Map<String, Object> published,
) {
  final want = _flatPages(expected);
  final have = _flatPages(published);
  return (
    missing: [
      for (final key in want.keys)
        if (!have.containsKey(key)) key,
    ]..sort(),
    extra: [
      for (final key in have.keys)
        if (!want.containsKey(key)) key,
    ]..sort(),
    changed: [
      for (final MapEntry(:key, :value) in want.entries)
        if (have.containsKey(key) && have[key] != value) key,
    ]..sort(),
  );
}

/// `'<língua>/<arquivo>'` → hash. Entradas que não são texto ficam de fora
/// (a validação do formato é de quem lê o manifesto).
Map<String, String> _flatPages(Map<String, Object> manifest) {
  final pages = manifest['pages'];
  if (pages is! Map) return const {};
  return {
    for (final MapEntry(key: lang, value: files) in pages.entries)
      if (files is Map)
        for (final MapEntry(key: path, value: hash) in files.entries)
          if (hash is String) '$lang/$path': hash,
  };
}

Object? _sorted(Object? value) => switch (value) {
  Map() => {
    for (final key in value.keys.map((k) => k as String).toList()..sort())
      key: _sorted(value[key]),
  },
  List() => [for (final item in value) _sorted(item)],
  _ => value,
};
