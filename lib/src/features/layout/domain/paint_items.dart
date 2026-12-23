/// Saída do layout para a pintura (spec §8.8): por página, os itens de
/// pintura em coordenadas da **área de conteúdo** (F-08: (0, 0) é o canto
/// superior esquerdo do conteúdo; quem monta a página desloca pelas
/// margens), os parágrafos medidos a que os itens de texto se referem e o
/// mapeamento caixa ↔ ponto do documento para o SP7.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:meta/meta.dart';

/// Item de pintura de uma página, em ordem de pintura (o de trás primeiro).
sealed class PaintItem {
  const PaintItem();
}

/// Linhas `[firstLine, firstLine + lineCount)` do parágrafo
/// `PageContent.paragraphs[paragraph]`, desenhado com a origem (o canto
/// superior esquerdo do parágrafo) em ([dx], [dy]).
///
/// O recorte de cada linha vem das `LineInfo` do parágrafo. A tinta das
/// letras pode passar da caixa da linha (acentos, caudas com entrelinha
/// apertada): no modo de páginas ela vai até a margem.
final class TextLinesItem extends PaintItem {
  /// Cria o item.
  const TextLinesItem(
    this.paragraph,
    this.firstLine,
    this.lineCount,
    this.dx,
    this.dy,
  );

  /// Índice em [PageContent.paragraphs].
  final int paragraph;

  /// Primeira linha desenhada.
  final int firstLine;

  /// Quantas linhas.
  final int lineCount;

  /// Origem horizontal do parágrafo.
  final double dx;

  /// Origem vertical do parágrafo.
  final double dy;

  @override
  String toString() =>
      'TextLinesItem($paragraph, linhas $firstLine+$lineCount, $dx, $dy)';
}

/// Imagem do recurso [path] (caminho no EPUB) na caixa de conteúdo [rect],
/// ajustada por [objectFit] (id de `CssKeywords`: `fill`, `contain`,
/// `cover`, `none`, `scaleDown`); [alt] é o texto alternativo do elemento
/// (para a semântica), ou `null`. [node] é o elemento da imagem na
/// `DocumentTree`.
final class ImageItem extends PaintItem {
  /// Cria o item.
  const ImageItem(
    this.path,
    this.rect,
    this.objectFit, {
    required this.node,
    this.alt,
  });

  /// Elemento da imagem (`<img>`, `<svg>`).
  final int node;

  /// Caminho do recurso.
  final String path;

  /// Caixa de conteúdo da imagem.
  final LayoutRect rect;

  /// `object-fit` (id de `CssKeywords`).
  final int objectFit;

  /// Texto alternativo (`alt`), ou `null`.
  final String? alt;

  @override
  String toString() => 'ImageItem($path, $rect)';
}

/// Um lado de borda: [width] px e estilo [style] (id de `CssKeywords`).
///
/// Sem cor (N2): a cor é a do lado no estilo [styleRef] (índice em
/// `StyledDocument.styles` — o do bloco; nas bordas colapsadas, o da
/// célula, linha ou tabela vencedora), lida na `ChapterColors` do capítulo
/// com `currentcolor` já resolvida; −1 = sem estilo (cor do tema).
final class BorderSide {
  /// Cria o lado.
  const BorderSide(this.width, this.style, {this.styleRef = -1});

  /// Sem borda.
  static const BorderSide none = BorderSide(0, 0);

  /// Largura em px (0 = sem borda).
  final double width;

  /// Estilo (`CssKeywords.solid`, `CssKeywords.dashed`...).
  final int style;

  /// Estilo computado dono da cor do lado, ou −1.
  final int styleRef;

  @override
  bool operator ==(Object other) =>
      other is BorderSide &&
      other.width == width &&
      other.style == style &&
      other.styleRef == styleRef;

  @override
  int get hashCode => Object.hash(width, style, styleRef);

  @override
  String toString() => 'BorderSide($width, $style, estilo $styleRef)';
}

/// Fundo e bordas da caixa de borda [rect].
///
/// [sides] em ordem topo, direita, baixo, esquerda; [radii] em ordem
/// topo-esquerda, topo-direita, baixo-direita, baixo-esquerda. Uma caixa
/// partida entre páginas tem um item por página, sem a borda do lado do
/// corte.
///
/// [node] é o elemento de origem na `DocumentTree` (o bloco, a célula, a
/// linha ou a tabela; os trechos das bordas colapsadas são da tabela), para
/// o SP7 e o verificador de conservação conferirem cada caixa.
final class BoxDecorationItem extends PaintItem {
  /// Cria o item.
  const BoxDecorationItem(
    this.rect,
    this.hasBackground,
    this.sides,
    this.radii, {
    required this.node,
    required this.styleRef,
  });

  /// Elemento de origem (−1 se a caixa não vem de um elemento).
  final int node;

  /// Caixa de borda.
  final LayoutRect rect;

  /// A caixa pinta fundo (o `background-color` do estilo tinha alfa > 0 no
  /// layout); a cor é a de [styleRef] na `ChapterColors`.
  final bool hasBackground;

  /// Estilo computado dono do fundo (índice em `StyledDocument.styles`),
  /// ou −1.
  final int styleRef;

  /// Os quatro lados (topo, direita, baixo, esquerda).
  final List<BorderSide> sides;

  /// Os quatro raios (px).
  final List<double> radii;

  @override
  String toString() =>
      'BoxDecorationItem(nó $node, $rect, '
      '${hasBackground ? 'fundo do estilo $styleRef' : 'sem fundo'}, $sides)';
}

/// Marcador de lista ([text], no estilo [style] — índice em
/// `StyledDocument.styles`) com a borda esquerda em [x] e a linha de base
/// em [baseline]; [textStyle] é o estilo com que foi medido
/// (`textStyle.styleRef == style`).
final class ListMarkerItem extends PaintItem {
  /// Cria o item.
  const ListMarkerItem(
    this.text,
    this.style,
    this.x,
    this.baseline, {
    required this.textStyle,
    this.node = -1,
  });

  /// Texto do marcador (`•`, `3.`...).
  final String text;

  /// Estilo do texto.
  final int style;

  /// Borda esquerda.
  final double x;

  /// Linha de base.
  final double baseline;

  /// Estilo de medição do texto do marcador.
  final TextStyleSpec textStyle;

  /// Nó do item de lista dono do marcador (−1 = desconhecido): o
  /// verificador de conservação liga cada marcador ao item dele.
  final int node;

  @override
  String toString() => 'ListMarkerItem("$text", $x, $baseline)';
}

/// Região de uma tabela que vale a pena ampliar; não pinta nada.
///
/// Vem antes dos itens da tabela [node] e das regiões das tabelas dentro
/// dela. Uma tabela partida tem uma por página (ou faixa da rolagem), com a
/// parte que aparece ali; a que não vale ampliar não tem nenhuma.
final class TableRegionItem extends PaintItem {
  /// Cria o item.
  const TableRegionItem({
    required this.node,
    required this.rect,
    required this.naturalWidth,
    required this.squeezed,
  });

  /// Elemento da tabela na `DocumentTree`.
  final int node;

  /// A caixa da tabela com a legenda, recortada na página ou na faixa.
  final LayoutRect rect;

  /// Largura em que nenhuma célula quebra linha, sem as larguras que o livro
  /// declara nem a legenda.
  final double naturalWidth;

  /// As palavras podem ter sido partidas para a tabela caber.
  final bool squeezed;

  /// A mesma região em outro retângulo.
  TableRegionItem withRect(LayoutRect rect) => TableRegionItem(
    node: node,
    rect: rect,
    naturalWidth: naturalWidth,
    squeezed: squeezed,
  );

  @override
  String toString() =>
      'TableRegionItem(nó $node, $rect, natural $naturalWidth'
      '${squeezed ? ', espremida' : ''})';
}

/// Caixa [rect] na página que mostra o trecho `[start, end)` (UTF-16) do nó
/// [node] da `DocumentTree` — uma por linha de texto (por nó, se a linha
/// atravessa nós) e uma por imagem (elemento: `[0, 0)`).
///
/// [paragraph] indexa `PageContent.paragraphs` (o parágrafo medido em que
/// o trecho foi posto; −1 em imagem ou se ele não está na página) e
/// [textStart] é o deslocamento, no texto desse parágrafo, que corresponde
/// a [start] (−1 sem parágrafo).
///
/// `base`: o layout estende a classe num trecho ainda fora de página, que
/// leva o próprio parágrafo medido no lugar do índice.
base class PositionSpan {
  /// Cria o trecho.
  const PositionSpan(
    this.rect,
    this.node,
    this.start,
    this.end, {
    this.paragraph = -1,
    this.textStart = -1,
    this.subtreeEnd = -1,
  });

  /// Caixa na página.
  final LayoutRect rect;

  /// Nó da `DocumentTree`.
  final int node;

  /// Início no texto do nó.
  final int start;

  /// Fim (exclusivo) no texto do nó.
  final int end;

  /// Índice em `PageContent.paragraphs`, ou −1.
  final int paragraph;

  /// Deslocamento de [start] no texto do parágrafo, ou −1.
  final int textStart;

  /// Num trecho de elemento sem parágrafo (imagem, em bloco ou em linha):
  /// o primeiro nó (pré-ordem) depois da subárvore dele — o fim do
  /// elemento como intervalo, igual ao `SourceMap.sourceEndAt` de um
  /// U+FFFC. −1 nos demais trechos.
  final int subtreeEnd;

  @override
  String toString() => 'PositionSpan(nó $node, $start..$end, $rect)';
}

/// Ligação do texto de um parágrafo medido da página com o documento: o
/// deslocamento `t` no texto do `MeasuredParagraph` é o `t - delta` do
/// [map] (o parágrafo medido pode ser um pedaço ou uma linha remontada do
/// parágrafo de layout).
///
/// [hyphen]: o texto medido termina no `-` que o layout desenha no lugar do
/// U+00AD em que a linha parte, ou na sílaba de uma palavra que não cabe
/// nela (linha remontada) — não é texto do livro,
/// nem quando o U+00AD é do livro. Depois dele pode vir uma marca de
/// direção ([isDirectionMark]); o índice do `-` é [insertedHyphenIndex].
///
/// Toda linha remontada (com hífen ou não) pode terminar numa marca de
/// direção (U+200E/U+200F) fora do texto do livro: ela devolve à linha,
/// medida como parágrafo bidi próprio, o contexto do texto que continua.
/// [textEnd] diz onde acaba o que a ligação vale: depois dele, o índice da
/// marca cairia num caractere da linha seguinte.
@immutable
final class ParagraphSource {
  /// Cria a ligação.
  const ParagraphSource(
    this.map,
    this.delta, {
    this.hyphen = false,
    this.startsInWord = false,
    this.endsInWord = false,
    this.textEnd,
  });

  /// O mapa do parágrafo de layout: o mesmo objeto em todos os pedaços e
  /// linhas remontadas dele.
  final SourceMap map;

  /// Deslocamento do texto medido em relação ao do [map].
  final int delta;

  /// O texto medido termina no `-` de uma linha hifenizada.
  final bool hyphen;

  /// O texto medido começa no meio de uma palavra: o começo dela está no
  /// parágrafo medido anterior.
  final bool startsInWord;

  /// O texto medido termina no meio de uma palavra, sem hífen: ela continua
  /// no parágrafo medido seguinte.
  final bool endsInWord;

  /// Fim (exclusivo), no texto medido, do trecho que a ligação vale; o
  /// resto é a marca de direção de uma linha remontada. `null`: o texto
  /// todo.
  final int? textEnd;

  /// [t] (deslocamento no texto medido) limitado a [textEnd].
  int clamp(int t) {
    final end = textEnd;
    return end != null && t > end ? end : t;
  }
}

/// [unit] é uma marca de direção (U+200E LRM, U+200F RLM): invisível, sem
/// largura, nunca texto do livro numa linha remontada.
bool isDirectionMark(int unit) => unit == 0x200E || unit == 0x200F;

/// Índice do `-` inserido no texto medido [text] de uma linha remontada com
/// hífen ([ParagraphSource.hyphen]): o último caractere que não é marca de
/// direção ([isDirectionMark]); −1 se não houver. `+ 1`, é o fim do texto
/// sem as marcas finais ([ParagraphSource.textEnd] de uma linha remontada).
int insertedHyphenIndex(String text) {
  var k = text.length - 1;
  while (k >= 0 && isDirectionMark(text.codeUnitAt(k))) {
    k--;
  }
  return k;
}

/// Conteúdo de uma página. Nenhum item carrega cor (N2): cada um aponta o
/// estilo computado que a dá, lido na `ChapterColors` do capítulo.
///
/// Os [paragraphs] são do medidor e precisam de `dispose` quando a página
/// sai da janela de memória; um mesmo parágrafo partido entre páginas
/// aparece nas duas (descarte por identidade).
final class PageContent {
  /// Cria a página.
  PageContent({
    required List<MeasuredParagraph> paragraphs,
    required List<PaintItem> items,
    required List<PositionSpan> positions,
    required this.clip,
    required this.start,
    List<ParagraphSource?> sources = const [],
    this.styleEpoch = 0,
    this.unavailableSpine,
  }) : paragraphs = List.unmodifiable(paragraphs),
       sources = sources.isEmpty ? const [] : List.unmodifiable(sources),
       items = List.unmodifiable(items),
       positions = List.unmodifiable(positions);

  /// Parágrafos medidos referidos por [TextLinesItem.paragraph].
  final List<MeasuredParagraph> paragraphs;

  /// A ligação de cada parágrafo de [paragraphs] com o documento (paralela
  /// a ele; vazia = todos `null`). `null` num parágrafo sem mapa: a
  /// anotação de um ruby (o marcador de lista não é parágrafo).
  final List<ParagraphSource?> sources;

  /// A ligação do parágrafo [paragraph] com o documento, ou `null`.
  ParagraphSource? sourceOf(int paragraph) =>
      paragraph >= 0 && paragraph < sources.length ? sources[paragraph] : null;

  /// Itens de pintura, de trás para a frente.
  final List<PaintItem> items;

  /// Caixas ↔ trechos do documento, na ordem em que foram postos (os de
  /// conteúdo embutido — `inline-block`, células — depois dos do contexto
  /// que o contém).
  final List<PositionSpan> positions;

  /// Área de conteúdo da página: o recorte da pintura, salvo a tinta das
  /// letras que passa da caixa da primeira e da última linha.
  final LayoutRect clip;

  /// Identidade do `StyledDocument` com que a página foi posta: os
  /// `styleRef` dos itens indexam os estilos dele (páginas de um capítulo
  /// postas com estilos diferentes têm épocas diferentes). Sem cor (N2): o
  /// fundo da página vem de `ChapterColors.pageBackground`.
  final int styleEpoch;

  /// Onde a página começa no documento.
  final DocumentPosition start;

  /// Item do spine que não pôde ser aberto, se esta é uma página sintética
  /// do bloco de aviso dele (sem itens, parágrafos nem posições); `null` nas
  /// páginas comuns, vazias inclusive.
  ///
  /// Um capítulo que nunca abriu tem uma só, no início dele. Um que já
  /// estava paginado e deixou de abrir mantém a contagem: cada página dele
  /// fora da memória sai assim, com o próprio [start].
  @internal
  final int? unavailableSpine;

  /// Página sintética de um capítulo indisponível ([unavailableSpine]).
  @internal
  bool get unavailable => unavailableSpine != null;
}

/// O trecho [s] aparece dentro do recorte de [page]: `page.positions` traz
/// também trechos que a página não mostra (um float cortado repete as
/// posições das linhas das páginas anteriores, acima do recorte; a linha
/// cortada na borda aparece nas duas). Critério único do paginador
/// (`BookPaginator`) e da geometria da página (`page_geometry.dart`).
@internal
bool spanShownOnPage(PositionSpan s, PageContent page) =>
    s.rect.bottom > page.clip.top + 0.01 &&
    s.rect.top < page.clip.bottom - 0.01;
