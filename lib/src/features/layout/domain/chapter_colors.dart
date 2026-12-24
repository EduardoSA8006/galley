/// Paleta do capítulo (SP6, N1/N2): o layout não carrega cor — cada item de
/// pintura aponta o estilo computado que a dá (`styleRef`, índice em
/// `StyledDocument.styles`) — e a [ChapterColors] diz a cor de cada estilo.
///
/// Trocar só a cor (tema) não repagina: o capítulo restilizado tem outro
/// `StyledDocument`, cujos índices podem não bater com os do layout (o
/// `StyleInterner` funde estilos que o tema deixa iguais). [ChapterColors.remap]
/// dá as cores do estilo novo **no espaço de índices do layout**, por um
/// representante de cada estilo ([StyleRepresentatives]: o mesmo nó ou
/// pseudo-elemento nos dois documentos).
library;

import 'dart:typed_data';

import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/selector.dart'
    show PseudoElement;
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:meta/meta.dart';

/// Cor de texto e de borda sem estilo (o pintor usa a do tema).
const int _black = 0xFF000000;

/// Cores por índice de estilo, em arranjos tipados (transferível entre
/// isolates): `color`, `text-decoration-color`, `background-color` e as
/// quatro bordas, com `currentcolor` resolvida pela `color` do estilo.
///
/// Um `styleRef` −1 ou fora da tabela dá preto (texto, decoração, borda) e
/// fundo nenhum: o pintor usa o tema.
final class ChapterColors {
  ChapterColors._(
    this._text,
    this._decoration,
    this._background,
    this._borders,
    this.pageBackground,
  );

  /// Paleta sem estilo nenhum e sem fundo de página: todo `styleRef` cai
  /// nas cores do tema (página vazia, ou a paleta que não pôde ser lida —
  /// SP6, Task 17).
  factory ChapterColors.empty() => _Table(0).build(null);

  /// As cores do próprio [s]; [tree] é a árvore do documento de [s] (o
  /// [pageBackground] vê o fundo do `html` e, sem ele, o do `body`,
  /// propagado como no layout).
  factory ChapterColors.of(StyledDocument s, {required DocumentTree tree}) {
    final n = s.styles.length;
    final table = _Table(n);
    for (var i = 0; i < n; i++) {
      table.set(i, s.styles[i]);
    }
    final (html, body) = _pageElements(tree);
    return table.build(_pageBackground(s, html, body));
  }

  /// As cores de [current] (o mesmo capítulo restilizado) no espaço de
  /// índices de [layoutStyles] (os estilos com que as páginas foram
  /// postas): para cada estilo de [layoutStyles], a cor do estilo do seu
  /// representante em [current].
  factory ChapterColors.remap(
    StyledDocument layoutStyles,
    StyledDocument current, {
    required DocumentTree tree,
  }) => ChapterColors.remapFrom(
    StyleRepresentatives.of(layoutStyles, tree: tree),
    current,
  );

  /// Como [ChapterColors.remap], com os representantes já calculados
  /// (guardados por época pelo worker, sem reter o `StyledDocument`).
  factory ChapterColors.remapFrom(
    StyleRepresentatives reps,
    StyledDocument current,
  ) {
    final n = reps.length;
    final table = _Table(n);
    final es = current.elementStyles;
    final styles = current.styles;
    for (var i = 0; i < n; i++) {
      final node = reps._nodes[i];
      if (node < 0 || node >= es.length) continue;
      final kind = reps._pseudo[i];
      final index = kind < 0
          ? es[node]
          : current.pseudoStyleOf(node, PseudoElement.values[kind]) ?? -1;
      if (index < 0 || index >= styles.length) continue;
      table.set(i, styles[index]);
    }
    return table.build(_pageBackground(current, reps.htmlNode, reps.bodyNode));
  }

  /// Esta paleta com o fundo da página trocado pelo que há atrás do elemento
  /// [node] no livro: o do app ([fallback]), o da página e os fundos dos
  /// ancestrais, um sobre o outro, como o layout os pinta. [layoutStyles] é o estilo em
  /// cujos índices está a paleta, e [tree], a árvore dele.
  ChapterColors behind(
    int node, {
    required StyledDocument layoutStyles,
    required DocumentTree tree,
    required int fallback,
  }) {
    final (html, body) = _pageElements(tree);
    int? of(int n) => n >= 0 && n < layoutStyles.elementStyles.length
        ? background(layoutStyles.elementStyles[n])
        : null;
    final layers = <int>[];
    for (var n = tree.parentOf(node); n > 0; n = tree.parentOf(n)) {
      // O do `html` é o da página; sem ele, o do `body` também.
      if (n == html || n == body && of(html) == null) continue;
      final argb = of(n);
      if (argb == null) continue;
      final style = layoutStyles.styles[layoutStyles.elementStyles[n]];
      if (_paintsBox(style[PropertyId.display])) layers.add(argb);
    }
    // Opaca: é pintada na vista toda e de novo em cada faixa.
    var color = _over(pageBackground ?? fallback, fallback);
    for (final argb in layers.reversed) {
      color = _over(argb, color);
    }
    return ChapterColors._(_text, _decoration, _background, _borders, color);
  }

  final Uint32List _text;
  final Uint32List _decoration;

  /// 0 = sem fundo (alfa 0).
  final Uint32List _background;

  /// 4 por estilo: topo, direita, baixo, esquerda.
  final Uint32List _borders;

  /// Fundo da página: o imposto pelo tema (`StyledDocument.pageBackground`)
  /// ou, sem ele, o do `html` e depois o do `body`; `null` = o pintor usa
  /// o do tema.
  final int? pageBackground;

  /// Quantidade de estilos na tabela.
  int get length => _text.length;

  bool _has(int styleRef) => styleRef >= 0 && styleRef < _text.length;

  /// `color` do estilo [styleRef] (ARGB).
  int textColor(int styleRef) => _has(styleRef) ? _text[styleRef] : _black;

  /// `text-decoration-color` do estilo [styleRef] (`currentcolor`
  /// resolvida).
  int decorationColor(int styleRef) =>
      _has(styleRef) ? _decoration[styleRef] : _black;

  /// `background-color` do estilo [styleRef], ou `null` (alfa 0).
  int? background(int styleRef) {
    if (!_has(styleRef)) return null;
    final v = _background[styleRef];
    return v == 0 ? null : v;
  }

  /// Cor da borda [side] (0 topo, 1 direita, 2 baixo, 3 esquerda) do
  /// estilo [styleRef] (`currentcolor` resolvida).
  int borderColor(int styleRef, int side) =>
      _has(styleRef) && side >= 0 && side < 4
      ? _borders[styleRef * 4 + side]
      : _black;

  @override
  bool operator ==(Object other) =>
      other is ChapterColors &&
      other.pageBackground == pageBackground &&
      _same(other._text, _text) &&
      _same(other._decoration, _decoration) &&
      _same(other._background, _background) &&
      _same(other._borders, _borders);

  @override
  int get hashCode => Object.hash(
    pageBackground,
    Object.hashAll(_text),
    Object.hashAll(_background),
  );

  static bool _same(Uint32List a, Uint32List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Representante de cada estilo de um `StyledDocument`: o primeiro elemento
/// em pré-ordem com aquele estilo ou, se nenhum, o primeiro (elemento,
/// pseudo-elemento) das tabelas de pseudo-elementos (em ordem de documento
/// e de `PseudoElement`). Arranjos tipados: transferível entre isolates.
///
/// É o que [ChapterColors.remap] usa; o worker guarda isto por época (Task
/// 13) para refazer a paleta quando só a cor muda.
@internal
final class StyleRepresentatives {
  StyleRepresentatives._(
    this._nodes,
    this._pseudo,
    this.htmlNode,
    this.bodyNode,
  );

  /// Os representantes dos estilos de [s]; de [tree] (a árvore do
  /// documento de [s]) guarda também o `html` e o `body` (o fundo da página
  /// de [ChapterColors.remapFrom]).
  factory StyleRepresentatives.of(
    StyledDocument s, {
    required DocumentTree tree,
  }) {
    final n = s.styles.length;
    final nodes = Int32List(n)..fillRange(0, n, -1);
    final pseudo = Int8List(n)..fillRange(0, n, -1);
    final es = s.elementStyles;
    var found = 0;
    for (var node = 0; node < es.length && found < n; node++) {
      final i = es[node];
      if (i < 0 || i >= n || nodes[i] >= 0) continue;
      nodes[i] = node;
      found++;
    }
    if (found < n) {
      const kinds = PseudoElement.values;
      for (var node = 0; node < es.length && found < n; node++) {
        if (es[node] < 0) continue;
        for (var k = 0; k < kinds.length; k++) {
          final i = s.pseudoStyleOf(node, kinds[k]);
          if (i == null || i < 0 || i >= n || nodes[i] >= 0) continue;
          nodes[i] = node;
          pseudo[i] = k;
          found++;
        }
      }
    }
    final (html, body) = _pageElements(tree);
    return StyleRepresentatives._(nodes, pseudo, html, body);
  }

  /// Nó do representante de cada estilo (−1 = nenhum).
  final Int32List _nodes;

  /// `PseudoElement.index` do representante (−1 = o próprio elemento).
  final Int8List _pseudo;

  /// O `html` (−1 se o documento não tem elemento).
  final int htmlNode;

  /// O `body` (−1 sem `body`).
  final int bodyNode;

  /// Quantidade de estilos.
  int get length => _nodes.length;

  /// Nó do representante do estilo [style] (−1 = nenhum).
  int nodeOf(int style) => _nodes[style];

  /// Pseudo-elemento do representante do estilo [style], ou `null` (o
  /// próprio elemento).
  PseudoElement? pseudoOf(int style) {
    final k = _pseudo[style];
    return k < 0 ? null : PseudoElement.values[k];
  }
}

/// Monta as tabelas de cor de [count] estilos.
final class _Table {
  _Table(int count)
    : text = Uint32List(count)..fillRange(0, count, _black),
      decoration = Uint32List(count)..fillRange(0, count, _black),
      background = Uint32List(count),
      borders = Uint32List(count * 4)..fillRange(0, count * 4, _black);

  final Uint32List text;
  final Uint32List decoration;
  final Uint32List background;
  final Uint32List borders;

  void set(int i, ComputedStyle s) {
    final color = _argb(s[PropertyId.color]) ?? _black;
    text[i] = color;
    decoration[i] = _argb(s[PropertyId.textDecorationColor]) ?? color;
    background[i] = _visible(s[PropertyId.backgroundColor]) ?? 0;
    for (var side = 0; side < 4; side++) {
      borders[i * 4 + side] = borderArgb(s[_borderColors[side]]) ?? color;
    }
  }

  ChapterColors build(int? pageBackground) =>
      ChapterColors._(text, decoration, background, borders, pageBackground);
}

const List<int> _borderColors = [
  PropertyId.borderTopColor,
  PropertyId.borderRightColor,
  PropertyId.borderBottomColor,
  PropertyId.borderLeftColor,
];

/// ARGB de uma cor de borda; `null` para `currentcolor` e o resto.
int? borderArgb(CssValue v) =>
    v is CssKeyword && v.id == CssKeywords.attributeBorder
    ? kAttributeBorderColor
    : _argb(v);

/// ARGB de uma cor; `null` para `currentcolor` e o resto.
int? _argb(CssValue v) => v is CssColor ? v.argb : null;

/// ARGB de uma cor com alfa > 0 (o fundo que o layout pinta), ou `null`.
int? _visible(CssValue v) =>
    v is CssColor && (v.argb >>> 24) != 0 ? v.argb : null;

/// Um elemento com este `display` tem caixa própria, em que o layout pinta o
/// fundo atrás de uma tabela de dentro dele.
bool _paintsBox(CssValue display) =>
    display is! CssKeyword ||
    !const {
      CssKeywords.inline,
      CssKeywords.contents,
      CssKeywords.ruby,
      CssKeywords.tableRowGroup,
      CssKeywords.tableHeaderGroup,
      CssKeywords.tableFooterGroup,
    }.contains(display.id);

/// A cor [top] pintada sobre [bottom] (ARGB, alfa não multiplicado).
int _over(int top, int bottom) {
  final a = top >>> 24;
  if (a == 0xFF) return top;
  final under = (bottom >>> 24) * (0xFF - a) ~/ 0xFF;
  final alpha = a + under;
  if (alpha == 0) return 0;
  int channel(int shift) =>
      (((top >> shift) & 0xFF) * a + ((bottom >> shift) & 0xFF) * under) ~/
      alpha;
  return alpha << 24 | channel(16) << 16 | channel(8) << 8 | channel(0);
}

/// O elemento raiz e o `body` filho dele (−1 se faltar), como o construtor
/// de caixas os acha.
(int, int) _pageElements(DocumentTree tree) {
  var html = -1;
  for (var c = tree.firstChildOf(0); c != -1; c = tree.nextSiblingOf(c)) {
    if (tree.kindOf(c) == NodeKind.element) {
      html = c;
      break;
    }
  }
  if (html < 0) return (-1, -1);
  for (var c = tree.firstChildOf(html); c != -1; c = tree.nextSiblingOf(c)) {
    if (tree.kindOf(c) == NodeKind.element &&
        tree.namespaceOf(c) == Namespaces.xhtml &&
        tree.localNameOf(c) == 'body') {
      return (html, c);
    }
  }
  return (html, -1);
}

/// Fundo da página de [s]: o do tema; sem ele, o do [html] e depois o do
/// [body] (−1 = desconhecido).
int? _pageBackground(StyledDocument s, int html, int body) {
  final themed = s.pageBackground;
  if (themed != null) return themed;
  int? of(int node) {
    if (node < 0 || node >= s.elementStyles.length) return null;
    final i = s.elementStyles[node];
    if (i < 0 || i >= s.styles.length) return null;
    return _visible(s.styles[i][PropertyId.backgroundColor]);
  }

  return of(html) ?? of(body);
}
