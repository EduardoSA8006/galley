// Moldura de aba de IDE dos blocos de código (guias e quick start da
// landing): barra com uma aba (o `title="…"` da cerca ou o nome da
// linguagem) e o botão de copiar no canto, já no HTML e `hidden` até o
// `copy.js` o revelar. O mesmo componente nos dois lugares.
import 'dart:convert';

/// Textos e ícones da moldura numa língua, já prontos para o HTML
/// (escapados): rótulo do botão, confirmação ("Copied"), nome da aba de
/// texto puro e os SVG de copiar e de certo, nessa ordem.
typedef CodeFrameChrome = ({
  String copyLabel,
  String copiedLabel,
  String textLabel,
  String icons,
});

const HtmlEscape _escape = HtmlEscape(HtmlEscapeMode.element);

/// Nomes de exibição das linguagens das cercas; as de texto puro usam o
/// rótulo da língua da página.
const Map<String, String> _languageNames = {
  'dart': 'Dart',
  'yaml': 'YAML',
  'yml': 'YAML',
  'sh': 'Shell',
  'bash': 'Shell',
  'shell': 'Shell',
  'zsh': 'Shell',
  'json': 'JSON',
  'c': 'C',
  'cpp': 'C++',
  'html': 'HTML',
  'xml': 'XML',
  'css': 'CSS',
  'js': 'JavaScript',
  'javascript': 'JavaScript',
  'ts': 'TypeScript',
  'typescript': 'TypeScript',
  'kotlin': 'Kotlin',
  'swift': 'Swift',
  'markdown': 'Markdown',
  'md': 'Markdown',
};

const Set<String> _plain = {'', 'text', 'txt', 'plaintext'};

/// O nome de [lang] na aba: `Dart`, `YAML`, `Shell`…; texto puro (sem
/// linguagem, `text`, `txt`, `plaintext`) → [textLabel]; desconhecida → a
/// própria string com a inicial maiúscula.
String languageName(String lang, {required String textLabel}) {
  final key = lang.toLowerCase();
  if (_plain.contains(key)) return textLabel;
  return _languageNames[key] ?? '${lang[0].toUpperCase()}${lang.substring(1)}';
}

/// O bloco [highlighted] (`<pre …><code …>…</code></pre>`, realçado ou não)
/// dentro da moldura: aba com o [title] da cerca (escapado) ou o nome de
/// [lang], botão de copiar que aponta para o `<code>` (que recebe o [id]) e a
/// região `aria-live` que anuncia a cópia.
String codeFrame({
  required String lang,
  String? title,
  required String highlighted,
  required String id,
  required CodeFrameChrome chrome,
}) {
  final tab = title != null && title.trim().isNotEmpty
      ? _escape.convert(title)
      : _escape.convert(languageName(lang, textLabel: chrome.textLabel));
  final pre = highlighted.replaceFirstMapped(
    RegExp(r'<code((?:\s[^>]*)?)>'),
    (m) => '<code${m[1]} id="$id">',
  );
  return '<figure class="code-frame"><div class="code-bar">'
      '<span class="code-tab">$tab</span>'
      '<button type="button" class="copy icon-btn" hidden '
      'data-copy-target="$id" data-copied-label="${chrome.copiedLabel}" '
      'aria-label="${chrome.copyLabel}" data-tip="${chrome.copyLabel}">'
      '${chrome.icons}</button>'
      '<span class="copy-status visually-hidden" role="status" '
      'aria-live="polite"></span></div>$pre</figure>';
}

/// `<pre …><code …>…</code></pre>` como o pacote `markdown` e a landing o
/// escrevem (1 = atributos do `<pre>`, 2 = do `<code>`, 3 = código).
final RegExp _block = RegExp(
  r'<pre((?:\s[^>]*)?)><code((?:\s[^>]*)?)>([\s\S]*?)</code></pre>',
);
final RegExp _languageClass = RegExp(r'\bclass="[^"]*\blanguage-([^\s"]+)');
final RegExp _metadata = RegExp(r'\sdata-metadata="([^"]*)"');
final RegExp _title = RegExp(r'\btitle="([^"]*)"');

/// [html] com cada bloco de código numa [codeFrame], com ids `code-1`,
/// `code-2`… na ordem da página. O `data-metadata` da cerca sai do `<pre>`
/// (o título vai para a aba).
String frameCodeBlocks(String html, CodeFrameChrome chrome) {
  var n = 0;
  return html.replaceAllMapped(_block, (m) {
    final metadata = _metadata.firstMatch(m[1]!)?[1];
    final title = metadata == null
        ? null
        : _title.firstMatch(_unescape(metadata))?[1];
    final pre = m[1]!.replaceFirst(_metadata, '');
    return codeFrame(
      lang: _languageClass.firstMatch(m[2]!)?[1] ?? '',
      title: title,
      highlighted: '<pre$pre><code${m[2]}>${m[3]}</code></pre>',
      id: 'code-${++n}',
      chrome: chrome,
    );
  });
}

/// Desfaz o escape de atributo do pacote `markdown` (o título volta cru e é
/// escapado de novo na aba).
String _unescape(String text) => text
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');
