/// Notas de rodapé: o que é nota (semântica ou heurística), qual elemento
/// sai do fluxo e o que a nota mostra (a extração).
///
/// Tudo aqui é Dart puro sobre a [DocumentTree] crua, sem estilo: o
/// "bloco" é decidido pelo nome do elemento (os blocos da folha padrão),
/// e o sinal "sobrescrito", que depende do estilo calculado, chega pronto
/// (`callSuperscript`).
library;

import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';

/// How a note call was recognized.
enum NoteDetection {
  /// Recognized by markup (`noteref`, `footnote`, `endnote` and similar in
  /// `epub:type` or `role`).
  semantic,

  /// Recognized by a heuristic, without markup (for example EPUB 2 with a
  /// `<sup><a>` call and a back link).
  heuristic,
}

// Calibração (benchmark/tool/calibrate_notes.dart, 2026-12-02): corpus
// privado, 14 livros, 0 positivos (sem notas). Corpus público (300 livros do
// Gutenberg), gabarito de apoio (sobrescrito + link de volta, sem marca, em
// parte circular): 1938 positivos, 2530 negativos (alvo título/nav). Alvo
// 3000: precisão 100%, revocação 99,6% (1500: 98,9%; 800: 94,9%). Ref 3/4/5
// empatam: não calibrado, mantido o inicial.

/// Tamanho máximo do texto de uma chamada heurística, depois de tirar
/// `[]()` (inicial, não calibrado: a grade não distingue 3, 4 e 5).
const int kNoteMaxRefChars = 4;

/// Tamanho máximo, em caracteres (espaços colapsados), do bloco do alvo
/// de uma nota heurística (calibrado no Gutenberg: maior F1 da grade
/// 800/1500/3000).
const int kNoteMaxTargetChars = 3000;

final RegExp _refBrackets = RegExp(r'[\[\]()]');
final RegExp _refPattern = RegExp(
  r'^(\d+|[a-zA-Z]|[ivxlcdmIVXLCDM]+|\*+|†|‡)$',
);
final RegExp _whitespace = RegExp(r'\s+');
final RegExp _nonWhitespace = RegExp(r'\S');

/// `true` se [text] tem a forma do texto de uma chamada de nota: depois de
/// tirar `[`, `]`, `(`, `)` e os espaços das bordas, até [maxChars]
/// caracteres de dígitos, uma letra isolada, um número romano, asteriscos,
/// `†` ou `‡`.
bool isNoteRefText(String text, {int maxChars = kNoteMaxRefChars}) {
  final t = text.replaceAll(_refBrackets, '').trim();
  return t.isNotEmpty && t.length <= maxChars && _refPattern.hasMatch(t);
}

const Set<String> _backlinkGlyphs = {'↩', '↑', '⤴', '^'};
final RegExp _backlinkNoise = RegExp('[︎️\\[\\]()]');

/// `true` se [text] é só a seta de um link de volta (`↩`, `↑`, `⤴`, `^`),
/// com ou sem seletor de variação e colchetes/parênteses.
bool isBacklinkText(String text) =>
    _backlinkGlyphs.contains(text.replaceAll(_backlinkNoise, '').trim());

/// O mesmo que `isBacklinkText(textContentOf(tree, el))`, sem montar o
/// texto: para no primeiro caractere que não é seta, espaço, seletor de
/// variação nem colchete/parêntese (o custo de todo link do capítulo).
bool isBacklinkSubtree(DocumentTree tree, int el) {
  if (tree.kindOf(el) == NodeKind.text) return isBacklinkText(tree.textOf(el));
  final end = subtreeEnd(tree, el);
  var glyphs = 0;
  for (var n = el + 1; n < end; n++) {
    if (tree.kindOf(n) != NodeKind.text) continue;
    final text = tree.textOf(n);
    for (var i = 0; i < text.length; i++) {
      switch (text.codeUnitAt(i)) {
        case 0x21A9 || 0x2191 || 0x2934 || 0x5E: // ↩ ↑ ⤴ ^
          if (++glyphs > 1) return false;
        case 0xFE0E || 0xFE0F || 0x5B || 0x5D || 0x28 || 0x29:
          break;
        case final c when _isTrimSpace(c):
          // Espaço só nas bordas: entre duas setas já são duas setas, e
          // antes ou depois de uma o `trim` o tira.
          break;
        default:
          return false;
      }
    }
  }
  return glyphs == 1;
}

/// `true` se [c] é espaço para `String.trim`.
bool _isTrimSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    (c >= 0x85 &&
        (c == 0x85 ||
            c == 0xA0 ||
            c == 0x1680 ||
            (c >= 0x2000 && c <= 0x200A) ||
            c == 0x2028 ||
            c == 0x2029 ||
            c == 0x202F ||
            c == 0x205F ||
            c == 0x3000 ||
            c == 0xFEFF));

// ------------------------------------------------------------ nomes e marcas

/// Elementos XHTML de bloco da folha padrão (inclusive listas e tabelas).
const Set<String> _blockNames = {
  'address', 'article', 'aside', 'blockquote', 'body', 'caption', 'center', //
  'dd', 'details', 'dialog', 'dir', 'div', 'dl', 'dt', 'fieldset',
  'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5',
  'h6', 'header', 'hgroup', 'hr', 'html', 'legend', 'li', 'listing', 'main',
  'menu', 'nav', 'ol', 'p', 'plaintext', 'pre', 'search', 'section',
  'summary', 'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr', 'ul',
  'xmp',
};

const Set<String> _headingNames = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// Onde a subida atrás de uma marca de nota para (se o elemento não for
/// ele mesmo nota).
const Set<String> _sectionNames = {'section', 'article', 'nav', 'body', 'html'};

/// Conteúdo que conta como "sobrou algo" mesmo sem texto.
const Set<String> _mediaNames = {
  'img', 'svg', 'image', 'video', 'audio', 'object', 'math', //
};

const Set<String> _footnoteTypes = {'footnote'};
const Set<String> _footnoteRoles = {'doc-footnote'};
const Set<String> _noteTypes = {'footnote', 'endnote', 'rearnote', 'note'};
const Set<String> _noteRoles = {'doc-footnote', 'doc-endnote'};

bool _isElement(DocumentTree tree, int n) =>
    n >= 0 && tree.kindOf(n) == NodeKind.element;

bool _isHtml(DocumentTree tree, int el, Set<String> names) =>
    tree.namespaceOf(el) == Namespaces.xhtml &&
    names.contains(tree.localNameOf(el));

bool _isBlock(DocumentTree tree, int el) => _isHtml(tree, el, _blockNames);

List<String> _roles(DocumentTree tree, int el) {
  final role = tree.attribute(el, Namespaces.none, 'role');
  if (role == null) return const [];
  return role.trim().split(_whitespace);
}

bool _hasMark(
  DocumentTree tree,
  int el,
  Set<String> types,
  Set<String> roles,
) =>
    tree.epubTypesOf(el).any(types.contains) ||
    _roles(tree, el).any(roles.contains);

/// `true` se [el] tem marca de nota: `footnote`/`endnote`/`rearnote`/`note`
/// em `epub:type` ou `doc-footnote`/`doc-endnote` em `role` (com
/// [footnoteOnly], só `footnote`/`doc-footnote`).
bool hasNoteMark(DocumentTree tree, int el, {bool footnoteOnly = false}) =>
    footnoteOnly
    ? _hasMark(tree, el, _footnoteTypes, _footnoteRoles)
    : _hasMark(tree, el, _noteTypes, _noteRoles);

// ------------------------------------------------------------ estrutura

/// O primeiro nó depois da subárvore de [node] em pré-ordem (os nós da
/// subárvore são `node .. subtreeEnd - 1`); `nodeCount` no fim do
/// documento.
int subtreeEnd(DocumentTree tree, int node) {
  for (var n = node; n != -1; n = tree.parentOf(n)) {
    final next = tree.nextSiblingOf(n);
    if (next != -1) return next;
  }
  return tree.nodeCount;
}

/// O ancestral (inclusive) de [node] marcado como nota ([hasNoteMark]),
/// ou −1.
///
/// Sobe a partir de [node] (um nó de texto começa pelo pai) e para em
/// `body`, `html` ou num elemento de seção (`section`, `article`, `nav`)
/// que não seja ele mesmo nota. Serve para ocultar (com [footnoteOnly]: o
/// `aside` inteiro, mesmo que o `id` esteja num `p` dentro dele) e para
/// classificar (todas as marcas).
int semanticNoteAncestor(
  DocumentTree tree,
  int node, {
  bool footnoteOnly = false,
}) {
  var el = _isElement(tree, node) ? node : tree.parentOf(node);
  while (_isElement(tree, el)) {
    if (hasNoteMark(tree, el, footnoteOnly: footnoteOnly)) return el;
    if (_isHtml(tree, el, _sectionNames)) return -1;
    el = tree.parentOf(el);
  }
  return -1;
}

/// O bloco de [node]: o ancestral (inclusive) mais próximo que é elemento
/// XHTML de bloco ou tem marca de nota (um `span epub:type="footnote"`
/// dentro de um `p` é a nota, não o `p`). Sem nenhum, o próprio elemento.
int noteBlockOf(DocumentTree tree, int node) {
  final start = _isElement(tree, node) ? node : tree.parentOf(node);
  for (var el = start; _isElement(tree, el); el = tree.parentOf(el)) {
    if (_isBlock(tree, el) || hasNoteMark(tree, el)) return el;
  }
  return start;
}

/// `true` se o link [a] é chamada semântica de nota: `epub:type` com
/// `noteref` ou `role` com `doc-noteref`, nele ou num ancestral até o
/// bloco (`<sup epub:type="noteref"><a>`).
bool isSemanticNoteRef(DocumentTree tree, int a) {
  for (var el = a; _isElement(tree, el); el = tree.parentOf(el)) {
    if (el != a && _isBlock(tree, el)) return false;
    if (tree.epubTypesOf(el).contains('noteref') ||
        _roles(tree, el).contains('doc-noteref')) {
      return true;
    }
  }
  return false;
}

/// `true` se há texto antes de [node] no bloco dele ([noteBlockOf]).
bool hasTextBefore(DocumentTree tree, int node) {
  return _hasTextIn(tree, noteBlockOf(tree, node) + 1, node);
}

/// `true` se há texto em `[start, end)`.
bool _hasTextIn(DocumentTree tree, int start, int end) {
  for (var n = start; n < end; n++) {
    if (_isInkText(tree, n)) return true;
  }
  return false;
}

/// `true` se [n] é um nó de texto não-branco (sem copiar o texto: roda em
/// todo link).
bool _isInkText(DocumentTree tree, int n) {
  if (tree.kindOf(n) != NodeKind.text) return false;
  final text = tree.text;
  final end = tree.textEndOf(n);
  for (var i = tree.textStartOf(n); i < end; i++) {
    if (!_isRegExpSpace(text.codeUnitAt(i))) return true;
  }
  return false;
}

/// A âncora com `id` e sem texto logo antes do link [a], só com espaço
/// entre os dois (`<a id="r1"/><a href="#n1">`, o padrão do Project Gutenberg), ou
/// −1.
int anchorBefore(DocumentTree tree, int a) {
  var p = tree.previousSiblingOf(a);
  if (p >= 0 && tree.kindOf(p) == NodeKind.text && !_isInkText(tree, p)) {
    p = tree.previousSiblingOf(p);
  }
  return _isElement(tree, p) &&
          _isHtml(tree, p, const {'a'}) &&
          tree.idOf(p) != null &&
          !_hasTextIn(tree, p + 1, subtreeEnd(tree, p))
      ? p
      : -1;
}

/// Os `id`s que identificam a chamada [call]: o dela, os dos ancestrais
/// até o bloco (`<sup id="r1"><a>`), os dos descendentes e o da âncora
/// vazia logo antes dela ([anchorBefore]).
List<String> callIdsOf(DocumentTree tree, int call) {
  final ids = <String>[];
  for (var el = call; _isElement(tree, el); el = tree.parentOf(el)) {
    if (el != call && _isBlock(tree, el)) break;
    final id = tree.idOf(el);
    if (id != null) ids.add(id);
  }
  final end = subtreeEnd(tree, call);
  for (var n = call + 1; n < end; n++) {
    if (tree.kindOf(n) != NodeKind.element) continue;
    final id = tree.idOf(n);
    if (id != null) ids.add(id);
  }
  final anchor = anchorBefore(tree, call);
  if (anchor >= 0) ids.add(tree.idOf(anchor)!);
  return ids;
}

/// O `id` principal da chamada [call] (o primeiro de [callIdsOf]), ou
/// `null`.
String? callIdOf(DocumentTree tree, int call) {
  final own = tree.idOf(call);
  if (own != null) return own;
  final ids = callIdsOf(tree, call);
  return ids.isEmpty ? null : ids.first;
}

/// Texto de todos os nós de texto da subárvore de [node].
String textContentOf(DocumentTree tree, int node) {
  if (tree.kindOf(node) == NodeKind.text) return tree.textOf(node);
  final end = subtreeEnd(tree, node);
  final out = StringBuffer();
  for (var n = node + 1; n < end; n++) {
    if (tree.kindOf(n) == NodeKind.text) out.write(tree.textOf(n));
  }
  return out.toString();
}

/// O primeiro nó de texto não-branco do `body` (ou do documento, sem
/// `body`), ou −1: o início do capítulo.
int _firstBodyText(DocumentTree tree) {
  final bodies = tree.elementsNamed(Namespaces.xhtml, 'body');
  final root = bodies.isEmpty ? tree.documentNode : bodies.first;
  final end = subtreeEnd(tree, root);
  for (var n = root + 1; n < end; n++) {
    if (tree.kindOf(n) == NodeKind.text &&
        _nonWhitespace.hasMatch(tree.textOf(n))) {
      return n;
    }
  }
  return -1;
}

// ------------------------------------------------------------- extração

/// O que a nota mostra: a subárvore de [block] sem as faixas de [skip].
final class NoteExtraction {
  /// Cria a extração; as listas são copiadas para listas não modificáveis.
  NoteExtraction({
    required this.block,
    required List<int> blocks,
    required List<({int node, int start, int end})> skip,
  }) : blocks = List.unmodifiable(blocks),
       skip = List.unmodifiable(skip);

  /// O bloco que contém o alvo: a raiz do fragmento da nota.
  final int block;

  /// Os blocos da nota, em ordem: os filhos de bloco de [block] quando a
  /// nota ocupa vários (`aside` com três `p`), senão só [block].
  final List<int> blocks;

  /// O que sai, em ordem de documento: elementos inteiros (`end == -1`,
  /// `start == 0`: marcador, links de volta) e faixas `[start, end)` de nós
  /// de texto (número inicial, espaços das bordas).
  final List<({int node, int start, int end})> skip;
}

/// Marcador inicial em texto: `1`, `1.`, `1)`, `[1]`, `(a)`, `a.`, `*`.
final RegExp _textMarker = RegExp(
  r'^\s*([\[(]?)\s*([^\s\[\]().:]+)\s*([\])]?)([.):]?)(?=\s|$)',
);
final RegExp _digits = RegExp(r'^\d+$');
final RegExp _symbols = RegExp(r'^(\*+|†|‡)$');
final RegExp _leadingDelimiter = RegExp(r'^\s*[.):\]]');

final RegExp _labelNoise = RegExp(r'[\s\[\]()]');

/// O rótulo de chamada normalizado: sem espaços, colchetes, parênteses
/// nem ponto final (`[3]` → `3`, `3.` → `3`).
String normalizeNoteLabel(String text) {
  var t = text.replaceAll(_labelNoise, '');
  while (t.endsWith('.')) {
    t = t.substring(0, t.length - 1);
  }
  return t;
}

/// Comprimento do marcador no início de [text], ou 0. Só é marcador se o
/// número é o rótulo da chamada ([label], já normalizado): sem rótulo,
/// texto nunca sai ("1850 foi o ano…" fica inteiro).
int _textMarkerLength(String text, String? label) {
  if (label == null) return 0;
  final m = _textMarker.firstMatch(text);
  if (m == null) return 0;
  final open = m.group(1)!;
  final core = m.group(2)!;
  var close = m.group(3)!;
  var delimiter = m.group(4)!;
  if (open.isEmpty && close == ')') {
    if (delimiter.isNotEmpty) return 0;
    delimiter = close;
    close = '';
  }
  if (!isNoteRefText(core)) return 0;
  final bracketed = switch ((open, close)) {
    ('', '') => false,
    ('[', ']') || ('(', ')') => true,
    _ => null,
  };
  if (bracketed == null) return 0;
  final bare = bracketed || _digits.hasMatch(core) || _symbols.hasMatch(core);
  // Letra ou romano sem delimitador é palavra ("A casa…"), não marcador.
  if (!bare && delimiter.isEmpty) return 0;
  if (normalizeNoteLabel(core) != label) return 0;
  return m.end;
}

/// `true` se [el] tem a marca de link de volta: `backlink` em
/// `epub:type` ou `doc-backlink` em `role`.
bool hasBacklinkMark(DocumentTree tree, int el) {
  final role = tree.attribute(el, Namespaces.none, 'role');
  if (role != null &&
      role.contains('doc-backlink') &&
      _roles(tree, el).contains('doc-backlink')) {
    return true;
  }
  return tree.epubTypesOf(el).contains('backlink');
}

/// `true` se o elemento [el] (dentro de uma nota) é link de volta: marca
/// `backlink`/`doc-backlink`, ou um `<a>` que aponta para um dos
/// [callIds] ou cujo texto é só a seta ([isBacklinkText]).
bool _isBacklink(DocumentTree tree, int el, Set<String> callIds) {
  if (hasBacklinkMark(tree, el)) return true;
  if (!_isHtml(tree, el, const {'a'})) return false;
  final href = tree.attribute(el, Namespaces.none, 'href');
  if (href != null && callIds.isNotEmpty) {
    final fragment = _fragmentOf(href);
    if (fragment != null && callIds.contains(fragment)) return true;
  }
  return isBacklinkText(textContentOf(tree, el));
}

/// O fragmento de [href] (sem `#`, decodificado), ou `null`.
String? _fragmentOf(String href) {
  final hash = href.indexOf('#');
  if (hash < 0) return null;
  final raw = href.substring(hash + 1);
  if (raw.isEmpty) return null;
  try {
    return Uri.decodeComponent(raw);
  } on ArgumentError {
    return raw;
  }
}

/// Extrai a nota cujo alvo é [target]: o bloco que o contém
/// ([noteBlockOf]) sem o marcador inicial, sem os links de volta
/// (marcados, para [callId] ou com seta) e sem os espaços das bordas.
///
/// A nota não perde conteúdo: o número inicial só sai se é link de volta
/// (`<a href>1</a>`) ou se é igual ao [callLabel] (o texto da chamada,
/// comparado por [normalizeNoteLabel]). Sem [callLabel], só o marcador
/// com link de volta sai.
///
/// O número de um `li` de `ol` é gerado (não é texto) e fica de fora pelo
/// render do fragmento. Devolve `null` se não sobra texto nem imagem.
NoteExtraction? extractNote(
  DocumentTree tree,
  int target, {
  String? callId,
  String? callLabel,
}) {
  final block = noteBlockOf(tree, target);
  final end = subtreeEnd(tree, block);
  final callIds = {?callId};

  // Elementos que saem inteiros e nós de texto que ficam.
  final skipped = <int>[];
  final texts = <int>[];
  var hasMedia = false;
  var n = block + 1;
  while (n < end) {
    if (tree.kindOf(n) == NodeKind.element) {
      if (_isBacklink(tree, n, callIds)) {
        skipped.add(n);
        n = subtreeEnd(tree, n);
        continue;
      }
      if (_mediaNames.contains(tree.localNameOf(n))) hasMedia = true;
    } else if (tree.kindOf(n) == NodeKind.text) {
      texts.add(n);
    }
    n++;
  }

  // Faixa mantida de cada nó de texto: [keepStart, keepEnd).
  final keepStart = {for (final t in texts) t: 0};
  final keepEnd = {for (final t in texts) t: tree.textOf(t).length};

  final label = callLabel == null ? null : normalizeNoteLabel(callLabel);
  _skipMarker(tree, block, texts, skipped, keepStart, label);

  // Espaços das bordas (o conjunto, não cada bloco).
  final kept = [
    for (final t in texts)
      if (keepStart.containsKey(t)) t,
  ];
  var any = false;
  for (final t in kept) {
    final text = tree.textOf(t);
    final s = keepStart[t]!;
    final i = text.indexOf(_nonWhitespace, s);
    if (i < 0 || i >= keepEnd[t]!) {
      keepStart[t] = keepEnd[t]!;
      continue;
    }
    keepStart[t] = i;
    any = true;
    break;
  }
  for (final t in kept.reversed) {
    final text = tree.textOf(t);
    final s = keepStart[t]!;
    var e = keepEnd[t]!;
    while (e > s && text.substring(e - 1, e).trim().isEmpty) {
      e--;
    }
    keepEnd[t] = e;
    if (e > s) break;
  }
  if (!any && !hasMedia) return null;

  final skip = <({int node, int start, int end})>[
    for (final el in skipped) (node: el, start: 0, end: -1),
    for (final t in kept) ..._cuts(t, keepStart[t]!, keepEnd[t]!, tree),
  ]..sort((a, b) => a.node != b.node ? a.node - b.node : a.start - b.start);

  return NoteExtraction(
    block: block,
    blocks: _blocksOf(tree, block),
    skip: skip,
  );
}

Iterable<({int node, int start, int end})> _cuts(
  int t,
  int keepStart,
  int keepEnd,
  DocumentTree tree,
) sync* {
  final length = tree.textOf(t).length;
  if (keepStart >= keepEnd) {
    yield (node: t, start: 0, end: length);
    return;
  }
  if (keepStart > 0) yield (node: t, start: 0, end: keepStart);
  if (keepEnd < length) yield (node: t, start: keepEnd, end: length);
}

/// Tira o marcador inicial: um elemento (`<a>1</a>`, `<sup>[1]</sup>`)
/// cujo texto é só o número e que é link de volta ou igual a [label], mais
/// o `.`/`)` que o segue; ou o número igual a [label] no começo do
/// primeiro texto. Remove de [keepStart] os textos que saem.
void _skipMarker(
  DocumentTree tree,
  int block,
  List<int> texts,
  List<int> skipped,
  Map<int, int> keepStart,
  String? label,
) {
  final first = texts.indexWhere(
    (t) => _nonWhitespace.hasMatch(tree.textOf(t)),
  );
  if (first < 0) return;
  final t = texts[first];

  // O maior ancestral de `t` abaixo do bloco cujo texto é só o número.
  var marker = -1;
  for (var el = tree.parentOf(t); el != block && el > block;) {
    final elEnd = subtreeEnd(tree, el);
    final text = StringBuffer();
    for (final x in texts) {
      if (x > el && x < elEnd) text.write(tree.textOf(x));
    }
    var value = text.toString().trim();
    if (value.endsWith('.')) value = value.substring(0, value.length - 1);
    if (!isNoteRefText(value)) break;
    marker = el;
    el = tree.parentOf(el);
  }

  if (marker >= 0 && !_isLinkMarker(tree, marker)) {
    final text = StringBuffer();
    final markerEnd = subtreeEnd(tree, marker);
    for (final x in texts) {
      if (x > marker && x < markerEnd) text.write(tree.textOf(x));
    }
    if (label == null || normalizeNoteLabel(text.toString()) != label) {
      marker = -1;
    }
  }

  if (marker < 0) {
    final length = _textMarkerLength(tree.textOf(t), label);
    if (length > 0) keepStart[t] = length;
    return;
  }

  final markerEnd = subtreeEnd(tree, marker);
  skipped
    ..add(marker)
    ..sort();
  for (final x in texts) {
    if (x > marker && x < markerEnd) keepStart.remove(x);
  }
  // O delimitador logo depois do marcador ("<a>1</a>. Texto").
  final next = texts.firstWhere(
    (x) => x >= markerEnd && keepStart.containsKey(x),
    orElse: () => -1,
  );
  if (next >= 0) {
    final m = _leadingDelimiter.firstMatch(tree.textOf(next));
    if (m != null) keepStart[next] = m.end;
  }
}

/// `true` se o marcador [el] é (ou contém) um `<a href>`: o número como
/// link de volta.
bool _isLinkMarker(DocumentTree tree, int el) {
  final end = subtreeEnd(tree, el);
  for (var n = el; n < end; n++) {
    if (tree.kindOf(n) == NodeKind.element &&
        _isHtml(tree, n, const {'a'}) &&
        tree.attribute(n, Namespaces.none, 'href') != null) {
      return true;
    }
  }
  return false;
}

/// Os blocos da nota: os filhos de bloco de [block] quando todo o resto
/// dos filhos é espaço ou elemento vazio (âncora `<a id>`), senão só
/// [block].
List<int> _blocksOf(DocumentTree tree, int block) {
  final children = <int>[];
  for (var c = tree.firstChildOf(block); c != -1; c = tree.nextSiblingOf(c)) {
    switch (tree.kindOf(c)) {
      case NodeKind.text:
        if (_nonWhitespace.hasMatch(tree.textOf(c))) return [block];
      case NodeKind.element:
        if (_isBlock(tree, c)) {
          children.add(c);
        } else if (tree.firstChildOf(c) != -1) {
          return [block];
        }
      case NodeKind.document:
        return [block];
    }
  }
  return children.isEmpty ? [block] : children;
}

// --------------------------------------------------- quem é a nota

/// Onde um link curto está no bloco dele ([linkPlaceOf]).
enum LinkPlace {
  /// Abre a linha, com texto depois: `[1] A nota`, `^ a b A nota`,
  /// `Nota 1: …`.
  opens,

  /// É tudo o que o bloco tem: o `dt` só com o número da nota, o título só
  /// com o número do capítulo.
  alone,

  /// É tudo o que a célula da tabela tem: uma chamada, ou o número de uma
  /// nota posta em tabela.
  cell,

  /// Há texto antes e depois.
  middle,

  /// Há texto antes e nada depois.
  ends,
}

/// De que lado está a nota ([noteSideOf]).
enum NoteSide {
  /// No alvo do link: o link é a chamada.
  target,

  /// No próprio link: ele é o número da nota, e o alvo, o texto.
  call,

  /// Não dá para saber.
  unknown,
}

/// Qual é a nota, quando o link e um link curto do alvo ([back]) apontam um
/// para o outro. Chamada e número da nota são iguais na marcação; o que os
/// separa é o lugar no bloco e para onde cada um aponta.
///
/// Pelo lugar (linha: o link; coluna: o de volta):
///
/// |            | opens | alone | cell | middle | ends |
/// |------------|-------|-------|------|--------|------|
/// | **opens**  | ?     | link  | link | link   | link |
/// | **alone**  | link  | ?     | ?    | link   | link |
/// | **cell**   | alvo  | ?     | ?    | link   | ?    |
/// | **middle** | alvo  | alvo  | alvo | ?      | alvo |
/// | **ends**   | alvo  | ?     | ?    | ?      | ?    |
///
/// - o número abre a nota, e a chamada vem depois do texto que anota;
/// - sozinho fora de tabela não é chamada: é o número de uma nota ou de um
///   título. Na célula é chamada, se a nota abre com o número
///   (`Nota a: …`), ou número de nota, se o outro está no meio do texto;
/// - no fim, diante de um no meio, é a volta (`A nota. [1]`). O contrário
///   não decide: uma chamada costuma fechar o parágrafo.
///
/// Pelo `id`: se só um aponta para um bloco inteiro (`<p id="n1">`), o
/// bloco é a nota. Os dois sinais contra dão dúvida, e um sozinho decide.
NoteSide noteSideOf(
  LinkPlace call,
  LinkPlace back, {
  required bool targetIsBlock,
  required bool backToBlock,
}) {
  final byPlace = switch ((call, back)) {
    (LinkPlace.opens, LinkPlace.opens) => 0,
    (LinkPlace.opens, _) ||
    (LinkPlace.alone, LinkPlace.opens || LinkPlace.ends) ||
    (LinkPlace.alone || LinkPlace.cell, LinkPlace.middle) => -1,
    (_, LinkPlace.opens) ||
    (LinkPlace.middle, LinkPlace.alone || LinkPlace.cell) ||
    (LinkPlace.middle, LinkPlace.ends) => 1,
    _ => 0,
  };
  final byId = (targetIsBlock ? 1 : 0) - (backToBlock ? 1 : 0);
  return switch (byPlace + byId) {
    > 0 => NoteSide.target,
    < 0 => NoteSide.call,
    _ => NoteSide.unknown,
  };
}

/// Quantos nós [linkPlaceOf] olha de cada lado do link; além disso, conta
/// como texto (milhares de links ou imagens seguidos num bloco).
const int _maxPlaceNodes = 60;

/// Quantas letras tem, no máximo, a palavra que pode vir antes do número de
/// uma nota (`Nota 1`, `Footnote 1`, `Anm. 1`).
const int _maxLabelLetters = 12;

/// Onde o link [a] está no bloco dele ([noteBlockOf]).
///
/// Pontuação e outros links curtos não são texto. O começo de uma linha
/// (`<br/>`) vale como o do bloco: notas separadas por ele. Uma palavra
/// curta antes do número, com espaço entre os dois, é rótulo (`Nota 1: …`) se há texto
/// depois; é regra de forma, sem lista de palavras.
LinkPlace linkPlaceOf(DocumentTree tree, int a) {
  final block = noteBlockOf(tree, a);
  final end = subtreeEnd(tree, block);

  var after = false;
  var n = subtreeEnd(tree, a);
  for (var left = _maxPlaceNodes; n < end && !after; left--) {
    if (left == 0) {
      after = true;
    } else if (_isShortLink(tree, n)) {
      n = subtreeEnd(tree, n);
    } else {
      after = tree.kindOf(n) == NodeKind.text && _hasWordIn(tree, n);
      n++;
    }
  }

  // De trás para a frente, até o começo da linha ou a segunda palavra.
  var letters = 0;
  var apart = false;
  var closed = false;
  var line = -1;
  var left = _maxPlaceNodes;
  for (n = a - 1; n > block; n--) {
    if (left-- == 0) return after ? LinkPlace.middle : LinkPlace.ends;
    if (tree.kindOf(n) == NodeKind.element) {
      if (!_isHtml(tree, n, const {'br'})) continue;
      if (line < 0) line = n;
      // Com texto depois, basta a linha; sem ele, o bloco todo.
      if (after) break;
      continue;
    }
    if (tree.kindOf(n) != NodeKind.text) continue;
    final link = _shortLinkAbove(tree, n, block);
    if (link >= 0) {
      n = link;
      continue;
    }
    if (!after) {
      if (_hasWordIn(tree, n)) return LinkPlace.ends;
      continue;
    }
    final text = tree.text;
    final start = tree.textStartOf(n);
    for (var i = tree.textEndOf(n) - 1; i >= start; i--) {
      final c = text.codeUnitAt(i);
      if (!_isWordUnit(c)) {
        if (letters == 0) {
          apart = apart || _isRegExpSpace(c);
        } else {
          closed = true;
        }
      } else if (!apart ||
          closed ||
          _isDigit(c) ||
          ++letters > _maxLabelLetters) {
        return LinkPlace.middle;
      }
    }
  }
  if (after) return LinkPlace.opens;
  const cells = {'td', 'th'};
  final parent = tree.parentOf(block);
  return _isHtml(tree, block, cells) ||
          (_isElement(tree, parent) && _isHtml(tree, parent, cells))
      ? LinkPlace.cell
      : LinkPlace.alone;
}

/// `true` se [n] é um `<a href>` de texto curto ([isNoteRefText]).
bool _isShortLink(DocumentTree tree, int n) =>
    _isElement(tree, n) &&
    _isHtml(tree, n, const {'a'}) &&
    tree.attribute(n, Namespaces.none, 'href') != null &&
    isNoteRefText(textContentOf(tree, n));

/// O link curto em volta do texto [n], abaixo de [block], ou −1.
int _shortLinkAbove(DocumentTree tree, int n, int block) {
  for (var el = tree.parentOf(n); el > block; el = tree.parentOf(el)) {
    if (_isShortLink(tree, el)) return el;
  }
  return -1;
}

/// `true` se o nó de texto [n] tem letra ou algarismo.
bool _hasWordIn(DocumentTree tree, int n) {
  final text = tree.text;
  final end = tree.textEndOf(n);
  for (var i = tree.textStartOf(n); i < end; i++) {
    if (_isWordUnit(text.codeUnitAt(i))) return true;
  }
  return false;
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// `true` se [c] é de letra ou algarismo: fora do ASCII, o que não está nas
/// faixas de pontuação e símbolo (aspas, setas, `†`, `。`).
bool _isWordUnit(int c) => c < 0x80
    ? _isDigit(c) || ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A)
    : c >= 0xC0 &&
          !(c >= 0x2000 && c <= 0x2BFF) &&
          !(c >= 0x3000 && c <= 0x303F) &&
          !(c >= 0xFE00 && c <= 0xFE0F) &&
          c != 0xFEFF &&
          !(c >= 0xFF00 && c <= 0xFF0F);

/// Os `id`s do bloco do link [a] e dos blocos em volta que começam nele, até
/// a seção (ver [NoteCallSignals.blockIds]).
List<String> _blockIdsOf(DocumentTree tree, int a) {
  final ids = <String>[];
  var el = noteBlockOf(tree, a);
  while (_isElement(tree, el) && !_isHtml(tree, el, _sectionNames)) {
    final id = tree.idOf(el);
    if (id != null) ids.add(id);
    final parent = tree.parentOf(el);
    for (var p = tree.previousSiblingOf(el); p >= 0;) {
      if (tree.kindOf(p) == NodeKind.element || _isInkText(tree, p)) return ids;
      p = tree.previousSiblingOf(p);
    }
    el = parent;
  }
  return ids;
}

// --------------------------------------------------------- classificação

/// Os sinais que decidem se uma chamada é nota (ver [classifyNote]).
final class NoteSignals {
  /// Cria os sinais.
  const NoteSignals({
    required this.semanticRef,
    required this.semanticTarget,
    required this.shortText,
    required this.superscript,
    required this.backlink,
    required this.smallTarget,
    required this.noteClass,
    required this.ambiguous,
  });

  /// A chamada tem `noteref`/`doc-noteref` ([isSemanticNoteRef]).
  final bool semanticRef;

  /// O alvo, ou um ancestral até a seção, tem marca de nota.
  final bool semanticTarget;

  /// O texto da chamada é curto ([isNoteRefText]); obrigatório na
  /// heurística.
  final bool shortText;

  /// A chamada está em sobrescrito (sinal forte).
  final bool superscript;

  /// O bloco do alvo tem um `<a>` de volta para o `id` da chamada (sinal
  /// forte).
  final bool backlink;

  /// O bloco do alvo é pequeno, não é título, não é o início do capítulo,
  /// nem alvo da navegação, nem o texto da chamada (o link é o número da
  /// nota: [NoteSide.call]); obrigatório na heurística.
  final bool smallTarget;

  /// `class` com `note` (inclui `footnote`/`endnote`) na chamada ou no
  /// alvo. Sinal fraco, registrado mas sem peso na decisão até a
  /// calibração no corpus.
  final bool noteClass;

  /// A chamada sem marca e o número do alvo apontam um para o outro, e
  /// [noteSideOf] não sabe qual é a nota. Não pesa na decisão; a fala não
  /// pula o alvo.
  final bool ambiguous;

  /// A decisão: semântica se há marca; heurística se o texto é curto, o
  /// alvo é pequeno e há ao menos um sinal forte; senão `null`.
  NoteDetection? get detection {
    if (semanticRef || semanticTarget) return NoteDetection.semantic;
    if (shortText && smallTarget && (superscript || backlink)) {
      return NoteDetection.heuristic;
    }
    return null;
  }
}

/// Os sinais do lado da chamada, que não dependem do alvo: servem para
/// classificar a chamada de outro arquivo sem o documento dela (ver
/// [targetSignals]).
final class NoteCallSignals {
  NoteCallSignals._(
    DocumentTree tree,
    this._element, {
    required this.path,
    required List<String> callIds,
    required this.semanticRef,
    required this.shortText,
    required this.superscript,
  }) : _tree = tree,
       callIds = List.unmodifiable(callIds);

  /// A árvore da chamada, até [detach].
  DocumentTree? _tree;
  final int _element;

  /// Caminho no zip do documento da chamada.
  final String path;

  /// Os `id`s da chamada ([callIdsOf]).
  final List<String> callIds;

  /// A chamada tem `noteref`/`doc-noteref` ([isSemanticNoteRef]).
  final bool semanticRef;

  /// O texto da chamada é curto ([isNoteRefText]).
  final bool shortText;

  /// A chamada está em sobrescrito ([NoteSignals.superscript]).
  final bool superscript;

  /// Onde o link está no bloco dele ([linkPlaceOf]). Calculado no primeiro
  /// uso: a maioria dos links não tem volta do alvo.
  late final LinkPlace place = linkPlaceOf(_tree!, _element);

  /// Os `id`s do bloco do link e dos blocos que ele abre (`<p id="n1">`,
  /// `<li id="n1"><p>`): um link do alvo para eles aponta para o texto em
  /// volta, não para este link, e só serve a [noteSideOf].
  late final List<String> blockIds = _blockIdsOf(_tree!, _element);

  /// `true` se [noteSideOf] pesa: sem marca e com texto de chamada.
  bool get _mayBeNumber => shortText && !semanticRef;

  /// Calcula o que falta e solta a árvore, para guardar os sinais depois do
  /// capítulo.
  void detach() {
    if (_tree == null) return;
    // `blockIds` primeiro: é calculado mesmo com algum id na chamada.
    if (_mayBeNumber && (blockIds.isNotEmpty || callIds.isNotEmpty)) place;
    _tree = null;
  }
}

/// Os sinais da chamada [callElement] (em [callTree], do documento
/// [path]); [superscript] vem do estilo calculado. [maxRefChars] existe
/// para a calibração.
NoteCallSignals callSignals(
  DocumentTree callTree,
  int callElement, {
  required String path,
  required bool superscript,
  int maxRefChars = kNoteMaxRefChars,
}) => NoteCallSignals._(
  callTree,
  callElement,
  path: path,
  callIds: callIdsOf(callTree, callElement),
  semanticRef: isSemanticNoteRef(callTree, callElement),
  shortText: isNoteRefText(
    textContentOf(callTree, callElement),
    maxChars: maxRefChars,
  ),
  superscript: superscript,
);

/// Os sinais de nota da chamada [call] para o alvo [targetElement] (em
/// [targetTree]).
///
/// [targetIsNavTarget] diz se o alvo está na navegação do livro;
/// [sameDocument], se chamada e alvo estão no mesmo arquivo. Entre
/// arquivos, o link de volta precisa de caminho no `href`
/// (`cap1.xhtml#r1`), sem resolvê-lo. O tamanho do bloco do alvo é
/// contado só até passar de [maxTargetChars] (existe para a calibração).
/// [NoteSignals.noteClass] aqui só olha o alvo; [noteSignals] junta a
/// chamada.
NoteSignals targetSignals(
  NoteCallSignals call,
  DocumentTree targetTree,
  int targetElement, {
  required bool targetIsNavTarget,
  required bool sameDocument,
  int maxTargetChars = kNoteMaxTargetChars,
}) {
  final block = noteBlockOf(targetTree, targetElement);
  final blockEnd = subtreeEnd(targetTree, block);
  final fits = _collapsedLengthAtMost(
    targetTree,
    block,
    blockEnd,
    maxTargetChars,
  );
  var smallTarget =
      fits &&
      !targetIsNavTarget &&
      !_isHtml(targetTree, block, _headingNames) &&
      !_startsChapter(targetTree, block, blockEnd);

  // O link do bloco do alvo para um dos [ids], ou −1. Um alvo grande não é
  // nota: não procura (um parágrafo com todas as notas do livro custaria o
  // quadrado delas).
  int linkTo(List<String> ids) {
    if (!fits || ids.isEmpty) return -1;
    final as = targetTree.elementsNamed(Namespaces.xhtml, 'a');
    for (var i = _lowerBound(as, block); i < as.length; i++) {
      final a = as[i];
      if (a >= blockEnd) break;
      final href = targetTree.attribute(a, Namespaces.none, 'href');
      if (href == null || (!sameDocument && href.indexOf('#') <= 0)) continue;
      final fragment = _fragmentOf(href);
      if (fragment != null && ids.contains(fragment)) return a;
    }
    return -1;
  }

  var back = linkTo(call.callIds);
  final backlink = back >= 0;
  // Só para saber qual dos dois é a nota, vale o link para o bloco.
  if (!backlink && smallTarget && call._mayBeNumber) {
    back = linkTo(call.blockIds);
  }

  var ambiguous = false;
  if (back >= 0 &&
      call._mayBeNumber &&
      !isBacklinkSubtree(targetTree, back) &&
      isNoteRefText(textContentOf(targetTree, back))) {
    final side = noteSideOf(
      call.place,
      linkPlaceOf(targetTree, back),
      targetIsBlock: block == targetElement,
      backToBlock: !backlink,
    );
    if (side == NoteSide.call) smallTarget = false;
    ambiguous = backlink && side == NoteSide.unknown;
  }

  return NoteSignals(
    semanticRef: call.semanticRef,
    semanticTarget: semanticNoteAncestor(targetTree, targetElement) >= 0,
    shortText: call.shortText,
    superscript: call.superscript,
    backlink: backlink,
    smallTarget: smallTarget,
    noteClass:
        _hasNoteClass(targetTree, targetElement) ||
        _hasNoteClass(targetTree, block),
    ambiguous: ambiguous,
  );
}

bool _hasNoteClass(DocumentTree tree, int el) => tree
    .classesOf(el)
    .any((c) => tree.tokens.tokenOf(c).toLowerCase().contains('note'));

/// O primeiro índice de [sorted] com valor `>=` [value].
int _lowerBound(List<int> sorted, int value) {
  var lo = 0;
  var hi = sorted.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] < value) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// `true` se o primeiro texto do capítulo ([_firstBodyText]) está no
/// bloco `[block, blockEnd)`.
bool _startsChapter(DocumentTree tree, int block, int blockEnd) {
  final firstText = _firstBodyText(tree);
  return firstText > block && firstText < blockEnd;
}

/// `true` se o texto de `[block, blockEnd)`, com espaços colapsados e
/// aparado (`replaceAll(\s+, ' ').trim()`), tem no máximo [max]
/// caracteres. Para de contar ao passar de [max], sem montar o texto.
bool _collapsedLengthAtMost(
  DocumentTree tree,
  int block,
  int blockEnd,
  int max,
) {
  var count = 0;
  // Caracteres que só contam se vier texto depois (o `trim` tira os das
  // bordas): um por sequência de espaços e um por U+0085, que o `trim`
  // tira mas `\s` não colapsa.
  var pending = 0;
  var inSpace = false;
  var seen = false;
  for (var n = block + 1; n < blockEnd; n++) {
    if (tree.kindOf(n) != NodeKind.text) continue;
    final text = tree.textOf(n);
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (_isRegExpSpace(c)) {
        if (!inSpace) {
          pending++;
          inSpace = true;
        }
      } else if (c == 0x85) {
        pending++;
        inSpace = false;
      } else {
        if (seen) count += pending;
        count++;
        pending = 0;
        inSpace = false;
        seen = true;
        if (count > max) return false;
      }
    }
  }
  return true;
}

/// `true` se [c] casa com `\s` (os espaços do JavaScript).
bool _isRegExpSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    (c >= 0xA0 &&
        (c == 0xA0 ||
            c == 0x1680 ||
            (c >= 0x2000 && c <= 0x200A) ||
            c == 0x2028 ||
            c == 0x2029 ||
            c == 0x202F ||
            c == 0x205F ||
            c == 0x3000 ||
            c == 0xFEFF));

/// Calcula os sinais de nota da chamada [callElement] (em [callTree]) para
/// o alvo [targetElement] (em [targetTree]): [targetSignals] sobre
/// [callSignals], com [NoteSignals.noteClass] também da chamada.
///
/// [callSuperscript] vem do estilo calculado (`<sup>` ancestral ou
/// `vertical-align: super`); [targetIsNavTarget] diz se o alvo está na
/// navegação do livro; [sameDocument], se chamada e alvo estão no mesmo
/// arquivo. [maxRefChars] e [maxTargetChars] existem para a calibração.
NoteSignals noteSignals({
  required DocumentTree callTree,
  required int callElement,
  required bool callSuperscript,
  required DocumentTree targetTree,
  required int targetElement,
  required bool targetIsNavTarget,
  required bool sameDocument,
  int maxRefChars = kNoteMaxRefChars,
  int maxTargetChars = kNoteMaxTargetChars,
}) {
  final target = targetSignals(
    callSignals(
      callTree,
      callElement,
      path: '',
      superscript: callSuperscript,
      maxRefChars: maxRefChars,
    ),
    targetTree,
    targetElement,
    targetIsNavTarget: targetIsNavTarget,
    sameDocument: sameDocument,
    maxTargetChars: maxTargetChars,
  );
  if (target.noteClass || !_hasNoteClass(callTree, callElement)) {
    return target;
  }
  return NoteSignals(
    semanticRef: target.semanticRef,
    semanticTarget: target.semanticTarget,
    shortText: target.shortText,
    superscript: target.superscript,
    backlink: target.backlink,
    smallTarget: target.smallTarget,
    noteClass: true,
    ambiguous: target.ambiguous,
  );
}

/// Classifica a chamada [callElement] → alvo [targetElement]: semântica
/// pela marcação, heurística pelos sinais ([NoteSignals.detection]) ou
/// `null` (link interno comum). Parâmetros como em [noteSignals].
NoteDetection? classifyNote({
  required DocumentTree callTree,
  required int callElement,
  required bool callSuperscript,
  required DocumentTree targetTree,
  required int targetElement,
  required bool targetIsNavTarget,
  required bool sameDocument,
}) => targetSignals(
  callSignals(callTree, callElement, path: '', superscript: callSuperscript),
  targetTree,
  targetElement,
  targetIsNavTarget: targetIsNavTarget,
  sameDocument: sameDocument,
).detection;
