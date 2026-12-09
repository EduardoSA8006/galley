/// Geometria do layout em pixels lógicos, sem `dart:ui`.
library;

/// Folga de arredondamento das comparações de coordenadas do layout: duas
/// medidas a menos disto valem iguais. A mesma em todo o layout (blocos,
/// floats, cortes) — uma comparação exata numa borda (topo de uma linha
/// somado de outro jeito com outro tamanho de pedaço) mudaria a quebra
/// (F-17).
const double kLayoutEpsilon = 0.01;

/// Abaixo desta altura um item é um ponto para a página: mostrado só em
/// `[topo, pé)` do recorte, no layout e no verificador de conservação.
const double kPointHeight = 0.5;

/// Folga de um ponto ([kPointHeight]) na borda da página, no layout e no
/// verificador.
const double kPointTolerance = 1e-6;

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

/// Insets for the four sides (page margins, for example), in logical
/// pixels.
final class PageInsets {
  /// Creates insets side by side; each defaults to 0.
  const PageInsets({
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
    this.left = 0,
  });

  /// Creates the same inset [v] on all four sides.
  const PageInsets.all(double v) : top = v, right = v, bottom = v, left = v;

  /// Top inset.
  final double top;

  /// Right inset.
  final double right;

  /// Bottom inset.
  final double bottom;

  /// Left inset.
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
