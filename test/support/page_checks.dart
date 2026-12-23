// Conferências de página dos testes de robustez (Task 17).
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

bool _finite(double v) => v.isFinite;

bool _rectOk(LayoutRect r) =>
    _finite(r.left) && _finite(r.top) && _finite(r.width) && _finite(r.height);

/// Coordenadas NaN ou infinitas em [page] (vazio se nenhuma).
List<String> nonFinite(PageContent page) {
  final out = <String>[];
  if (!_rectOk(page.clip)) out.add('clip ${page.clip}');
  for (final item in page.items) {
    switch (item) {
      case TextLinesItem(:final dx, :final dy):
        if (!_finite(dx) || !_finite(dy)) out.add('texto dx=$dx dy=$dy');
        final m = page.paragraphs[item.paragraph];
        for (var i = item.firstLine; i < item.firstLine + item.lineCount; i++) {
          final l = m.lineAt(i);
          if (![l.top, l.height, l.baseline, l.left, l.width].every(_finite)) {
            out.add('linha $l');
          }
        }
      case ImageItem(:final rect):
        if (!_rectOk(rect)) out.add('imagem $rect');
      case BoxDecorationItem(:final rect, :final sides, :final radii):
        if (!_rectOk(rect) ||
            !sides.every((s) => _finite(s.width)) ||
            !radii.every(_finite)) {
          out.add('decoração $rect');
        }
      case TableRegionItem(:final rect, :final naturalWidth):
        if (!_rectOk(rect) || !_finite(naturalWidth)) out.add('região $rect');
      case ListMarkerItem(:final x, :final baseline):
        if (!_finite(x) || !_finite(baseline)) out.add('marcador $x $baseline');
    }
  }
  for (final p in page.positions) {
    if (!_rectOk(p.rect)) out.add('posição ${p.node} ${p.rect}');
  }
  return out;
}
