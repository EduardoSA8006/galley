// Plano do arremesso (Task 7.1): a simulação amostrada a cada quadro até
// parar, e as faixas do destino (D), da cauda lenta (T) e do caminho
// rápido (S). O domínio não conhece a física: o teste a traz do Flutter.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/domain/fling_plan.dart';

/// O instante em que [f] cruza zero (decrescente) em [0, 10] s.
double bisect(double Function(double t) f) {
  var lo = 0.0, hi = 10.0;
  for (var i = 0; i < 60; i++) {
    final mid = (lo + hi) / 2;
    if (f(mid) > 0) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

void main() {
  final strips = [
    for (var k = 0; k < 20; k++) (top: k * 700.0, bottom: (k + 1) * 700.0),
  ];

  /// O contrato comum: D cruza `[end, end + tela)`, T começa perto de onde
  /// a velocidade cai abaixo de L, e as classes não se sobrepõem.
  void expectContract(
    FlingPlan plan,
    FlingClasses c,
    double Function(double t) x,
    double Function(double t) dx,
  ) {
    final d = {
      for (var k = 0; k < strips.length; k++)
        if (strips[k].top < plan.end + 700 && strips[k].bottom > plan.end) k,
    };
    expect(c.destination.toSet(), d);
    final tL = bisect((t) => dx(t) - 2100);
    final k = x(tL) ~/ 700;
    expect(c.tail.first, inInclusiveRange(k - 1, k + 2));
    expect(c.flying.intersection({...c.destination, ...c.tail}), isEmpty);
    expect(c.destination.toSet().intersection(c.tail.toSet()), isEmpty);
  }

  test('Clamping a 8.000 px/s: destino ~7.186 px; cauda pela forma '
      'fechada', () {
    final sim = ClampingScrollSimulation(position: 0, velocity: 8000);
    final plan = planFling(start: 0, x: sim.x, isDone: sim.isDone);
    expect(plan.start, 0);
    expect(plan.end, closeTo(7186, 5));
    final c = classifyFling(
      plan,
      strips,
      viewportExtent: 700,
      readingSpeed: 2100,
    );
    expect(c.destination, [10, 11]); // [7.186, 7.886)
    expectContract(plan, c, sim.x, sim.dx);
    expect(c.flying, contains(3));
    // A cauda vem em ordem de chegada (para baixo: índices crescentes).
    expect(c.tail, [...c.tail]..sort());
  });

  test('Bouncing: o mesmo contrato', () {
    final sim = BouncingScrollSimulation(
      spring: SpringDescription.withDampingRatio(mass: 0.5, stiffness: 100),
      position: 0,
      velocity: 8000,
      leadingExtent: 0,
      trailingExtent: 20000,
    );
    final plan = planFling(start: 0, x: sim.x, isDone: sim.isDone);
    final c = classifyFling(
      plan,
      strips,
      viewportExtent: 700,
      readingSpeed: 2100,
    );
    expect(c.destination, contains(plan.end ~/ 700));
    expectContract(plan, c, sim.x, sim.dx);
    expect(c.flying, isNotEmpty);
  });

  test('para cima: destino e cauda em ordem de chegada', () {
    final sim = ClampingScrollSimulation(position: 13300, velocity: -8000);
    final plan = planFling(start: 13300, x: sim.x, isDone: sim.isDone);
    expect(plan.end, closeTo(13300 - 7186, 5));
    final c = classifyFling(
      plan,
      strips,
      viewportExtent: 700,
      readingSpeed: 2100,
    );
    expect(c.destination, [8, 9]); // [6.114, 6.814)
    expect(c.tail, isNotEmpty);
    // Para cima chega primeiro a de índice maior.
    expect(c.tail, [...c.tail]..sort((a, b) => b - a));
    expect(c.flying.intersection({...c.destination, ...c.tail}), isEmpty);
  });

  test('as faixas visíveis no início não entram em T nem em S', () {
    final sim = ClampingScrollSimulation(position: 0, velocity: 8000);
    final plan = planFling(start: 0, x: sim.x, isDone: sim.isDone);
    final c = classifyFling(
      plan,
      strips,
      viewportExtent: 700,
      readingSpeed: 2100,
    );
    expect(<int>{...c.tail, ...c.flying}.intersection({0}), isEmpty);
    // E faixas além do destino nunca são tocadas.
    expect(
      <int>{...c.destination, ...c.tail, ...c.flying}.every((k) => k <= 11),
      isTrue,
    );
  });

  test('amostras a cada quadro, da origem ao fim', () {
    final sim = ClampingScrollSimulation(position: 0, velocity: 8000);
    final plan = planFling(start: 0, x: sim.x, isDone: sim.isDone);
    expect(plan.samples.first, (t: 0.0, x: 0.0));
    for (var i = 1; i < plan.samples.length; i++) {
      expect(plan.samples[i].t - plan.samples[i - 1].t, closeTo(1 / 60, 1e-9));
    }
    expect(plan.samples.last.x, plan.end);
    expect(sim.isDone(plan.samples.last.t), isTrue);
  });

  test('teto de 10 s numa simulação que não acaba', () {
    final plan = planFling(start: 0, x: (t) => t * 100, isDone: (_) => false);
    expect(plan.samples, hasLength(601)); // t = 0, 1/60, …, 10
    expect(plan.samples.last.t, closeTo(10, 1e-9));
    expect(plan.end, closeTo(1000, 1e-6));
  });

  test('isDone já no início: uma amostra, end == start', () {
    final plan = planFling(start: 350, x: (t) => 350 + t, isDone: (_) => true);
    expect(plan.samples, [(t: 0.0, x: 350.0)]);
    expect(plan.end, plan.start);
  });

  test('posição não finita encerra na amostra anterior', () {
    final plan = planFling(
      start: 0,
      x: (t) => t < 0.05 ? t * 1000 : double.nan,
      isDone: (_) => false,
    );
    expect(plan.samples.every((s) => s.x.isFinite), isTrue);
    expect(plan.samples, hasLength(3)); // t = 0, 1/60, 2/60
  });

  test('frame inválido não trava: ArgumentError', () {
    for (final frame in [0.0, -1 / 60, double.nan, double.infinity]) {
      expect(
        () => planFling(
          start: 0,
          x: (t) => t,
          isDone: (_) => false,
          frame: frame,
        ),
        throwsArgumentError,
      );
    }
    expect(
      () => planFling(
        start: 0,
        x: (t) => t,
        isDone: (_) => false,
        maxSeconds: double.infinity,
      ),
      throwsArgumentError,
    );
    expect(
      () => planFling(
        start: 0,
        x: (t) => t,
        isDone: (_) => false,
        minExtent: 10,
        maxExtent: 0,
      ),
      throwsArgumentError,
    );
  });

  group('limites da rolagem', () {
    // 20 faixas de 700 e tela de 700: a rolagem vai de 0 a 13.300.
    const maxExtent = 20 * 700.0 - 700;

    test('para baixo além do fim: o destino é a última tela', () {
      final sim = ClampingScrollSimulation(position: 13000, velocity: 8000);
      final plan = planFling(
        start: 13000,
        x: sim.x,
        isDone: sim.isDone,
        minExtent: 0,
        maxExtent: maxExtent,
      );
      expect(plan.end, maxExtent);
      // Para na borda, bem antes de a simulação acabar.
      expect(sim.isDone(plan.samples.last.t), isFalse);
      final c = classifyFling(
        plan,
        strips,
        viewportExtent: 700,
        readingSpeed: 2100,
      );
      expect(c.destination, [19]);
      expect(c.flying.intersection({...c.destination, ...c.tail}), isEmpty);
    });

    test('para cima além do início: o destino é a primeira tela', () {
      final sim = ClampingScrollSimulation(position: 2800, velocity: -8000);
      final plan = planFling(
        start: 2800,
        x: sim.x,
        isDone: sim.isDone,
        minExtent: 0,
        maxExtent: maxExtent,
      );
      expect(plan.end, 0);
      final c = classifyFling(
        plan,
        strips,
        viewportExtent: 700,
        readingSpeed: 2100,
      );
      expect(c.destination, [0]);
      expect(c.flying, containsAll([1, 2]));
      expect(c.flying.intersection({...c.destination, ...c.tail}), isEmpty);
    });
  });

  test('faixas fora de ordem ou sobrepostas: assert', () {
    final plan = planFling(start: 0, x: (_) => 0, isDone: (_) => true);
    for (final bad in <List<StripSpan>>[
      [(top: 700, bottom: 1400), (top: 0, bottom: 700)],
      [(top: 0, bottom: 800), (top: 700, bottom: 1400)],
      [(top: 700, bottom: 0)],
    ]) {
      expect(
        () => classifyFling(plan, bad, viewportExtent: 700, readingSpeed: 1),
        throwsAssertionError,
      );
    }
    // Altura zero e folga entre faixas valem.
    expect(
      classifyFling(
        plan,
        [(top: 0, bottom: 0), (top: 0, bottom: 300), (top: 400, bottom: 900)],
        viewportExtent: 700,
        readingSpeed: 1,
      ).destination,
      [1, 2],
    );
  });

  test('sem caminho: só o destino', () {
    final plan = planFling(start: 1400, x: (_) => 1400, isDone: (_) => true);
    final c = classifyFling(
      plan,
      strips,
      viewportExtent: 700,
      readingSpeed: 2100,
    );
    expect(c.destination, [2]);
    expect(c.tail, isEmpty);
    expect(c.flying, isEmpty);
  });
}
