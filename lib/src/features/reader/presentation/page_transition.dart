/// Transições de página plugáveis do modo paginado (SP6 §8.4; Task 18): a
/// vista entrega a página que sai, a que entra, a direção e o progresso; a
/// transição devolve os widgets compostos. De fábrica: [PageTransitions.slide]
/// (padrão), [PageTransitions.fade] e [PageTransitions.none]; o curl do app
/// é uma [PageTransition] própria.
library;

import 'package:flutter/widgets.dart';

/// Direção **na tela** de uma virada: [forward] é a de um livro `ltr` indo
/// para a página seguinte (o conteúdo anda para a esquerda; a página nova
/// vem da direita); [backward], a oposta. Num livro `rtl` a direção já
/// chega trocada: a página seguinte é [backward].
enum PageTurnDirection {
  /// O conteúdo anda para a esquerda (a nova vem da direita).
  forward,

  /// O conteúdo anda para a direita (a nova vem da esquerda).
  backward,
}

/// Uma transição de página: compõe a página que sai ([outgoing]) e a que
/// entra ([incoming]) num [progress] de 0 (só a que sai) a 1 (só a que
/// entra).
///
/// As duas ocupam a área inteira do leitor (no lado a lado, o par). O
/// [build] é chamado a cada quadro do arraste e da animação: deve ser
/// barato (as páginas já são `Picture` gravados) e não lançar.
abstract class PageTransition {
  /// Transição constante.
  const PageTransition();

  /// Compõe a virada em [progress] (em `[0, 1]`) na [direction] (já
  /// trocada em `rtl`).
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  });
}

/// As transições de fábrica.
abstract final class PageTransitions {
  /// A página acompanha o dedo e a nova entra pelo lado (padrão).
  static const PageTransition slide = _SlideTransition();

  /// A nova aparece por cima da antiga, opacidade = progresso.
  static const PageTransition fade = _FadeTransition();

  /// Troca seca: a nova só aparece com a virada completa (a vista não
  /// anima: troca num quadro).
  static const PageTransition none = _NoTransition();
}

final class _SlideTransition extends PageTransition {
  const _SlideTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    final p = _unit(progress);
    final s = direction == PageTurnDirection.forward ? -1.0 : 1.0;
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.expand,
      children: [
        FractionalTranslation(translation: Offset(s * p, 0), child: outgoing),
        FractionalTranslation(
          translation: Offset(-s * (1 - p), 0),
          child: incoming,
        ),
      ],
    );
  }
}

final class _FadeTransition extends PageTransition {
  const _FadeTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) => Stack(
    alignment: Alignment.topLeft,
    fit: StackFit.expand,
    children: [
      outgoing,
      Opacity(opacity: _unit(progress), child: incoming),
    ],
  );
}

final class _NoTransition extends PageTransition {
  const _NoTransition();

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) => _unit(progress) >= 1 ? incoming : outgoing;
}

/// [v] em `[0, 1]` (não finito → 0).
double _unit(double v) => v.isFinite ? v.clamp(0.0, 1.0) : 0.0;

/// As zonas de toque nas bordas do modo paginado: uma faixa de [fraction]
/// da largura em cada lado vira a página (a da esquerda volta e a da
/// direita avança; em `rtl`, o contrário); o centro e tudo fora das faixas
/// chegam ao `onTap` do app.
@immutable
final class EdgeTapZones {
  /// Zonas com [fraction] da largura de cada lado (em `[0, 0,5]`).
  const EdgeTapZones({this.fraction = 0.28})
    : assert(fraction >= 0 && fraction <= 0.5, 'fraction fora de [0, 0,5]');

  /// Fração da largura de cada faixa.
  final double fraction;

  @override
  bool operator ==(Object other) =>
      other is EdgeTapZones && other.fraction == fraction;

  @override
  int get hashCode => fraction.hashCode;
}
