/// Configuração de layout do leitor: tamanho da tela, modo de leitura,
/// margens e fontes de reserva (spec §8.1, §8.6).
library;

import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart';

/// How the book is laid out and navigated.
enum ReadingMode {
  /// One page per view.
  singlePage,

  /// Two regular pages side by side.
  spread,

  /// Continuous scrolling.
  ///
  /// A chapter is laid out as one continuous strip, with no fragmentation
  /// rules: a forced break becomes a 2em gap (of the root font) and floats
  /// are not deferred. The strip is cut into screen-height slices with
  /// invisible edges, only for virtualization, and consecutive chapters are
  /// separated by a 48 px gap.
  scroll,
}

/// Espaço vertical entre dois capítulos na rolagem contínua, em px.
const double kScrollChapterGap = 48.0;

/// As duas páginas de uma vista lado a lado (índices globais; `null` onde
/// não há página — a última sozinha no par).
final class Spread {
  /// Cria a vista.
  const Spread({required this.left, required this.right});

  /// Página à esquerda.
  final int? left;

  /// Página à direita.
  final int? right;

  @override
  bool operator ==(Object other) =>
      other is Spread && other.left == left && other.right == right;

  @override
  int get hashCode => Object.hash(left, right);

  @override
  String toString() => 'Spread($left, $right)';
}

/// Fração máxima da dimensão da página que a margem do `@page` da editora
/// pode impor (12,5%, decisão do plano).
const double kMaxPublisherMarginFraction = 0.125;

/// O que as células de uma tabela pedem, medido antes do layout dela
/// ampliada (`BookPaginator.measureTable`).
final class TableMeasures {
  /// Cria as medidas.
  const TableMeasures({
    required this.min,
    required this.max,
    required this.text,
  });

  /// A menor largura da caixa da tabela em que nenhuma palavra parte.
  final double min;

  /// A largura em que nenhuma célula quebra linha.
  final double max;

  /// As larguras mínima e máxima de cada caixa de texto da tabela: o layout
  /// da mesma árvore de caixas não as mede de novo.
  final Map<LayoutBox, (double, double)> text;
}

/// O fragmento é uma tabela mostrada na largura de que ela precisa
/// (`GalleyTableView`): na tabela da raiz não valem as larguras em px do
/// livro, as margens nem o `table-layout: fixed`.
final class EnlargedTable {
  /// Cria o modo; sem [measures], o layout mede as células.
  const EnlargedTable({required this.pageWidth, this.measures});

  /// Largura da página do livro, base de `vw`: não a da vista, que sai das
  /// medidas.
  final double pageWidth;

  /// As medidas das células.
  final TableMeasures? measures;

  @override
  bool operator ==(Object other) =>
      other is EnlargedTable &&
      other.pageWidth == pageWidth &&
      identical(other.measures, measures);

  @override
  int get hashCode => Object.hash(pageWidth, identityHashCode(measures));
}

/// Configuração de layout de um livro.
///
/// Página degenerada (Revisão 3): dimensões não finitas ou menores que 1
/// viram 1; margens não finitas ou negativas viram 0; a área de conteúdo
/// vale no mínimo 1 × 1 px (ver [contentAreaFor]).
final class LayoutConfig {
  /// Configuração para a tela [viewportWidth] × [viewportHeight] px.
  const LayoutConfig({
    required this.viewportWidth,
    required this.viewportHeight,
    this.mode = ReadingMode.singlePage,
    this.margins = const PageInsets.all(24),
    this.spreadGap = 0,
    this.fonts = const FontContext(),
    this.enlargedTable,
  });

  /// Largura da tela (as duas páginas, em [ReadingMode.spread]).
  final double viewportWidth;

  /// Altura da tela.
  final double viewportHeight;

  /// Modo de leitura.
  final ReadingMode mode;

  /// Margens do app (preferência do leitor), por página.
  final PageInsets margins;

  /// Espaço entre as duas páginas em [ReadingMode.spread].
  final double spreadGap;

  /// Fontes de reserva do leitor.
  final FontContext fonts;

  /// O fragmento é uma tabela ampliada; `null` no livro e na nota.
  final EnlargedTable? enlargedTable;

  /// Largura de uma página: a tela, ou `(tela − spreadGap) / 2` lado a
  /// lado; ≥ 1.
  double get pageWidth {
    if (mode == ReadingMode.spread) {
      final gap = spreadGap.isFinite && spreadGap > 0 ? spreadGap : 0.0;
      return _dimension((viewportWidth - gap) / 2);
    }
    return _dimension(viewportWidth);
  }

  /// Altura de uma página; ≥ 1.
  double get pageHeight => _dimension(viewportHeight);

  /// Margens efetivas por lado, combinando as do app com as do `@page` da
  /// editora ([publisher], por capítulo — F-09): `max(app, min(@page,
  /// 12,5% da dimensão))` — a largura da página para esquerda/direita, a
  /// altura para cima/baixo. Lado sem `@page` → a margem do app. [rootFontSize]
  /// resolve `em`/`rem`/`ex` (o `@page` herda do elemento raiz); `%` vale
  /// sobre a largura (esquerda/direita) ou a altura (cima/baixo) da página.
  PageInsets effectiveMargins(
    PageMargins? publisher, {
    double rootFontSize = 16,
  }) {
    final w = pageWidth;
    final h = pageHeight;
    final fs = rootFontSize.isFinite && rootFontSize > 0 ? rootFontSize : 16.0;
    double side(double app, CssLengthSpec? spec, double base) {
      final a = _margin(app);
      if (spec == null) return a;
      final v =
          spec.px +
          (spec.em + spec.rem) * fs +
          spec.ex * fs / 2 +
          spec.percent / 100 * base +
          spec.vw / 100 * w +
          spec.vh / 100 * h;
      if (!v.isFinite) return a;
      return math.max(a, math.min(v, kMaxPublisherMarginFraction * base));
    }

    return PageInsets(
      top: side(margins.top, publisher?.top, h),
      right: side(margins.right, publisher?.right, w),
      bottom: side(margins.bottom, publisher?.bottom, h),
      left: side(margins.left, publisher?.left, w),
    );
  }

  /// Área de conteúdo da página com as margens [m]: no mínimo 1 × 1 px e
  /// sempre dentro da página — margens que somam mais que a página menos
  /// 1 px são reduzidas na proporção entre os dois lados.
  LayoutRect contentAreaFor(PageInsets m) {
    final (left, width) = _axis(pageWidth, _margin(m.left), _margin(m.right));
    final (top, height) = _axis(pageHeight, _margin(m.top), _margin(m.bottom));
    return LayoutRect(left, top, width, height);
  }

  static (double, double) _axis(double size, double a, double b) {
    final room = math.max(0.0, size - 1);
    if (a + b > room) {
      final f = a + b > 0 ? room / (a + b) : 0.0;
      a *= f;
      b *= f;
    }
    return (a, math.max(1.0, size - a - b));
  }

  /// Hash estável ([StableHasher]) do que nesta configuração afeta o layout:
  /// tamanho da página, modo, margens do app e fontes de reserva. A chave de
  /// cache de cada capítulo soma a ele as margens efetivas do capítulo.
  int get layoutHash {
    final h = StableHasher()
      ..addDouble(pageWidth)
      ..addDouble(pageHeight)
      ..addByte(mode.index)
      ..addDouble(_margin(margins.top))
      ..addDouble(_margin(margins.right))
      ..addDouble(_margin(margins.bottom))
      ..addDouble(_margin(margins.left));
    for (final f in fonts.fallbackFamilies) {
      h.addString(f);
    }
    if (enlargedTable case final table?) h.addDouble(table.pageWidth);
    return h.value;
  }

  @override
  bool operator ==(Object other) =>
      other is LayoutConfig &&
      other.viewportWidth == viewportWidth &&
      other.viewportHeight == viewportHeight &&
      other.mode == mode &&
      other.margins == margins &&
      other.spreadGap == spreadGap &&
      other.fonts == fonts &&
      other.enlargedTable == enlargedTable;

  @override
  int get hashCode => Object.hash(
    viewportWidth,
    viewportHeight,
    mode,
    margins,
    spreadGap,
    fonts,
    enlargedTable,
  );
}

double _dimension(double v) => v.isFinite && v >= 1 ? v : 1;

double _margin(double v) => v.isFinite && v > 0 ? v : 0;
