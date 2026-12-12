// Moldura de aba de IDE dos blocos de código (guias e quick start da
// landing): barra com uma aba (o `title="…"` da cerca ou o nome da
// linguagem) e o botão de copiar no canto, já no HTML e `hidden` até o
// `copy.js` o revelar. O mesmo componente nos dois lugares. Os ícones vão
// uma vez por página, num sprite (`<symbol>`), e cada botão os usa por
// `<use>`.
import 'dart:convert';

import 'code_blocks.dart';

/// Textos e ícones da moldura numa língua, já prontos para o HTML
/// (escapados): rótulo do botão, confirmação ("Copied"), nome da aba de
/// texto puro e os SVG (de `icon()`) de copiar e de certo.
typedef CodeFrameChrome = ({
  String copyLabel,
  String copiedLabel,
  String textLabel,
  String copyIcon,
  String checkIcon,
});

const HtmlEscape _escape = HtmlEscape(HtmlEscapeMode.element);

/// Nomes de exibição das linguagens das cercas (nomes e apelidos do Shiki);
/// as de texto puro usam o rótulo da língua da página.
const Map<String, String> _languageNames = {
  'dart': 'Dart',
  'yaml': 'YAML',
  'yml': 'YAML',
  'toml': 'TOML',
  'json': 'JSON',
  'jsonc': 'JSON',
  'xml': 'XML',
  'html': 'HTML',
  'css': 'CSS',
  'scss': 'SCSS',
  'markdown': 'Markdown',
  'md': 'Markdown',
  'sql': 'SQL',
  'sh': 'Shell',
  'shell': 'Shell',
  'shellscript': 'Shell',
  'zsh': 'Shell',
  'bash': 'Bash',
  'powershell': 'PowerShell',
  'ps1': 'PowerShell',
  'ps': 'PowerShell',
  'js': 'JavaScript',
  'javascript': 'JavaScript',
  'jsx': 'JSX',
  'ts': 'TypeScript',
  'typescript': 'TypeScript',
  'tsx': 'TSX',
  'php': 'PHP',
  'python': 'Python',
  'py': 'Python',
  'ruby': 'Ruby',
  'rb': 'Ruby',
  'go': 'Go',
  'rust': 'Rust',
  'rs': 'Rust',
  'java': 'Java',
  'kotlin': 'Kotlin',
  'kt': 'Kotlin',
  'kts': 'Kotlin',
  'swift': 'Swift',
  'objective-c': 'Objective-C',
  'objc': 'Objective-C',
  'c': 'C',
  'cpp': 'C++',
  'c++': 'C++',
  'csharp': 'C#',
  'cs': 'C#',
  'c#': 'C#',
  'gradle': 'Gradle',
  'groovy': 'Groovy',
  'diff': 'Diff',
  'dockerfile': 'Dockerfile',
  'docker': 'Dockerfile',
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

/// `<svg atributos>desenho</svg>` de `icon()`.
final RegExp _svg = RegExp(r'^<svg\b([^>]*)>([\s\S]*)</svg>$');
final RegExp _viewBox = RegExp(r'\sviewBox="[^"]*"');

/// Partes de um SVG de `icon()`: atributos e desenho.
(String attributes, String body) _svgParts(String svg) {
  final m = _svg.firstMatch(svg.trim());
  if (m == null) throw StateError('moldura do código: ícone sem <svg>');
  return (m[1]!, m[2]!);
}

/// O SVG [svg] apontando para o símbolo `#i-[name]` do sprite: os mesmos
/// atributos (classe, `currentColor`, `aria-hidden`, `focusable`), sem o
/// desenho.
String _useIcon(String name, String svg) {
  final (attributes, _) = _svgParts(svg);
  return '<svg$attributes><use href="#i-$name"/></svg>';
}

/// O sprite oculto da página com os ícones de [chrome] (`#i-copy`,
/// `#i-check`).
String codeFrameSprite(CodeFrameChrome chrome) {
  String symbol(String name, String svg) {
    final (attributes, body) = _svgParts(svg);
    final viewBox = _viewBox.firstMatch(attributes)?[0] ?? '';
    return '<symbol id="i-$name"$viewBox>$body</symbol>';
  }

  return '<svg class="icon-sprite" width="0" height="0" aria-hidden="true" '
      'focusable="false">'
      '${symbol('copy', chrome.copyIcon)}${symbol('check', chrome.checkIcon)}'
      '</svg>';
}

/// O bloco [highlighted] (`<pre …><code …>…</code></pre>`, realçado ou não)
/// dentro da moldura: aba com o [title] da cerca (escapado) ou o nome de
/// [lang], botão de copiar que aponta para o `<code>` (que recebe o [id]) e a
/// região `aria-live` que anuncia a cópia. Os ícones usam o sprite de
/// [codeFrameSprite], que precisa estar na página.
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
      '${_useIcon('copy', chrome.copyIcon)}'
      '${_useIcon('check', chrome.checkIcon)}</button>'
      '<span class="copy-status visually-hidden" role="status" '
      'aria-live="polite"></span></div>$pre</figure>';
}

/// [html] com cada bloco de código numa [codeFrame], com ids `CodeBlock-1`,
/// `CodeBlock-2`… na ordem da página, e o sprite dos ícones uma vez, antes do
/// primeiro quadro (página sem bloco fica igual). O `data-metadata` da cerca
/// sai do `<pre>` (o título vai para a aba).
String frameCodeBlocks(String html, CodeFrameChrome chrome) {
  var n = 0;
  return html.replaceAllMapped(codeBlockPattern, (m) {
    final sprite = n == 0 ? codeFrameSprite(chrome) : '';
    final frame = codeFrame(
      lang: languageOf(m[2]!),
      title: fenceTitleOf(m[1]!),
      highlighted:
          '<pre${withoutFenceMetadata(m[1]!)}><code${m[2]}>${m[3]}</code></pre>',
      id: 'CodeBlock-${++n}',
      chrome: chrome,
    );
    return '$sprite$frame';
  });
}
