/// Leitura do `ComputedStyle` pelo layout: comprimentos resolvidos e o hash
/// das propriedades que afetam o layout (spec §8.6, cache por capítulo).
library;

import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/selector.dart'
    show PseudoElement;
import 'package:galley/src/features/style/domain/styled_document.dart';

/// Resolve o comprimento calculado [v] em px: `px + %·[percentBase] +
/// vw·[viewportWidth] + vh·[viewportHeight]`.
///
/// `auto`, palavras-chave e valores que não são comprimento dão
/// `double.nan` (o chamador trata como `auto`). Um termo cuja base não é
/// finita (por exemplo `%` de uma altura indefinida) também dá NaN. O
/// resultado é finito ou NaN, nunca infinito.
double resolveLength(
  CssValue v, {
  required double percentBase,
  required double viewportWidth,
  required double viewportHeight,
}) {
  if (v is! CssLength) return double.nan;
  var result = v.px;
  if (v.percent != 0) {
    if (!percentBase.isFinite) return double.nan;
    result += v.percent / 100 * percentBase;
  }
  if (v.vw != 0) {
    if (!viewportWidth.isFinite) return double.nan;
    result += v.vw / 100 * viewportWidth;
  }
  if (v.vh != 0) {
    if (!viewportHeight.isFinite) return double.nan;
    result += v.vh / 100 * viewportHeight;
  }
  return result.isFinite ? result : double.nan;
}

/// Propriedades que afetam o layout: todas as `PropertyId` exceto as que só
/// mudam a pintura (cores, fundo, opacidade e visibilidade). Do fundo, o
/// layout lê só se ele existe, e o [layoutStyleHash] o põe à parte. Trocar só
/// o tema não muda o [layoutStyleHash].
const List<int> kLayoutProperties = [
  PropertyId.fontFamily,
  PropertyId.fontSize,
  PropertyId.fontStyle,
  PropertyId.fontWeight,
  PropertyId.fontVariant,
  PropertyId.fontVariantNumeric,
  PropertyId.lineHeight,
  PropertyId.textAlign,
  PropertyId.textIndent,
  PropertyId.textTransform,
  PropertyId.textDecorationLine,
  PropertyId.textDecorationStyle,
  PropertyId.letterSpacing,
  PropertyId.wordSpacing,
  PropertyId.whiteSpace,
  PropertyId.hyphens,
  PropertyId.verticalAlign,
  PropertyId.direction,
  PropertyId.unicodeBidi,
  PropertyId.writingMode,
  PropertyId.textCombineUpright,
  PropertyId.hangingPunctuation,
  PropertyId.overflowWrap,
  PropertyId.textEmphasisStyle,
  PropertyId.textWrap,
  PropertyId.display,
  PropertyId.marginTop,
  PropertyId.marginRight,
  PropertyId.marginBottom,
  PropertyId.marginLeft,
  PropertyId.paddingTop,
  PropertyId.paddingRight,
  PropertyId.paddingBottom,
  PropertyId.paddingLeft,
  PropertyId.borderTopWidth,
  PropertyId.borderTopStyle,
  PropertyId.borderRightWidth,
  PropertyId.borderRightStyle,
  PropertyId.borderBottomWidth,
  PropertyId.borderBottomStyle,
  PropertyId.borderLeftWidth,
  PropertyId.borderLeftStyle,
  PropertyId.borderTopLeftRadius,
  PropertyId.borderTopRightRadius,
  PropertyId.borderBottomRightRadius,
  PropertyId.borderBottomLeftRadius,
  PropertyId.width,
  PropertyId.height,
  PropertyId.minWidth,
  PropertyId.minHeight,
  PropertyId.maxWidth,
  PropertyId.maxHeight,
  PropertyId.boxSizing,
  PropertyId.objectFit,
  PropertyId.float,
  PropertyId.clear,
  PropertyId.position,
  PropertyId.top,
  PropertyId.right,
  PropertyId.bottom,
  PropertyId.left,
  PropertyId.zIndex,
  PropertyId.overflow,
  PropertyId.flexDirection,
  PropertyId.justifyContent,
  PropertyId.alignItems,
  PropertyId.listStyleType,
  PropertyId.listStylePosition,
  PropertyId.listStyleImage,
  PropertyId.borderCollapse,
  PropertyId.borderSpacing,
  PropertyId.captionSide,
  PropertyId.tableLayout,
  PropertyId.emptyCells,
  PropertyId.breakBefore,
  PropertyId.breakAfter,
  PropertyId.breakInside,
  PropertyId.orphans,
  PropertyId.widows,
  PropertyId.content,
  PropertyId.quotes,
  PropertyId.counterIncrement,
  PropertyId.counterReset,
];

/// Hash do que, no estilo de [s], afeta o layout: hash estável ([StableHasher])
/// sobre o dos valores de [kLayoutProperties] do estilo de cada nó, na ordem
/// de `elementStyles`, seguido dos pseudo-elementos (estilo e texto
/// gerado) de cada elemento, e de o livro dar ou não fundo a cada estilo
/// (`StyledDocument.hasBackground`: uma caixa pintada quebra de outro jeito;
/// a cor do fundo não entra).
///
/// Igual entre estilos que só diferem na pintura (o tema), mesmo quando o
/// tema junta ou separa estilos distintos (o hash é por valor, não pelo
/// índice). Determinístico entre isolates e execuções.
int layoutStyleHash(StyledDocument s) {
  final styles = s.styles;
  final perStyle = List<int>.filled(styles.length, 0);
  for (var i = 0; i < styles.length; i++) {
    final hash = styles[i].hashWithout(_paintProperties);
    perStyle[i] = s.hasBackground(i) ? hash ^ _backgroundMark : hash;
  }
  final h = StableHasher();
  final elementStyles = s.elementStyles;
  for (var n = 0; n < elementStyles.length; n++) {
    final index = elementStyles[n];
    if (index < 0) {
      h.addByte(0);
      continue;
    }
    h
      ..addByte(1)
      ..addInt32(perStyle[index]);
    for (final kind in PseudoElement.values) {
      final pseudo = s.pseudoStyleOf(n, kind);
      if (pseudo == null) continue;
      h
        ..addByte(2 + kind.index)
        ..addInt32(perStyle[pseudo]);
      final text = s.generatedTextOf(n, kind);
      if (text != null) h.addString(text);
    }
  }
  return h.value;
}

/// Marca, no hash de um estilo, que o livro lhe dá fundo.
const int _backgroundMark = 0x5BD1E995;

/// As que só mudam a pintura: todas fora de [kLayoutProperties].
final List<int> _paintProperties = List.unmodifiable([
  for (var p = 0; p < kPropertyCount; p++)
    if (!kLayoutProperties.contains(p)) p,
]);
