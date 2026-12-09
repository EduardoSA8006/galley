// Reescrita dos links dos guias (D6): o que é página do site vira URL do
// site; o que o site não publica vai para o GitHub no commit gerado.
import 'package:docs_check/docs_check.dart' show docLanguages;

/// Repositório no GitHub, para os links que saem de `doc/`.
const String githubRepoUrl = 'https://github.com/EduardoSA8006/galley';

/// Esquema de URL (`https:`, `mailto:`…) ou URL sem esquema (`//host`).
final RegExp _absolute = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]*:|//)');

/// URL do site da página [file] (`.md` relativo à pasta da língua [lang]):
/// `x.md` → `/docs/<lang>/x/`; `README.md` → `/docs/<lang>/`; numa
/// subpasta, o mesmo abaixo dela.
String pageUrl(String lang, String file) {
  var page = file.substring(0, file.length - '.md'.length);
  if (page == 'README') {
    page = '';
  } else if (page.endsWith('/README')) {
    page = page.substring(0, page.length - '/README'.length);
  }
  return page.isEmpty ? '/docs/$lang/' : '/docs/$lang/$page/';
}

/// [href] de um link do guia [fromFile] (relativo a `doc/<lang>/`) como
/// URL do site, gerado no [commit]:
///
/// - `.md` de `doc/en/` ou `doc/pt-BR/` → [pageUrl], com a âncora;
/// - `doc/logo/…` → `/logo/…`;
/// - outro caminho do repositório (fora de `doc/` ou numa pasta que o site
///   não publica) → `blob/<commit>/<caminho>` no GitHub;
/// - âncora (`#a`), URL absoluta, caminho absoluto e caminho que sai do
///   repositório ficam como estão.
String rewriteHref(
  String href, {
  required String lang,
  required String fromFile,
  required String commit,
}) {
  if (href.isEmpty ||
      href.startsWith('#') ||
      href.startsWith('/') ||
      _absolute.hasMatch(href)) {
    return href;
  }

  // Caminho, depois `?consulta` e `#âncora`, que voltam no fim.
  var path = href;
  var suffix = '';
  final cut = path.indexOf(RegExp('[?#]'));
  if (cut >= 0) {
    suffix = path.substring(cut);
    path = path.substring(0, cut);
  }

  final dirEnd = fromFile.lastIndexOf('/');
  final base = [
    'doc',
    lang,
    if (dirEnd >= 0) ...fromFile.substring(0, dirEnd).split('/'),
  ];
  final resolved = _resolve(base, path);
  if (resolved == null) return href;

  for (final docLang in docLanguages) {
    final prefix = 'doc/$docLang/';
    if (resolved.startsWith(prefix) && resolved.endsWith('.md')) {
      return '${pageUrl(docLang, resolved.substring(prefix.length))}$suffix';
    }
  }
  if (resolved.startsWith('doc/logo/')) {
    return '/${resolved.substring('doc/'.length)}$suffix';
  }
  return '$githubRepoUrl/blob/$commit/$resolved$suffix';
}

/// [path] relativo à pasta [base] (segmentos a partir da raiz do
/// repositório), normalizado e com `/`; `null` se sair da raiz. Uma barra
/// final (pasta) fica.
String? _resolve(List<String> base, String path) {
  final segments = [...base];
  final parts = path.split('/');
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (part == '..') {
      if (segments.isEmpty) return null;
      segments.removeLast();
    } else if (part == '.' || (part.isEmpty && i < parts.length - 1)) {
      continue;
    } else {
      segments.add(part);
    }
  }
  return segments.join('/');
}
