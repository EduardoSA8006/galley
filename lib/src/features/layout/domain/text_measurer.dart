/// Contrato do medidor de texto: o algoritmo de layout só fala com
/// [TextMeasurer]; as implementações (real, sobre `dart:ui`, e falsa,
/// determinística) são injetadas de fora.
library;

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/style/domain/computed_style.dart'
    show StableHasher;

/// Estilo de um trecho de texto, já resolvido para medir.
final class TextStyleSpec {
  /// Estilo com [fontFamilies] em ordem de preferência e [fontSize] em px.
  ///
  /// [lineHeight] é um fator sobre [fontSize] (`null` = `normal`);
  /// [decorationLines] e [decorationStyle] são máscaras/códigos opacos da
  /// pintura; [styleRef] é o estilo computado que dá a cor (sem cor no
  /// trecho — N2).
  const TextStyleSpec({
    required this.fontFamilies,
    required this.fontSize,
    this.fontWeight = 400,
    this.italic = false,
    this.letterSpacing = 0,
    this.wordSpacing = 0,
    this.lineHeight,
    this.decorationLines = 0,
    this.decorationStyle = 0,
    this.styleRef = -1,
    this.fontFeatures = const [],
    this.locale,
  });

  /// Famílias em ordem de preferência.
  final List<String> fontFamilies;

  /// Tamanho da fonte em px.
  final double fontSize;

  /// Peso (100–900).
  final int fontWeight;

  /// Itálico.
  final bool italic;

  /// Espaço extra depois de cada caractere, em px.
  final double letterSpacing;

  /// Espaço extra em cada espaço (U+0020), em px.
  final double wordSpacing;

  /// Altura da linha como fator de [fontSize]; `null` = `normal`.
  ///
  /// O entrelinhamento (`lh − altura da fonte`) é distribuído **por igual**
  /// acima e abaixo do texto, como no CSS; o medidor real usa
  /// `TextHeightBehavior(leadingDistribution: TextLeadingDistribution.even)`.
  final double? lineHeight;

  /// Linhas de decoração (máscara opaca; só pintura).
  final int decorationLines;

  /// Estilo da decoração (código opaco; só pintura).
  final int decorationStyle;

  /// Índice em `StyledDocument.styles` do estilo **computado** que dá a cor
  /// do texto e da decoração (o do elemento, o do pseudo-elemento ou o do
  /// marcador); −1 = sem estilo (cor padrão do tema). Só pintura: fora de
  /// [layoutHash], mas em `==` (trechos de estilos diferentes não se
  /// fundem).
  final int styleRef;

  /// Recursos OpenType (`liga`, `smcp`...), na ordem declarada.
  final List<String> fontFeatures;

  /// Idioma (BCP 47) para a escolha de glifos e de quebras.
  final String? locale;

  /// Hash estável (via [StableHasher]) só do que muda a medição:
  /// exclui [styleRef], [decorationLines] e [decorationStyle], de modo que
  /// trocar o tema não invalida linhas já medidas.
  int get layoutHash => (StableHasher().._addLayout(this)).value;

  @override
  bool operator ==(Object other) =>
      other is TextStyleSpec &&
      other.fontSize == fontSize &&
      other.fontWeight == fontWeight &&
      other.italic == italic &&
      other.letterSpacing == letterSpacing &&
      other.wordSpacing == wordSpacing &&
      other.lineHeight == lineHeight &&
      other.decorationLines == decorationLines &&
      other.decorationStyle == decorationStyle &&
      other.styleRef == styleRef &&
      other.locale == locale &&
      _sameStrings(other.fontFamilies, fontFamilies) &&
      _sameStrings(other.fontFeatures, fontFeatures);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(fontFamilies),
    fontSize,
    fontWeight,
    italic,
    letterSpacing,
    wordSpacing,
    lineHeight,
    decorationLines,
    decorationStyle,
    styleRef,
    Object.hashAll(fontFeatures),
    locale,
  );
}

/// Caractere que leva o espaço lateral de um elemento em linha (`padding` e
/// `margin`): U+2060, sem glifo, com o espaço no `letterSpacing` do trecho.
/// Não abre quebra de linha de nenhum lado nem parte a palavra, o que um
/// U+FFFC faria no motor. Inserido pelo layout: o `SourceMap` o ignora e ele
/// não entra em texto exposto. Ao lado de texto da direita para a esquerda o
/// espaço é um placeholder ([PlaceholderKind.spaceStart]).
const int kInlineSpace = 0x2060;

/// Vem antes do [kInlineSpace] no começo de um elemento (U+2061, sem largura):
/// deixa a linha quebrar antes do elemento como se ele começasse por uma
/// letra (o U+2060 a proibiria depois de um espaço). Também evita que o
/// [kInlineSpace] abra a linha: ali o motor soma metade do `letterSpacing` a
/// mais (medido no Flutter 3.47.5).
const int kInlineSpaceStart = 0x2061;

/// Tipo de caixa reservada por um placeholder (U+FFFC) no texto.
enum PlaceholderKind {
  /// Recuo da primeira linha (`text-indent`).
  indent,

  /// Imagem em linha.
  image,

  /// Bloco em linha (`inline-block`).
  inlineBlock,

  /// Ruby (texto base com anotação acima).
  ruby,

  /// Trecho deslocado por `vertical-align`.
  verticalAlign,

  /// Espaço no começo de um elemento em linha ao lado de texto da direita
  /// para a esquerda: ali o motor ignora o `letterSpacing` (escrita cursiva)
  /// e o [kInlineSpace] iria para o lado errado. Não pinta nada.
  spaceStart,

  /// O mesmo espaço, no fim do elemento.
  spaceEnd,
}

/// Caixa reservada no texto por um U+FFFC. Cada U+FFFC do texto consome o
/// próximo placeholder da lista, em ordem.
final class PlaceholderSpec {
  /// Caixa [width] × [height] com a linha de base a [baselineOffset] do
  /// topo; [ref] identifica a origem para quem montou o parágrafo.
  const PlaceholderSpec({
    required this.width,
    required this.height,
    required this.baselineOffset,
    required this.kind,
    this.ref = -1,
  });

  /// Largura em px.
  final double width;

  /// Altura em px.
  final double height;

  /// Distância do topo da caixa até a linha de base, em px.
  final double baselineOffset;

  /// O que a caixa representa.
  final PlaceholderKind kind;

  /// Referência opaca de quem montou o parágrafo (`-1` = nenhuma).
  final int ref;

  @override
  bool operator ==(Object other) =>
      other is PlaceholderSpec &&
      other.width == width &&
      other.height == height &&
      other.baselineOffset == baselineOffset &&
      other.kind == kind &&
      other.ref == ref;

  @override
  int get hashCode => Object.hash(width, height, baselineOffset, kind, ref);
}

/// Trecho `[start, end)` do texto (em unidades UTF-16) com um estilo.
final class TextRunSpec {
  /// Trecho `[start, end)` com [style].
  const TextRunSpec(this.start, this.end, this.style);

  /// Início (inclusivo).
  final int start;

  /// Fim (exclusivo).
  final int end;

  /// Estilo do trecho.
  final TextStyleSpec style;

  @override
  bool operator ==(Object other) =>
      other is TextRunSpec &&
      other.start == start &&
      other.end == end &&
      other.style == style;

  @override
  int get hashCode => Object.hash(start, end, style);
}

/// Direção de base do parágrafo.
enum TextDirectionSpec {
  /// Da esquerda para a direita.
  ltr,

  /// Da direita para a esquerda.
  rtl,
}

/// Alinhamento das linhas do parágrafo.
enum TextAlignSpec {
  /// À esquerda.
  left,

  /// À direita.
  right,

  /// Centralizado.
  center,

  /// Justificado.
  justify,

  /// No início da direção.
  start,

  /// No fim da direção.
  end,
}

/// Parágrafo a medir: texto, trechos de estilo e placeholders.
///
/// As listas não são copiadas: quem monta não deve alterá-las depois.
final class ParagraphSpec {
  /// Parágrafo sobre [text]; os trechos fora de [runs] usam [baseStyle].
  ParagraphSpec({
    required this.text,
    required this.runs,
    this.placeholders = const [],
    required this.direction,
    this.align = TextAlignSpec.start,
    required this.baseStyle,
  });

  /// Texto, com U+FFFC no lugar de cada placeholder.
  final String text;

  /// Trechos de estilo, em ordem e sem sobreposição.
  final List<TextRunSpec> runs;

  /// Caixas reservadas, na ordem dos U+FFFC do texto.
  final List<PlaceholderSpec> placeholders;

  /// Direção de base.
  final TextDirectionSpec direction;

  /// Alinhamento.
  final TextAlignSpec align;

  /// Estilo do parágrafo (e do texto fora de [runs]).
  final TextStyleSpec baseStyle;

  /// Hash estável ([StableHasher]) de tudo o que muda a medição: texto, trechos
  /// (pelo [TextStyleSpec.layoutHash]), tamanhos dos placeholders, direção,
  /// alinhamento e estilo base. Ignora `styleRef`, decorações e o `kind`/`ref`
  /// dos placeholders.
  late final int layoutHash = _computeLayoutHash();

  int _computeLayoutHash() {
    final h = StableHasher()
      ..addString(text)
      ..addInt32(runs.length);
    for (final run in runs) {
      h
        ..addInt32(run.start)
        ..addInt32(run.end)
        .._addLayout(run.style);
    }
    h.addInt32(placeholders.length);
    for (final p in placeholders) {
      h
        ..addDouble(p.width)
        ..addDouble(p.height)
        ..addDouble(p.baselineOffset);
    }
    h
      ..addByte(direction.index)
      ..addByte(align.index)
      .._addLayout(baseStyle);
    return h.value;
  }
}

extension on StableHasher {
  void _addLayout(TextStyleSpec s) {
    addInt32(s.fontFamilies.length);
    for (final f in s.fontFamilies) {
      addString(f);
    }
    addDouble(s.fontSize);
    addInt32(s.fontWeight);
    addByte(s.italic ? 1 : 0);
    addDouble(s.letterSpacing);
    addDouble(s.wordSpacing);
    final lh = s.lineHeight;
    if (lh == null) {
      addByte(0);
    } else {
      addByte(1);
      addDouble(lh);
    }
    addInt32(s.fontFeatures.length);
    for (final f in s.fontFeatures) {
      addString(f);
    }
    final locale = s.locale;
    if (locale == null) {
      addByte(0);
    } else {
      addByte(1);
      addString(locale);
    }
  }
}

bool _sameStrings(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Uma linha medida. Coordenadas relativas ao topo-esquerda do parágrafo.
final class LineInfo {
  /// Linha `[start, end)` do texto com a geometria dada.
  const LineInfo({
    required this.start,
    required this.end,
    required this.top,
    required this.height,
    required this.baseline,
    required this.left,
    required this.width,
    required this.hardBreak,
  });

  /// Primeira unidade UTF-16 da linha.
  final int start;

  /// Fim exclusivo: inclui os espaços finais e o `\n` de uma quebra forçada
  /// (é o [start] da linha seguinte).
  final int end;

  /// Topo da linha.
  final double top;

  /// Altura da linha.
  final double height;

  /// Linha de base, medida do topo do parágrafo.
  final double baseline;

  /// Borda esquerda do conteúdo visível da linha (efeito do alinhamento).
  final double left;

  /// Largura **natural** do conteúdo visível (sem os espaços finais),
  /// também nas linhas de um parágrafo `justify`: o esticamento da
  /// justificação nunca entra aqui (ver [TextMeasurer]).
  final double width;

  /// A linha termina num `\n` (quebra forçada).
  final bool hardBreak;

  @override
  String toString() =>
      'LineInfo([$start, $end), top $top, height $height, '
      'baseline $baseline, left $left, width $width'
      '${hardBreak ? ', hard' : ''})';
}

/// Parágrafo já medido numa largura.
abstract interface class MeasuredParagraph {
  /// O parágrafo que foi medido.
  ParagraphSpec get spec;

  /// Largura em que foi medido.
  double get width;

  /// Altura total (soma das linhas).
  double get height;

  /// Número de linhas (ao menos 1).
  int get lineCount;

  /// A linha [index] (`0 ≤ index < lineCount`).
  LineInfo lineAt(int index);

  /// A linha que contém o [offset] UTF-16 (a última, para offsets no fim).
  int lineNumberAt(int offset);

  /// Caixas dos placeholders, na ordem da lista do [ParagraphSpec], na
  /// medida (num `justify`, sem o esticamento; o lugar pintado sai de
  /// [paintedPlaceholderBoxes]).
  List<LayoutRect> get placeholderBoxes;

  /// Caixas dos placeholders onde a pintura os põe, na ordem de
  /// [placeholderBoxes]: num `justify` em largura finita, com o esticamento
  /// (ver [TextMeasurer]); fora dele, as mesmas de [placeholderBoxes]. A
  /// ordem segue o texto (a dos placeholders do [ParagraphSpec]). Se o
  /// parágrafo pintado devolver menos caixas que placeholders, os índices
  /// sem caixa caem na de [placeholderBoxes] (o lugar da medida).
  ///
  /// É a consulta da paginação para o lugar pintado de um placeholder: as
  /// de geometria ([boxesFor], [offsetAt]) ficam para a seleção e o toque.
  List<LayoutRect> get paintedPlaceholderBoxes;

  /// Deslocamento UTF-16 mais próximo do ponto ([x], [y]) (coordenadas do
  /// parágrafo; como `getPositionForOffset`): o ponto acima da primeira
  /// linha vale a primeira, abaixo da última, a última.
  /// Como em [boxesFor], o ponto é o da pintura.
  int offsetAt(double x, double y);

  /// Caixas do intervalo `[start, end)` (coordenadas do parágrafo; como
  /// `getBoxesForRange`), onde a pintura põe os glifos (num `justify`, com
  /// o esticamento; ver [TextMeasurer]); vazio sem caracteres.
  List<LayoutRect> boxesFor(int start, int end);

  /// A palavra que contém o [offset] UTF-16, `[start, end)` no texto do
  /// parágrafo (como `getWordBoundary`): no medidor real, a segmentação do
  /// motor (ICU: CJK, tailandês, apóstrofo); no falso, a maior faixa de
  /// letras e dígitos (com `'` entre letras). Fora de palavra, o próprio
  /// caractere (espaço, pontuação).
  ({int start, int end}) wordBoundaryAt(int offset);

  /// Largura do maior trecho sem oportunidade de quebra.
  double get minIntrinsicWidth;

  /// Largura do texto sem quebras automáticas (só as forçadas).
  double get maxIntrinsicWidth;

  /// Libera os recursos nativos (no medidor real).
  void dispose();
}

/// Mede parágrafos numa largura.
///
/// Contrato comum às implementações:
/// - [LineInfo.width] é sempre a largura natural da linha. Um parágrafo
///   [TextAlignSpec.justify] é **medido com alinhamento `start`** (as quebras
///   gulosas são as mesmas) e o parágrafo de pintura justificado é montado à
///   parte; assim a regra "largura + hífen ≤ largura disponível" vale igual
///   no medidor falso e no real. A geometria ([MeasuredParagraph.boxesFor],
///   [MeasuredParagraph.offsetAt]) é a do que se pinta: no real, a do
///   parágrafo justificado (com o espaço extra entre as palavras) quando a
///   pintura o usa — `justify` em largura finita e as mesmas quebras; o
///   falso segue sem esticar;
/// - o entrelinhamento é distribuído por igual acima e abaixo (CSS; no real,
///   `TextLeadingDistribution.even`).
abstract interface class TextMeasurer {
  /// Mede [spec] em [width] px.
  MeasuredParagraph layout(ParagraphSpec spec, double width);

  /// Mede de novo, em [width], o parágrafo já medido em [previous] (vindo
  /// deste medidor). O resultado é igual ao de um [layout] novo na mesma
  /// largura.
  ///
  /// Implementações reais podem reaproveitar o objeto interno (o
  /// `ui.Paragraph` já montado, ~12× mais barato que remontar) e, com isso,
  /// **invalidar [previous]**: depois desta chamada, [previous] não pode mais
  /// ser usado (nem descartado — o novo resultado herda os recursos). O
  /// medidor falso recalcula e, com asserts ligados, marca [previous] como
  /// inválido para pegar uso indevido.
  MeasuredParagraph relayout(MeasuredParagraph previous, double width);
}

/// Relógio monotônico do orçamento de layout.
abstract interface class LayoutClock {
  /// Microssegundos decorridos desde uma origem fixa.
  int get elapsedMicros;
}

/// [LayoutClock] real, sobre um [Stopwatch] iniciado na construção.
final class StopwatchClock implements LayoutClock {
  /// Relógio que começa a contar agora.
  StopwatchClock() : _watch = Stopwatch()..start();

  final Stopwatch _watch;

  @override
  int get elapsedMicros => _watch.elapsedMicroseconds;
}
