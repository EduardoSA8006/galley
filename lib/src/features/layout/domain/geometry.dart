/// Geometria do layout em pixels lógicos, sem `dart:ui`.
library;

/// Retângulo alinhado aos eixos: canto superior esquerdo e tamanho.
final class LayoutRect {
  /// Retângulo em ([left], [top]) com [width] × [height].
  const LayoutRect(this.left, this.top, this.width, this.height);

  /// Borda esquerda.
  final double left;

  /// Borda superior.
  final double top;

  /// Largura.
  final double width;

  /// Altura.
  final double height;

  /// Borda direita.
  double get right => left + width;

  /// Borda inferior.
  double get bottom => top + height;

  /// O mesmo retângulo deslocado por ([dx], [dy]).
  LayoutRect translate(double dx, double dy) =>
      LayoutRect(left + dx, top + dy, width, height);

  @override
  bool operator ==(Object other) =>
      other is LayoutRect &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'LayoutRect($left, $top, $width, $height)';
}

/// Recuos dos quatro lados (margens da página, por exemplo).
final class PageInsets {
  /// Recuos lado a lado; o padrão de cada um é 0.
  const PageInsets({
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
    this.left = 0,
  });

  /// O mesmo recuo [v] nos quatro lados.
  const PageInsets.all(double v) : top = v, right = v, bottom = v, left = v;

  /// Recuo superior.
  final double top;

  /// Recuo direito.
  final double right;

  /// Recuo inferior.
  final double bottom;

  /// Recuo esquerdo.
  final double left;

  @override
  bool operator ==(Object other) =>
      other is PageInsets &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom &&
      other.left == left;

  @override
  int get hashCode => Object.hash(top, right, bottom, left);

  @override
  String toString() => 'PageInsets($top, $right, $bottom, $left)';
}
