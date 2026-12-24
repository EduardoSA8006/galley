/// O pouso de um salto na rolagem contínua e a área coberta da vista
/// (#88). Dart puro.
///
/// A vista de rolagem (onde o salto pousa e onde o topo visível é
/// sondado) e a sessão (as faixas que o salto põe na tela, #42, e o
/// `isInView`) usam as mesmas contas: as daqui.
library;

import 'dart:math' as math;

import 'package:meta/meta.dart';

/// Folga (px) ao decidir em que faixa ou capítulo está uma borda da tela.
///
/// Um salto põe o topo de uma faixa no topo da área descoberta, mas as somas
/// em ponto flutuante (as alturas, o recuo, a correção da rolagem) podem
/// parar ~1e-12 px antes dele: sem a folga, a borda cairia na faixa de cima,
/// que nem aparece. Muito acima desse erro e muito abaixo de um pixel físico:
/// uma rolagem de verdade até a faixa de cima continua valendo.
const double kScrollEdgeSlack = 1e-3;

/// O recuo, em px lógicos, das bordas de cima e de baixo da área do leitor
/// cobertas pelo sistema (barra de status, recorte da câmera, barra de
/// navegação): o `MediaQuery.paddingOf` que chega ao leitor. O texto passa
/// por baixo delas (a rolagem não muda de tamanho), mas o salto pousa
/// abaixo do recuo de cima, a posição é a da primeira linha abaixo dele e
/// a vista é só a parte descoberta.
@immutable
final class ScrollInsets {
  /// Recuos [top] e [bottom]; não finitos ou negativos valem 0.
  ScrollInsets({double top = 0, double bottom = 0})
    : top = _valid(top),
      bottom = _valid(bottom);

  const ScrollInsets._zero() : top = 0, bottom = 0;

  /// Sem recuo (o app já tratou a área segura, com `SafeArea`).
  static const ScrollInsets zero = ScrollInsets._zero();

  /// O recuo de cima.
  final double top;

  /// O recuo de baixo.
  final double bottom;

  /// Os recuos numa vista de altura [height]; sem área descoberta (uma
  /// área degenerada ou recuos maiores que ela), nenhum recuo: a vista
  /// inteira conta, senão nada estaria nela.
  ScrollInsets within(double height) =>
      height.isFinite && top + bottom < height ? this : zero;

  static double _valid(double v) => v.isFinite && v > 0 ? v : 0;

  @override
  bool operator ==(Object other) =>
      other is ScrollInsets && other.top == top && other.bottom == bottom;

  @override
  int get hashCode => Object.hash(top, bottom);

  @override
  String toString() => 'ScrollInsets($top, $bottom)';
}

/// Onde a linha do lugar salvo fica na área descoberta: num [alignment] pedido
/// (o salto do app) ou onde o leitor a deixou ao parar de rolar ([held]).
@immutable
final class LinePlace {
  /// No [alignment], de 0 (o topo) a 1 (a base).
  const LinePlace.aligned(this.alignment) : held = null;

  /// Onde o leitor a deixou.
  const LinePlace.held(HeldLine this.held) : alignment = 0;

  /// No topo.
  static const LinePlace top = LinePlace.aligned(0);

  /// O alinhamento pedido; 0 com [held].
  final double alignment;

  /// Onde o leitor deixou a linha; `null` com um alinhamento pedido.
  final HeldLine? held;
}

/// Uma linha onde a rolagem parou, para a repaginação a repor (#113): sem
/// isto ela iria ao topo, e com ela voltaria o que o leitor já passou (o vão
/// entre dois capítulos, uma imagem alta).
@immutable
final class HeldLine {
  /// A linha de [height] px a [top] px do topo da área descoberta.
  const HeldLine({
    required this.top,
    required this.height,
    required this.image,
  });

  /// O topo dela, em px abaixo do topo da área descoberta (negativo: já passou
  /// dele).
  final double top;

  /// A altura dela.
  final double height;

  /// Uma imagem ocupa a maior parte da altura dela.
  final bool image;

  /// O topo dela depois de repaginar, com [height] px, numa área descoberta de
  /// [free] px.
  ///
  /// Fora do topo, a distância até ele fica em px: é um vão, que não cresce com
  /// a letra nem com a tela. Uma imagem cortada muda de escala com a largura e
  /// fica na mesma fração da altura: a parte à vista é a mesma. Uma linha de
  /// texto cortada sobe inteira ao topo.
  double topFor(double height, double free) {
    if (top >= 0) return math.min(top, math.max(0, free - height));
    if (top <= -this.height) return top + this.height - height;
    return image ? top / this.height * height : 0;
  }
}

/// O alinhamento de um salto, limitado de 0 (o topo da área descoberta) a 1 (a
/// base); `NaN` vale 0.
double normalizeAlignment(double value) =>
    value.isNaN ? 0 : value.clamp(0.0, 1.0);

/// O deslocamento de rolagem de um salto que leva a linha que começa em
/// [lineTop] (no mesmo sistema do deslocamento) à vista: com [alignment] 0, ela
/// fica logo abaixo do recuo de cima de [insets]; com 1, encostada no de baixo.
/// Quem aplica limita o resultado à extensão da rolagem.
///
/// [lineHeight] é a altura da linha e [viewport], a da vista. Uma linha mais
/// alta que a área descoberta fica no topo. O alinhamento não sobe a vista além
/// de [chapterTop], o começo do capítulo dela: o anterior pode ainda não estar
/// montado.
///
/// É o único lugar da conta: a vista e a sessão a seguem juntas.
double scrollLanding(
  double lineTop,
  ScrollInsets insets, {
  double alignment = 0,
  double lineHeight = 0,
  double viewport = 0,
  double chapterTop = double.negativeInfinity,
}) {
  final top = lineTop - insets.top;
  if (alignment == 0) return top;
  final free = viewport - insets.top - insets.bottom - lineHeight;
  if (!(free > 0)) return top;
  return math.min(
    top,
    math.max(top - alignment * free, chapterTop - insets.top),
  );
}
