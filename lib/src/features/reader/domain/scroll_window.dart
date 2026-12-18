/// A janela da rolagem contínua (spec D2): quantas faixas montar à frente
/// e atrás das visíveis, pela velocidade, o teto de faixas montadas e a
/// velocidade do arraste. Dart puro.
///
/// A vista mede a velocidade e calcula a janela; a sessão monta as faixas
/// dela (urgentes, na ordem de prioridade) em movimento e as ±1 no fundo
/// em repouso.
library;

import 'dart:collection';
import 'dart:math' as math;

/// Quantas faixas montar à frente ([ahead], no sentido do movimento) e
/// atrás ([behind]) das visíveis; [direction] é 1 (para baixo), −1 (para
/// cima) ou 0 (parado: "à frente" é para baixo).
typedef ScrollWindow = ({int ahead, int behind, int direction});

/// Em repouso: 1 à frente e 1 atrás.
const ScrollWindow kRestingWindow = (ahead: 1, behind: 1, direction: 0);

/// No máximo tantas faixas montadas no total (visíveis e janela).
const int kMaxMountedStrips = 8;

/// A velocidade de leitura, em telas por segundo: abaixo dela a rolagem
/// está na zona de leitura (`L` da spec).
const double kReadingScreensPerSecond = 3;

/// O arraste mede a velocidade pelos quadros deste intervalo.
const Duration kDragVelocityWindow = Duration(milliseconds: 100);

/// O tempo que a janela cobre à frente, em segundos.
const double _kLeadSeconds = 0.25;

/// Abaixo disto (px/s) a rolagem está parada.
const double _kStillPxPerSecond = 1;

const int _kMinAhead = 2;
const int _kMaxAhead = 4;

/// A janela para a velocidade [velocity] (px/s; o sinal é o sentido) com
/// faixas de altura [stripHeight]: `N = clamp(ceil(|v| × 0,25 s ÷
/// altura) + 1, 2, 4)` à frente e 1 atrás; parado (`|v| < 1 px/s`, ou
/// velocidade não numérica), [kRestingWindow]. Sem altura válida, o
/// máximo.
ScrollWindow scrollWindowFor(double velocity, {required double stripHeight}) {
  if (velocity.isNaN || velocity.abs() < _kStillPxPerSecond) {
    return kRestingWindow;
  }
  final speed = velocity.abs();
  final int ahead;
  if (!speed.isFinite || !stripHeight.isFinite || stripHeight <= 0) {
    ahead = _kMaxAhead;
  } else {
    final strips = (speed * _kLeadSeconds / stripHeight).ceil() + 1;
    ahead = math.min(math.max(strips, _kMinAhead), _kMaxAhead);
  }
  return (ahead: ahead, behind: 1, direction: velocity > 0 ? 1 : -1);
}

/// A velocidade de leitura (`L`, px/s) numa vista de altura
/// [viewportExtent].
double readingSpeedFor(double viewportExtent) =>
    viewportExtent * kReadingScreensPerSecond;

/// As faixas da janela que cabem no teto [max] com [visible] faixas
/// visíveis: [ahead] (em ordem de prioridade) e depois [behind]. Acima do
/// teto sai primeiro a de trás, depois as mais distantes de [ahead] (as
/// do fim da lista).
List<T> capStrips<T>(
  int visible,
  List<T> ahead,
  T? behind, {
  int max = kMaxMountedStrips,
}) {
  final room = max - visible;
  if (room <= 0) return <T>[];
  final all = [...ahead, ?behind];
  if (all.length <= room) return all;
  return ahead.take(room).toList();
}

/// A velocidade de um arraste (a `DragScrollActivity` informa 0): a média
/// pesada pelo tempo das razões `Δdeslocamento ÷ Δtempo` das amostras dos
/// últimos [kDragVelocityWindow] — o deslocamento total ÷ o tempo total,
/// que não pesa demais um quadro curto. Sem amostra nova a velocidade não
/// envelhece: quem a usa amostra a cada quadro ou dá [reset] na parada.
final class ScrollVelocity {
  final Queue<(Duration, double)> _samples = Queue();

  /// O deslocamento [offset] (px) no instante [time]. Um instante anterior
  /// ao último recomeça a medida.
  void add(Duration time, double offset) {
    if (_samples.isNotEmpty && time < _samples.last.$1) _samples.clear();
    _samples.addLast((time, offset));
    while (_samples.length > 1 &&
        time - _samples.first.$1 > kDragVelocityWindow) {
      _samples.removeFirst();
    }
  }

  /// px/s (negativa para trás); 0 com menos de duas amostras no
  /// intervalo.
  double get pxPerSecond {
    if (_samples.length < 2) return 0;
    final (t0, x0) = _samples.first;
    final (t1, x1) = _samples.last;
    final micros = (t1 - t0).inMicroseconds;
    if (micros <= 0) return 0;
    return (x1 - x0) * Duration.microsecondsPerSecond / micros;
  }

  /// Esquece as amostras (o arraste acabou).
  void reset() => _samples.clear();
}
