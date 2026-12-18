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
    expect(plan.samples.last.t, lessThanOrEqualTo(10 + 1 / 60));
    expect(plan.end, closeTo(1000, 2));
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
