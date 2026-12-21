/// O plano do arremesso (spec, PR 7): o destino já é conhecido no 1º
/// quadro, então a simulação é amostrada a cada quadro até parar e as
/// faixas se dividem em destino (D), cauda lenta (T) e caminho rápido
/// (S, que nunca se monta no arremesso). Dart puro.
///
/// A física fica na vista (`presentation/scroll`), que passa a simulação
/// como `x(t)` amostrável; aqui só entram amostras e funções.
library;

import 'dart:math' as math;

/// O arremesso amostrado: a posição [start] no instante 0, a posição
/// [end] onde a simulação para (ou onde o teto de tempo a corta) e as
/// [samples] a cada quadro, de `t = 0` até o fim.
final class FlingPlan {
  FlingPlan._(this.start, this.samples);

  /// A posição (px) no início do arremesso.
  final double start;

  /// As amostras `(t, x)`, `t` em segundos desde o início; a primeira é
  /// `(0, start)`.
  final List<({double t, double x})> samples;

  /// A posição (px) onde o arremesso para.
  double get end => samples.last.x;
}

/// Amostra a simulação [x] a cada [frame] segundos, de `t = 0` (em
/// [start]) até o primeiro instante em que [isDone] é verdadeiro, no
/// máximo [maxSeconds] (uma simulação que não acaba é cortada). Uma
/// posição não finita encerra a amostragem na anterior.
///
/// [start] é a posição da rolagem no instante do plano (num re-arremesso,
/// a do re-arremesso), não a do começo do gesto.
///
/// A simulação não conhece os limites da rolagem: [minExtent] e
/// [maxExtent] prendem cada `x(t)` (e [start]) e, como a rolagem para na
/// borda, a amostragem acaba no instante em que a toca (interpolado
/// dentro do quadro); o destino é então a borda.
///
/// [frame] precisa ser positivo e finito, e [maxSeconds] finito e não
/// negativo, senão [ArgumentError].
FlingPlan planFling({
  required double start,
  required double Function(double t) x,
  required bool Function(double t) isDone,
  double frame = 1 / 60,
  double maxSeconds = 10,
  double minExtent = double.negativeInfinity,
  double maxExtent = double.infinity,
}) {
  // Em release um assert some, e o laço abaixo não acabaria.
  if (!(frame > 0) || !frame.isFinite) {
    throw ArgumentError.value(frame, 'frame', 'precisa ser positivo e finito');
  }
  if (!(maxSeconds >= 0) || !maxSeconds.isFinite) {
    throw ArgumentError.value(
      maxSeconds,
      'maxSeconds',
      'precisa ser finito e não negativo',
    );
  }
  if (!(minExtent <= maxExtent)) {
    throw ArgumentError('minExtent ($minExtent) > maxExtent ($maxExtent)');
  }
  final origin = start.clamp(minExtent, maxExtent);
  final samples = <({double t, double x})>[(t: 0, x: origin)];
  if (!isDone(0)) {
    for (var k = 1; ; k++) {
      // Multiplicar (e não somar) não acumula erro de ponto flutuante.
      final t = k * frame;
      if (t > maxSeconds + frame * 1e-6) break;
      final raw = x(t);
      if (!raw.isFinite) break;
      final xt = raw.clamp(minExtent, maxExtent);
      if (xt != raw) {
        // Na borda a rolagem para: a última amostra é o instante em que a
        // toca (interpolado no quadro), para o último trecho não parecer
        // lento só porque o clamp o encurtou.
        final prev = samples.last;
        final reach = (xt - prev.x) / (raw - prev.x);
        samples.add((t: prev.t + (t - prev.t) * reach, x: xt));
        break;
      }
      samples.add((t: t, x: xt));
      if (isDone(t)) break;
    }
  }
  return FlingPlan._(origin, List.unmodifiable(samples));
}

/// A extensão de uma faixa na rolagem (px).
typedef StripSpan = ({double top, double bottom});

/// As faixas do arremesso, por índice em `strips`: [destination] (D, as
/// que cruzam a tela parada no destino, em ordem de índice), [tail] (T,
/// as do caminho lento, em ordem de chegada) e [flying] (S, as do caminho
/// rápido). As três são disjuntas.
typedef FlingClasses = ({
  List<int> destination,
  List<int> tail,
  Set<int> flying,
});

/// Classifica [strips] (ordenadas por `top`, sem sobreposição) pelo
/// [plan] numa vista de altura [viewportExtent]:
///
/// - D: as que cruzam `[end, end + viewportExtent)`;
/// - a velocidade de uma faixa é a menor `|Δx/Δt|` entre amostras
///   consecutivas em que ela cruza a tela (`[x, x + viewportExtent)` em
///   qualquer ponta do intervalo, ou entre elas);
/// - T: as do caminho com velocidade < [readingSpeed], em ordem de
///   chegada; S: as do caminho com velocidade ≥ [readingSpeed].
///
/// As faixas da tela no instante do plano (`[start, start +
/// viewportExtent)`) não entram em T nem em S (só em D, se o destino as
/// cruza): a sessão as monta como as da vista. No 1º plano de um
/// arremesso elas já estão montadas; num replanejamento (re-arremesso,
/// correção de extensão) podem ser do S do plano anterior, ainda sem
/// snapshot, e então são montadas do zero (ver `docs/PENDENCIAS.md`).
/// Faixas que a tela não cruza ficam fora das três.
FlingClasses classifyFling(
  FlingPlan plan,
  List<StripSpan> strips, {
  required double viewportExtent,
  required double readingSpeed,
}) {
  assert(_sortedDisjoint(strips), 'faixas fora de ordem ou sobrepostas');
  final destination = [
    for (final k in _crossing(strips, plan.end, plan.end + viewportExtent)) k,
  ];
  final skip = {
    ...destination,
    ..._crossing(strips, plan.start, plan.start + viewportExtent),
  };

  // Por faixa do caminho, na ordem de chegada (o mapa guarda a ordem de
  // inserção; no mesmo intervalo, a primeira no sentido do movimento): a
  // menor velocidade entre os intervalos que a cruzam.
  final down = plan.end >= plan.start;
  final slowest = <int, double>{};
  final samples = plan.samples;
  for (var i = 0; i + 1 < samples.length; i++) {
    final a = samples[i], b = samples[i + 1];
    final dt = b.t - a.t;
    if (dt <= 0) continue;
    final speed = (b.x - a.x).abs() / dt;
    final lo = math.min(a.x, b.x);
    final hi = math.max(a.x, b.x) + viewportExtent;
    final crossed = _crossing(strips, lo, hi);
    for (final k in down ? crossed : crossed.toList().reversed) {
      if (skip.contains(k)) continue;
      final s = slowest[k];
      if (s == null || speed < s) slowest[k] = speed;
    }
  }

  final tail = [
    for (final MapEntry(:key, :value) in slowest.entries)
      if (value < readingSpeed) key,
  ];
  final flying = {
    for (final MapEntry(:key, :value) in slowest.entries)
      if (value >= readingSpeed) key,
  };
  return (destination: destination, tail: tail, flying: flying);
}

/// Os índices das faixas de [strips] (ordenadas por `top`) que cruzam
/// `[lo, hi)`, em ordem crescente.
Iterable<int> _crossing(List<StripSpan> strips, double lo, double hi) sync* {
  // A primeira faixa com `bottom > lo` (busca binária).
  var a = 0, b = strips.length;
  while (a < b) {
    final mid = (a + b) >> 1;
    if (strips[mid].bottom > lo) {
      b = mid;
    } else {
      a = mid + 1;
    }
  }
  for (var k = a; k < strips.length && strips[k].top < hi; k++) {
    if (strips[k].bottom > lo) yield k;
  }
}

/// Se [strips] está em ordem de `top`, cada uma com `top <= bottom` e sem
/// sobrepor a seguinte (tolera erro de arredondamento).
bool _sortedDisjoint(List<StripSpan> strips) {
  for (var k = 0; k < strips.length; k++) {
    if (!(strips[k].top <= strips[k].bottom)) return false;
    if (k > 0 && strips[k].top < strips[k - 1].bottom - 1e-6) return false;
  }
  return true;
}
