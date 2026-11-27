/// Saída do layout para a pintura (spec §8.8): por página, os itens de
/// pintura em coordenadas da **área de conteúdo** (F-08: (0, 0) é o canto
/// superior esquerdo do conteúdo; quem monta a página desloca pelas
/// margens), os parágrafos medidos a que os itens de texto se referem e o
/// mapeamento caixa ↔ ponto do documento para o SP7.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// Item de pintura de uma página, em ordem de pintura (o de trás primeiro).
sealed class PaintItem {
  const PaintItem();
}

/// Linhas `[firstLine, firstLine + lineCount)` do parágrafo
/// `PageContent.paragraphs[paragraph]`, desenhado com a origem (o canto
/// superior esquerdo do parágrafo) em ([dx], [dy]).
///
/// O recorte de cada linha vem das `LineInfo` do parágrafo; a pintura
/// recorta pela área de conteúdo da página ([PageContent.clip]), não pela
/// linha (acentos vazam da caixa da linha).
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
/// `cover`, `none`, `scaleDown`).
final class ImageItem extends PaintItem {
  /// Cria o item.
  const ImageItem(this.path, this.rect, this.objectFit);

  /// Caminho do recurso.
  final String path;

  /// Caixa de conteúdo da imagem.
  final LayoutRect rect;

  /// `object-fit` (id de `CssKeywords`).
  final int objectFit;

  @override
  String toString() => 'ImageItem($path, $rect)';
}

/// Um lado de borda: [width] px, estilo [style] (id de `CssKeywords`) e
/// cor [color] (`0xAARRGGBB`; −1 = `currentcolor`, resolvida pelo SP6 com
/// a cor do texto do tema).
final class BorderSide {
  /// Cria o lado.
  const BorderSide(this.width, this.style, this.color);

  /// Sem borda.
  static const BorderSide none = BorderSide(0, 0, -1);

  /// Largura em px (0 = sem borda).
  final double width;

  /// Estilo (`CssKeywords.solid`, `CssKeywords.dashed`...).
  final int style;

  /// Cor ARGB, ou −1 (`currentcolor`).
  final int color;

  @override
  bool operator ==(Object other) =>
      other is BorderSide &&
      other.width == width &&
      other.style == style &&
      other.color == color;

  @override
  int get hashCode => Object.hash(width, style, color);

  @override
  String toString() => 'BorderSide($width, $style, $color)';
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
    this.background,
    this.sides,
    this.radii, {
    required this.node,
  });

  /// Elemento de origem (−1 se a caixa não vem de um elemento).
  final int node;

  /// Caixa de borda.
  final LayoutRect rect;

  /// Cor de fundo ARGB, ou `null` sem fundo.
  final int? background;

  /// Os quatro lados (topo, direita, baixo, esquerda).
  final List<BorderSide> sides;

  /// Os quatro raios (px).
  final List<double> radii;

  @override
  String toString() =>
      'BoxDecorationItem(nó $node, $rect, '
      'fundo ${background?.toRadixString(16)}, $sides)';
}

/// Marcador de lista ([text], no estilo [style] — índice em
/// `StyledDocument.styles`) com a borda esquerda em [x] e a linha de base
/// em [baseline].
final class ListMarkerItem extends PaintItem {
  /// Cria o item.
  const ListMarkerItem(this.text, this.style, this.x, this.baseline);

  /// Texto do marcador (`•`, `3.`...).
  final String text;

  /// Estilo do texto.
  final int style;

  /// Borda esquerda.
  final double x;

  /// Linha de base.
  final double baseline;

  @override
  String toString() => 'ListMarkerItem("$text", $x, $baseline)';
}

/// Caixa [rect] na página que mostra o trecho `[start, end)` (UTF-16) do nó
/// [node] da `DocumentTree` — uma por linha de texto (por nó, se a linha
/// atravessa nós) e uma por imagem (elemento: `[0, 0)`).
final class PositionSpan {
  /// Cria o trecho.
  const PositionSpan(this.rect, this.node, this.start, this.end);

  /// Caixa na página.
  final LayoutRect rect;

  /// Nó da `DocumentTree`.
  final int node;

  /// Início no texto do nó.
  final int start;

  /// Fim (exclusivo) no texto do nó.
  final int end;

  @override
  String toString() => 'PositionSpan(nó $node, $start..$end, $rect)';
}

/// Conteúdo de uma página.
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
    required this.background,
    required this.start,
  }) : paragraphs = List.unmodifiable(paragraphs),
       items = List.unmodifiable(items),
       positions = List.unmodifiable(positions);

  /// Parágrafos medidos referidos por [TextLinesItem.paragraph].
  final List<MeasuredParagraph> paragraphs;

  /// Itens de pintura, de trás para a frente.
  final List<PaintItem> items;

  /// Caixas ↔ trechos do documento, na ordem em que foram postos (os de
  /// conteúdo embutido — `inline-block`, células — depois dos do contexto
  /// que o contém).
  final List<PositionSpan> positions;

  /// Área de conteúdo da página (o recorte da pintura).
  final LayoutRect clip;

  /// Fundo da página (o do `html`, ou o do `body` propagado), ou `null`.
  final int? background;

  /// Onde a página começa no documento.
  final DocumentPosition start;
}
