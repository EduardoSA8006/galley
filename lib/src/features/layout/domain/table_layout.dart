/// Tabelas simples (CSS 2.1 §17, spec §8 "Tabelas simples"): larguras
/// `auto` e `fixed`, `colspan`/`rowspan`, bordas separadas e colapsadas,
/// altura das linhas, legenda e fragmentação entre linhas da tabela.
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
/// sem aninhamento. Todo o trabalho é linear no tamanho da grade
/// (linhas × colunas) mais a soma dos `colspan`; nada é recursivo.
///
/// Coordenadas: origem no canto superior esquerdo da caixa da tabela
/// (borda externa), com a legenda incluída; quem chama aplica margens e
/// alinhamento horizontal.
///
/// Simplificações (documentadas no relatório da tarefa): `%` em
/// `padding` e bordas de tabela e célula valem 0; `%` no `width` de
/// célula só vale no layout `fixed`; `vertical-align: baseline` alinha
/// pelo topo; bordas de grupos de linhas e de colunas (`<col>`) não
/// participam do colapso.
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

/// Epsilon das comparações de altura da fragmentação (acúmulo em
/// float32, plano: 0,01 px).
const double _kBreakEpsilon = 0.01;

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
  });

  /// O estilo do capítulo.
  final StyledDocument styled;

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
  /// Borda de [width] px, estilo [style] (id de `CssKeywords`) e cor
  /// [color] (`0xAARRGGBB`; −1 = `currentcolor` não resolvida).
  const TableBorder(this.width, this.style, this.color);

  /// Sem borda.
  static const TableBorder none = TableBorder(0, CssKeywords.none, -1);

  /// Largura em px (0 com `none`/`hidden`).
  final double width;

  /// Estilo (`CssKeywords.solid`, `CssKeywords.hidden`...).
  final int style;

  /// Cor `0xAARRGGBB`, ou −1.
  final int color;

  @override
  bool operator ==(Object other) =>
      other is TableBorder &&
      other.width == width &&
      other.style == style &&
      other.color == color;

  @override
  int get hashCode => Object.hash(width, style, color);

  @override
  String toString() =>
      'TableBorder($width, ${CssKeywords.nameOf(style)}, $color)';
}

/// Bordas do modelo colapsado (`border-collapse: collapse`): a vencedora
/// de cada segmento da grade.
final class TableCollapsedBorders {
  TableCollapsedBorders._(
    this.rows,
    this.columns,
    this.columnLineWidths,
    this.rowLineWidths,
    this._vWidth,
    this._vStyle,
    this._vColor,
    this._hWidth,
    this._hStyle,
    this._hColor,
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

  final Float64List _vWidth;
  final Int32List _vStyle;
  final Int32List _vColor;
  final Float64List _hWidth;
  final Int32List _hStyle;
  final Int32List _hColor;

  /// Segmento vertical na linha [row] da tabela, sobre a linha vertical
  /// [line] da grade (`0 ≤ line ≤ columns`).
  TableBorder vertical(int row, int line) {
    final i = row * (columns + 1) + line;
    return TableBorder(_vWidth[i], _vStyle[i], _vColor[i]);
  }

  /// Segmento horizontal na linha horizontal [line] da grade
  /// (`0 ≤ line ≤ rows`), sobre a coluna [column].
  TableBorder horizontal(int line, int column) {
    final i = line * columns + column;
    return TableBorder(_hWidth[i], _hStyle[i], _hColor[i]);
  }
}

/// Geometria de uma tabela, nas coordenadas da caixa da tabela (com a
/// legenda).
final class TableGeometry {
  TableGeometry._({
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

  /// Linha da grade de cada célula de [cells].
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

const List<(int, int, int)> _borderProps = [
  (
    PropertyId.borderTopWidth,
    PropertyId.borderTopStyle,
    PropertyId.borderTopColor,
  ),
  (
    PropertyId.borderRightWidth,
    PropertyId.borderRightStyle,
    PropertyId.borderRightColor,
  ),
  (
    PropertyId.borderBottomWidth,
    PropertyId.borderBottomStyle,
    PropertyId.borderBottomColor,
  ),
  (
    PropertyId.borderLeftWidth,
    PropertyId.borderLeftStyle,
    PropertyId.borderLeftColor,
  ),
];

const List<int> _paddingProps = [
  PropertyId.paddingTop,
  PropertyId.paddingRight,
  PropertyId.paddingBottom,
  PropertyId.paddingLeft,
];

/// Bordas e paddings de um conjunto de caixas, 4 lados por caixa.
final class _Sides {
  _Sides(int count)
    : width = Float64List(count * 4),
      style = Int32List(count * 4),
      color = Int32List(count * 4),
      padding = Float64List(count * 4);

  final Float64List width;
  final Int32List style;
  final Int32List color;
  final Float64List padding;

  void read(int box, ComputedStyle? s, TableStyles styles) {
    for (var side = 0; side < 4; side++) {
      final i = box * 4 + side;
      if (s == null) {
        style[i] = CssKeywords.none;
        color[i] = -1;
        continue;
      }
      final (w, st, c) = _borderProps[side];
      final kw = _keyword(s, st, CssKeywords.none);
      style[i] = kw;
      width[i] = kw == CssKeywords.none || kw == CssKeywords.hidden
          ? 0
          : _nonNegative(styles.length(s[w], double.nan));
      final cv = s[c];
      color[i] = switch (cv) {
        CssColor(:final argb) => argb,
        _ => switch (s[PropertyId.color]) {
          CssColor(:final argb) => argb,
          _ => -1,
        },
      };
      padding[i] = _nonNegative(
        styles.length(s[_paddingProps[side]], double.nan),
      );
    }
  }
}

/// Layout de uma tabela em fases explícitas (ver a biblioteca).
///
/// Uso: [setIntrinsicWidths] de cada célula (se [needsIntrinsicWidths]),
/// [resolveWidths], [setCellContentHeight] de cada célula e [finish].
final class TableLayouter {
  /// Prepara [table]: posiciona as células na grade e, no modelo
  /// colapsado, resolve as bordas vencedoras.
  TableLayouter(this.table, this.styles) {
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
        _hs = _nonNegative(styles.length(spacing.items[0], double.nan));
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
    _tableSides = _Sides(1)..read(0, ts, styles);
    _fixed =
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

  late final int _columns;
  late final int _rows;
  late final bool _collapse;
  late final bool _captionBottom;
  late final bool _fixed;
  late final ComputedStyle? _tableStyle;
  late final _Sides _tableSides;
  double _hs = 0;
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
    final specified = ts == null
        ? double.nan
        : _borderBoxWidth(styles.length(ts[PropertyId.width], double.nan));
    if (_fixed) {
      if (specified.isFinite) return (min: specified, max: specified);
      var sum = overhead;
      for (var i = 0; i < _cells.length && _cellRow[i] == 0; i++) {
        final w = _cellOuterWidth(i, double.nan);
        if (w.isFinite) sum += w;
      }
      return (min: sum, max: sum);
    }
    _columnBounds();
    var min = overhead;
    var max = overhead;
    for (var c = 0; c < _columns; c++) {
      min += _colMin![c];
      max += _colMax![c];
    }
    if (specified.isFinite) {
      final w = specified > min ? specified : min;
      return (min: w, max: w);
    }
    return (min: min, max: max);
  }

  /// Resolve as larguras das colunas em [availableWidth] (NaN ou negativo
  /// vale 0).
  void resolveWidths(double availableWidth) {
    final available = availableWidth.isNaN || availableWidth < 0
        ? 0.0
        : availableWidth;
    final overhead = _overheadH;
    final ts = _tableStyle;
    final specified = ts == null
        ? double.nan
        : _borderBoxWidth(styles.length(ts[PropertyId.width], available));
    final widths = Float64List(_columns);
    if (_fixed && specified.isFinite) {
      _fixedColumns(widths, specified, specified - overhead);
    } else {
      _columnBounds();
      final colMin = _colMin!;
      final colMax = _colMax!;
      var sumMin = 0.0;
      var sumMax = 0.0;
      for (var c = 0; c < _columns; c++) {
        sumMin += colMin[c];
        sumMax += colMax[c];
      }
      var target = specified.isFinite
          ? specified - overhead
          : (sumMax < available - overhead ? sumMax : available - overhead);
      if (target < sumMin) target = sumMin;
      if (target <= sumMax) {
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
  }

  /// Largura da caixa da tabela, depois de [resolveWidths].
  double get width => _width;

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
    }
    final gridRect = LayoutRect(0, gridTop, _width, gridBottom - gridTop);
    final LayoutRect? captionRect = table.caption == null
        ? null
        : LayoutRect(0, _captionBottom ? gridBottom : 0, _width, caption);
    return TableGeometry._(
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
    );
  }

  // ------------------------------------------------------------- internos

  /// Posiciona as células na grade (como o `_fitGrid` do construtor de
  /// caixas): custo O(linhas × colunas + células).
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
    _cellSides = _Sides(n);
    for (var i = 0; i < n; i++) {
      _cellSides.read(i, styles.own(_cells[i]), styles);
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
  /// células. Varre a grade linha a linha com o dono de cada coluna:
  /// O(linhas × colunas + soma dos `colspan`).
  void _collapseBorders() {
    final rows = _rows;
    final cols = _columns;
    final rowSides = _Sides(rows);
    for (var r = 0; r < rows; r++) {
      rowSides.read(r, styles.own(table.rows[r]), styles);
    }
    final cs = _cellSides;
    final ts = _tableSides;
    final vW = Float64List(rows * (cols + 1));
    final vS = Int32List(rows * (cols + 1));
    final vC = Int32List(rows * (cols + 1));
    final hW = Float64List((rows + 1) * cols);
    final hS = Int32List((rows + 1) * cols);
    final hC = Int32List((rows + 1) * cols);
    final lineV = Float64List(cols + 1);
    final lineH = Float64List(rows + 1);

    // Vencedora corrente de um segmento.
    var bw = 0.0;
    var bs = CssKeywords.none;
    var bc = -1;
    var hidden = false;
    void reset() {
      bw = 0;
      bs = CssKeywords.none;
      bc = -1;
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
        return;
      }
      if (st == CssKeywords.none) return;
      final w = s.width[index];
      if (w <= 0) return;
      if (w > bw || (w == bw && _styleRank(st) > _styleRank(bs))) {
        bw = w;
        bs = st;
        bc = s.color[index];
      }
    }

    final owner = Int32List(cols)..fillRange(0, cols, -1);
    final ownerEnd = Int32List(cols);
    final previous = Int32List(cols)..fillRange(0, cols, -1);
    var next = 0;
    for (var r = 0; r <= rows; r++) {
      for (var c = 0; c < cols; c++) {
        if (owner[c] >= 0 && ownerEnd[c] <= r) owner[c] = -1;
      }
      while (next < _cells.length && _cellRow[next] == r) {
        final end = _cellCol[next] + _colspan[next];
        for (var c = _cellCol[next]; c < end; c++) {
          owner[c] = next;
          ownerEnd[c] = r + _rowspan[next];
        }
        next++;
      }
      // Horizontais na linha r da grade.
      for (var c = 0; c < cols; c++) {
        final above = previous[c];
        final below = owner[c];
        reset();
        if (above != below || above < 0) {
          if (above >= 0) offer(cs, above * 4 + _bottom);
          if (below >= 0) offer(cs, below * 4 + _top);
          if (r > 0) offer(rowSides, (r - 1) * 4 + _bottom);
          if (r < rows) offer(rowSides, r * 4 + _top);
          if (r == 0) offer(ts, _top);
          if (r == rows) offer(ts, _bottom);
        }
        final i = r * cols + c;
        hW[i] = bw;
        hS[i] = bs;
        hC[i] = bc;
        if (bw > lineH[r]) lineH[r] = bw;
      }
      if (r == rows) break;
      // Verticais na linha r da tabela.
      for (var line = 0; line <= cols; line++) {
        final left = line > 0 ? owner[line - 1] : -1;
        final right = line < cols ? owner[line] : -1;
        reset();
        if (left != right || left < 0) {
          if (left >= 0) offer(cs, left * 4 + _right);
          if (right >= 0) offer(cs, right * 4 + _left);
          if (line == 0) offer(rowSides, r * 4 + _left);
          if (line == cols) offer(rowSides, r * 4 + _right);
          if (line == 0) offer(ts, _left);
          if (line == cols) offer(ts, _right);
        }
        final i = r * (cols + 1) + line;
        vW[i] = bw;
        vS[i] = bs;
        vC[i] = bc;
        if (bw > lineV[line]) lineV[line] = bw;
      }
      previous.setAll(0, owner);
    }
    _lineV = lineV;
    _lineH = lineH;
    _borders = TableCollapsedBorders._(
      rows,
      cols,
      List.unmodifiable(lineV),
      List.unmodifiable(lineH),
      vW,
      vS,
      vC,
      hW,
      hS,
      hC,
    );
    for (var i = 0; i < _cells.length; i++) {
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
  double _cellOuterWidth(int i, double percentBase) {
    final s = styles.own(_cells[i]);
    if (s == null) return double.nan;
    final w = styles.length(s[PropertyId.width], percentBase);
    if (!w.isFinite) return double.nan;
    if (_keyword(s, PropertyId.boxSizing, CssKeywords.contentBox) ==
        CssKeywords.borderBox) {
      return w < 0 ? 0 : w;
    }
    final outer = w + _inset[i * 4 + _left] + _inset[i * 4 + _right];
    return outer < 0 ? 0 : outer;
  }

  /// Mínimos e máximos das colunas (layout `auto`): células de uma coluna
  /// primeiro, depois as de `colspan` em ordem crescente de alcance, cada
  /// uma repartindo o excesso igualmente pelas colunas que cobre.
  void _columnBounds() {
    if (_colMin != null) return;
    final cols = _columns;
    final colMin = Float64List(cols);
    final colMax = Float64List(cols);
    final n = _cells.length;
    final outMin = Float64List(n);
    final outMax = Float64List(n);
    // Ordenação por contagem do colspan (≤ colunas).
    final count = Int32List(cols + 2);
    for (var i = 0; i < n; i++) {
      final extra = _inset[i * 4 + _left] + _inset[i * 4 + _right];
      final min = _minW[i] + extra;
      var max = _maxW[i] + extra;
      final w = _cellOuterWidth(i, double.nan);
      if (w.isFinite) max = w;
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
    _colMin = colMin;
    _colMax = colMax;
  }

  double get _hsForSpan => _collapse ? 0 : _hs;

  /// Layout `fixed`: larguras da primeira linha; as colunas sem largura
  /// repartem o resto por igual; sem nenhuma livre, a sobra vai para todas.
  void _fixedColumns(Float64List widths, double tableWidth, double target) {
    final cols = _columns;
    if (cols == 0) return;
    final set = Uint8List(cols);
    var sumSet = 0.0;
    for (var i = 0; i < _cells.length && _cellRow[i] == 0; i++) {
      final w = _cellOuterWidth(i, tableWidth);
      if (!w.isFinite) continue;
      final span = _colspan[i];
      var each = (w - (span - 1) * _hsForSpan) / span;
      if (each < 0) each = 0;
      for (var c = _cellCol[i]; c < _cellCol[i] + span; c++) {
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

/// Cortes seguros dentro de uma linha da tabela: [lines] são as caixas de
/// linha de texto `(top, bottom)` das células, relativas ao topo da linha
/// da tabela. Devolve, em ordem crescente e sem repetição, os `bottom`
/// que nenhuma outra caixa atravessa. O(L log L).
List<double> safeRowCuts(List<(double, double)> lines) {
  const eps = 1e-6;
  final valid = [
    for (final l in lines)
      if (l.$1.isFinite && l.$2.isFinite && l.$2 > l.$1) l,
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final bottoms = [for (final l in valid) l.$2]..sort();
  final out = <double>[];
  var k = 0;
  var maxBottom = double.negativeInfinity;
  for (final y in bottoms) {
    if (out.isNotEmpty && (y - out.last).abs() <= eps) continue;
    while (k < valid.length && valid[k].$1 < y - eps) {
      if (valid[k].$2 > maxBottom) maxBottom = valid[k].$2;
      k++;
    }
    if (maxBottom <= y + eps) out.add(y);
  }
  return out;
}

/// Fragmenta uma tabela já posicionada entre fragmentadores (páginas).
///
/// As unidades indivisíveis são a legenda e cada linha da tabela (o
/// espaçamento acima de uma linha vai com a anterior; a borda e o
/// espaçamento iniciais, com a primeira). Uma unidade maior que um
/// fragmentador inteiro é cortada entre linhas de texto das células
/// ([rowCuts]) — ou, sem corte que caiba, no limite do fragmentador —
/// com um `layout.oversizedContent` por unidade. Custo linear no número
/// de linhas da tabela e de cortes consultados.
final class TableFragmenter {
  /// Fragmentador de [geometry]. [rowCuts] devolve, em ordem crescente,
  /// as posições relativas a `rowTops[row]` onde a linha [row] pode ser
  /// cortada (por exemplo de [safeRowCuts]); só é chamada para linhas
  /// maiores que um fragmentador.
  TableFragmenter(
    this.geometry, {
    required this.rowCuts,
    this.sink = const NullDiagnosticSink(),
    this.location,
  }) {
    final g = geometry;
    final caption = g.captionRect;
    final starts = <double>[];
    final kinds = <int>[];
    void unit(double start, int kind) {
      starts.add(start);
      kinds.add(kind);
    }

    if (caption != null && caption.top == 0 && caption.height > 0) {
      unit(0, -1);
    }
    final rows = g.rowTops.length;
    if (rows == 0) {
      unit(g.gridRect.top, -2);
    }
    for (var r = 0; r < rows; r++) {
      unit(r == 0 ? g.gridRect.top : g.rowTops[r], r);
    }
    if (caption != null && caption.top > 0 && caption.height > 0) {
      unit(caption.top, -1);
    }
    // Só unidades de altura positiva.
    final bounds = <double>[];
    final unitKinds = <int>[];
    for (var i = 0; i < starts.length; i++) {
      final end = i + 1 < starts.length ? starts[i + 1] : g.height;
      if (end - starts[i] <= 1e-9) continue;
      bounds.add(starts[i]);
      unitKinds.add(kinds[i]);
    }
    if (bounds.isNotEmpty) bounds.add(g.height);
    _bounds = Float64List.fromList(bounds);
    _kinds = Int32List.fromList(unitKinds);
    _offset = bounds.isEmpty ? g.height : bounds.first;
  }

  /// A tabela.
  final TableGeometry geometry;

  /// Cortes possíveis dentro de uma linha (ver o construtor).
  final List<double> Function(int row) rowCuts;

  /// Destino do `layout.oversizedContent`.
  final DiagnosticSink sink;

  /// Local dos diagnósticos (caminho do documento).
  final String? location;

  late final Float64List _bounds;
  late final Int32List _kinds;
  int _unit = 0;
  late double _offset;
  int _reported = -1;
  int _cutsUnit = -1;
  List<double> _cuts = const [];
  int _cutIndex = 0;

  /// Posição já consumida, em y da tabela.
  double get offset => _offset;

  /// Se a tabela inteira já foi distribuída.
  bool get done => _unit >= _kinds.length;

  /// Avança por um fragmentador com [space] px livres e devolve o y da
  /// tabela onde este fragmento termina (o próximo começa ali).
  ///
  /// Se a próxima unidade não cabe e o fragmentador já tem conteudo
  /// ([atTop] `false`), devolve [offset] sem avançar: a tabela continua no
  /// próximo. No topo de um fragmentador vazio sempre avança (ao menos
  /// 1 px), cortando a unidade se preciso.
  double next(double space, {required bool atTop}) {
    if (done) return _offset;
    final room = space.isFinite && space > 0 ? space : 0.0;
    final limit = _offset + room + _kBreakEpsilon;
    var j = _unit;
    while (j < _kinds.length && _bounds[j + 1] <= limit) {
      j++;
    }
    if (j > _unit) {
      _unit = j;
      _offset = _bounds[j];
      return _offset;
    }
    if (!atTop) return _offset;
    // Unidade maior que um fragmentador inteiro: corte de último recurso.
    if (_reported != _unit) {
      _reported = _unit;
      sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutOversizedContent,
          message: _kinds[_unit] >= 0
              ? 'linha de tabela maior que a página cortada entre linhas '
                    'de texto'
              : 'parte de tabela maior que a página cortada',
          location: location,
        ),
      );
    }
    final hardLimit = _offset + (room > 1 ? room : 1);
    final row = _kinds[_unit];
    var best = double.nan;
    if (row >= 0) {
      if (_cutsUnit != _unit) {
        _cutsUnit = _unit;
        _cuts = rowCuts(row);
        _cutIndex = 0;
      }
      final base = geometry.rowTops[row];
      while (_cutIndex < _cuts.length) {
        final y = base + _cuts[_cutIndex];
        if (!y.isFinite || y <= _offset + _kBreakEpsilon) {
          _cutIndex++;
          continue;
        }
        if (y > hardLimit + _kBreakEpsilon) break;
        best = y;
        _cutIndex++;
      }
    }
    final end = _bounds[_unit + 1];
    var cut = best.isNaN ? hardLimit : best;
    if (cut >= end) {
      cut = end;
      _unit++;
    }
    _offset = cut;
    return cut;
  }
}
