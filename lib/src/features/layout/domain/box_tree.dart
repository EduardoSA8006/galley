/// Árvore de caixas do layout (spec §8.2): montada do `DocumentTree` (SP3)
/// com o `StyledDocument` (SP4) por `buildBoxTree`.
///
/// Os nós (`node`) são índices na `DocumentTree`; os estilos (`style`),
/// índices em `StyledDocument.styles`, com −1 para caixa anônima (herda do
/// bloco em `node`). As listas são montadas pelo construtor da árvore e não
/// devem ser alteradas depois.
library;

import 'package:galley/src/features/layout/domain/image_size.dart';

/// Caixa do layout.
sealed class LayoutBox {
  const LayoutBox();

  /// Nó da `DocumentTree` que gera a caixa; numa caixa anônima, o elemento
  /// do bloco que a contém (o nó 0 na raiz de um documento SVG).
  int get node;

  /// Índice em `StyledDocument.styles`; −1 = estilo anônimo, herdado do
  /// pai (o elemento em [node]).
  int get style;
}

/// Tipo de [BlockBox].
enum BlockKind {
  /// Bloco comum (`block`, e o que é tratado como ele: `flex`, `grid`...).
  block,

  /// Item de lista, com marcador em [BlockBox.markerText].
  listItem,

  /// `flow-root`: novo contexto de formatação de bloco.
  flowRoot,

  /// `inline-block` (e `inline-flex`/`inline-grid`), sempre dentro de um
  /// [AtomicSegment].
  inlineBlock,

  /// Legenda de tabela (ou `table-caption` fora de tabela).
  tableCaption,

  /// Bloco anônimo (raiz vazia, célula anônima).
  anonymous,

  /// Bloco vazio que só leva o `clear` de um `<br>` ou de um
  /// pseudo-elemento (o clearfix `::after{content:"";clear:both}`): sem
  /// margens, bordas, padding nem pintura; o bloco que o contém cresce até
  /// o fim dos floats que ele limpa (Ruling T17e, I1).
  clearance,
}

/// Bloco com filhos em nível de bloco. O conteúdo em linha vem embrulhado
/// em [InlineContentBox] (CSS 2.1 §9.2.1.1).
class BlockBox extends LayoutBox {
  /// Cria o bloco.
  BlockBox({
    required this.node,
    required this.style,
    required this.kind,
    required this.children,
    this.markerText,
  });

  @override
  final int node;

  @override
  final int style;

  /// O tipo do bloco.
  final BlockKind kind;

  /// Filhos em ordem de documento ([FloatBox] fica antes do
  /// [InlineContentBox] em que apareceu).
  final List<LayoutBox> children;

  /// Texto do marcador de um [BlockKind.listItem] (`•`, `3.`, `iv.`...);
  /// `null` sem marcador (`list-style-type: none`) ou fora de lista.
  final String? markerText;

  @override
  String toString() =>
      'BlockBox(${kind.name}, node $node, ${children.length} filhos'
      '${markerText == null ? '' : ', marcador $markerText'})';
}

/// Bloco anônimo com uma sequência de conteúdo em linha: vira um parágrafo
/// de layout (Task 5).
final class InlineContentBox extends LayoutBox {
  /// Cria a caixa.
  InlineContentBox({
    required this.node,
    required this.segments,
    required this.startsBlock,
    this.firstLineStyle,
  });

  /// O elemento do bloco que contém o conteúdo: o estilo do bloco
  /// (`text-align`, `direction`, `text-indent`...) é o dele.
  @override
  final int node;

  /// Sempre −1 (anônimo): vale o estilo do bloco em [node].
  @override
  int get style => -1;

  /// Os segmentos, em ordem; `InlineStart`/`InlineEnd` sempre pareados
  /// dentro da caixa.
  final List<InlineSegment> segments;

  /// `true` se esta é a primeira coisa do bloco (nada em nível de bloco
  /// antes): só aqui valem `text-indent` e `::first-line`.
  final bool startsBlock;

  /// Estilo do `::first-line` do bloco, aplicado à primeira linha pela
  /// Task 5; `null` sem pseudo-elemento ou fora da primeira caixa.
  final int? firstLineStyle;

  @override
  String toString() =>
      'InlineContentBox(node $node, ${segments.length} segmentos)';
}

/// Imagem: `<img>`, `<svg>` (capa com um só `<image>` ou o próprio SVG).
final class ImageBox extends LayoutBox {
  /// Cria a imagem.
  ImageBox({
    required this.node,
    required this.style,
    required this.path,
    required this.alt,
    required this.inline,
    required this.svgCover,
    this.intrinsicSize,
  });

  @override
  final int node;

  @override
  final int style;

  /// Caminho do recurso no EPUB, já resolvido pelo caminho do documento.
  /// Para um SVG que não é capa, o caminho do próprio documento (só
  /// reserva espaço, spec §8.12.8).
  final String path;

  /// Texto alternativo (`alt`), usado se a imagem não puder ser lida.
  final String? alt;

  /// `true` se está em linha (dentro de um [AtomicSegment]).
  final bool inline;

  /// `true` se veio de um `<svg>` cuja única coisa visível é um `<image>`
  /// ([path] é o da imagem).
  final bool svgCover;

  /// Tamanho intrínseco vindo do `<svg>` (e seu `preserveAspectRatio`),
  /// ou `null` (`<img>` ou `<svg>` sem dimensão).
  ///
  /// Na capa SVG prevalece sobre o tamanho do raster de [path]. Num `<svg>`
  /// embutido que não é capa ([path] é o próprio documento) é o tamanho a
  /// reservar, já que não há bytes de imagem para ler.
  final ImageSize? intrinsicSize;

  @override
  String toString() =>
      'ImageBox($path${inline ? ', em linha' : ''}'
      '${svgCover ? ', capa SVG' : ''})';
}

/// Tabela: linhas do cabeçalho, do corpo e do rodapé, nessa ordem.
final class TableBox extends LayoutBox {
  /// Cria a tabela.
  TableBox({
    required this.node,
    required this.style,
    required this.rows,
    required this.columnCount,
    this.caption,
    this.columnStyles = const [],
    this.presentational = false,
    this.mostlyLinks = false,
  });

  @override
  final int node;

  @override
  final int style;

  /// As linhas.
  final List<TableRowBox> rows;

  /// Colunas da grade (com `colspan` e `rowspan`).
  final int columnCount;

  /// Legenda (`caption`), um [BlockBox] de [BlockKind.tableCaption].
  final BlockBox? caption;

  /// Estilo de cada coluna declarada por `<col>`/`<colgroup>` (índice em
  /// `StyledDocument.styles`, −1 sem estilo), da primeira em diante; pode
  /// ter menos que [columnCount] entradas.
  final List<int> columnStyles;

  /// Tabela de diagramação, dito pelo livro: `role="presentation"` ou
  /// `role="none"`.
  final bool presentational;

  /// Ao menos metade das linhas com célula tem um link, como num sumário.
  /// Só é apurado com duas linhas e duas colunas ou mais.
  final bool mostlyLinks;

  @override
  String toString() =>
      'TableBox(node $node, ${rows.length} linhas, $columnCount colunas)';
}

/// Linha de tabela.
final class TableRowBox extends LayoutBox {
  /// Cria a linha.
  TableRowBox({required this.node, required this.style, required this.cells});

  @override
  final int node;

  @override
  final int style;

  /// As células, em ordem.
  final List<TableCellBox> cells;

  @override
  String toString() => 'TableRowBox(node $node, ${cells.length} células)';
}

/// Célula de tabela: um bloco com [colspan] e [rowspan].
final class TableCellBox extends BlockBox {
  /// Cria a célula.
  TableCellBox({
    required super.node,
    required super.style,
    required super.kind,
    required super.children,
    required this.colspan,
    required this.rowspan,
  });

  /// Colunas ocupadas (1–1000).
  final int colspan;

  /// Linhas ocupadas (1–65534).
  final int rowspan;

  @override
  String toString() =>
      'TableCellBox(node $node, ${colspan}x$rowspan, '
      '${children.length} filhos)';
}

/// Float (`float: left/right`), no nível de bloco: antes do
/// [InlineContentBox] em que apareceu.
final class FloatBox extends LayoutBox {
  /// Cria o float.
  FloatBox({
    required this.node,
    required this.style,
    required this.content,
    required this.right,
  });

  @override
  final int node;

  @override
  final int style;

  /// O conteúdo: [BlockBox], [ImageBox] ou [TableBox].
  final LayoutBox content;

  /// `true` para `float: right`.
  final bool right;

  @override
  String toString() => 'FloatBox(${right ? 'right' : 'left'}, $content)';
}

/// Segmento de conteúdo em linha de um [InlineContentBox].
sealed class InlineSegment {
  const InlineSegment();
}

/// Trecho `[start, end)` (UTF-16) do texto do nó [node], com o estilo
/// [style] (o do elemento pai, ou o do `::first-letter`).
final class TextSegment extends InlineSegment {
  /// Cria o trecho.
  const TextSegment(this.node, this.start, this.end, this.style);

  /// Nó de texto.
  final int node;

  /// Início no texto do nó.
  final int start;

  /// Fim (exclusivo) no texto do nó.
  final int end;

  /// Estilo do trecho.
  final int style;

  @override
  String toString() => 'TextSegment($node, $start..$end, estilo $style)';
}

/// Texto gerado: `::before`/`::after`, ou o `alt` de uma imagem sem
/// recurso utilizável.
final class GeneratedTextSegment extends InlineSegment {
  /// Cria o texto gerado.
  const GeneratedTextSegment(this.text, this.style, this.element);

  /// O texto.
  final String text;

  /// Estilo (o do pseudo-elemento).
  final int style;

  /// Elemento que gerou o texto.
  final int element;

  @override
  String toString() => 'GeneratedTextSegment("$text", estilo $style)';
}

/// Caixa atômica em linha: imagem em linha, `inline-block`,
/// `inline-table`.
final class AtomicSegment extends InlineSegment {
  /// Cria o segmento.
  const AtomicSegment(this.box);

  /// A caixa.
  final LayoutBox box;

  @override
  String toString() => 'AtomicSegment($box)';
}

/// Ruby: a base em linha e a anotação (os `rt` concatenados).
final class RubySegment extends InlineSegment {
  /// Cria o ruby.
  const RubySegment(
    this.base,
    this.annotation,
    this.annotationStyle,
    this.element,
  );

  /// Segmentos da base.
  final List<InlineSegment> base;

  /// Texto da anotação.
  final String annotation;

  /// Estilo da anotação (o do primeiro `rt`).
  final int annotationStyle;

  /// O elemento `ruby`.
  final int element;

  @override
  String toString() => 'RubySegment(${base.length} na base, "$annotation")';
}

/// Quebra de linha forçada (`<br>`).
final class LineBreakSegment extends InlineSegment {
  /// Cria a quebra.
  const LineBreakSegment(this.node);

  /// O elemento `br`.
  final int node;

  @override
  String toString() => 'LineBreakSegment($node)';
}

/// Abre o estilo de um elemento em linha (o `vertical-align` é lido aqui).
final class InlineStart extends InlineSegment {
  /// Cria a abertura.
  const InlineStart(this.element, this.style);

  /// O elemento.
  final int element;

  /// O estilo dele.
  final int style;

  @override
  String toString() => 'InlineStart($element)';
}

/// Fecha o estilo aberto pelo [InlineStart] do mesmo [element].
final class InlineEnd extends InlineSegment {
  /// Cria o fechamento.
  const InlineEnd(this.element);

  /// O elemento.
  final int element;

  @override
  String toString() => 'InlineEnd($element)';
}

/// `padding` e `margin` do começo ou do fim de um elemento em linha, logo
/// depois do [InlineStart] dele ou logo antes do [InlineEnd] (ou em volta do
/// texto de um `::before`/`::after`). Só existe se o estilo tem algum: o
/// elemento partido por um bloco tem um começo e um fim só.
final class InlineSpace extends InlineSegment {
  /// Cria o espaço.
  const InlineSpace(
    this.element,
    this.style, {
    required this.end,
    this.pseudo = false,
  });

  /// O elemento (o que gerou o texto, num pseudo-elemento).
  final int element;

  /// O estilo com o `padding` e a `margin`.
  final int style;

  /// No fim do elemento.
  final bool end;

  /// De um `::before`/`::after`, que não tem [InlineStart].
  final bool pseudo;

  @override
  String toString() => 'InlineSpace($element, ${end ? 'fim' : 'começo'})';
}

/// Árvore de caixas de um documento.
final class BoxTree {
  /// Cria a árvore.
  BoxTree({
    required this.root,
    required this.boxCount,
    required List<String> imagePaths,
  }) : imagePaths = List.unmodifiable(imagePaths);

  /// A raiz: o bloco do `body` (ou um bloco anônimo vazio, se ele está
  /// oculto; ou o bloco anônimo de um documento SVG).
  final LayoutBox root;

  /// Quantidade de caixas da árvore (todas as [LayoutBox]).
  final int boxCount;

  /// Caminhos distintos das imagens ([ImageBox.path]), em ordem de
  /// documento, para ler as dimensões antes do layout.
  final List<String> imagePaths;
}
