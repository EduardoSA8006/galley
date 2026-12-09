// Geração do site estático (§7.13): guias de `doc/` em HTML, manifesto,
// landing provisória, 404, CNAME e logo. Mesma entrada e mesmo commit dão
// os mesmos bytes: nada de data, ordem de listagem sempre ordenada.
import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart'
    show buildManifest, docLanguages, encodeManifest, markdownPathsIn;
import 'package:markdown/markdown.dart' as md;

import 'links.dart';
import 'slug.dart';

/// Domínio do site, escrito no `CNAME`.
const String siteDomain = 'galley.eduardoalves.online';

/// Rótulo do link para a outra língua, pela língua de destino.
const Map<String, String> _languageLabels = {
  'en': 'English',
  'pt-BR': 'Português',
};

/// Extensões copiadas de `doc/logo/` (o gerador do logo fica de fora).
const List<String> _imageExtensions = [
  '.png',
  '.svg',
  '.webp',
  '.jpg',
  '.jpeg',
  '.gif',
  '.ico',
];

const String _notFound = '''
<h1>Page not found</h1>
<p>This page does not exist. See the <a href="/docs/en/">documentation</a>.</p>
<p lang="pt-BR">Esta página não existe. Veja a <a href="/docs/pt-BR/">documentação</a>.</p>
''';

/// Markdown no sabor do GitHub, sem o gerador de `id` dos títulos do
/// pacote (os `id` saem de [githubSlug]) e com os avisos `> [!NOTE]`.
final md.ExtensionSet _extensions = md.ExtensionSet([
  ...md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  const md.AlertBlockSyntax(),
], md.ExtensionSet.gitHubFlavored.inlineSyntaxes);

/// Gera o site de [repoRoot] em [out], com os links para o GitHub e o
/// manifesto no [commit].
///
/// Entrada: `doc/en/`, `doc/pt-BR/`, `doc/logo/`, `tool/site/template.html`
/// e `tool/site/landing/index.html`. Saída: `docs/<língua>/<guia>/index.html`,
/// `docs/<língua>/index.html`, `docs/manifest.json`, `index.html`,
/// `404.html`, `CNAME` e `logo/`.
///
/// Uma [out] que já existe é apagada antes, se estiver vazia ou tiver um
/// `CNAME` (saída anterior); senão, [StateError] e nada é apagado.
Future<void> buildSite({
  required Directory repoRoot,
  required Directory out,
  required String commit,
}) async {
  _prepareOut(out);
  final template = File('${repoRoot.path}/tool/site/template.html')
      .readAsStringSync();
  final docRoot = Directory('${repoRoot.path}/doc');

  for (final lang in docLanguages) {
    final other = docLanguages.firstWhere((l) => l != lang);
    for (final file in markdownPathsIn(Directory('${docRoot.path}/$lang'))) {
      final page = renderGuide(
        File('${docRoot.path}/$lang/$file').readAsStringSync(),
        lang: lang,
        fromFile: file,
        commit: commit,
      );
      final url = pageUrl(lang, file);
      _write(
        out,
        '${url.substring(1)}index.html',
        _fill(template, {
          'lang': lang,
          'title': _escape(page.title ?? file),
          'content': page.html,
          'switch_href': pageUrl(other, file),
          'switch_label': _languageLabels[other]!,
          'index_href': '/docs/$lang/',
        }),
      );
    }
  }

  _write(
    out,
    'docs/manifest.json',
    encodeManifest(buildManifest(docRoot, commit: commit)),
  );

  final rootPage = <String, String>{
    'lang': 'en',
    'switch_href': '/docs/pt-BR/',
    'switch_label': _languageLabels['pt-BR']!,
    'index_href': '/docs/en/',
  };
  _write(
    out,
    'index.html',
    _fill(template, {
      ...rootPage,
      'title': 'Galley',
      'content': File('${repoRoot.path}/tool/site/landing/index.html')
          .readAsStringSync()
          .trimRight(),
    }),
  );
  _write(
    out,
    '404.html',
    _fill(template, {
      ...rootPage,
      'title': 'Page not found',
      'content': _notFound.trimRight(),
    }),
  );
  _write(out, 'CNAME', '$siteDomain\n');

  final logo = Directory('${docRoot.path}/logo');
  if (logo.existsSync()) {
    final names = [
      for (final entity in logo.listSync(followLinks: false))
        if (entity is File &&
            _imageExtensions.any((e) => entity.path.toLowerCase().endsWith(e)))
          entity.uri.pathSegments.last,
    ]..sort();
    for (final name in names) {
      final target = File('${out.path}/logo/$name')
        ..parent.createSync(recursive: true);
      target.writeAsBytesSync(File('${logo.path}/$name').readAsBytesSync());
    }
  }
}

/// Guia em HTML e o texto do primeiro título `#` (`null` se não houver).
typedef RenderedGuide = ({String? title, String html});

/// Renderiza o Markdown [markdown] do guia [fromFile] de `doc/[lang]/`:
/// títulos com `id` = [githubSlug] do texto renderizado e `href`/`src`
/// reescritos por [rewriteHref].
RenderedGuide renderGuide(
  String markdown, {
  required String lang,
  required String fromFile,
  required String commit,
}) {
  final document = md.Document(extensionSet: _extensions, encodeHtml: true);
  final nodes = document.parseLines(LineSplitter.split(markdown).toList());
  final seen = <String, int>{};
  String? title;
  String rewrite(String href) =>
      rewriteHref(href, lang: lang, fromFile: fromFile, commit: commit);

  // Percorre [list] em ordem de documento, trocando no lugar os textos com
  // HTML cru (o `Text` do markdown é imutável).
  void visitAll(List<md.Node> list) {
    for (var i = 0; i < list.length; i++) {
      final node = list[i];
      if (node is md.Text) {
        // HTML cru (bloco ou inline) chega como texto com `<`; o texto comum
        // chega escapado (`&lt;`).
        if (node.text.contains('<')) {
          list[i] = md.Text(
            node.text.replaceAllMapped(
              _rawUrlAttribute,
              (m) => '${m[1]}="${rewrite(m[2]!)}"',
            ),
          );
        }
      } else if (node is md.Element) {
        if (_headingTags.contains(node.tag)) {
          final text = _plainText(node.textContent);
          node.attributes['id'] = githubSlug(text, seen);
          if (node.tag == 'h1') title ??= text;
        }
        for (final attribute in const ['href', 'src']) {
          final value = node.attributes[attribute];
          if (value != null) node.attributes[attribute] = rewrite(value);
        }
        final children = node.children;
        if (children != null) visitAll(children);
      }
    }
  }

  visitAll(nodes);
  return (title: title, html: md.renderToHtml(nodes).trimRight());
}

const Set<String> _headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// `href="…"`/`src="…"` dentro de HTML cru.
final RegExp _rawUrlAttribute = RegExp(r'\b(href|src)="([^"]*)"');

/// Texto do título como o GitHub o vê: sem as tags de HTML cru e com as
/// entidades decodificadas (o código chega escapado: `&lt;head&gt;`).
String _plainText(String renderedText) => renderedText
    .replaceAll(RegExp('<[^>]*>'), '')
    .replaceAllMapped(RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);'), (m) {
      final entity = m[1]!;
      if (entity.startsWith('#')) {
        final code = entity[1] == 'x' || entity[1] == 'X'
            ? int.tryParse(entity.substring(2), radix: 16)
            : int.tryParse(entity.substring(1));
        return code == null || code > 0x10FFFF
            ? m[0]!
            : String.fromCharCode(code);
      }
      return _namedEntities[entity] ?? m[0]!;
    });

const Map<String, String> _namedEntities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
};

String _escape(String text) => const HtmlEscape().convert(text);

/// [template] com cada `{{chave}}` trocada pelo valor de [values], numa
/// passada só (o conteúdo inserido não é reprocessado).
String _fill(String template, Map<String, String> values) =>
    template.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (m) {
      final value = values[m[1]];
      if (value == null) {
        throw StateError('template.html: marcador sem valor: ${m[0]}');
      }
      return value;
    });

void _write(Directory out, String path, String text) {
  File('${out.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);
}

void _prepareOut(Directory out) {
  if (out.existsSync()) {
    final isEmpty = out.listSync().isEmpty;
    if (!isEmpty && !File('${out.path}/CNAME').existsSync()) {
      throw StateError(
        '${out.path} não está vazia e não parece um site gerado (sem CNAME); '
        'nada foi apagado.',
      );
    }
    out.deleteSync(recursive: true);
  }
  out.createSync(recursive: true);
}
