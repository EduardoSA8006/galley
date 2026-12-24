/// O `object-fit`: o tamanho em que a imagem é pintada na caixa dela.
library;

import 'dart:math' as math;

import 'package:galley/src/features/style/domain/css_value.dart'
    show CssKeywords;

/// Tamanho pintado de uma imagem de [width] × [height] numa caixa de
/// [boxWidth] × [boxHeight], pelo [fit] (id de `CssKeywords`). A imagem fica
/// centrada na caixa, que corta o que passar. Os lados são positivos.
///
/// O pintor, o tamanho da decodificação e o alvo do toque usam esta conta:
/// se divergissem, o toque erraria a imagem que o leitor vê.
(double, double) fittedImageSize(
  int fit, {
  required double boxWidth,
  required double boxHeight,
  required double width,
  required double height,
}) {
  if (fit == CssKeywords.fill) return (boxWidth, boxHeight);
  final contain = math.min(boxWidth / width, boxHeight / height);
  final scale = switch (fit) {
    CssKeywords.cover => math.max(boxWidth / width, boxHeight / height),
    CssKeywords.none => 1.0,
    CssKeywords.scaleDown => math.min(1.0, contain),
    _ => contain,
  };
  return (width * scale, height * scale);
}
