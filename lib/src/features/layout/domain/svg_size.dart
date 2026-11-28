import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';

/// Tamanho intrínseco de um elemento `<svg>` da [tree], com o
/// `preserveAspectRatio` dele; `null` se [element] não é um `<svg>` (SVG)
/// ou não há dimensão utilizável.
///
/// `width`/`height` valem em px, pt, pc, in, cm, mm, em (16) e ex (8) ou
/// sem unidade; `%`, unidade desconhecida ou ausente caem para o `viewBox`
/// (uma só dimensão + `viewBox` usa a proporção do `viewBox`).
ImageSize? svgElementSize(DocumentTree tree, int element) {
  if (tree.kindOf(element) != NodeKind.element ||
      tree.localNameOf(element) != 'svg' ||
      tree.namespaceOf(element) != Namespaces.svg) {
    return null;
  }
  String? attr(String name) => tree.attribute(element, Namespaces.none, name);

  final vb = _viewBox(attr('viewBox'));
  var w = _length(attr('width'));
  var h = _length(attr('height'));
  if (vb != null) {
    if (w == null && h == null) {
      w = vb.$1;
      h = vb.$2;
    } else if (w == null) {
      w = h! * vb.$1 / vb.$2;
    } else {
      h ??= w * vb.$2 / vb.$1;
    }
  }
  if (w == null || h == null || !(w > 0) || !(h > 0)) return null;
  if (!w.isFinite || !h.isFinite) return null;
  final par = attr('preserveAspectRatio')?.trim();
  return ImageSize(
    w,
    h,
    preserveAspectRatio: par == null || par.isEmpty ? null : par,
  );
}

(double, double)? _viewBox(String? v) {
  if (v == null) return null;
  final parts = v.trim().split(RegExp(r'[\s,]+'));
  if (parts.length != 4) return null;
  final w = double.tryParse(parts[2]);
  final h = double.tryParse(parts[3]);
  if (w == null || h == null || !(w > 0) || !(h > 0)) return null;
  return (w, h);
}

final RegExp _lengthPattern = RegExp(
  r'^([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)([a-zA-Z%]*)$',
);

/// Comprimento CSS em px; `null` para ausente, `%` ou unidade desconhecida.
double? _length(String? v) {
  if (v == null) return null;
  final m = _lengthPattern.firstMatch(v.trim());
  if (m == null) return null;
  final value = double.tryParse(m.group(1)!);
  if (value == null) return null;
  final factor = switch (m.group(2)!.toLowerCase()) {
    '' || 'px' => 1.0,
    'pt' => 96 / 72,
    'pc' => 16.0,
    'em' => 16.0,
    'ex' => 8.0,
    'in' => 96.0,
    'cm' => 96 / 2.54,
    'mm' => 96 / 25.4,
    _ => null,
  };
  return factor == null ? null : value * factor;
}
