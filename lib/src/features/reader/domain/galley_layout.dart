/// The layout the app chooses for the reader: mode, margins, the gap between
/// the two pages of a spread, and fallback fonts.
library;

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:meta/meta.dart';

/// The reader's layout: reading mode, page margins, spread gap and fallback
/// fonts.
///
/// Immutable; use [copyWith] to derive a variant.
@immutable
final class GalleyLayout {
  /// Creates the layout.
  const GalleyLayout({
    this.mode = ReadingMode.singlePage,
    this.margins = const PageInsets.all(24),
    this.spreadGap = 0,
    this.fallbackFamilies = const [],
  });

  /// The reading mode.
  final ReadingMode mode;

  /// The margins of each page.
  final PageInsets margins;

  /// The gap between the two pages of a side-by-side spread.
  final double spreadGap;

  /// Fallback font families, appended to the end of every font list.
  final List<String> fallbackFamilies;

  /// Returns a copy of this layout with the given fields replaced; the
  /// omitted fields keep their current values.
  GalleyLayout copyWith({
    ReadingMode? mode,
    PageInsets? margins,
    double? spreadGap,
    List<String>? fallbackFamilies,
  }) => GalleyLayout(
    mode: mode ?? this.mode,
    margins: margins ?? this.margins,
    spreadGap: spreadGap ?? this.spreadGap,
    fallbackFamilies: fallbackFamilies ?? this.fallbackFamilies,
  );

  @override
  bool operator ==(Object other) {
    if (other is! GalleyLayout ||
        other.mode != mode ||
        other.margins != margins ||
        other.spreadGap != spreadGap ||
        other.fallbackFamilies.length != fallbackFamilies.length) {
      return false;
    }
    for (var i = 0; i < fallbackFamilies.length; i++) {
      if (other.fallbackFamilies[i] != fallbackFamilies[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(mode, margins, spreadGap, Object.hashAll(fallbackFamilies));

  @override
  String toString() =>
      'GalleyLayout(${mode.name}, margens $margins, espaço $spreadGap)';
}

/// A configuração do paginador para [layout] numa área de [width] ×
/// [height] px. Tamanhos degenerados (0, NaN, infinito) passam como vêm: o
/// `LayoutConfig` os limita (Revisão 3).
@internal
LayoutConfig layoutConfigOf(GalleyLayout layout, double width, double height) =>
    LayoutConfig(
      viewportWidth: width,
      viewportHeight: height,
      mode: layout.mode,
      margins: layout.margins,
      spreadGap: layout.spreadGap,
      fonts: FontContext(
        fallbackFamilies: List.unmodifiable(layout.fallbackFamilies),
      ),
    );

/// Lado mínimo útil, em px, da área de conteúdo de uma página (a página
/// menos as margens do app). Abaixo dele (uma área 1×1 de uma animação de
/// layout, uma folha abrindo, margens maiores que a tela) o leitor trata a
/// área como **sem tamanho útil**: não abre nem repagina — o ocioso
/// paginaria o livro inteiro em milhões de páginas — e mantém o que está
/// na tela até um tamanho útil voltar.
@internal
const double kMinUsableContentExtent = 48;

/// Se [config] tem área de conteúdo útil (ver [kMinUsableContentExtent]);
/// tamanho não finito também não é útil.
@internal
bool hasUsableContentArea(LayoutConfig config) {
  if (!config.viewportWidth.isFinite || !config.viewportHeight.isFinite) {
    return false;
  }
  final area = config.contentAreaFor(config.margins);
  return area.width >= kMinUsableContentExtent &&
      area.height >= kMinUsableContentExtent;
}
