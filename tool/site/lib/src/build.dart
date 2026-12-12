// Geração do site estático (§7.13): guias de `doc/` em HTML, manifesto,
// landing en/pt-BR, 404, CNAME e logo. Mesma entrada e mesmo commit dão
// os mesmos bytes: nada de data, ordem de listagem sempre ordenada.
import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart'
    show buildManifest, docLanguages, encodeManifest, markdownPathsIn;
import 'package:markdown/markdown.dart' as md;

import 'code_frame.dart';
import 'highlight.dart';
import 'landing.dart';
import 'links.dart';
import 'slug.dart';
import 'template_fill.dart';

/// Domínio do site, escrito no `CNAME`.
const String siteDomain = 'galley.eduardoalves.online';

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
/// (docs, com o cabeçalho, o rodapé e os textos comuns da landing) e
/// `tool/site/landing/` (ver [renderLanding]). Saída:
/// `docs/<língua>/<guia>/index.html`, `docs/<língua>/index.html`,
/// `docs/manifest.json`, `index.html`, `pt-BR/index.html`, `404.html`,
/// `landing-assets/` (cópia de `tool/site/landing/landing-assets/`), `CNAME` e
/// `logo/`.
///
/// Os blocos de código dos guias e da landing passam por [highlighter] numa
/// chamada só (ver `highlightPages`); `null` deixa o código sem cor (só nos
/// testes: o CLI sempre passa o `nodeHighlighter`).
///
/// A landing, os guias e o realce são montados antes de tocar em [out]: erro
/// neles → [StateError] e a saída anterior fica como estava. Uma [out] que já existe é apagada
/// antes, se estiver vazia ou tiver um `CNAME` (saída anterior); senão,
/// [StateError] e nada é apagado.
Future<void> buildSite({
  required Directory repoRoot,
  required Directory out,
  required String commit,
  Highlighter? highlighter,
}) async {
  var landing = renderLanding(repoRoot);
  final assets = landingAssets(repoRoot);
  final strings = readLandingStrings(repoRoot);
  final version = readPackageVersion(repoRoot);
  final chrome = readSiteChrome(repoRoot);
  final template = File('${repoRoot.path}/tool/site/template.html')
      .readAsStringSync();
  final docRoot = Directory('${repoRoot.path}/doc');

  // Guias renderizados antes de escrever, para o realce numa chamada só.
  final guides =
      <({String lang, String other, String file, RenderedGuide page})>[
        for (final lang in docLanguages)
          for (final file in markdownPathsIn(
            Directory('${docRoot.path}/$lang'),
          ))
            (
              lang: lang,
              other: docLanguages.firstWhere((l) => l != lang),
              file: file,
              page: renderGuide(
                File('${docRoot.path}/$lang/$file').readAsStringSync(),
                lang: lang,
                fromFile: file,
                commit: commit,
              ),
            ),
      ];
  // Moldura de IDE em cada bloco, na língua do guia (a landing já sai com
  // ela de renderLanding); o realce depois troca só o conteúdo do <pre>.
  final frameChrome = {
    for (final lang in docLanguages)
      lang: codeFrameChrome({
        ...siteValues(strings, lang, version),
        ...chrome.icons,
      }),
  };
  var guideHtml = [
    for (final g in guides) frameCodeBlocks(g.page.html, frameChrome[g.lang]!),
  ];
  if (highlighter != null) {
    final highlighted = await highlightPages([
      ...guideHtml,
      for (final page in landing) page.html,
    ], highlighter);
    guideHtml = highlighted.sublist(0, guides.length);
    landing = [
      for (var i = 0; i < landing.length; i++)
        (path: landing[i].path, html: highlighted[guides.length + i]),
    ];
  }

  _prepareOut(out);
  for (var i = 0; i < guides.length; i++) {
    final (:lang, :other, :file, :page) = guides[i];
    final url = pageUrl(lang, file);
    // Cabeçalho e rodapé da landing; a troca de língua leva ao mesmo guia.
    final values = {
      ...siteValues(strings, lang, version),
      'switch_href': pageUrl(other, file),
    };
    _write(
      out,
      '${url.substring(1)}index.html',
      fillTemplate(template, {
        ...values,
        ...fillSiteChrome(chrome, values),
        'title': _escape(page.title ?? file),
        'content': guideHtml[i],
      }, name: 'template.html'),
    );
  }

  _write(
    out,
    'docs/manifest.json',
    encodeManifest(buildManifest(docRoot, commit: commit)),
  );

  for (final page in landing) {
    _write(out, page.path, page.html);
  }
  final assetsDir = '${repoRoot.path}/$landingDir/landing-assets';
  for (final path in assets) {
    final target = File('${out.path}$landingAssetsPrefix$path')
      ..parent.createSync(recursive: true);
    target.writeAsBytesSync(File('$assetsDir/$path').readAsBytesSync());
  }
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
///
/// O link de troca de língua que abre cada guia no Markdown (para quem lê no
/// GitHub) fica de fora: no site a troca está no cabeçalho. Ver
/// [_isLanguageSwitch].
RenderedGuide renderGuide(
  String markdown, {
  required String lang,
  required String fromFile,
  required String commit,
}) {
  final document = md.Document(extensionSet: _extensions, encodeHtml: true);
  final nodes = document.parseLines(LineSplitter.split(markdown).toList());
  if (nodes.isNotEmpty && _isLanguageSwitch(nodes.first, lang, fromFile)) {
    nodes.removeAt(0);
  }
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

/// Se [node] é o link de troca de língua do topo do guia: um parágrafo
/// com um link só, sem mais texto, para o mesmo guia ([fromFile]) noutra
/// língua de [docLanguages] (`../<outra>/<fromFile>`, sem âncora).
bool _isLanguageSwitch(md.Node node, String lang, String fromFile) {
  if (node is! md.Element || node.tag != 'p') return false;
  final children = node.children;
  if (children == null || children.length != 1) return false;
  final link = children.single;
  if (link is! md.Element || link.tag != 'a') return false;
  final href = link.attributes['href'];
  return docLanguages.any(
    (other) => other != lang && href == '../$other/$fromFile',
  );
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
