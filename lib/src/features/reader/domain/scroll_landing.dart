/// O pouso de um salto na rolagem contínua e a área coberta da vista
/// (#88). Dart puro.
///
/// A vista de rolagem (onde o salto pousa e onde o topo visível é
/// sondado) e a sessão (as faixas que o salto põe na tela, #42, e o
/// `isInView`) usam as mesmas contas: as daqui.
library;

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

/// O deslocamento de rolagem de um salto que leva a linha que começa em
/// [lineTop] (no mesmo sistema do deslocamento) à vista: a linha fica logo
/// abaixo do recuo de cima de [insets]. Quem aplica limita o resultado à
/// extensão da rolagem.
///
/// É o único lugar da conta: um alinhamento do alvo na área descoberta
/// (0.3.0, #88) entra aqui, como
/// `lineTop - insets.top - a × (altura descoberta - altura da linha)`, e
/// a vista e a sessão o seguem juntas.
double scrollLanding(double lineTop, ScrollInsets insets) =>
    lineTop - insets.top;
