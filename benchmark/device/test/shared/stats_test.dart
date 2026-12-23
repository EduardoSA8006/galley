import 'dart:math';

import 'package:galley_device_meter/src/shared/stats.dart';
import 'package:galley_device_meter/src/shared/verdict.dart';
import 'package:test/test.dart';

/// Pares log-normais: o par inteiro varia [pairSd]; cada execução, [sd].
(List<double>, List<double>) _pairs(
  Random r,
  double ratio, {
  int n = 12,
  double sd = 0.07,
  double pairSd = 0,
}) {
  double normal() =>
      sqrt(-2 * log(1 - r.nextDouble())) * cos(2 * pi * r.nextDouble());
  final a = <double>[], b = <double>[];
  for (var i = 0; i < n; i++) {
    final base = 2000 * exp(pairSd * normal());
    a.add(base * exp(sd * normal()));
    b.add(base * ratio * exp(sd * normal()));
  }
  return (a, b);
}

/// Fração de [draws] sessões em que sai mais rápida ou mais lenta.
double _claims(double ratio, {double pairSd = 0, int draws = 20000}) {
  final r = Random(7);
  var claims = 0;
  for (var i = 0; i < draws; i++) {
    final (a, b) = _pairs(r, ratio, pairSd: pairSd);
    final v = judge(pairedRatio(a, b));
    if (v == Verdict.faster || v == Verdict.slower) claims++;
  }
  return claims / draws;
}

void main() {
  test('mediana', () {
    expect(median([3, 1, 2]), 2);
    expect(median([4, 1, 2, 3]), 2.5);
    expect(() => median([]), throwsArgumentError);
  });

  test('valores conhecidos', () {
    final a = [for (var i = 0; i < 12; i++) 100.0 + i];
    expect(pairedRatio(a, a), (point: 1.0, low: 1.0, high: 1.0));
    final half = pairedRatio(a, [for (final v in a) v / 2]);
    expect(half, (point: 0.5, low: 0.5, high: 0.5));
    // Pares muito diferentes entre si, razão sempre 1,1: é a razão por par.
    expect(
      pairedRatio(
        [10, 1000, 100, 20, 30, 40, 50],
        [11, 1100, 110, 22, 33, 44, 55],
      ).point,
      closeTo(1.1, 1e-12),
    );
    // Razões 1 a 12, conta à mão: do 2º ao 11º valor a cobertura é
    // 1 − 26/4096 = 99,37%; do 3º ao 10º, 1 − 158/4096 = 96,14%. Para 98,3%:
    // parte = 1,0652/3,2227 = 0,3305; peso = 10·0,3305/(2 + 8·0,3305) = 0,712.
    final spread = pairedRatio(List.filled(12, 1), [
      for (var i = 1; i <= 12; i++) i.toDouble(),
    ]);
    expect(spread.point, 6.5);
    expect(spread.low, closeTo(2.712, 0.001));
    expect(spread.high, closeTo(10.288, 0.001));
  });

  test('diferença clara é vista dos dois lados; entrada ruim lança', () {
    final (a, b) = _pairs(Random(1), 0.8, sd: 0.05);
    expect(judge(pairedRatio(a, b)), Verdict.faster);
    expect(judge(pairedRatio(b, a)), Verdict.slower);
    for (final (x, y) in [
      (<double>[], <double>[]),
      (a.sublist(0, 6), b.sublist(0, 6)),
      (a, b.sublist(1)),
      ([0.0, ...a.skip(1)], b),
      (a, [-1.0, ...b.skip(1)]),
      (a, [double.nan, ...b.skip(1)]),
    ]) {
      expect(() => pairedRatio(x, y), throwsArgumentError);
    }
  });

  test('veredito pelos limites do intervalo', () {
    for (final (low, high, want) in [
      (0.81, 0.92, Verdict.faster),
      (1.03, 1.20, Verdict.slower),
      (0.96, 1.04, Verdict.equivalent),
      (0.95, 1.05, Verdict.equivalent),
      (0.93, 1.04, Verdict.unclear),
      (0.96, 1.06, Verdict.unclear),
      (0.90, 1.0, Verdict.unclear),
      // Fora de 1 vem antes de "sem diferença".
      (0.96, 0.99, Verdict.faster),
    ]) {
      final r = (point: (low + high) / 2, low: low, high: high);
      expect(judge(r), want, reason: '$low–$high');
      expect(judge(r, comparable: false), Verdict.withheld);
    }
    expect(judge(null), Verdict.withheld);
  });

  test('a página trocada só pesa se um lado troca e o outro não', () {
    List<bool> changed(int n) => [for (var i = 0; i < 12; i++) i < n];
    for (final (a, b, want) in [
      (6, 5, true),
      (5, 0, false),
      (6, 6, false),
      (12, 0, true),
      (0, 6, true),
    ]) {
      expect(contentChangedDiffers(changed(a), changed(b)), want);
    }
  });

  group('simulação', () {
    test('a mesma versão dos dois lados quase nunca acusa diferença', () {
      expect(_claims(1), lessThanOrEqualTo(0.025));
      // O que varia de um par para outro não muda isso.
      expect(_claims(1, pairSd: 0.2), lessThanOrEqualTo(0.025));
    });

    test('10% é vista em cerca de dois terços das vezes', () {
      expect(_claims(0.9), inInclusiveRange(0.62, 0.76));
    });

    test('20% mais rápida é vista quase sempre', () {
      expect(_claims(0.8), greaterThanOrEqualTo(0.95));
    });
  }, tags: 'slow');
}
