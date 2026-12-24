/// Tabelas simples (CSS 2.1 §17, spec §8 "Tabelas simples"): larguras
/// `auto` e `fixed`, `colspan`/`rowspan`, `<col>`/`<colgroup>`, bordas
/// separadas e colapsadas, altura das linhas, legenda e fragmentação.
///
/// O conteúdo das células não é medido aqui: quem chama (o
/// `FlowLayouter`) informa as larguras intrínsecas e as alturas do
/// conteúdo. Para que tabelas aninhadas não exijam recursão, o
/// [TableLayouter] trabalha em fases explícitas, que o chamador intercala
/// na sua própria pilha:
///
/// 1. larguras intrínsecas de cada célula ([TableLayouter.setIntrinsicWidths]),
///    de baixo para cima — uma tabela aninhada informa as suas por
///    [TableLayouter.intrinsicWidths];
/// 2. [TableLayouter.resolveWidths] na largura disponível, de cima para
///    baixo — a de uma tabela aninhada é [TableLayouter.cellContentWidth]
///    da célula que a contém;
/// 3. alturas do conteúdo ([TableLayouter.setCellContentHeight]) e
///    [TableLayouter.finish], de baixo para cima.
///
/// [layoutTable] faz as três fases com funções de medida, para tabelas
/// sem aninhamento. Nada é recursivo; o custo é linear nas células,
/// linhas e colunas mais a soma dos `colspan` (a área da grade só pesa no
/// salto de colunas ocupadas por `rowspan`, como no construtor de
/// caixas).
///
/// Coordenadas: origem no canto superior esquerdo da caixa da tabela
/// (borda externa), com a legenda incluída; quem chama aplica margens e
/// alinhamento horizontal.
///
/// Tabela que não cabe na área cede nesta ordem: as larguras declaradas, o
/// padding lateral das células (até um piso, só o necessário) e, por fim, as
/// palavras.
///
/// `%` no `width` de célula e de coluna (CSS Tables 3 §3.8 e §3.9): a coluna
/// recebe o seu `%` da largura sem a moldura e os espaços, sem ficar abaixo da
/// mínima; o que a soma passar de 100 não conta. Ao lado dela, a largura em px
/// de outra coluna cede até o conteúdo. A tabela sem largura própria
/// cresce até as colunas terem o seu `%`, no máximo a área, mas
/// [TableLayouter.intrinsicWidths] não conta esse crescimento. Se o conteúdo de
/// uma célula pode sair dela, os `%` da tabela não contam.
///
/// Simplificações: `%` em `padding` e bordas de tabela e célula valem 0;
/// `vertical-align: baseline` alinha pelo topo; bordas de grupos de
/// linhas e de colunas não participam do colapso, e posições da grade sem
/// célula só recebem a borda da tabela.
library;

import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';
import 'package:meta/meta.dart';

/// Larguras intrínsecas do **conteúdo** de uma célula (sem padding nem
/// borda): `min` = maior trecho sem quebra, `max` = sem quebras
/// automáticas.
typedef TableCellMeasure = ({double min, double max}) Function(
  TableCellBox cell,
);

/// Altura do **conteúdo** da célula quando medido na largura de conteúdo
/// [width] (sem padding nem borda).
typedef TableCellHeight = double Function(TableCellBox cell, double width);

/// Altura da legenda (com as margens dela) na largura [width] da tabela.
typedef TableCaptionHeight = double Function(BlockBox caption, double width);

/// Itens indivisíveis `(top, bottom)` do conteúdo da célula de índice
/// [cell] (em `TableGeometry.cells`), relativos ao topo de
/// `contentRects[cell]`, em ordem: as linhas de texto **e** os blocos
/// atômicos (imagem, tabela aninhada, caixa com altura sem texto), cada
/// um com a sua altura. O que não for item não é partido nem pintado
/// pelas partes; a altura natural da célula vale sempre como mínimo.
typedef TableCellLines = List<(double, double)> Function(int cell);

/// Epsilon das comparações de altura da fragmentação (acúmulo em
/// float32, plano: 0,01 px).
const double _kBreakEpsilon = 0.01;

/// Teto, em fragmentadores, da altura natural de uma linha da tabela ou
/// de uma célula (o mesmo das 64 páginas de um float mais alto que a
/// página): uma linha vazia com `height` enorme não gera milhões de
/// páginas. O conteúdo das células não é limitado.
const int _kMaxRowPages = 64;

/// Quantas vezes a largura natural tem de passar da recebida para valer a
/// pena ampliar uma tabela que coube na página.
const double _kEnlargeRatio = 1.5;

/// Leitura do estilo das caixas de tabela.
///
/// Caixa anônima (estilo −1) não herda margens, bordas, padding nem
/// larguras do pai (valores iniciais); as propriedades herdadas
/// (`border-collapse`, `border-spacing`, `caption-side`) vêm do elemento
/// em `node`.
final class TableStyles {
  /// Lê de [styled]; `vw`/`vh` sobre [viewportWidth] × [viewportHeight].
  TableStyles(
    this.styled, {
    required this.viewportWidth,
    required this.viewportHeight,
    this.markerWidth,
  });

  /// Largura do marcador de um item de lista, com o espaço que o separa do
  /// texto; `null` = marcadores não contam.
  final double Function(BlockBox item)? markerWidth;

  /// O estilo do capítulo.
  final StyledDocument styled;

  /// As tabelas já olhadas: se o conteúdo de alguma célula delas, ou das de
  /// dentro, pode sair da célula ([TableLayouter._spillsOver]).
  final Map<TableBox, bool> _spilling = Map.identity();

  /// Largura da página, base de `vw`.
  final double viewportWidth;

  /// Altura da página, base de `vh`.
  final double viewportHeight;

  /// Estilo próprio de [box]; `null` numa caixa anônima.
  ComputedStyle? own(LayoutBox box) =>
      box.style < 0 ? null : styled.styles[box.style];

  /// Estilo de onde ler as propriedades herdadas de [box]: o próprio ou,
  /// numa caixa anônima, o do elemento em `node`.
  ComputedStyle? inherited(LayoutBox box) {
    if (box.style >= 0) return styled.styles[box.style];
    final node = box.node;
    if (node < 0 || node >= styled.elementStyles.length) return null;
    final index = styled.elementStyles[node];
    return index < 0 ? null : styled.styles[index];
  }

  /// Comprimento [v] em px com `%` sobre [percentBase]; NaN = `auto`.
  double length(CssValue v, double percentBase) => resolveLength(
    v,
    percentBase: percentBase,
    viewportWidth: viewportWidth,
    viewportHeight: viewportHeight,
  );
}

/// Um lado de borda resolvido.
final class TableBorder {
  /// Borda de [width] px e estilo [style] (id de `CssKeywords`), com a cor
  /// do lado no estilo [styleRef] (índice em `StyledDocument.styles` da
  /// caixa vencedora — célula, linha ou tabela; −1 = nenhuma). Sem cor
  /// (N2): a cor sai da `ChapterColors`.
  ///
  /// [owner] identifica a caixa vencedora (célula, linha ou tabela). Trechos
  /// vizinhos só se juntam com a mesma borda inteira (`==`, inclusive o
  /// dono): a mesma caixa tem um só estilo — a mesma cor sob qualquer tema
  /// —, e a divisão em trechos não depende de cor (nem de dois estilos
  /// serem internados juntos por terem as mesmas cores).
  const TableBorder(this.width, this.style, this.styleRef, {this.owner = -1});

  /// Sem borda.
  static const TableBorder none = TableBorder(0, CssKeywords.none, -1);

  /// Largura em px (0 com `none`/`hidden`).
  final double width;

  /// Estilo (`CssKeywords.solid`, `CssKeywords.hidden`...).
  final int style;

  /// Estilo dono da cor, ou −1.
  final int styleRef;

  /// Caixa vencedora (opaco: tipo e índice), ou −1.
  final int owner;

  @override
  bool operator ==(Object other) =>
      other is TableBorder &&
      other.width == width &&
      other.style == style &&
      other.styleRef == styleRef &&
      other.owner == owner;

  @override
  int get hashCode => Object.hash(width, style, styleRef, owner);

  @override
  String toString() =>
      'TableBorder($width, ${CssKeywords.nameOf(style)}, estilo $styleRef)';
}

/// Trecho contínuo de uma linha da grade com a mesma borda vencedora.
final class TableBorderSegment {
  /// Trecho da linha [line] da grade, de [start] a [end] (exclusivo; em
  /// linhas da tabela num segmento vertical, em colunas num horizontal).
  const TableBorderSegment(this.line, this.start, this.end, this.border);

  /// Linha da grade (vertical: `0..colunas`; horizontal: `0..linhas`).
  final int line;

  /// Primeira linha da tabela (vertical) ou coluna (horizontal).
  final int start;

  /// Fim exclusivo.
  final int end;

  /// A borda vencedora (largura > 0, ou estilo `hidden`).
  final TableBorder border;

  @override
  String toString() => 'TableBorderSegment($line, $start..$end, $border)';
}

/// Bordas do modelo colapsado (`border-collapse: collapse`): as
/// vencedoras, em trechos contínuos por linha da grade — memória linear
/// no número de células, linhas e colunas, não na área da grade. Onde não
/// há trecho não há borda.
final class TableCollapsedBorders {
  TableCollapsedBorders._(
    this.rows,
    this.columns,
    this.columnLineWidths,
    this.rowLineWidths,
    this.verticalSegments,
    this.horizontalSegments,
    this._vIndex,
    this._hIndex,
  );

  /// Linhas da grade.
  final int rows;

  /// Colunas da grade.
  final int columns;

  /// Largura de cada linha vertical da grade (`columns + 1`): a maior
  /// borda vencedora ao longo dela.
  final List<double> columnLineWidths;

  /// Largura de cada linha horizontal da grade (`rows + 1`).
  final List<double> rowLineWidths;

  /// Trechos verticais (para a pintura), por linha da grade e por início.
  final List<TableBorderSegment> verticalSegments;

  /// Trechos horizontais, por linha da grade e por início.
  final List<TableBorderSegment> horizontalSegments;

  final Int32List _vIndex;
  final Int32List _hIndex;

  /// Borda vertical na linha [row] da tabela, sobre a linha vertical
  /// [line] da grade (`0 ≤ line ≤ columns`).
  TableBorder vertical(int row, int line) =>
      _find(verticalSegments, _vIndex[line], _vIndex[line + 1], row);

  /// Borda horizontal na linha horizontal [line] da grade
  /// (`0 ≤ line ≤ rows`), sobre a coluna [column].
  TableBorder horizontal(int line, int column) =>
      _find(horizontalSegments, _hIndex[line], _hIndex[line + 1], column);

  /// Índices `[from, to)` em [verticalSegments] dos trechos da linha
  /// vertical [line] da grade (`0 ≤ line ≤ columns`), por início.
  (int, int) verticalRange(int line) => (_vIndex[line], _vIndex[line + 1]);

  /// Índices `[from, to)` em [horizontalSegments] dos trechos da linha
  /// horizontal [line] da grade (`0 ≤ line ≤ rows`), por início.
  (int, int) horizontalRange(int line) => (_hIndex[line], _hIndex[line + 1]);

  static TableBorder _find(
    List<TableBorderSegment> list,
    int from,
    int to,
    int at,
  ) {
    var lo = from;
    var hi = to;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (list[mid].end <= at) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo < to && list[lo].start <= at) return list[lo].border;
    return TableBorder.none;
  }
}

/// Geometria de uma tabela, nas coordenadas da caixa da tabela (com a
/// legenda).
final class TableGeometry {
  TableGeometry._(
    this._rowspans,
    this._bottomInsets, {
    required this.columnWidths,
    required this.rowHeights,
    required this.cellRects,
    required this.contentRects,
    required this.cells,
    required this.cellRows,
    required this.cellColumns,
    required this.rowTops,
    required this.width,
    required this.height,
    required this.gridRect,
    required this.captionRect,
    required this.collapsedBorders,
    required this.squeezed,
    required this.enlargeableWidth,
  });

  /// Largura de cada coluna: a da caixa da célula (borda incluída) no
  /// modelo separado; no colapsado, a distância entre os centros das
  /// linhas da grade.
  final List<double> columnWidths;

  /// Altura de cada linha, no mesmo sentido de [columnWidths].
  final List<double> rowHeights;

  /// Caixa (borda incluída; no colapsado, de centro a centro das linhas
  /// da grade) de cada célula de [cells].
  final List<LayoutRect> cellRects;

  /// Área do conteúdo de cada célula, já deslocada pelo `vertical-align`
  /// e com a altura medida do conteúdo.
  final List<LayoutRect> contentRects;

  /// As células posicionadas, linha a linha na ordem da árvore (células
  /// fora da grade ficam de fora).
  final List<TableCellBox> cells;

  /// Linha da grade de cada célula de [cells] (em ordem crescente).
  final List<int> cellRows;

  /// Primeira coluna de cada célula de [cells].
  final List<int> cellColumns;

  /// Topo das células de cada linha.
  final List<double> rowTops;

  /// Largura da caixa da tabela.
  final double width;

  /// Altura da tabela com a legenda.
  final double height;

  /// Caixa da tabela sem a legenda.
  final LayoutRect gridRect;

  /// Caixa da legenda; `null` sem legenda.
  final LayoutRect? captionRect;

  /// Bordas vencedoras no modelo colapsado; `null` no separado.
  final TableCollapsedBorders? collapsedBorders;

  /// As colunas ficaram abaixo das larguras mínimas
  /// ([TableLayouter.squeezed]).
  final bool squeezed;

  /// A largura natural da tabela ([TableLayouter.naturalWidth]), se vale a
  /// pena ampliá-la; senão, `null`.
  final double? enlargeableWidth;

  final Int32List _rowspans;

  /// Do fim do conteúdo (sem a folga do `vertical-align`) ao fim da caixa:
  /// padding e borda (ou meia linha) de baixo.
  final Float64List _bottomInsets;
}

/// Faz as três fases do [TableLayouter] com funções de medida: larguras
/// intrínsecas por [measure] (não chamada no layout `fixed`), alturas por
/// [cellHeight] na largura final de cada célula e a legenda por
/// [captionHeight] (ausente → altura 0).
///
/// Para tabelas aninhadas sem recursão, use o [TableLayouter] direto.
TableGeometry layoutTable(
  TableBox table,
  double availableWidth, {
  required TableStyles styles,
  required TableCellMeasure measure,
  required TableCellHeight cellHeight,
  TableCaptionHeight? captionHeight,
}) {
  final t = TableLayouter(table, styles);
  if (t.needsIntrinsicWidths) {
    for (var i = 0; i < t.cellCount; i++) {
      final m = measure(t.cellAt(i));
      t.setIntrinsicWidths(i, m.min, m.max);
    }
  }
  t.resolveWidths(availableWidth);
  for (var i = 0; i < t.cellCount; i++) {
    t.setCellContentHeight(i, cellHeight(t.cellAt(i), t.cellContentWidth(i)));
  }
  final caption = table.caption;
  return t.finish(
    captionHeight: caption != null && captionHeight != null
        ? captionHeight(caption, t.width)
        : 0,
  );
}

/// O menor padding lateral de célula a que uma tabela que não cabe chega, do
/// lado em que uma borda separa o texto da coluna vizinha, em px: o da folha
/// padrão.
const double _kMinBorderedPadding = 1;

/// O mesmo do lado sem borda, em `em` da célula: cerca de 6 px entre os
/// textos de duas colunas a 16 px, para não parecerem um só.
const double _kMinOpenPadding = 0.2;

/// Até quantas tabelas, uma dentro da outra, [TableLayouter] olha numa célula
/// para saber quanto o padding dela pode ceder; com mais, a tabela não cede.
/// Cada tabela olha as de dentro: sem limite, o trabalho cresceria com o
/// quadrado da profundidade, que o livro escolhe.
const int _kMaxNestedTables = 8;

/// Tentativas de devolver padding às células depois de a tabela caber.
const int _kYieldSteps = 3;

/// Sobra, em px, que não vale outra tentativa.
const double _kYieldSlack = 0.5;

double _sum(Float64List values) {
  var sum = 0.0;
  for (final v in values) {
    sum += v;
  }
  return sum;
}

double _nonNegative(double v) => v.isFinite && v > 0 ? v : 0;

int _keyword(ComputedStyle? s, int property, int fallback) {
  if (s == null) return fallback;
  final v = s[property];
  return v is CssKeyword ? v.id : fallback;
}

/// Precedência de estilo no colapso (CSS 2.1 §17.6.2.1).
int _styleRank(int style) => switch (style) {
  CssKeywords.doubleKeyword => 8,
  CssKeywords.solid => 7,
  CssKeywords.dashed => 6,
  CssKeywords.dotted => 5,
  CssKeywords.ridge => 4,
  CssKeywords.outset => 3,
  CssKeywords.groove => 2,
  CssKeywords.inset => 1,
  _ => 0,
};

/// Lados na ordem de `PageInsets`/`BoxDecorationItem`.
const int _top = 0, _right = 1, _bottom = 2, _left = 3;

const List<(int, int)> _borderProps = [
  (PropertyId.borderTopWidth, PropertyId.borderTopStyle),
  (PropertyId.borderRightWidth, PropertyId.borderRightStyle),
  (PropertyId.borderBottomWidth, PropertyId.borderBottomStyle),
  (PropertyId.borderLeftWidth, PropertyId.borderLeftStyle),
];

const List<int> _paddingProps = [
  PropertyId.paddingTop,
  PropertyId.paddingRight,
  PropertyId.paddingBottom,
  PropertyId.paddingLeft,
];

/// Bordas e paddings de um conjunto de caixas, 4 lados por caixa.
final class _Sides {
  /// Lados de [count] caixas do tipo [kind] (0 células, 1 linhas, 2 a
  /// tabela), para a identidade do dono ([TableBorder.owner]).
  _Sides(int count, this.kind)
    : width = Float64List(count * 4),
      style = Int32List(count * 4),
      styleRef = Int32List(count * 4),
      padding = Float64List(count * 4);

  final int kind;
  final Float64List width;
  final Int32List style;

  /// Dono do lado [index] (`index ~/ 4` é a caixa).
  int ownerOf(int index) => (index ~/ 4) * 3 + kind;

  /// Estilo da caixa (dono da cor do lado), ou −1.
  final Int32List styleRef;

  final Float64List padding;

  /// Lê os lados da caixa [box], de estilo [styleIndex] (−1 = nenhum).
  void read(int box, int styleIndex, TableStyles styles) {
    final s = styleIndex < 0 ? null : styles.styled.styles[styleIndex];
    for (var side = 0; side < 4; side++) {
      final i = box * 4 + side;
      if (s == null) {
        style[i] = CssKeywords.none;
        styleRef[i] = -1;
        continue;
      }
      final (w, st) = _borderProps[side];
      final kw = _keyword(s, st, CssKeywords.none);
      style[i] = kw;
      width[i] = kw == CssKeywords.none || kw == CssKeywords.hidden
          ? 0
          : _nonNegative(styles.length(s[w], double.nan));
      styleRef[i] = styleIndex;
      padding[i] = _nonNegative(
        styles.length(s[_paddingProps[side]], double.nan),
      );
    }
  }
}

/// Trechos de cada linha vertical da grade com borda, por linhas da tabela.
final class _ColumnRules {
  _ColumnRules(int lines) : _spans = List.filled(lines, null);

  /// Por linha da grade: início e fim (exclusivo) alternados, em ordem e sem
  /// trechos que se toquem.
  final List<List<int>?> _spans;

  /// Acrescenta `[start, end)` a [line]; [start] não diminui entre chamadas.
  void add(int line, int start, int end) {
    final spans = _spans[line] ??= [];
    if (spans.isNotEmpty && start <= spans.last) {
      if (end > spans.last) spans.last = end;
    } else {
      spans
        ..add(start)
        ..add(end);
    }
  }

  /// A borda cobre `[start, end)` de [line] por inteiro.
  bool covers(int line, int start, int end) {
    final spans = _spans[line];
    if (spans == null) return false;
    var lo = 0;
    var hi = spans.length ~/ 2;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (spans[mid * 2 + 1] < end) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo * 2 < spans.length && spans[lo * 2] <= start;
  }
}

/// Layout de uma tabela em fases explícitas (ver a biblioteca).
///
/// Uso: [setIntrinsicWidths] de cada célula (se [needsIntrinsicWidths]),
/// [resolveWidths], [setCellContentHeight] de cada célula e [finish].
final class TableLayouter {
  /// Prepara [table]: posiciona as células na grade e, no modelo
  /// colapsado, resolve as bordas vencedoras.
  ///
  /// Com [enlarged], as larguras em px da tabela, das colunas e das células
  /// não contam, e o layout `fixed` vale como `auto`: a tabela tem a largura
  /// do conteúdo.
  TableLayouter(this.table, this.styles, {this.enlarged = false}) {
    final ts = styles.own(table);
    final inh = styles.inherited(table);
    _columns = table.columnCount < 0 ? 0 : table.columnCount;
    _rows = table.rows.length;
    _collapse =
        _keyword(inh, PropertyId.borderCollapse, CssKeywords.separate) ==
        CssKeywords.collapse;
    if (!_collapse && inh != null) {
      final spacing = inh[PropertyId.borderSpacing];
      if (spacing is CssList && spacing.items.length == 2) {
        _hs = _hsDeclared = _nonNegative(
          styles.length(spacing.items[0], double.nan),
        );
        _vs = _nonNegative(styles.length(spacing.items[1], double.nan));
      }
    }
    final caption = table.caption;
    _captionBottom =
        caption != null &&
        _keyword(
              styles.inherited(caption),
              PropertyId.captionSide,
              CssKeywords.top,
            ) ==
            CssKeywords.bottom;
    _tableStyle = ts;
    _tableSides = _Sides(1, 2)..read(0, table.style, styles);
    _fixed =
        !enlarged &&
        _keyword(ts, PropertyId.tableLayout, CssKeywords.auto) ==
            CssKeywords.fixed &&
        ts != null &&
        ts[PropertyId.width] is! CssKeyword;
    _placeCells();
    if (_collapse) {
      _collapseBorders();
    } else {
      _separateInsets();
    }
  }

  /// A tabela.
  final TableBox table;

  /// Leitura de estilo.
  final TableStyles styles;

  /// A tabela é mostrada ampliada.
  final bool enlarged;

  late final int _columns;
  late final int _rows;
  late final bool _collapse;
  late final bool _captionBottom;

  /// A legenda fica embaixo da tabela (`caption-side: bottom`).
  bool get captionBottom => _captionBottom;
  late final bool _fixed;
  late final ComputedStyle? _tableStyle;
  late final _Sides _tableSides;
  double _hs = 0;

  /// O padding e a borda da esquerda e da direita do estilo (reduzíveis).
  (double, double, double, double)? _padDeclared;

  /// O `border-spacing` horizontal do estilo ([_hs] pode ser reduzido).
  double _hsDeclared = 0;

  /// A menor largura em que a tabela cabe sem transbordar: a moldura
  /// (borda e padding; meias linhas no modelo colapsado) e cada coluna no
  /// piso — a mínima dela até 1em ([_em]; 1 px no layout fixo), sem
  /// espaçamento (que [resolveWidths] pode reduzir).
  double get fitMinimum {
    final frame = _overheadH - (_collapse ? 0 : (_columns + 1) * _hs);
    return frame + _columnFloor();
  }

  /// Soma do piso das colunas: a mínima de cada uma até 1em ([_em]); 1 px
  /// por coluna no layout fixo.
  double _columnFloor() {
    if (_columns <= 0) return 0;
    if (_fixed) return _columns.toDouble();
    _columnBounds();
    final em = _em;
    var floor = 0.0;
    for (final m in _colMin!) {
      floor += m < em ? m : em;
    }
    return floor;
  }

  /// [resolveWidths] encolheu as colunas abaixo das larguras mínimas (a
  /// tabela não cabia): as células quebram em qualquer ponto.
  bool get squeezed => _squeezed;
  bool _squeezed = false;

  /// [resolveWidths] reduziu o padding ou o `border-spacing` horizontal
  /// para a tabela caber na área (vale um `layout.contentLimited` nela).
  bool get spacingLimited => _spacingLimited;
  bool _spacingLimited = false;

  /// Mesmo encolhida até 1em por coluna, a tabela passa da área (vale um
  /// `layout.oversizedContent` na tabela: o que passa da página é recortado).
  bool get overflowing => _overflowing;
  bool _overflowing = false;

  /// 1em da tabela (o `font-size` dela; 16 sem estilo).
  double get _em {
    final ts = _tableStyle;
    if (ts == null) return 16;
    final v = styles.length(ts[PropertyId.fontSize], double.nan);
    return v.isFinite && v > 0 ? v : 16;
  }

  double _vs = 0;

  final List<TableCellBox> _cells = [];
  late final Int32List _cellRow;
  late final Int32List _cellCol;
  late final Int32List _colspan;
  late final Int32List _rowspan;
  late final _Sides _cellSides;

  /// Recuos do conteúdo de cada célula (4 por célula, lados como em
  /// [_Sides]): borda + padding (separado) ou meia linha + padding.
  late final Float64List _inset;

  late final Float64List _minW;
  late final Float64List _maxW;
  late final Float64List _contentH;

  // Colapsado.
  Float64List? _lineV;
  Float64List? _lineH;
  TableCollapsedBorders? _borders;

  // Colunas.
  Float64List? _colMin;
  Float64List? _colMax;
  Float64List? _colWidth;
  Float64List? _colX;
  double _width = 0;

  /// Células posicionadas.
  int get cellCount => _cells.length;

  /// A célula [index] (ordem de [cellCount]).
  TableCellBox cellAt(int index) => _cells[index];

  /// `false` no layout `fixed` (as larguras não dependem do conteúdo).
  bool get needsIntrinsicWidths => !_fixed;

  /// Informa as larguras intrínsecas do conteúdo da célula [index];
  /// valores não finitos ou negativos valem 0 e `max < min` vale `min`.
  void setIntrinsicWidths(int index, double min, double max) {
    final lo = _nonNegative(min);
    final hi = _nonNegative(max);
    _minW[index] = lo;
    _maxW[index] = hi < lo ? lo : hi;
    _colMin = null;
  }

  /// Larguras intrínsecas da caixa da tabela (para o shrink-to-fit de
  /// quem a contém), depois de [setIntrinsicWidths].
  ({double min, double max}) get intrinsicWidths {
    final overhead = _overheadH;
    final ts = _tableStyle;
    final specified = ts == null || enlarged
        ? double.nan
        : _borderBoxWidth(styles.length(ts[PropertyId.width], double.nan));
    if (_fixed) {
      if (specified.isFinite) return (min: specified, max: specified);
      final widths = Float64List(_columns);
      _fixedColumns(widths, double.nan, 0);
      var sum = overhead;
      for (final w in widths) {
        sum += w;
      }
      return (min: sum, max: sum);
    }
    _columnBounds();
    final yielding = _pixels != null && !(_spills ??= _spillsOver());
    final min = overhead + _sum(yielding ? _yieldingMin! : _colMin!);
    var max = overhead + _sum(yielding ? _yieldingMax! : _colMax!);
    if (max < min) max = min;
    if (specified.isFinite) {
      final w = specified > min ? specified : min;
      return (min: w, max: w);
    }
    return (min: min, max: max);
  }

  /// Largura mínima da caixa da tabela só pelo conteúdo, sem as larguras
  /// declaradas (dela, das colunas e das células), depois de
  /// [setIntrinsicWidths]. No layout `fixed`, que não mede o conteúdo, só os
  /// espaços e as bordas.
  double get minContentWidth {
    var min = _overheadH;
    if (_fixed) return min;
    final (widths, _) = _bounds(declared: false, inset: _insetDeclared);
    for (final w in widths) {
      min += w;
    }
    return min;
  }

  /// Largura da caixa da tabela em que nenhuma célula quebra linha: o
  /// conteúdo, as bordas e os espaços do livro, sem as larguras declaradas e
  /// sem as reduções de [resolveWidths]. No layout `fixed`, que não mede o
  /// conteúdo, só as bordas e os espaços.
  double get naturalWidth {
    final hs = _hs;
    _hs = _hsDeclared;
    var width = _overheadH;
    // O padding e a borda do livro no lugar dos reduzidos.
    if (_padDeclared case (final pl, final pr, final bl, final br)) {
      final ts = _tableSides;
      width +=
          (pl - ts.padding[_left]) +
          (pr - ts.padding[_right]) +
          (bl - ts.width[_left]) +
          (br - ts.width[_right]);
    }
    if (!_fixed) {
      _columnBounds();
      final max = _anyDeclaredWidth
          ? _bounds(declared: false, inset: _insetDeclared).$2
          : _colMax!;
      for (final w in max) {
        width += w;
      }
    }
    _hs = hs;
    return width;
  }

  /// [naturalWidth] se vale a pena ampliar a tabela: é de dados (duas linhas
  /// e duas colunas com célula própria, sem `role` de diagramação nem link em
  /// metade das linhas), foi medida e está espremida ou recebeu bem menos que
  /// a largura natural.
  ///
  /// Uma tabela anônima não conta: o nó dela é o do bloco em volta, que não a
  /// identifica.
  double? _enlargeableWidth() {
    if (_rows < 2 ||
        _columns < 2 ||
        _fixed ||
        table.presentational ||
        table.mostlyLinks ||
        table.style < 0 ||
        _cells.isEmpty ||
        _cellRow.first == _cellRow.last) {
      return null;
    }
    // Com `colspan` em todas as linhas, a grade tem colunas que nenhuma
    // célula separa.
    var i = 0;
    while (i < _cellCol.length && _cellCol[i] == 0) {
      i++;
    }
    if (i == _cellCol.length) return null;
    final natural = naturalWidth;
    return _squeezed ||
            paddingYielded ||
            (natural > _width && natural >= _kEnlargeRatio * _width)
        ? natural
        : null;
  }

  /// Resolve as larguras das colunas em [availableWidth] (NaN ou negativo
  /// vale 0).
  void resolveWidths(double availableWidth) {
    final available = availableWidth.isNaN || availableWidth < 0
        ? 0.0
        : availableWidth;
    _squeezed = false;
    _spacingLimited = false;
    _overflowing = false;
    _yieldedInset = null;
    _hs = _hsDeclared;
    // Padding e borda da tabela que, com as colunas no piso, não cabem na
    // área: reduzidos — o padding primeiro, o da esquerda antes do da
    // direita (Task 21b, I2; a borda como a de um bloco, Ruling r6).
    if (!_collapse) {
      final pad = _tableSides.padding;
      final border = _tableSides.width;
      final declared = _padDeclared ??= (
        pad[_left],
        pad[_right],
        border[_left],
        border[_right],
      );
      pad[_left] = declared.$1;
      pad[_right] = declared.$2;
      border[_left] = declared.$3;
      border[_right] = declared.$4;
      var excess =
          _overheadH -
          (_columns > 0 ? (_columns + 1) * _hs : 0) +
          _columnFloor() -
          available;
      for (final (list, side) in [
        (pad, _left),
        (pad, _right),
        (border, _left),
        (border, _right),
      ]) {
        if (!(excess > 1e-6)) break;
        final v = list[side];
        if (v <= 0) continue;
        final t = excess < v ? excess : v;
        list[side] = v - t;
        excess -= t;
        _spacingLimited = true;
      }
    }
    // Espaçamento que não deixa as colunas no piso da área — a mínima de
    // cada uma até 1em ([_em]; 1 px por coluna no layout fixo): reduzido
    // (o conteúdo não pode sair da página — Task 21b, I2). Só transborda
    // se o piso sozinho não couber.
    if (!_collapse && _columns > 0 && _hs > 0) {
      final frame = _overheadH - (_columns + 1) * _hs;
      final room = available - frame - _columnFloor();
      if ((_columns + 1) * _hs > room + 1e-6) {
        _hs = room > 0 ? room / (_columns + 1) : 0;
        _spacingLimited = true;
      }
    }
    final overhead = _overheadH;
    final ts = _tableStyle;
    final specified = ts == null || enlarged
        ? double.nan
        : _borderBoxWidth(styles.length(ts[PropertyId.width], available));
    final widths = Float64List(_columns);
    final cap = available - overhead > 0 ? available - overhead : 0.0;
    if (_fixed && specified.isFinite) {
      final w = specified - overhead > cap ? cap + overhead : specified;
      _fixedColumns(widths, w, w - overhead);
    } else {
      _columnBounds();
      var colMin = _colMin!;
      var colMax = _colMax!;
      var sumMin = _sum(colMin);
      var sumMax = _sum(colMax);
      final percents = _percents == null || (_spills ??= _spillsOver())
          ? null
          : _percents;
      // Com `%`, as larguras em px das outras colunas também cedem.
      final pixels = percents == null ? null : _pixels;
      if (pixels != null) {
        colMin = _yieldingMin!;
        colMax = _yieldingMax!;
        sumMin = _sum(colMin);
        sumMax = _sum(colMax);
      }
      final wanted = percents == null || specified.isFinite
          ? sumMax
          : _percentTarget(percents, colMax, sumMax, cap);
      var target = specified.isFinite
          ? specified - overhead
          : (wanted < available - overhead ? wanted : available - overhead);
      if (target < sumMin) target = sumMin;
      // A tabela não cabe na área: abaixo da largura mínima, cada coluna
      // fica com a sua mínima até a parte igual da área, e o resto vai na
      // proporção do que falta a cada uma; as células quebram em qualquer
      // ponto ([squeezed]). Colunas estreitas não viram uma letra por linha
      // por causa de uma larga.
      if (target > cap) target = cap;
      var declaredFit = false;
      if (target < sumMin - 1e-6) {
        // Primeiro cedem as larguras declaradas; depois, o padding lateral
        // das células. Nos dois, as palavras ficam inteiras se couberem.
        declaredFit = _fitContent(widths, target);
        if (!declaredFit) {
          if (_yieldPadding(target) case (final min, final max)?) {
            colMin = min;
            colMax = max;
            sumMin = _sum(min);
            sumMax = _sum(max);
          } else if (pixels != null) {
            colMin = _colMin!;
            sumMin = _sum(colMin);
          }
        }
      }
      if (declaredFit) {
        // [widths] já está pronto.
      } else if (target < sumMin - 1e-6) {
        _squeezed = true;
        // Nenhuma coluna abaixo de 1em (a menos que a mínima dela seja
        // menor): mais estreita, o texto viraria uma letra por linha e o
        // capítulo, milhares de páginas. Se nem assim cabe, a tabela passa
        // da área como último recurso ([overflowing]).
        final em = _em;
        var share = target / _columns;
        if (share < em) share = em;
        var base = 0.0;
        var short = 0.0;
        for (var c = 0; c < _columns; c++) {
          widths[c] = colMin[c] < share ? colMin[c] : share;
          base += widths[c];
          short += colMin[c] - widths[c];
        }
        if (base > target + 1e-6) _overflowing = true;
        final rest = target - base;
        for (var c = 0; c < _columns; c++) {
          if (short > 0 && rest > 0) {
            widths[c] += rest * (colMin[c] - widths[c]) / short;
          }
        }
      } else if (percents != null) {
        _percentColumns(widths, target, percents, pixels, colMin, colMax);
      } else if (target <= sumMax) {
        final range = sumMax - sumMin;
        final extra = target - sumMin;
        for (var c = 0; c < _columns; c++) {
          widths[c] = range > 0
              ? colMin[c] + extra * (colMax[c] - colMin[c]) / range
              : colMin[c];
        }
      } else {
        final extra = target - sumMax;
        for (var c = 0; c < _columns; c++) {
          widths[c] = sumMax > 0
              ? colMax[c] + extra * colMax[c] / sumMax
              : colMax[c] + extra / _columns;
        }
      }
    }
    _colWidth = widths;
    final x = Float64List(_columns + 1);
    final lineV = _lineV;
    if (_collapse) {
      x[0] = lineV![0] / 2;
      for (var c = 0; c < _columns; c++) {
        x[c + 1] = x[c] + widths[c];
      }
      _width = x[_columns] + lineV[_columns] / 2;
    } else {
      final ts = _tableSides;
      final spacing = _columns > 0 ? _hs : 0.0;
      x[0] = ts.width[_left] + ts.padding[_left] + spacing;
      for (var c = 0; c < _columns; c++) {
        x[c + 1] = x[c] + widths[c] + _hs;
      }
      _width = x[_columns] + ts.padding[_right] + ts.width[_right];
    }
    _colX = x;
    _limitInsets();
  }

  /// O conteúdo de alguma célula, desta tabela ou das de dentro, pode sair do
  /// padding dela: a largura dele não acompanha a da célula. Ele só não cobre
  /// o texto vizinho nem sai da página conforme a largura das colunas, e os
  /// `%` não contam nessa tabela. Na dúvida, `true`. Não depende da largura
  /// dela.
  ///
  /// Cada caixa do capítulo é olhada uma vez, em qualquer profundidade: o que
  /// se sabe de cada tabela fica em [TableStyles._spilling].
  bool _spillsOver() {
    final known = styles._spilling;
    if (known[table] case final spills?) return spills;
    final found = [table];
    final outer = [0];
    final spilling = [false];
    // Cada caixa com o espaço que tem à esquerda e à direita até sair da
    // célula, e com a tabela dela (índice em [found]).
    final stack = <(LayoutBox, double, double, int)>[];

    void push(LayoutBox box, double left, double right, int at) {
      final inner = box is FloatBox ? box.content : box;
      final s = styles.own(inner);
      var l = left;
      var r = right;
      if (s != null) {
        if (!_followsWidth(inner, s)) spilling[at] = true;
        // O `%` conta só se negativo, sobre a maior largura possível.
        double margin(int property) {
          final v = styles.length(s[property], double.nan);
          if (v.isFinite) return v;
          final most = styles.length(s[property], styles.viewportWidth);
          return most < 0 ? most : 0;
        }

        l += margin(PropertyId.marginLeft);
        r += margin(PropertyId.marginRight);
        if (inner is BlockBox) {
          l += _nonNegative(
            styles.length(s[PropertyId.paddingLeft], double.nan),
          );
          r += _nonNegative(
            styles.length(s[PropertyId.paddingRight], double.nan),
          );
        }
      }
      stack.add((inner, l, r, at));
    }

    void pushCells(TableBox box, int at) {
      for (final row in box.rows) {
        for (final cell in row.cells) {
          final s = styles.own(cell);
          double padding(int property) => s == null
              ? 0
              : _nonNegative(styles.length(s[property], double.nan));
          stack.add((
            cell,
            padding(PropertyId.paddingLeft),
            padding(PropertyId.paddingRight),
            at,
          ));
        }
      }
      if (box.caption case final caption?) push(caption, 0, 0, at);
    }

    void pushInline(List<InlineSegment> segments, int at) {
      final rest = [segments];
      while (rest.isNotEmpty) {
        for (final segment in rest.removeLast()) {
          // O texto antes e depois dela na linha não deixa espaço certo.
          if (segment is AtomicSegment) push(segment.box, 0, 0, at);
          if (segment is RubySegment) rest.add(segment.base);
        }
      }
    }

    pushCells(table, 0);
    while (stack.isNotEmpty) {
      final (box, l, r, at) = stack.removeLast();
      debugOverhangVisits++;
      if (l < -1e-6 || r < -1e-6) spilling[at] = true;
      switch (box) {
        case TableBox():
          if (known[box] case final spills?) {
            if (spills) spilling[at] = true;
            continue;
          }
          found.add(box);
          outer.add(at);
          spilling.add(false);
          pushCells(box, found.length - 1);
        case BlockBox():
          if (styles.inherited(box) case final s?) {
            final indent = styles.length(
              s[PropertyId.textIndent],
              styles.viewportWidth,
            );
            final marker = _outsideMarker(box, s);
            final out = indent < -marker ? -indent : marker;
            final rtl =
                _keyword(s, PropertyId.direction, CssKeywords.ltr) ==
                CssKeywords.rtl;
            if (out > (rtl ? r : l) + 1e-6) spilling[at] = true;
          }
          for (final child in box.children) {
            if (child is InlineContentBox) {
              pushInline(child.segments, at);
            } else {
              push(child, l, r, at);
            }
          }
        default:
          break;
      }
    }
    // As de dentro vêm depois das de fora.
    for (var i = found.length - 1; i >= 0; i--) {
      if (spilling[i]) spilling[outer[i]] = true;
      known[found[i]] = spilling[i];
    }
    return spilling[0];
  }

  /// [_spillsOver], depois da primeira vez.
  bool? _spills;

  /// A largura de [box] (estilo [s]) acompanha a do espaço dela: nada em `%`
  /// que, com as margens, o padding e as bordas, possa passar dele. Em px não
  /// passa: a coluna nunca fica menor.
  bool _followsWidth(LayoutBox box, ComputedStyle s) {
    final own =
        _mostPercent(s[PropertyId.width]) > _mostPercent(s[PropertyId.minWidth])
        ? _mostPercent(s[PropertyId.width])
        : _mostPercent(s[PropertyId.minWidth]);
    if (own == 0) return true;
    if (own > 100) return false;
    // A mínima dela não conta o texto, que então transborda as colunas.
    if (box is TableBox &&
        _keyword(s, PropertyId.tableLayout, CssKeywords.auto) ==
            CssKeywords.fixed) {
      return false;
    }
    bool used(int property) => styles.length(s[property], 100).abs() > 0;
    if (used(PropertyId.marginLeft) || used(PropertyId.marginRight)) {
      return false;
    }
    if (_keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox) {
      return true;
    }
    bool border(int width, int style) {
      final kind = _keyword(s, style, CssKeywords.none);
      return kind != CssKeywords.none &&
          kind != CssKeywords.hidden &&
          used(width);
    }

    return !used(PropertyId.paddingLeft) &&
        !used(PropertyId.paddingRight) &&
        !border(PropertyId.borderLeftWidth, PropertyId.borderLeftStyle) &&
        !border(PropertyId.borderRightWidth, PropertyId.borderRightStyle);
  }

  /// O `%` de [v]; infinito se ele se soma a outra medida (`calc`), 0 sem `%`.
  static double _mostPercent(CssValue v) {
    if (v is! CssLength || v.percent == 0) return 0;
    return v.px == 0 && v.vw == 0 && v.vh == 0 ? v.percent : double.infinity;
  }

  /// A soma das colunas que uma tabela sem largura própria quer: a que dá a
  /// cada coluna com `%` ([percents]) o máximo dela e às outras, no resto, os
  /// delas; no mínimo [sumMax] e no máximo [cap].
  double _percentTarget(
    Float64List percents,
    Float64List colMax,
    double sumMax,
    double cap,
  ) {
    var wanted = sumMax;
    var left = 100.0;
    var others = 0.0;
    for (var c = 0; c < _columns; c++) {
      final p = percents[c];
      if (p > 0) {
        left -= p;
        final whole = colMax[c] * 100 / p;
        if (whole > wanted) wanted = whole;
      } else {
        others += colMax[c];
      }
    }
    if (others > 0) {
      final whole = left > 0 ? others * 100 / left : double.infinity;
      if (whole > wanted) wanted = whole;
    }
    return wanted < cap ? wanted : (cap.isFinite ? cap : sumMax);
  }

  /// Reparte [target] (ao menos a soma de [colMin]) entre as colunas. Primeiro
  /// as com `%` ([percents]) vão da mínima ao seu `%`; depois as com largura em
  /// px ([pixels]) e, por fim, as outras vão da mínima à máxima. A sobra é das
  /// outras; sem elas, das em px; sem nenhuma, das com `%`.
  void _percentColumns(
    Float64List widths,
    double target,
    Float64List percents,
    Float64List? pixels,
    Float64List colMin,
    Float64List colMax,
  ) {
    // 0: com `%`; 1: em px; 2: sem largura.
    int kindOf(int c) => percents[c] > 0
        ? 0
        : pixels != null && pixels[c] >= 0
        ? 1
        : 2;
    final count = [0, 0, 0];
    final range = [0.0, 0.0, 0.0]; // o que cada tipo pede acima da mínima
    final weight = [0.0, 0.0, 0.0]; // a sobra é na proporção dele
    double wanted(int c, int kind) {
      if (kind > 0) return colMax[c];
      final w = target * percents[c] / 100;
      return w > colMin[c] ? w : colMin[c];
    }

    var rest = target;
    for (var c = 0; c < _columns; c++) {
      final kind = kindOf(c);
      widths[c] = colMin[c];
      rest -= colMin[c];
      count[kind]++;
      range[kind] += wanted(c, kind) - colMin[c];
      weight[kind] += kind == 0 ? percents[c] : colMax[c];
    }
    for (var kind = 0; kind < 3 && rest > 0; kind++) {
      if (!(range[kind] > 0)) continue;
      final share = rest < range[kind] ? rest / range[kind] : 1.0;
      for (var c = 0; c < _columns; c++) {
        if (kindOf(c) != kind) continue;
        widths[c] += (wanted(c, kind) - colMin[c]) * share;
      }
      rest -= range[kind];
    }
    if (!(rest > 0)) return;
    final last = count[2] > 0
        ? 2
        : count[1] > 0
        ? 1
        : 0;
    for (var c = 0; c < _columns; c++) {
      if (kindOf(c) != last) continue;
      final own = last == 0 ? percents[c] : colMax[c];
      widths[c] += weight[last] > 0
          ? rest * own / weight[last]
          : rest / count[last];
    }
  }

  /// O padding da esquerda e o da direita das células, todos na mesma
  /// proporção, só até as palavras caberem em [target] ou até o piso
  /// ([_kMinBorderedPadding] ou [_kMinOpenPadding], mais o que o conteúdo usa,
  /// [_overhang]); o que já é menor fica. A proporção é a da tabela toda, para
  /// as células de uma coluna continuarem alinhadas. Os recuos novos vão para
  /// [_yieldedInset].
  ///
  /// Devolve os mínimos e máximos das colunas com eles: só do conteúdo se
  /// couber; senão, com as larguras declaradas, como em [_columnBounds].
  /// `null` se nenhuma célula tem o que ceder.
  (Float64List, Float64List)? _yieldPadding(double target) {
    if (!debugYieldsPadding) return null;
    final declared = _insetDeclared ??= Float64List.fromList(_inset);
    var least = _leastInset(declared, target, squeezed: false);
    if (least == null) return null;
    var bounds = _bounds(declared: false, inset: least);
    var sum = _sum(bounds.$1);
    if (sum > target + 1e-6) {
      // Vai faltar largura: o recuo dos blocos dentro das células também será
      // reduzido, e o que pende dele passa a usar o padding da célula.
      least = _leastInset(declared, target, squeezed: true);
      if (least == null) return null;
      _yieldedInset = least;
      return _bounds(declared: _anyDeclaredWidth, inset: least);
    }
    // A soma cresce com o padding em trechos retos, cada vez mais
    // inclinados: a corda até o padding inteiro para antes do ponto exato, e
    // repetida dali chega mais perto.
    final full = _sum(
      _anyDeclaredWidth
          ? _bounds(declared: false, inset: declared).$1
          : _colMin!,
    );
    var kept = 0.0;
    var inset = least;
    for (var step = 0; step < _kYieldSteps; step++) {
      if (target - sum < _kYieldSlack || full <= sum) break;
      final next = kept + (1 - kept) * (target - sum) / (full - sum);
      final tried = Float64List.fromList(least);
      for (var k = 0; k < tried.length; k++) {
        tried[k] += next * (declared[k] - least[k]);
      }
      final (min, max) = _bounds(declared: false, inset: tried);
      final width = _sum(min);
      // Com `colspan` que se cruzam, a soma pode passar um pouco.
      if (width > target + 1e-6) break;
      kept = next;
      inset = tried;
      sum = width;
      bounds = (min, max);
    }
    _yieldedInset = inset;
    return bounds;
  }

  /// Os recuos das células com o padding lateral no piso (ver
  /// [_yieldPadding]); `null` se nenhuma tem o que ceder. [squeezed]: como em
  /// [_overhang].
  ///
  /// Também `null` se o conteúdo de uma célula passa do padding dela para
  /// cima da vizinha: ali os textos já só não se cobrem por acaso, conforme
  /// as linhas quebram, e a tabela fica como o livro pediu.
  Float64List? _leastInset(
    Float64List declared,
    double target, {
    required bool squeezed,
  }) {
    final padding = _cellSides.padding;
    // O que o conteúdo usa do padding, por lado.
    Float64List? used;
    for (var i = 0; i < _cells.length; i++) {
      final overhang = _overhang(_cells[i], target, squeezed: squeezed);
      if (overhang == null) return null;
      final (outL, outR) = overhang;
      if (outL <= 0 && outR <= 0) continue;
      final l = i * 4 + _left;
      final r = i * 4 + _right;
      final c = _cellCol[i];
      if (c > 0 && outL > padding[l] + _hsForSpan + 1e-6 ||
          c + _colspan[i] < _columns && outR > padding[r] + _hsForSpan + 1e-6) {
        return null;
      }
      used ??= Float64List(_cells.length * 4);
      used[l] = outL;
      used[r] = outR;
    }
    Float64List? least;
    _ColumnRules? rules;
    for (var i = 0; i < _cells.length; i++) {
      final l = i * 4 + _left;
      final r = i * 4 + _right;
      if (padding[l] <= 0 && padding[r] <= 0) continue;
      final open = _kMinOpenPadding * _cellEm(_cells[i]);
      final lowest = open < _kMinBorderedPadding ? open : _kMinBorderedPadding;
      if (padding[l] <= lowest && padding[r] <= lowest) continue;
      rules ??= _columnRules();
      final row = _cellRow[i];
      final end = row + _rowspan[i];
      final c = _cellCol[i];
      double give(int side, int line) =>
          padding[side] -
          (rules!.covers(line, row, end) ? _kMinBorderedPadding : open) -
          (used == null ? 0 : used[side]);
      final giveL = give(l, c);
      final giveR = give(r, c + _colspan[i]);
      if (giveL <= 0 && giveR <= 0) continue;
      least ??= Float64List.fromList(declared);
      if (giveL > 0) least[l] -= giveL;
      if (giveR > 0) least[r] -= giveR;
    }
    return least;
  }

  /// 1em de [cell].
  double _cellEm(TableCellBox cell) {
    final s = styles.inherited(cell);
    if (s == null) return _em;
    final v = styles.length(s[PropertyId.fontSize], double.nan);
    return v.isFinite && v > 0 ? v : _em;
  }

  /// Onde há borda entre as colunas: a que o modelo colapsado põe, ou a das
  /// células de um lado e do outro e, nas pontas, a da tabela.
  ///
  /// Transparente também conta: o tema muda a cor sem refazer o layout.
  _ColumnRules _columnRules() {
    final rules = _ColumnRules(_columns + 1);
    if (_borders case final borders?) {
      for (final s in borders.verticalSegments) {
        if (s.border.width > 0) rules.add(s.line, s.start, s.end);
      }
      return rules;
    }
    bool ruled(_Sides s, int box, int side) => s.width[box * 4 + side] > 0;
    if (ruled(_tableSides, 0, _left)) rules.add(0, 0, _rows);
    if (ruled(_tableSides, 0, _right)) rules.add(_columns, 0, _rows);
    for (var i = 0; i < _cells.length; i++) {
      final row = _cellRow[i];
      final end = row + _rowspan[i];
      final c = _cellCol[i];
      if (ruled(_cellSides, i, _left)) rules.add(c, row, end);
      if (ruled(_cellSides, i, _right)) rules.add(c + _colspan[i], row, end);
    }
    return rules;
  }

  /// Quanto o conteúdo de [cell] avança sobre o padding dela, à esquerda e à
  /// direita: o marcador de lista de fora, o recuo pendurado (`text-indent`
  /// negativo) e as margens negativas dos blocos, menos o espaço que eles
  /// próprios dão. Esse padding não pode ceder: iria para cima da coluna ao
  /// lado.
  ///
  /// [squeezed]: as palavras não vão caber, e o layout da célula reduz as
  /// margens e o padding dos blocos dela; o espaço que eles dão não conta. O
  /// `%` negativo é sobre [width], a maior largura que a célula pode ter.
  /// `null` se há tabelas demais uma dentro da outra ([_kMaxNestedTables]).
  (double, double)? _overhang(
    TableCellBox cell,
    double width, {
    required bool squeezed,
  }) {
    var left = 0.0;
    var right = 0.0;
    double negative(ComputedStyle s, int property) {
      final v = styles.length(s[property], width);
      return v < 0 && v.isFinite ? v : 0;
    }

    // `%` positivo não conta: nas larguras mínimas ele vale 0.
    double positive(ComputedStyle s, int property) {
      if (squeezed) return 0;
      final v = styles.length(s[property], double.nan);
      return v > 0 && v.isFinite ? v : 0;
    }

    // Cada bloco com o começo e o fim do conteúdo dele na célula, e em
    // quantas tabelas de dentro está.
    final stack = <(LayoutBox, double, double, int)>[(cell, 0, 0, 0)];
    while (stack.isNotEmpty) {
      final (box, l, r, tables) = stack.removeLast();
      debugOverhangVisits++;
      if (l < -left) left = -l;
      if (r < -right) right = -r;
      if (box is TableBox) {
        // O padding das células de dentro cede por conta própria.
        if (tables == _kMaxNestedTables) return null;
        for (final row in box.rows) {
          final cells = row.cells;
          if (cells.isEmpty) continue;
          // Uma vez só, com os dois lados: duas dobrariam a cada tabela.
          if (cells.length == 1) {
            stack.add((cells.first, l, r, tables + 1));
            continue;
          }
          stack
            ..add((cells.first, l, double.infinity, tables + 1))
            ..add((cells.last, double.infinity, r, tables + 1));
        }
        if (box.caption case final caption?) {
          stack.add((caption, l, r, tables + 1));
        }
        continue;
      }
      if (box is! BlockBox) continue;
      final s = styles.inherited(box);
      if (s != null) {
        final indent = negative(s, PropertyId.textIndent);
        final marker = _outsideMarker(box, s);
        if (indent < 0 || marker > 0) {
          final out = marker > -indent ? marker : -indent;
          if (_keyword(s, PropertyId.direction, CssKeywords.ltr) ==
              CssKeywords.rtl) {
            if (r - out < -right) right = out - r;
          } else if (l - out < -left) {
            left = out - l;
          }
        }
      }
      for (final child in box.children) {
        final inner = child is FloatBox ? child.content : child;
        if (inner is InlineContentBox) continue;
        final c = styles.own(inner);
        if (c == null) {
          stack.add((inner, l, r, tables));
          continue;
        }
        var cl =
            l +
            negative(c, PropertyId.marginLeft) +
            positive(c, PropertyId.marginLeft);
        var cr =
            r +
            negative(c, PropertyId.marginRight) +
            positive(c, PropertyId.marginRight);
        if (inner is BlockBox) {
          cl += positive(c, PropertyId.paddingLeft);
          cr += positive(c, PropertyId.paddingRight);
        }
        stack.add((inner, cl, cr, tables));
      }
    }
    return (left, right);
  }

  /// Largura do marcador de fora do item de lista [box] (estilo [s]); 0 sem
  /// ele.
  double _outsideMarker(BlockBox box, ComputedStyle s) {
    final width = styles.markerWidth;
    final text = box.markerText;
    if (width == null ||
        text == null ||
        text.isEmpty ||
        box.kind != BlockKind.listItem ||
        _keyword(s, PropertyId.listStylePosition, CssKeywords.outside) ==
            CssKeywords.inside) {
      return 0;
    }
    return _nonNegative(width(box));
  }

  /// Os recuos das células depois de [_yieldPadding]; `null` = os do livro.
  Float64List? _yieldedInset;

  /// O padding lateral das células cedeu para a tabela caber.
  bool get paddingYielded => _yieldedInset != null;

  /// Células cujo recuo (borda e padding) da esquerda e da direita não deixa
  /// 1 px de conteúdo na coluna (`padding-left: 600px` numa coluna
  /// estreita): o recuo é reduzido — o da esquerda primeiro — e a célula
  /// entra em [limitedCells] (vale um `layout.contentLimited` nela).
  void _limitInsets() {
    final declared = _insetDeclared ??= Float64List.fromList(_inset);
    final yielded = _yieldedInset;
    _inset.setAll(0, yielded ?? declared);
    _limitedCells.clear();
    final x = _colX!;
    for (var i = 0; i < _cells.length; i++) {
      final c = _cellCol[i];
      final avail = x[c + _colspan[i]] - x[c] - (_collapse ? 0 : _hs);
      final l = i * 4 + _left;
      final r = i * 4 + _right;
      var excess = _inset[l] + _inset[r] - (avail - 1);
      if (!(excess > 1e-6)) {
        if (yielded != null &&
            (yielded[l] < declared[l] || yielded[r] < declared[r])) {
          _limitedCells.add(i);
        }
        continue;
      }
      final takeL = excess < _inset[l] ? excess : _inset[l];
      _inset[l] -= takeL;
      excess -= takeL;
      if (excess > 0) {
        _inset[r] = _inset[r] > excess ? _inset[r] - excess : 0;
      }
      _limitedCells.add(i);
    }
  }

  Float64List? _insetDeclared;

  /// Células com o recuo reduzido por [resolveWidths] (índices em
  /// `TableGeometry.cells`).
  List<int> get limitedCells => _limitedCells;
  final List<int> _limitedCells = [];

  /// Largura da caixa da tabela, depois de [resolveWidths].
  double get width => _width;

  /// Onde começa o conteúdo da célula [index] na caixa da tabela, depois de
  /// [resolveWidths] (a coluna mais o recuo da esquerda).
  double cellContentLeft(int index) =>
      _colX![_cellCol[index]] + _inset[index * 4 + _left];

  /// Largura do conteúdo da célula [index], depois de [resolveWidths].
  double cellContentWidth(int index) {
    final x = _colX!;
    final c = _cellCol[index];
    final w =
        x[c + _colspan[index]] -
        x[c] -
        (_collapse ? 0 : _hs) -
        _inset[index * 4 + _left] -
        _inset[index * 4 + _right];
    return w > 0 ? w : 0;
  }

  /// Informa a altura do conteúdo da célula [index] (medido em
  /// [cellContentWidth]); valores não finitos ou negativos valem 0. Um
  /// `height` absoluto da célula vale como mínimo.
  void setCellContentHeight(int index, double height) {
    var h = _nonNegative(height);
    final s = styles.own(_cells[index]);
    if (s != null) {
      var min = styles.length(s[PropertyId.height], double.nan);
      if (min.isFinite) {
        if (_keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
            CssKeywords.borderBox) {
          min -= _inset[index * 4 + _top] + _inset[index * 4 + _bottom];
        }
        if (min > h) h = min;
      }
    }
    _contentH[index] = h;
  }

  /// Monta a geometria, com a legenda de [captionHeight] px (acima ou
  /// abaixo conforme `caption-side`).
  TableGeometry finish({double captionHeight = 0}) {
    final caption = table.caption == null ? 0.0 : _nonNegative(captionHeight);
    final rows = _rows;
    final n = _cells.length;
    final rowH = Float64List(rows);
    for (var r = 0; r < rows; r++) {
      final s = styles.own(table.rows[r]);
      if (s == null) continue;
      final h = styles.length(s[PropertyId.height], double.nan);
      if (h.isFinite && h > 0) rowH[r] = h;
    }
    // Células de uma linha; as de rowspan agrupadas pela última linha.
    final headByEnd = Int32List(rows)..fillRange(0, rows, -1);
    final nextInEnd = Int32List(n);
    for (var i = 0; i < n; i++) {
      final need =
          _contentH[i] + _inset[i * 4 + _top] + _inset[i * 4 + _bottom];
      final r = _cellRow[i];
      if (_rowspan[i] == 1) {
        if (need > rowH[r]) rowH[r] = need;
      } else {
        final end = r + _rowspan[i] - 1;
        nextInEnd[i] = headByEnd[end];
        headByEnd[end] = i;
      }
    }
    final vs = _collapse ? 0.0 : _vs;
    final prefix = Float64List(rows + 1);
    for (var e = 0; e < rows; e++) {
      for (var i = headByEnd[e]; i >= 0; i = nextInEnd[i]) {
        final s = _cellRow[i];
        final region = prefix[e] - prefix[s] + rowH[e] + (e - s) * vs;
        final need =
            _contentH[i] + _inset[i * 4 + _top] + _inset[i * 4 + _bottom];
        if (need > region) rowH[e] += need - region;
      }
      prefix[e + 1] = prefix[e] + rowH[e];
    }
    // Posições verticais.
    final gridTop = _captionBottom ? 0.0 : caption;
    final y = Float64List(rows + 1);
    double gridBottom;
    if (_collapse) {
      final lineH = _lineH!;
      y[0] = gridTop + lineH[0] / 2;
      for (var r = 0; r < rows; r++) {
        y[r + 1] = y[r] + rowH[r];
      }
      gridBottom = y[rows] + lineH[rows] / 2;
    } else {
      final ts = _tableSides;
      y[0] = gridTop + ts.width[_top] + ts.padding[_top] + (rows > 0 ? vs : 0);
      for (var r = 0; r < rows; r++) {
        y[r + 1] = y[r] + rowH[r] + vs;
      }
      gridBottom = y[rows] + ts.padding[_bottom] + ts.width[_bottom];
    }
    final hs = _collapse ? 0.0 : _hs;
    final x = _colX!;
    final cellRects = List<LayoutRect>.filled(n, const LayoutRect(0, 0, 0, 0));
    final contentRects = List<LayoutRect>.filled(
      n,
      const LayoutRect(0, 0, 0, 0),
    );
    final bottomInsets = Float64List(n);
    for (var i = 0; i < n; i++) {
      final c = _cellCol[i];
      final r = _cellRow[i];
      final rect = LayoutRect(
        x[c],
        y[r],
        x[c + _colspan[i]] - x[c] - hs,
        y[r + _rowspan[i]] - y[r] - vs,
      );
      cellRects[i] = rect;
      final top = _inset[i * 4 + _top];
      final room = rect.height - top - _inset[i * 4 + _bottom];
      final h = _contentH[i];
      final align = _keyword(
        styles.own(_cells[i]),
        PropertyId.verticalAlign,
        CssKeywords.top,
      );
      var dy = switch (align) {
        CssKeywords.middle => (room - h) / 2,
        CssKeywords.bottom => room - h,
        _ => 0.0,
      };
      if (dy < 0) dy = 0;
      contentRects[i] = LayoutRect(
        rect.left + _inset[i * 4 + _left],
        rect.top + top + dy,
        cellContentWidth(i),
        h,
      );
      bottomInsets[i] = _inset[i * 4 + _bottom];
    }
    final gridRect = LayoutRect(0, gridTop, _width, gridBottom - gridTop);
    final LayoutRect? captionRect = table.caption == null
        ? null
        : LayoutRect(0, _captionBottom ? gridBottom : 0, _width, caption);
    return TableGeometry._(
      _rowspan,
      bottomInsets,
      columnWidths: List.unmodifiable(_colWidth!),
      rowHeights: List.unmodifiable(rowH),
      cellRects: List.unmodifiable(cellRects),
      contentRects: List.unmodifiable(contentRects),
      cells: List.unmodifiable(_cells),
      cellRows: List.unmodifiable(_cellRow),
      cellColumns: List.unmodifiable(_cellCol),
      rowTops: List.unmodifiable(Float64List.sublistView(y, 0, rows)),
      width: _width,
      height: gridBottom + (_captionBottom ? caption : 0),
      gridRect: gridRect,
      captionRect: captionRect,
      collapsedBorders: _borders,
      squeezed: _squeezed,
      enlargeableWidth: _enlargeableWidth(),
    );
  }

  // ------------------------------------------------------------- internos

  /// Posiciona as células na grade (como o `_fitGrid` do construtor de
  /// caixas).
  void _placeCells() {
    final busyUntil = Int32List(_columns);
    final rowList = <int>[];
    final colList = <int>[];
    final spanList = <int>[];
    final rspanList = <int>[];
    for (var r = 0; r < _rows; r++) {
      var col = 0;
      for (final cell in table.rows[r].cells) {
        while (col < _columns && busyUntil[col] > r) {
          col++;
        }
        if (col >= _columns) break;
        final cs = cell.colspan < 1
            ? 1
            : (cell.colspan > _columns - col ? _columns - col : cell.colspan);
        final rs = cell.rowspan < 1
            ? 1
            : (cell.rowspan > _rows - r ? _rows - r : cell.rowspan);
        _cells.add(cell);
        rowList.add(r);
        colList.add(col);
        spanList.add(cs);
        rspanList.add(rs);
        if (rs > 1) {
          for (var k = col; k < col + cs; k++) {
            busyUntil[k] = r + rs;
          }
        }
        col += cs;
      }
    }
    final n = _cells.length;
    _cellRow = Int32List.fromList(rowList);
    _cellCol = Int32List.fromList(colList);
    _colspan = Int32List.fromList(spanList);
    _rowspan = Int32List.fromList(rspanList);
    _cellSides = _Sides(n, 0);
    for (var i = 0; i < n; i++) {
      _cellSides.read(i, _cells[i].style, styles);
    }
    _inset = Float64List(n * 4);
    _minW = Float64List(n);
    _maxW = Float64List(n);
    _contentH = Float64List(n);
  }

  void _separateInsets() {
    final s = _cellSides;
    for (var i = 0; i < _inset.length; i++) {
      _inset[i] = s.width[i] + s.padding[i];
    }
  }

  /// Resolve as bordas vencedoras do modelo colapsado e os recuos das
  /// células. Varre as linhas da tabela com o dono de cada coluna e só
  /// visita o que muda em cada linha (células que começam ou terminam
  /// nela, mais as linhas externas da grade): tempo
  /// O(células + Σcolspan + linhas + colunas) e memória linear em células
  /// + linhas + colunas.
  void _collapseBorders() {
    final rows = _rows;
    final cols = _columns;
    final n = _cells.length;
    final rowSides = _Sides(rows, 1);
    for (var r = 0; r < rows; r++) {
      rowSides.read(r, table.rows[r].style, styles);
    }
    final cs = _cellSides;
    final ts = _tableSides;
    final lineV = Float64List(cols + 1);
    final lineH = Float64List(rows + 1);
    final vSegs = <TableBorderSegment>[];
    final hSegs = <TableBorderSegment>[];

    // Vencedora corrente de um segmento.
    var bw = 0.0;
    var bs = CssKeywords.none;
    var bc = -1;
    var bo = -1;
    var hidden = false;
    void reset() {
      bw = 0;
      bs = CssKeywords.none;
      bc = -1;
      bo = -1;
      hidden = false;
    }

    void offer(_Sides s, int index) {
      if (hidden) return;
      final st = s.style[index];
      if (st == CssKeywords.hidden) {
        hidden = true;
        bw = 0;
        bs = st;
        bc = -1;
        bo = -1;
        return;
      }
      if (st == CssKeywords.none) return;
      final w = s.width[index];
      if (w <= 0) return;
      if (w > bw || (w == bw && _styleRank(st) > _styleRank(bs))) {
        bw = w;
        bs = st;
        bc = s.styleRef[index];
        bo = s.ownerOf(index);
      }
    }

    // Acrescenta [start, end) da linha [line] da grade, juntando ao último
    // trecho se contíguo e de mesma borda (inclusive a caixa dona).
    void emit(List<TableBorderSegment> list, int line, int start, int end) {
      if (!hidden && bw <= 0) return;
      if (list.isNotEmpty) {
        final last = list.last;
        if (last.line == line &&
            last.end == start &&
            last.border.width == bw &&
            last.border.style == bs &&
            last.border.styleRef == bc &&
            last.border.owner == bo) {
          list[list.length - 1] = TableBorderSegment(
            line,
            last.start,
            end,
            last.border,
          );
          return;
        }
      }
      list.add(
        TableBorderSegment(
          line,
          start,
          end,
          TableBorder(bw, bs, bc, owner: bo),
        ),
      );
    }

    void verticalWinner(int left, int right, int line, int row) {
      reset();
      if (left == right && left >= 0) return;
      if (left >= 0) offer(cs, left * 4 + _right);
      if (right >= 0) offer(cs, right * 4 + _left);
      if (line == 0) {
        offer(rowSides, row * 4 + _left);
        offer(ts, _left);
      }
      if (line == cols) {
        offer(rowSides, row * 4 + _right);
        offer(ts, _right);
      }
    }

    // Células agrupadas pela linha em que terminam (exclusiva).
    final endHead = Int32List(rows + 1)..fillRange(0, rows + 1, -1);
    final endNext = Int32List(n);
    for (var i = 0; i < n; i++) {
      final end = _cellRow[i] + _rowspan[i];
      endNext[i] = endHead[end];
      endHead[end] = i;
    }
    final owner = Int32List(cols)..fillRange(0, cols, -1);
    final colStamp = Int32List(cols)..fillRange(0, cols, -1);
    final lineStamp = Int32List(cols + 1)..fillRange(0, cols + 1, -1);
    // Trecho vertical aberto de cada linha interna da grade.
    final openStart = Int32List(cols + 1);
    final openLeft = Int32List(cols + 1)..fillRange(0, cols + 1, -1);
    final openRight = Int32List(cols + 1)..fillRange(0, cols + 1, -1);
    // Linhas verticais externas: um trecho por linha da tabela (as bordas
    // de linha mudam a cada uma), juntados quando iguais.
    final outer0 = <TableBorderSegment>[];
    final outerN = <TableBorderSegment>[];
    final touched = <int>[];
    final above = <int>[];
    final touchedLines = <int>[];
    var first = 0;
    for (var r = 0; r <= rows; r++) {
      var last = first;
      while (last < n && _cellRow[last] == r) {
        last++;
      }
      touched.clear();
      touchedLines.clear();
      void touch(int c) {
        if (colStamp[c] == r) return;
        colStamp[c] = r;
        touched.add(c);
      }

      void touchLine(int l) {
        if (lineStamp[l] == r) return;
        lineStamp[l] = r;
        touchedLines.add(l);
      }

      if (r == 0 || r == rows) {
        for (var c = 0; c < cols; c++) {
          touch(c);
        }
      }
      for (var i = endHead[r]; i >= 0; i = endNext[i]) {
        for (var c = _cellCol[i]; c < _cellCol[i] + _colspan[i]; c++) {
          touch(c);
        }
      }
      for (var i = first; i < last; i++) {
        for (var c = _cellCol[i]; c < _cellCol[i] + _colspan[i]; c++) {
          touch(c);
        }
      }
      above.clear();
      for (final c in touched) {
        above.add(owner[c]);
      }
      // Donos da linha r: saem as células que terminam, entram as novas.
      for (var i = endHead[r]; i >= 0; i = endNext[i]) {
        final end = _cellCol[i] + _colspan[i];
        for (var c = _cellCol[i]; c < end; c++) {
          if (owner[c] == i) owner[c] = -1;
          touchLine(c);
        }
        touchLine(end);
      }
      for (var i = first; i < last; i++) {
        final end = _cellCol[i] + _colspan[i];
        for (var c = _cellCol[i]; c < end; c++) {
          owner[c] = i;
          touchLine(c);
        }
        touchLine(end);
      }
      // Horizontais da linha r da grade.
      for (var k = 0; k < touched.length; k++) {
        final c = touched[k];
        final up = above[k];
        final down = owner[c];
        reset();
        if (up != down || up < 0) {
          if (up >= 0) offer(cs, up * 4 + _bottom);
          if (down >= 0) offer(cs, down * 4 + _top);
          if (r > 0) offer(rowSides, (r - 1) * 4 + _bottom);
          if (r < rows) offer(rowSides, r * 4 + _top);
          if (r == 0) offer(ts, _top);
          if (r == rows) offer(ts, _bottom);
        }
        if (bw > lineH[r]) lineH[r] = bw;
        emit(hSegs, r, c, c + 1);
      }
      if (r == rows) break;
      // Verticais internas cujo par de donos muda na linha r.
      if (r == 0) {
        for (var l = 1; l < cols; l++) {
          openStart[l] = 0;
          openLeft[l] = owner[l - 1];
          openRight[l] = owner[l];
        }
      } else {
        for (final l in touchedLines) {
          if (l == 0 || l == cols) continue;
          final left = owner[l - 1];
          final right = owner[l];
          if (left == openLeft[l] && right == openRight[l]) continue;
          verticalWinner(openLeft[l], openRight[l], l, 0);
          if (bw > lineV[l]) lineV[l] = bw;
          emit(vSegs, l, openStart[l], r);
          openStart[l] = r;
          openLeft[l] = left;
          openRight[l] = right;
        }
      }
      verticalWinner(-1, cols > 0 ? owner[0] : -1, 0, r);
      if (bw > lineV[0]) lineV[0] = bw;
      emit(outer0, 0, r, r + 1);
      if (cols > 0) {
        verticalWinner(owner[cols - 1], -1, cols, r);
        if (bw > lineV[cols]) lineV[cols] = bw;
        emit(outerN, cols, r, r + 1);
      }
      first = last;
    }
    if (rows > 0) {
      for (var l = 1; l < cols; l++) {
        verticalWinner(openLeft[l], openRight[l], l, 0);
        if (bw > lineV[l]) lineV[l] = bw;
        emit(vSegs, l, openStart[l], rows);
      }
    }
    final vSorted = _sortSegments([...outer0, ...vSegs, ...outerN], cols + 1);
    final hSorted = _sortSegments(hSegs, rows + 1);
    _lineV = lineV;
    _lineH = lineH;
    _borders = TableCollapsedBorders._(
      rows,
      cols,
      List.unmodifiable(lineV),
      List.unmodifiable(lineH),
      List.unmodifiable(vSorted.$1),
      List.unmodifiable(hSorted.$1),
      vSorted.$2,
      hSorted.$2,
    );
    for (var i = 0; i < n; i++) {
      final c = _cellCol[i];
      final r = _cellRow[i];
      _inset[i * 4 + _top] = lineH[r] / 2 + cs.padding[i * 4 + _top];
      _inset[i * 4 + _bottom] =
          lineH[r + _rowspan[i]] / 2 + cs.padding[i * 4 + _bottom];
      _inset[i * 4 + _left] = lineV[c] / 2 + cs.padding[i * 4 + _left];
      _inset[i * 4 + _right] =
          lineV[c + _colspan[i]] / 2 + cs.padding[i * 4 + _right];
    }
  }

  /// Ordena [segs] por linha da grade (contagem; [lines] linhas) e por
  /// início dentro de cada uma, juntando trechos contíguos de mesma
  /// borda; devolve a lista e o índice do primeiro trecho de cada linha
  /// (`lines + 1` entradas).
  static (List<TableBorderSegment>, Int32List) _sortSegments(
    List<TableBorderSegment> segs,
    int lines,
  ) {
    final index = Int32List(lines + 1);
    for (final s in segs) {
      index[s.line + 1]++;
    }
    for (var l = 0; l < lines; l++) {
      index[l + 1] += index[l];
    }
    final fill = Int32List.fromList(index);
    final byLine = List<TableBorderSegment?>.filled(segs.length, null);
    for (final s in segs) {
      byLine[fill[s.line]++] = s;
    }
    final merged = <TableBorderSegment>[];
    final mergedIndex = Int32List(lines + 1);
    for (var l = 0; l < lines; l++) {
      mergedIndex[l] = merged.length;
      final part = [for (var k = index[l]; k < index[l + 1]; k++) byLine[k]!]
        ..sort((a, b) => a.start.compareTo(b.start));
      for (final s in part) {
        if (merged.length > mergedIndex[l]) {
          final last = merged.last;
          if (last.end == s.start && last.border == s.border) {
            merged[merged.length - 1] = TableBorderSegment(
              l,
              last.start,
              s.end,
              last.border,
            );
            continue;
          }
        }
        merged.add(s);
      }
    }
    mergedIndex[lines] = merged.length;
    return (merged, mergedIndex);
  }

  /// O que a tabela soma às colunas na horizontal: moldura (borda e
  /// padding, ou meias linhas externas) e espaçamentos.
  double get _overheadH {
    if (_collapse) {
      final lineV = _lineV!;
      return lineV[0] / 2 + lineV[_columns] / 2;
    }
    final ts = _tableSides;
    return ts.width[_left] +
        ts.padding[_left] +
        ts.padding[_right] +
        ts.width[_right] +
        (_columns > 0 ? (_columns + 1) * _hs : 0);
  }

  /// Converte o `width` [w] da tabela para a largura da caixa (a folha
  /// padrão usa `box-sizing: border-box` em `table`).
  double _borderBoxWidth(double w) {
    if (!w.isFinite) return double.nan;
    if (_keyword(_tableStyle, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox) {
      return w;
    }
    if (_collapse) {
      final lineV = _lineV!;
      return w + lineV[0] / 2 + lineV[_columns] / 2;
    }
    final ts = _tableSides;
    return w +
        ts.width[_left] +
        ts.padding[_left] +
        ts.padding[_right] +
        ts.width[_right];
  }

  /// `width` da célula [i] como largura da caixa dela; NaN = `auto`.
  double _cellOuterWidth(int i, double percentBase, Float64List insets) {
    final s = styles.own(_cells[i]);
    if (s == null) return double.nan;
    final w = styles.length(s[PropertyId.width], percentBase);
    if (!w.isFinite) return double.nan;
    if (_keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox) {
      return w < 0 ? 0 : w;
    }
    final outer = w + insets[i * 4 + _left] + insets[i * 4 + _right];
    return outer < 0 ? 0 : outer;
  }

  /// `width` do `<col>`/`<colgroup>` da coluna [c]; NaN = sem largura.
  double _columnWidth(int c, double percentBase) {
    final list = table.columnStyles;
    if (c >= list.length || list[c] < 0) return double.nan;
    final s = styles.styled.styles[list[c]];
    final w = styles.length(s[PropertyId.width], percentBase);
    return w.isFinite ? (w < 0 ? 0 : w) : double.nan;
  }

  /// Reduz as larguras declaradas das colunas em [widths] até a soma [target],
  /// cada uma na proporção do que passa do conteúdo dela; `false`, sem mexer,
  /// se nem o conteúdo cabe.
  bool _fitContent(Float64List widths, double target) {
    if (!_anyDeclaredWidth) return false;
    final (content, _) = _bounds(declared: false, inset: _insetDeclared);
    final min = _colMin!;
    var used = 0.0;
    var over = 0.0;
    for (var c = 0; c < _columns; c++) {
      used += content[c];
      if (min[c] > content[c]) over += min[c] - content[c];
    }
    if (used > target + 1e-6 || !(over > 1e-6)) return false;
    final share = (target - used) / over;
    for (var c = 0; c < _columns; c++) {
      final more = min[c] - content[c];
      widths[c] = more > 0 ? content[c] + more * share : content[c];
    }
    return true;
  }

  /// Alguma célula ou coluna declara a largura: a [_colMax] não é só a do
  /// conteúdo.
  bool _anyDeclaredWidth = false;

  /// O `%` de cada coluna no layout `auto` (0 = sem), com a soma até 100;
  /// `null` se nenhuma tem. Calculado com as [_colMax].
  Float64List? _percents;

  /// Só em tabela com `%` e larguras em px: a largura em px de cada coluna
  /// (−1 = sem), e as mínimas e máximas em que ela não conta como mínimo.
  Float64List? _pixels;
  Float64List? _yieldingMin;
  Float64List? _yieldingMax;

  /// Alguma coluna tem `%`.
  @visibleForTesting
  bool get debugHasPercents => _percents != null;

  /// O `width` em `%` de [s], limitado pelo `max-width` em `%`; 0 sem ele.
  static double _percentOf(ComputedStyle s) {
    double pure(CssValue v) =>
        v is CssLength && v.px == 0 && v.vw == 0 && v.vh == 0 && v.percent > 0
        ? v.percent
        : 0;
    final width = pure(s[PropertyId.width]);
    if (width == 0) return 0;
    final max = pure(s[PropertyId.maxWidth]);
    return max > 0 && max < width ? max : width;
  }

  /// Dá às colunas da célula [i] que ainda não têm `%` o que falta às outras
  /// para o [percent] dela, na proporção das máximas [colMax]; por igual se
  /// são 0.
  void _spreadPercent(
    int i,
    double percent,
    Float64List percents,
    Float64List colMax,
  ) {
    final start = _cellCol[i];
    final end = start + _colspan[i];
    var missing = percent;
    var sumMax = 0.0;
    var free = 0;
    for (var c = start; c < end; c++) {
      missing -= percents[c];
      if (percents[c] > 0) continue;
      sumMax += colMax[c];
      free++;
    }
    if (free == 0 || !(missing > 0)) return;
    for (var c = start; c < end; c++) {
      if (percents[c] > 0) continue;
      percents[c] = sumMax > 0 ? missing * colMax[c] / sumMax : missing / free;
    }
  }

  /// Corta os `%` da primeira coluna para a última, quando a soma chega a 100.
  static void _capPercents(Float64List percents) {
    var left = 100.0;
    for (var c = 0; c < percents.length; c++) {
      if (percents[c] > left) percents[c] = left;
      left -= percents[c];
    }
  }

  /// `false` mede a tabela sem [_yieldPadding], para comparar.
  @visibleForTesting
  static bool debugYieldsPadding = true;

  /// Caixas que [_overhang] visitou, somando todas as tabelas.
  @visibleForTesting
  static int debugOverhangVisits = 0;

  /// Passadas de [_bounds].
  @visibleForTesting
  int debugBoundsPasses = 0;

  void _columnBounds() {
    if (_colMin != null) return;
    _anyDeclaredWidth = false;
    _percents = null;
    final (min, max) = _bounds(
      declared: !enlarged,
      inset: _insetDeclared,
      percents: true,
    );
    _colMin = min;
    _colMax = max;
    _pixels = null;
    if (_percents != null && _anyDeclaredWidth) {
      final pixels = Float64List(_columns)..fillRange(0, _columns, -1);
      final (min, max) = _bounds(
        declared: true,
        inset: _insetDeclared,
        percents: true,
        pixels: pixels,
      );
      _pixels = pixels;
      _yieldingMin = min;
      _yieldingMax = max;
    }
  }

  /// Mínimos e máximos das colunas (layout `auto`): células de uma coluna
  /// (o `width` dela vira mínimo e preferido), depois o `width` das
  /// colunas (`<col>`), depois as células de `colspan` em ordem crescente
  /// de alcance, cada uma repartindo o excesso igualmente pelas colunas
  /// que cobre.
  /// Sem [declared], só o conteúdo: nenhum `width` conta. [inset]: os recuos
  /// das células (padrão: os correntes, [_inset]). Com [percents], guarda
  /// também o `%` das colunas em [_percents]. Com [pixels], as larguras em px
  /// vão para ele e não contam como mínimo, só como preferidas: a da coluna
  /// vale mais que o texto das células dela.
  (Float64List, Float64List) _bounds({
    required bool declared,
    Float64List? inset,
    bool percents = false,
    Float64List? pixels,
  }) {
    debugBoundsPasses++;
    final insets = inset ?? _inset;
    final cols = _columns;
    final colMin = Float64List(cols);
    final colMax = Float64List(cols);
    final n = _cells.length;
    final outMin = Float64List(n);
    final outMax = Float64List(n);
    // O `%` das colunas e o das células de colspan.
    Float64List? shares;
    Float64List? spanShares;
    // Ordenação por contagem do colspan (≤ colunas).
    final count = Int32List(cols + 2);
    for (var i = 0; i < n; i++) {
      final extra = insets[i * 4 + _left] + insets[i * 4 + _right];
      var min = _minW[i] + extra;
      var max = _maxW[i] + extra;
      final w = declared ? _cellOuterWidth(i, double.nan, insets) : double.nan;
      if (w.isFinite) {
        if (pixels == null) {
          if (w > min) min = w;
        } else if (_colspan[i] == 1 && w > pixels[_cellCol[i]]) {
          pixels[_cellCol[i]] = w;
        }
        max = w;
        _anyDeclaredWidth = true;
      } else if (percents) {
        final s = styles.own(_cells[i]);
        final p = s == null ? 0.0 : _percentOf(s);
        if (p > 0) {
          shares ??= Float64List(cols);
          if (_colspan[i] > 1) {
            (spanShares ??= Float64List(n))[i] = p;
          } else if (p > shares[_cellCol[i]]) {
            shares[_cellCol[i]] = p;
          }
        }
      }
      if (max < min) max = min;
      outMin[i] = min;
      outMax[i] = max;
      if (_colspan[i] == 1) {
        final c = _cellCol[i];
        if (min > colMin[c]) colMin[c] = min;
        if (max > colMax[c]) colMax[c] = max;
      } else {
        count[_colspan[i] + 1]++;
      }
    }
    final styled = table.columnStyles.length;
    for (var c = 0; (declared || percents) && c < styled && c < cols; c++) {
      final w = declared ? _columnWidth(c, double.nan) : double.nan;
      if (!w.isFinite) {
        final style = table.columnStyles[c];
        if (!percents || style < 0) continue;
        final p = _percentOf(styles.styled.styles[style]);
        if (p > 0 && p > (shares ??= Float64List(cols))[c]) shares[c] = p;
        continue;
      }
      _anyDeclaredWidth = true;
      if (pixels != null) {
        if (w > pixels[c]) pixels[c] = w;
        continue;
      }
      if (w > colMin[c]) colMin[c] = w;
      colMax[c] = w > colMin[c] ? w : colMin[c];
    }
    for (var c = 0; pixels != null && c < cols; c++) {
      if (pixels[c] >= 0) {
        colMax[c] = pixels[c] > colMin[c] ? pixels[c] : colMin[c];
      }
    }
    for (var k = 1; k < count.length; k++) {
      count[k] += count[k - 1];
    }
    final order = Int32List(count[cols + 1]);
    for (var i = 0; i < n; i++) {
      if (_colspan[i] > 1) order[count[_colspan[i]]++] = i;
    }
    for (final i in order) {
      final start = _cellCol[i];
      final span = _colspan[i];
      final end = start + span;
      if (spanShares != null && spanShares[i] > 0) {
        _spreadPercent(i, spanShares[i], shares!, colMax);
      }
      var sumMin = (span - 1) * _hsForSpan;
      var sumMax = sumMin;
      for (var c = start; c < end; c++) {
        sumMin += colMin[c];
        sumMax += colMax[c];
      }
      final addMin = outMin[i] > sumMin ? (outMin[i] - sumMin) / span : 0.0;
      final addMax = outMax[i] > sumMax ? (outMax[i] - sumMax) / span : 0.0;
      for (var c = start; c < end; c++) {
        colMin[c] += addMin;
        colMax[c] += addMax;
        if (colMax[c] < colMin[c]) colMax[c] = colMin[c];
      }
    }
    for (var c = 0; c < cols; c++) {
      if (colMax[c] < colMin[c]) colMax[c] = colMin[c];
    }
    if (shares != null) {
      _capPercents(shares);
      _percents = shares;
    }
    return (colMin, colMax);
  }

  double get _hsForSpan => _collapse ? 0 : _hs;

  /// Layout `fixed`: larguras dos `<col>`, depois as das células da
  /// primeira linha (nas colunas ainda livres); as colunas sem largura
  /// repartem o resto por igual; sem nenhuma livre, a sobra vai para
  /// todas.
  void _fixedColumns(Float64List widths, double tableWidth, double target) {
    final cols = _columns;
    if (cols == 0) return;
    final set = Uint8List(cols);
    var sumSet = 0.0;
    final declared = table.columnStyles.length < cols
        ? table.columnStyles.length
        : cols;
    for (var c = 0; c < declared; c++) {
      final w = _columnWidth(c, tableWidth);
      if (!w.isFinite) continue;
      widths[c] = w;
      set[c] = 1;
      sumSet += w;
    }
    for (var i = 0; i < _cells.length && _cellRow[i] == 0; i++) {
      final start = _cellCol[i];
      final span = _colspan[i];
      var free = true;
      for (var c = start; c < start + span && free; c++) {
        if (set[c] != 0) free = false;
      }
      if (!free) continue;
      final w = _cellOuterWidth(i, tableWidth, _insetDeclared ?? _inset);
      if (!w.isFinite) continue;
      var each = (w - (span - 1) * _hsForSpan) / span;
      if (each < 0) each = 0;
      for (var c = start; c < start + span; c++) {
        widths[c] = each;
        set[c] = 1;
        sumSet += each;
      }
    }
    var free = 0;
    for (var c = 0; c < cols; c++) {
      if (set[c] == 0) free++;
    }
    final rest = target - sumSet;
    if (free > 0) {
      final each = rest > 0 ? rest / free : 0.0;
      for (var c = 0; c < cols; c++) {
        if (set[c] == 0) widths[c] = each;
      }
    } else if (rest > 0) {
      for (var c = 0; c < cols; c++) {
        widths[c] += rest / cols;
      }
    }
  }
}

// ----------------------------------------------------------- fragmentação

/// Itens de uma célula mostrados num fragmento, e o pedaço da caixa dela.
///
/// O item `j` (de [firstLine] a `firstLine + lineCount − 1`, índices em
/// [TableCellLines]) é pintado com o topo em `dy + top(j)`, em y local do
/// fragmento.
final class TableCellPart {
  /// Parte da célula [cell].
  const TableCellPart({
    required this.cell,
    required this.firstLine,
    required this.lineCount,
    required this.dy,
    required this.boxTop,
    required this.boxBottom,
    this.starts = true,
    this.ends = true,
  });

  /// Índice da célula em `TableGeometry.cells`.
  final int cell;

  /// Primeiro item mostrado.
  final int firstLine;

  /// Quantos itens (pode ser 0: só o pedaço da caixa).
  final int lineCount;

  /// Deslocamento dos itens no fragmento (ver a classe).
  final double dy;

  /// Topo do pedaço da caixa da célula (fundo e bordas) no fragmento.
  final double boxTop;

  /// Fim do pedaço da caixa da célula no fragmento.
  final double boxBottom;

  /// A caixa da célula começa neste fragmento (borda de cima aqui).
  final bool starts;

  /// A caixa da célula termina neste fragmento (borda de baixo aqui).
  final bool ends;

  @override
  String toString() =>
      'TableCellPart($cell, itens $firstLine+$lineCount, dy $dy, '
      'caixa $boxTop..$boxBottom)';
}

/// Pedaço de uma linha da tabela num fragmento (para fundos de linha e
/// bordas colapsadas).
final class TableRowPart {
  /// Linha [row] de [top] a [bottom] (y local do fragmento).
  const TableRowPart(
    this.row,
    this.top,
    this.bottom, {
    this.starts = true,
    this.ends = true,
  });

  /// Índice da linha da tabela.
  final int row;

  /// Topo no fragmento.
  final double top;

  /// Fim no fragmento.
  final double bottom;

  /// A linha começa neste fragmento.
  final bool starts;

  /// A linha termina neste fragmento.
  final bool ends;

  @override
  String toString() => 'TableRowPart($row, $top..$bottom)';
}

/// Um fragmento da tabela: o que vai para um fragmentador (página), em y
/// local de 0 a [height].
///
/// Regra de pintura: tudo vem explícito. Cada célula visível tem uma
/// [TableCellPart] em [parts] (itens e pedaço de caixa); as linhas da
/// tabela visíveis estão em [rows]; a legenda e as bordas externas da
/// tabela, quando caem aqui, em [captionTop], [tableTop] e [tableBottom].
/// Um item (linha de texto ou bloco atômico) nunca cruza o fim do
/// fragmento: o que não cabe vai inteiro para o seguinte — salvo um item
/// mais alto que um fragmentador inteiro, posto sozinho no topo e
/// recortado. A união das partes de uma célula é o conteúdo inteiro dela,
/// em ordem e sem repetir.
final class TableFragment {
  const TableFragment._(
    this.height,
    this.parts,
    this.rows,
    this.captionTop,
    this.tableTop,
    this.tableBottom,
  );

  static const TableFragment _empty = TableFragment._(
    0,
    [],
    [],
    null,
    null,
    null,
  );

  /// Altura ocupada no fragmentador.
  final double height;

  /// Células visíveis.
  final List<TableCellPart> parts;

  /// Linhas da tabela visíveis.
  final List<TableRowPart> rows;

  /// Topo da legenda, se ela está neste fragmento.
  final double? captionTop;

  /// Topo da caixa da tabela (sem a legenda), se está neste fragmento.
  final double? tableTop;

  /// Fim da caixa da tabela, se está neste fragmento.
  final double? tableBottom;

  /// Se nada coube (a tabela inteira continua no próximo fragmentador).
  bool get isEmpty =>
      height == 0 &&
      parts.isEmpty &&
      rows.isEmpty &&
      captionTop == null &&
      tableTop == null &&
      tableBottom == null;
}

/// Fragmenta uma tabela já posicionada entre fragmentadores (páginas).
///
/// Trabalha numa coordenada de fluxo contínua (os fragmentadores são
/// intervalos seguidos dela) e põe linha da tabela após linha da tabela:
///
/// - uma linha da tabela que não cabe no resto do fragmentador vai inteira
///   para o próximo, salvo se for mais alta que [fragmentainerHeight] (ou
///   já estiver no topo): aí começa onde está e é partida;
/// - o conteúdo de cada célula é uma sequência de itens indivisíveis
///   ([cellLines]: linhas de texto e blocos atômicos). O item que cruzaria
///   o fim do fragmentador vai inteiro para o topo do próximo e os
///   seguintes vão junto, mantendo os intervalos; cada célula é cortada
///   no seu próprio limite;
/// - a linha da tabela termina no maior entre a altura natural dela e o
///   fim do conteúdo (mais o recuo de baixo) das células que terminam
///   nela, inclusive as de `rowspan` — nada transborda e as folgas dos
///   cortes não se acumulam;
/// - a legenda é indivisível.
///
/// Um `layout.oversizedContent` por linha da tabela (ou legenda) partida.
/// Término: toda chamada no topo de um fragmentador vazio põe ao menos uma
/// unidade (item, linha da tabela, moldura, legenda, fim da tabela) ou
/// consome altura; se não, uma salvaguarda encerra a tabela (com um
/// `layout.oversizedContent`) em vez de repetir fragmentos vazios.
/// Custo: linear nas células, linhas e itens, mais as células abertas por
/// fragmento.
final class TableFragmenter {
  /// Trabalho feito ([next], fases, células postas): medida determinística
  /// para testes e fuzz (Ruling T17c).
  int work = 0;

  /// Fragmentador de [geometry] em fragmentadores de altura
  /// [fragmentainerHeight] (a de uma página inteira, para decidir se uma
  /// linha da tabela cabe em alguma). [cellLines] é chamada uma vez por
  /// célula.
  TableFragmenter(
    this.geometry, {
    required this.cellLines,
    required double fragmentainerHeight,
    this.sink = const NullDiagnosticSink(),
    this.location,
    this.rowLocation,
    this.cellLocation,
  }) : _pageHeight = fragmentainerHeight.isFinite && fragmentainerHeight > 0
           ? fragmentainerHeight
           : double.infinity {
    final g = geometry;
    final rows = g.rowTops.length;
    final n = g.cells.length;
    _rowStart = Float64List(rows);
    _rowEnd = Float64List(rows);
    _unclosed = Int32List(rows);
    _rowFirst = Int32List(rows + 1);
    var i = 0;
    for (var r = 0; r <= rows; r++) {
      while (i < n && g.cellRows[i] < r) {
        i++;
      }
      _rowFirst[r] = i;
    }
    _lastHead = Int32List(rows)..fillRange(0, rows, -1);
    _lastNext = Int32List(n);
    for (var c = 0; c < n; c++) {
      final last = g.cellRows[c] + g._rowspans[c] - 1;
      _lastNext[c] = _lastHead[last];
      _lastHead[last] = c;
      _unclosed[last]++;
    }
    _next = Int32List(n);
    _shift = Float64List(n);
    _start = Float64List(n);
    _boxEnd = Float64List(n)..fillRange(0, n, double.nan);
    _items = List<List<(double, double)>?>.filled(n, null);
    final caption = g.captionRect;
    // Uma legenda de altura 0 (fonte de 1e-9 px) ainda tem conteúdo: sai
    // como as outras (Ruling T17c, P1 — tamanho ~0 não é vazio).
    if (caption != null) {
      _hasCaption = true;
      _captionHeight = caption.height;
      _captionAtTop = caption.top <= g.gridRect.top;
    }
    _compressed = Float64List(n);
    _cap = _kMaxRowPages * _pageHeight;
    for (var r = 0; r < rows; r++) {
      if (g.rowHeights[r] > _cap) {
        sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutOversizedContent,
            message:
                'table row taller than $_kMaxRowPages pages: '
                'limited',
            location: _locationOf(r),
          ),
        );
        break;
      }
    }
    // Tabela sem altura: nada a distribuir.
    if (!(g.height > 0)) _phase = 3;
  }

  /// A tabela.
  final TableGeometry geometry;

  /// Itens indivisíveis das células.
  final TableCellLines cellLines;

  /// Destino do `layout.oversizedContent`.
  final DiagnosticSink sink;

  /// Local dos diagnósticos (caminho do documento).
  final String? location;

  /// Local do diagnóstico da linha `row` da tabela (−1: a legenda) — o nó
  /// cortado; sem ele, [location].
  final String? Function(int row)? rowLocation;

  /// Local do diagnóstico da célula `cell` (índice em
  /// `TableGeometry.cells`) com um item recortado; sem ele, [location].
  final String? Function(int cell)? cellLocation;

  String? _locationOf(int row) => rowLocation?.call(row) ?? location;

  /// Células com item recortado já relatado.
  final Set<int> _clippedCells = {};

  final double _pageHeight;

  /// Teto da altura natural de uma linha ou célula ([_kMaxRowPages]).
  late final double _cap;
  double _captionHeight = 0;
  bool _hasCaption = false;
  bool _captionAtTop = false;

  late final Float64List _rowStart;
  late final Float64List _rowEnd;
  late final Int32List _unclosed;
  late final Int32List _rowFirst;
  late final Int32List _lastHead;
  late final Int32List _lastNext;
  late final Int32List _next;
  late final Float64List _shift;
  late final Float64List _start;
  late final Float64List _boxEnd;
  late final List<List<(double, double)>?> _items;

  /// Quanto a célula encolheu por sobras recortadas (desconta do mínimo
  /// natural dela).
  late final Float64List _compressed;

  /// 0 legenda de cima, 1 linhas, 2 legenda de baixo, 3 fim.
  int _phase = 0;

  /// Início do fragmentador seguinte, na coordenada de fluxo.
  double _pageStart = 0;

  /// Onde começa a próxima unidade (legenda ou linha da tabela).
  double _boundary = 0;
  int _row = 0;
  int _current = -1;
  double _gridTop = double.nan;
  double _gridBottom = double.nan;

  /// Início de uma linha empurrada para o próximo fragmentador (sem a
  /// moldura de antes); NaN fora disso.
  double _pushedStart = double.nan;
  double _captionStart = double.nan;
  final List<int> _placing = [];
  final List<int> _live = [];
  final List<int> _liveRows = [];
  int _reportedRow = -2;

  /// Contador de avanço: sobe a cada item, linha da tabela, moldura,
  /// legenda ou fronteira publicada. Uma chamada no topo que não consome
  /// altura nem move este contador encerra a tabela (salvaguarda de
  /// término; não deveria acontecer).
  int _progress = 0;

  /// Se a tabela inteira já foi distribuída.
  bool get done =>
      _phase == 3 && _live.isEmpty && _liveRows.isEmpty && _gridBottom.isNaN;

  List<(double, double)> _itemsOf(int cell) =>
      _items[cell] ??= _sanitize(cellLines(cell));

  static List<(double, double)> _sanitize(List<(double, double)> items) {
    final out = <(double, double)>[];
    for (final it in items) {
      if (!it.$1.isFinite || !it.$2.isFinite || it.$2 < it.$1) continue;
      // Ordem crescente: um item que voltaria para cima é ignorado.
      if (out.isNotEmpty && it.$1 < out.last.$1) continue;
      out.add(it);
    }
    return out;
  }

  /// Topo, na coordenada de fluxo, da origem do conteúdo de [cell].
  double _origin(int cell) =>
      _start[cell] +
      (geometry.contentRects[cell].top - geometry.cellRects[cell].top) +
      _shift[cell];

  /// Põe os itens de [cell] que cabem em `[f0, f1)`; o que cruza `f1` vai
  /// para o próximo fragmentador (ou fica, sozinho e recortado, se já está
  /// no topo de um fragmentador vazio). Devolve quantos pôs.
  int _place(int cell, double f0, double f1, bool atTop) {
    final items = _itemsOf(cell);
    var k = _next[cell];
    final first = k;
    while (k < items.length) {
      final top = _origin(cell) + items[k].$1;
      final bottom = _origin(cell) + items[k].$2;
      if (bottom <= f1 + _kBreakEpsilon) {
        k++;
        continue;
      }
      if (top >= f1 - _kBreakEpsilon) break;
      // No topo de um fragmentador, um item mais alto que um fragmentador
      // inteiro vai já (recortado) se é o primeiro da célula aqui, mesmo
      // abaixo do recuo da célula: empurrá-lo só deixaria um fragmento com
      // as bordas da célula e nada dentro (Fix round 1, I2).
      if (atTop &&
          (top <= f0 + _kBreakEpsilon ||
              (k == first && bottom - top > _pageHeight + _kBreakEpsilon))) {
        // Item mais alto que o fragmentador: vai sozinho, recortado; a
        // sobra recortada não ocupa espaço (os itens seguintes sobem).
        k++;
        final spill = bottom - f1;
        if (spill > _kBreakEpsilon && _clippedCells.add(cell)) {
          sink.report(
            Diagnostic(
              severity: DiagnosticSeverity.info,
              code: DiagnosticCodes.layoutOversizedContent,
              message: 'cell item taller than the page: clipped',
              location: cellLocation?.call(cell) ?? location,
            ),
          );
        }
        _shift[cell] -= spill;
        _compressed[cell] += spill;
        break;
      }
      _shift[cell] += f1 - top;
      break;
    }
    _next[cell] = k;
    return k - first;
  }

  /// No topo de um fragmentador em [f0]: se o próximo item de [cell] está
  /// mais de [_cap] (o teto de uma linha, 64 páginas) abaixo — vão de
  /// padding, margem ou linha de 1e6 px —, o vão não ocupa espaço e o item
  /// sobe para [f0], como a sobra recortada de [_place]. Sem isso a tabela
  /// seria percorrida página vazia a página vazia (Task 17: milhões de
  /// páginas num só passo).
  void _skipGap(int cell, double f0) {
    final items = _itemsOf(cell);
    final k = _next[cell];
    if (k >= items.length) return;
    final gap = _origin(cell) + items[k].$1 - f0;
    if (gap > _cap + _kBreakEpsilon) {
      _shift[cell] -= gap;
      _compressed[cell] += gap;
    }
  }

  /// A célula [cell] ainda não mostrou nada: se o primeiro item dela
  /// começaria acima de [floor] (o topo da página, na coordenada de fluxo),
  /// o conteúdo desce até ele (`layout.contentLimited` na célula).
  void _intoPage(int cell, double floor) {
    final items = _itemsOf(cell);
    if (items.isEmpty) return;
    final up = floor - (_origin(cell) + items.first.$1);
    if (!(up > _kBreakEpsilon)) return;
    _shift[cell] += up;
    if (_limitedCells.add(cell)) {
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutContentLimited,
          message:
              'negative margin that put cell content above the top of the '
              'page: reduced',
          location: cellLocation?.call(cell) ?? location,
        ),
      );
    }
  }

  /// Células já trazidas para a página por [_intoPage].
  final Set<int> _limitedCells = {};

  bool _itemsDone(int cell) => _next[cell] >= _itemsOf(cell).length;

  double _capped(double v) => v > _cap ? _cap : v;

  /// Altura natural da linha [r] (com o teto).
  double _rowHeight(int r) => _capped(geometry.rowHeights[r]);

  /// Fim da célula (sem esticar pela linha): o maior entre a altura
  /// natural e o fim do conteúdo mais o recuo de baixo.
  double _cellEnd(int cell) {
    var end =
        _start[cell] +
        _capped(geometry.cellRects[cell].height) -
        _compressed[cell];
    final items = _itemsOf(cell);
    if (items.isNotEmpty) {
      // O recuo de baixo (padding/borda) com o teto das linhas: uma sobra
      // de 1e9 px seria percorrida página a página (Task 17).
      final last =
          _origin(cell) + items.last.$2 + _capped(geometry._bottomInsets[cell]);
      if (last > end) end = last;
    }
    return end;
  }

  /// Fim da linha [r] se ela começar em [start], pelas células que
  /// terminam nela (infinito se uma delas, vinda de cima, ainda tem itens).
  double _rowEndAt(int r, double start) {
    final g = geometry;
    if (_lastHead[r] < 0) return start + _rowHeight(r);
    var end = start;
    for (var c = _lastHead[r]; c >= 0; c = _lastNext[c]) {
      final double e;
      if (g.cellRows[c] == r) {
        e = start + _capped(g.cellRects[c].bottom - g.rowTops[r]);
      } else if (!_itemsDone(c)) {
        return double.infinity;
      } else {
        e = _cellEnd(c);
      }
      if (e > end) end = e;
    }
    return end;
  }

  void _report(int row) {
    if (_reportedRow == row) return;
    _reportedRow = row;
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: row >= 0
            ? 'table row larger than the page split between the items '
                  'of its cells'
            : 'table caption larger than the page clipped',
        location: _locationOf(row),
      ),
    );
  }

  /// Salvaguarda de término: encerra a tabela que parou de avançar,
  /// publicando o fim dela, com um `layout.oversizedContent`.
  TableFragment _abandon(double f0) {
    sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'table fragmentation without progress stopped',
        location: location,
      ),
    );
    _phase = 3;
    _current = -1;
    _placing.clear();
    _live.clear();
    _liveRows.clear();
    _gridTop = double.nan;
    _gridBottom = double.nan;
    _captionStart = double.nan;
    return const TableFragment._(0, [], [], null, null, 0);
  }

  /// Distribui o próximo fragmento num fragmentador com [space] px livres.
  ///
  /// Se nada cabe e o fragmentador já tem conteúdo ([atTop] `false`),
  /// devolve um fragmento vazio ([TableFragment.isEmpty]) sem avançar: a
  /// tabela continua no próximo. No topo de um fragmentador vazio sempre
  /// avança.
  ///
  /// [above]: quanto do fragmentador fica acima do início deste fragmento
  /// (a página começa [above] px antes dele; padrão: nada acima). O
  /// conteúdo de uma célula que começa aqui nunca fica acima da página: uma
  /// margem negativa que o poria lá desce a célula, que cresce — a linha e
  /// as seguintes descem junto, e o corte as vê (Ruling T17e, I2).
  TableFragment next(double space, {required bool atTop, double above = 0}) {
    work++;
    if (done) return TableFragment._empty;
    final progressBefore = _progress;
    // Estado para desfazer uma legenda que ficaria sozinha no pé.
    final boundary0 = _boundary;
    final pushed0 = _pushedStart;
    var captionNow = false;
    var rowNow = false;
    final room = space.isFinite && space > 0 ? space : 0.0;
    final f0 = _pageStart;
    final f1 = f0 + (room > 0 ? room : (atTop ? 1.0 : 0.0));
    var placed = _live.isNotEmpty || _liveRows.isNotEmpty || !_gridBottom.isNaN;
    var frameTo = f0;
    final firstOf = <int, int>{};
    final dyOf = <int, double>{};
    final countOf = <int, int>{};

    final floor = f0 - (above.isFinite && above > 0 ? above : 0.0);
    void placeCell(int cell) {
      work++;
      if (_next[cell] == 0) _intoPage(cell, floor);
      if (atTop) _skipGap(cell, f0);
      firstOf[cell] = _next[cell];
      dyOf[cell] = _origin(cell) - f0;
      final n = _place(cell, f0, f1, atTop);
      countOf[cell] = (countOf[cell] ?? 0) + n;
      _progress += n;
    }

    // Células abertas continuam.
    for (final cell in _placing) {
      placeCell(cell);
    }
    _placing.removeWhere((c) {
      if (!_itemsDone(c)) return false;
      _unclosed[geometry.cellRows[c] + geometry._rowspans[c] - 1]--;
      return true;
    });

    bool atPageTop() => atTop && _boundary <= f0 + _kBreakEpsilon;

    // Unidade indivisível de [height] px (legenda): põe, empurra ou
    // recorta. Devolve null se empurrou ou se o fragmento sai vazio.
    bool? unit(double height) {
      final end = _boundary + height;
      if (end > f1 + _kBreakEpsilon && !atPageTop()) {
        if (height <= _pageHeight) {
          if (!placed) return null;
          if (_boundary < f1) _boundary = f1;
          return false;
        }
      }
      if (end > f1 + _kBreakEpsilon) _report(-1);
      return true;
    }

    var empty = false;
    loop:
    while (true) {
      work++;
      if (_current >= 0) {
        final r = _current;
        if (_unclosed[r] > 0) break;
        // A altura natural da linha já está nas células que terminam nela
        // (a caixa de uma célula de uma linha tem a altura da linha).
        var end = _lastHead[r] < 0
            ? _rowStart[r] + _rowHeight(r)
            : _rowStart[r];
        for (var c = _lastHead[r]; c >= 0; c = _lastNext[c]) {
          final e = _cellEnd(c);
          if (e > end) end = e;
        }
        for (var c = _lastHead[r]; c >= 0; c = _lastNext[c]) {
          _boxEnd[c] = end;
        }
        _rowEnd[r] = end;
        _boundary = end;
        _current = -1;
        _row = r + 1;
        _progress++;
        continue;
      }
      switch (_phase) {
        case 0:
          if (!_captionAtTop) {
            _phase = 1;
            _gridTop = _boundary;
            _progress++;
            continue;
          }
          final ok = unit(_captionHeight);
          if (ok == null) {
            empty = true;
            break loop;
          }
          if (!ok) break loop;
          _captionStart = _boundary;
          _boundary += _captionHeight;
          placed = true;
          captionNow = true;
          _phase = 1;
          _gridTop = _boundary;
          _progress++;
        case 1:
          final rows = geometry.rowTops.length;
          if (_row >= rows) {
            // Moldura de baixo (padding, espaçamento, borda) com o teto das
            // linhas: só espaço sem conteúdo, que de outro modo seria
            // percorrido página a página (Task 17: padding de 1e6 px).
            final frame = _capped(
              rows == 0
                  ? geometry.gridRect.height
                  : geometry.gridRect.bottom -
                        (geometry.rowTops[rows - 1] +
                            geometry.rowHeights[rows - 1]),
            );
            _gridBottom = _boundary + frame;
            _boundary = _gridBottom;
            _phase = 2;
            placed = true;
            _progress++;
            continue;
          }
          final r = _row;
          // Moldura antes da linha, com o teto das linhas (ver a de baixo).
          final leadIn = _capped(
            r == 0
                ? geometry.rowTops[0] - geometry.gridRect.top
                : geometry.rowTops[r] -
                      geometry.rowTops[r - 1] -
                      geometry.rowHeights[r - 1],
          );
          final start = _pushedStart.isNaN ? _boundary + leadIn : _pushedStart;
          final height = _rowHeight(r);
          // Altura que a linha ocupa de fato: a natural, ou menos se as
          // células de `rowspan` que terminam nela já passaram do fim dela.
          final rowEnd = _rowEndAt(r, start);
          final need = rowEnd - start < height ? rowEnd - start : height;
          // Uma linha que terminaria onde começa (altura 0, ou já coberta)
          // e começa no fim do fragmentador ainda cabe nele (senão o fim
          // dela, ou o da tabela, cairia sozinho num fragmento de altura 0
          // no seguinte).
          // Num fragmentador que já tem conteúdo e onde nada da tabela
          // saiu ainda, a regra é estrita mesmo para altura 0 (Carry T10:
          // senão sai um fragmento de altura 0 antes do topo da tabela).
          final strict = need > _kBreakEpsilon || (!placed && !atTop);
          final beyond = strict
              ? start >= f1 - _kBreakEpsilon
              : start > f1 + _kBreakEpsilon;
          if (beyond) {
            // A moldura antes da linha (borda, espaçamento) ocupa o resto
            // do fragmentador; a linha vem num seguinte.
            if (!placed && !atTop) {
              empty = true;
              break loop;
            }
            placed = true;
            if (f1 > frameTo) frameTo = f1;
            break loop;
          }
          final rowAtTop = atTop && start <= f0 + _kBreakEpsilon;
          final fits = start + need <= f1 + _kBreakEpsilon;
          if (!fits && !rowAtTop && height <= _pageHeight) {
            if (!placed && !atTop) {
              empty = true;
              break loop;
            }
            // Vai inteira para o topo do próximo (sem a moldura de antes,
            // que fica neste).
            placed = true;
            if (start > frameTo) frameTo = start;
            _pushedStart = f1;
            if (_boundary < f1) _boundary = f1;
            break loop;
          }
          _pushedStart = double.nan;
          if (!fits) _report(r);
          placed = true;
          rowNow = true;
          _progress++;
          _rowStart[r] = start;
          _current = r;
          _liveRows.add(r);
          for (var c = _rowFirst[r]; c < _rowFirst[r + 1]; c++) {
            _start[c] = start + geometry.cellRects[c].top - geometry.rowTops[r];
            _live.add(c);
            placeCell(c);
            if (_itemsDone(c)) {
              _unclosed[r + geometry._rowspans[c] - 1]--;
            } else {
              _placing.add(c);
            }
          }
        case 2:
          if (!_hasCaption || _captionAtTop) {
            _phase = 3;
            _progress++;
            break loop;
          }
          final ok = unit(_captionHeight);
          if (ok == null) {
            empty = true;
            break loop;
          }
          if (!ok) break loop;
          _captionStart = _boundary;
          _boundary += _captionHeight;
          _phase = 3;
          _progress++;
          break loop;
        default:
          break loop;
      }
    }
    // Legenda de cima nunca sozinha no pé de um fragmentador com conteúdo:
    // se nenhuma linha da tabela coube depois dela, vai junto para o
    // próximo.
    if (!empty && captionNow && !rowNow && _phase == 1 && !atTop) {
      _boundary = boundary0;
      _pushedStart = pushed0;
      _phase = 0;
      _gridTop = double.nan;
      _captionStart = double.nan;
      _current = -1;
      empty = true;
    }
    if (empty) return TableFragment._empty;

    // Monta o fragmento.
    var used = frameTo;
    final parts = <TableCellPart>[];
    for (final cell in _live) {
      final boxEnd = _boxEnd[cell];
      final bottom = boxEnd.isNaN || boxEnd > f1 ? f1 : boxEnd;
      final top = _start[cell] > f0 ? _start[cell] : f0;
      if (bottom > used) used = bottom;
      parts.add(
        TableCellPart(
          cell: cell,
          firstLine: firstOf[cell] ?? _next[cell],
          lineCount: countOf[cell] ?? 0,
          dy: dyOf[cell] ?? _origin(cell) - f0,
          boxTop: top - f0,
          boxBottom: (bottom < top ? top : bottom) - f0,
          starts: _start[cell] >= f0 - _kBreakEpsilon,
          ends: !boxEnd.isNaN && boxEnd <= f1 + _kBreakEpsilon,
        ),
      );
    }
    _live.removeWhere((c) {
      final e = _boxEnd[c];
      return !e.isNaN && e <= f1 + _kBreakEpsilon;
    });
    final rowParts = <TableRowPart>[];
    for (final r in _liveRows) {
      final end = r == _current ? double.nan : _rowEnd[r];
      final bottom = end.isNaN || end > f1 ? f1 : end;
      final top = _rowStart[r] > f0 ? _rowStart[r] : f0;
      if (bottom > used) used = bottom;
      rowParts.add(
        TableRowPart(
          r,
          top - f0,
          (bottom < top ? top : bottom) - f0,
          starts: _rowStart[r] >= f0 - _kBreakEpsilon,
          ends: !end.isNaN && end <= f1 + _kBreakEpsilon,
        ),
      );
    }
    _liveRows.removeWhere((r) {
      if (r == _current) return false;
      return _rowEnd[r] <= f1 + _kBreakEpsilon;
    });
    double? local(double y) =>
        !y.isNaN && y >= f0 - _kBreakEpsilon && y < f1 + _kBreakEpsilon
        ? (y > f0 ? y - f0 : 0)
        : null;
    final captionTop = _captionStart.isNaN ? null : local(_captionStart);
    if (captionTop != null) {
      final end = _captionStart + _captionHeight;
      if (end > used) used = end > f1 ? f1 : end;
    }
    final tableTop = _gridTop.isNaN || _gridTop >= f1 - _kBreakEpsilon
        ? null
        : local(_gridTop);
    // O fim da tabela sai no primeiro fragmento que o alcança (um fim
    // anterior a f0 sai no topo): nunca fica pendente.
    final tableBottom = _gridBottom.isNaN || _gridBottom > f1 + _kBreakEpsilon
        ? null
        : (_gridBottom > f0 ? _gridBottom - f0 : 0.0);
    if (!_gridBottom.isNaN && _gridBottom > used) {
      // A moldura de baixo continua nos fragmentos seguintes se passar.
      used = _gridBottom < f1 ? _gridBottom : f1;
    }
    if (tableTop != null && f0 + tableTop > used) used = f0 + tableTop;
    _pageStart = f1;
    // A legenda e o topo da tabela saem no fragmento em que começam.
    if (captionTop != null) _progress++;
    _captionStart = double.nan;
    if (tableTop != null) {
      _gridTop = double.nan;
      _progress++;
    }
    if (tableBottom != null) {
      _gridBottom = double.nan;
      _progress++;
    }
    if (atTop && used - f0 <= _kBreakEpsilon && _progress == progressBefore) {
      return _abandon(f0);
    }

    return TableFragment._(
      used - f0,
      parts,
      rowParts,
      captionTop,
      tableTop,
      tableBottom,
    );
  }
}
