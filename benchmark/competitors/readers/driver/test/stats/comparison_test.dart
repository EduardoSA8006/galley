import 'dart:convert';

import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/stats/comparison.dart';
import 'package:test/test.dart';

import '../support/frames.dart' show thresholds;

/// O `stats` do `campaign.yaml` (reamostragens reduzidas só onde o teste não
/// depende do valor do IC).
const stats = StatsSpec(
  resamples: 10000,
  seed: 20261204,
  marginHi: 1.10,
  marginLo: 0.91,
  day2Rule: 'scale-by-deviation',
);

final margin = MarginSpec.fromStats(stats, droppedPp: 1.0);

/// Galley em torno de 100 (±2).
const galley100 = <double>[98, 99, 100, 101, 102, 100, 99, 101, 98, 102];

/// Concorrente em torno de 300 (±5).
const other300 = <double>[295, 297, 300, 303, 305, 300, 298, 302, 296, 304];

List<double> scaled(List<double> xs, double k) => [for (final x in xs) x * k];

void main() {
  group('cellStats', () {
    test('mediana, intervalo de ordem (2º e 9º), mínimo e máximo', () {
      final s = cellStats([10, 9, 8, 7, 6, 5, 4, 3, 2, 1]);
      expect(s.orderLo, 2);
      expect(s.orderHi, 9);
      expect(s.median, 5.5);
      expect(s.min, 1);
      expect(s.max, 10);
    });

    test('exige 10 valores', () {
      expect(() => cellStats([1, 2, 3]), throwsArgumentError);
      expect(() => cellStats(List<double>.filled(11, 1)), throwsArgumentError);
    });
  });

  group('compareCell', () {
    test('concorrente ~3× mais lento → galleyBetter com fator truncado', () {
      final c = compareCell(galley100, other300, stats, margin: margin);
      expect(c.verdict, Verdict.galleyBetter);
      expect(c.ratio, closeTo(3, 0.05));
      expect(c.ci!.lower, greaterThanOrEqualTo(1.10));
      expect(c.factor, (c.ci!.lower * 10).floorToDouble() / 10);
      expect(c.factor, inInclusiveRange(2.8, 3.0));
    });

    test('concorrente 5% mais lento → noClearDifference', () {
      final c = compareCell(
        galley100,
        scaled(galley100, 1.05),
        stats,
        margin: margin,
      );
      expect(c.verdict, Verdict.noClearDifference);
      expect(c.factor, isNull);
      expect(c.ratio, closeTo(1.05, 1e-9));
    });

    test('IC além de 10% mas intervalos de ordem sobrepostos → sem '
        'diferença clara', () {
      // Dois valores baixos no concorrente: o 2º ordenado (100) cai dentro do
      // intervalo de ordem do Galley (9º = 102), embora o IC passe de 1,10.
      const other = <double>[90, 100, 130, 131, 132, 133, 134, 135, 136, 137];
      final c = compareCell(galley100, other, stats, margin: margin);
      expect(c.ci!.lower, greaterThanOrEqualTo(1.10));
      expect(c.verdict, Verdict.noClearDifference);
      expect(c.factor, isNull);
    });

    test('Galley pior → galleyWorse, sem fator', () {
      final c = compareCell(other300, galley100, stats, margin: margin);
      expect(c.verdict, Verdict.galleyWorse);
      expect(c.ci!.upper, lessThanOrEqualTo(0.91));
      expect(c.factor, isNull);
    });

    test('medianas 0 e 0 → sem razão, sem NaN/∞ no JSON', () {
      final zeros = List<double>.filled(10, 0);
      final c = compareCell(zeros, zeros, stats, margin: margin);
      expect(c.verdict, Verdict.noClearDifference);
      expect(c.ratio, isNull);
      expect(c.ci, isNull);
      expect(c.factor, isNull);
      final json = jsonEncode(c.toJson());
      expect(json, isNot(contains('NaN')));
      expect(json, isNot(contains('Infinity')));
      expect(c.galley!.median, 0);
    });

    test('medianas 0 e 3 → sem razão, valores absolutos no JSON', () {
      final c = compareCell(
        List<double>.filled(10, 0),
        List<double>.filled(10, 3),
        stats,
        margin: margin,
      );
      expect(c.verdict, Verdict.noClearDifference);
      expect(c.ratio, isNull);
      final json = jsonEncode(c.toJson());
      expect(json, isNot(contains('NaN')));
      expect(json, isNot(contains('Infinity')));
      expect(c.other!.median, 3);
    });

    test(
      'zero numa execução (reamostragem pode dar mediana 0) → sem razão',
      () {
        final g = [0.0, ...galley100.skip(1)];
        final c = compareCell(g, other300, stats, margin: margin);
        expect(c.verdict, Verdict.noClearDifference);
        expect(c.ratio, isNull);
      },
    );

    test('mesma semente → mesmo IC', () {
      final a = compareCell(galley100, other300, stats, margin: margin);
      final b = compareCell(galley100, other300, stats, margin: margin);
      expect(a.ci!.lower, b.ci!.lower);
      expect(a.ci!.upper, b.ci!.upper);
      expect(a.ratio, b.ratio);
    });

    test('valor negativo ou não finito → ArgumentError', () {
      expect(
        () => compareCell(
          [-1, ...galley100.skip(1)],
          other300,
          stats,
          margin: margin,
        ),
        throwsArgumentError,
      );
      expect(
        () => compareCell(
          galley100,
          [double.nan, ...other300.skip(1)],
          stats,
          margin: margin,
        ),
        throwsArgumentError,
      );
    });
  });

  group('compareRateCell (quadros perdidos, diferença de taxas)', () {
    const other5 = <double>[4.8, 5.1, 5.0, 4.9, 5.2, 5.0, 4.7, 5.3, 5.0, 4.9];

    test('Galley todo zero × concorrente ~5% → galleyBetter', () {
      final c = compareRateCell(
        List<double>.filled(10, 0),
        other5,
        stats,
        margin: margin,
      );
      expect(c.verdict, Verdict.galleyBetter);
      expect(c.difference, closeTo(5.0, 1e-9));
      expect(c.diffCi!.lower, greaterThanOrEqualTo(1.0));
      expect(c.ratio, isNull);
      expect(c.ci, isNull);
      expect(c.factor, isNull);
      final json = jsonEncode(c.toJson());
      expect(json, isNot(contains('NaN')));
      expect(json, isNot(contains('Infinity')));
    });

    test('0,2% × 0,8% → sem diferença clara', () {
      final c = compareRateCell(
        const [0.2, 0.1, 0.3, 0.2, 0.2, 0.1, 0.3, 0.2, 0.2, 0.2],
        const [0.8, 0.7, 0.9, 0.8, 0.8, 0.7, 0.9, 0.8, 0.8, 0.8],
        stats,
        margin: margin,
      );
      expect(c.verdict, Verdict.noClearDifference);
      expect(c.difference, closeTo(0.6, 1e-9));
    });

    test('empate → sem diferença clara', () {
      final zeros = List<double>.filled(10, 0);
      final c = compareRateCell(zeros, zeros, stats, margin: margin);
      expect(c.verdict, Verdict.noClearDifference);
      expect(c.difference, 0);
      expect(
        compareRateCell(other5, other5, stats, margin: margin).verdict,
        Verdict.noClearDifference,
      );
    });

    test('Galley pior → galleyWorse', () {
      final c = compareRateCell(
        other5,
        List<double>.filled(10, 0),
        stats,
        margin: margin,
      );
      expect(c.verdict, Verdict.galleyWorse);
      expect(c.diffCi!.upper, lessThanOrEqualTo(-1.0));
    });

    test('IC além da margem mas intervalos de ordem sobrepostos → sem '
        'diferença clara', () {
      // Dois valores baixos no concorrente: o 2º ordenado (0) encosta no 9º
      // do Galley (0).
      const other = <double>[0, 0, 5, 5, 5, 5, 5, 5, 5, 5];
      final c = compareRateCell(
        List<double>.filled(10, 0),
        other,
        stats,
        margin: margin,
      );
      expect(c.diffCi!.lower, greaterThanOrEqualTo(1.0));
      expect(c.verdict, Verdict.noClearDifference);
    });

    test('mesma semente → mesmo IC; sem droppedPp → ArgumentError', () {
      final a = compareRateCell(
        List.filled(10, 0),
        other5,
        stats,
        margin: margin,
      );
      final b = compareRateCell(
        List.filled(10, 0),
        other5,
        stats,
        margin: margin,
      );
      expect(a.diffCi!.lower, b.diffCi!.lower);
      expect(a.diffCi!.upper, b.diffCi!.upper);
      expect(
        () => compareRateCell(
          List.filled(10, 0),
          other5,
          stats,
          margin: MarginSpec.fromStats(stats),
        ),
        throwsArgumentError,
      );
    });

    test('droppedRatePp = 100 × perdidos ÷ esperados', () {
      expect(droppedRatePp(3, 60), closeTo(5, 1e-12));
      expect(() => droppedRatePp(1, 0), throwsArgumentError);
    });

    test('classifyCell compara dropped-rate pela diferença', () {
      final c = classifyCell(
        const CellState(
          applicable: true,
          built: true,
          validRuns: 10,
          comparable: true,
        ),
        galley: List.filled(10, 0),
        other: other5,
        stats: stats,
        margin: margin,
        metric: 'dropped-rate',
      );
      expect(c.verdict, Verdict.galleyBetter);
      expect(c.difference, isNotNull);
      expect(c.ratio, isNull);
    });

    test('margem do dia 2 escala também os pontos percentuais', () {
      final m = marginAfterDay2(
        margin,
        rule: 'scale-by-deviation',
        reproduced: false,
        d: 1.2,
      );
      expect(m.droppedPp, closeTo(1.2, 1e-12));
    });
  });

  group('compareDeterministic (APK)', () {
    const mb = 1000000;

    test('10 MB × 12 MB → galleyBetter, delta 2 MB, leve', () {
      final d = compareDeterministic(10 * mb, 12 * mb, margin: margin);
      expect(d.verdict, Verdict.galleyBetter);
      expect(d.deltaBytes, 2 * mb);
      expect(d.relative, closeTo(1.2, 1e-12));
      expect(d.clearForLightweight, isTrue);
    });

    test('10 MB × 10,5 MB → galleyBetter, mas não "leve"', () {
      final d = compareDeterministic(10 * mb, 10500000, margin: margin);
      expect(d.verdict, Verdict.galleyBetter);
      expect(d.clearForLightweight, isFalse);
    });

    test('iguais → noClearDifference; maior → galleyWorse', () {
      expect(
        compareDeterministic(10 * mb, 10 * mb, margin: margin).verdict,
        Verdict.noClearDifference,
      );
      final w = compareDeterministic(12 * mb, 10 * mb, margin: margin);
      expect(w.verdict, Verdict.galleyWorse);
      expect(w.deltaBytes, -2 * mb);
      expect(w.clearForLightweight, isFalse);
    });
  });

  group('segundo dia', () {
    test('dayDeviation → maior desvio entre os leitores repetidos', () {
      expect(
        dayDeviation({'galley': (100, 120), 'outro': (300, 310)}),
        closeTo(1.2, 1e-12),
      );
      expect(dayDeviation({'galley': (120, 100)}), closeTo(1.2, 1e-12));
    });

    test('marginAfterDay2 sem reprodução escala pela divergência', () {
      final m = marginAfterDay2(
        margin,
        rule: 'scale-by-deviation',
        reproduced: false,
        d: 1.2,
      );
      expect(m.hi, closeTo(1.32, 1e-12));
      expect(m.lo, closeTo(0.758, 0.001));
    });

    test('reproduzido → margem base; regra desconhecida → ArgumentError', () {
      final m = marginAfterDay2(
        margin,
        rule: 'scale-by-deviation',
        reproduced: true,
        d: 1.2,
      );
      expect(m.hi, margin.hi);
      expect(m.lo, margin.lo);
      expect(
        () =>
            marginAfterDay2(margin, rule: 'pior-dia', reproduced: false, d: 1),
        throwsArgumentError,
      );
    });

    test('célula com IC ≈ 1,25: clara na margem base, não na nova', () {
      const g = <double>[100, 100.5, 99.5, 100, 101, 99, 100, 100.5, 99.5, 100];
      final o = scaled(g, 1.28);
      final base = compareCell(g, o, stats, margin: margin);
      expect(base.ci!.lower, inExclusiveRange(1.10, 1.32));
      expect(base.verdict, Verdict.galleyBetter);
      final wider = marginAfterDay2(
        margin,
        rule: 'scale-by-deviation',
        reproduced: false,
        d: 1.2,
      );
      expect(
        compareCell(g, o, stats, margin: wider).verdict,
        Verdict.noClearDifference,
      );
    });

    test('worstOfDays escolhe o dia de menor ci.lower', () {
      final d1 = compareCell(galley100, other300, stats, margin: margin);
      final d2 = compareCell(
        galley100,
        scaled(galley100, 2),
        stats,
        margin: margin,
      );
      expect(d1.verdict, Verdict.galleyBetter);
      expect(d2.verdict, Verdict.galleyBetter);
      expect(worstOfDays(d1, d2), same(d2));
      expect(worstOfDays(d2, d1), same(d2));
    });

    test('worstOfDays: veredito pior vence', () {
      final better = compareCell(galley100, other300, stats, margin: margin);
      final none = compareCell(
        galley100,
        scaled(galley100, 1.05),
        stats,
        margin: margin,
      );
      expect(worstOfDays(better, none), same(none));
      final failed = CellComparison.unavailable(Verdict.failed);
      expect(worstOfDays(better, failed), same(failed));
    });

    test('reproduces confere a mediana do dia 2 no intervalo de ordem', () {
      final s = cellStats([10, 9, 8, 7, 6, 5, 4, 3, 2, 1]);
      expect(reproduces(s, 2), isTrue);
      expect(reproduces(s, 9), isTrue);
      expect(reproduces(s, 9.5), isFalse);
      expect(reproduces(s, 1.5), isFalse);
    });
  });

  group('classifyCell', () {
    CellComparison classify(CellState s) => classifyCell(
      s,
      galley: galley100,
      other: other300,
      stats: stats,
      margin: margin,
      metric: 'open-cold-text-stable',
    );

    test('dropped-rate com comparable nulo → notComparable (portão fechado '
        'por padrão)', () {
      final c = classifyCell(
        const CellState(applicable: true, built: true, validRuns: 10),
        galley: List.filled(10, 0),
        other: const [4.8, 5.1, 5.0, 4.9, 5.2, 5.0, 4.7, 5.3, 5.0, 4.9],
        stats: stats,
        margin: margin,
        metric: 'dropped-rate',
      );
      expect(c.verdict, Verdict.notComparable);
    });

    test('métrica de razão com comparable nulo → compara', () {
      expect(
        classify(const CellState(applicable: true, built: true, validRuns: 10))
            .verdict,
        Verdict.galleyBetter,
      );
    });

    test('não compilou → notApplicable', () {
      expect(
        classify(const CellState(applicable: true, built: false, validRuns: 0))
            .verdict,
        Verdict.notApplicable,
      );
    });

    test('sem o cenário → notApplicable', () {
      expect(
        classify(const CellState(applicable: false, built: true, validRuns: 0))
            .verdict,
        Verdict.notApplicable,
      );
    });

    test('3 válidas → failed', () {
      final c = classify(
        const CellState(applicable: true, built: true, validRuns: 3),
      );
      expect(c.verdict, Verdict.failed);
      expect(c.ratio, isNull);
    });

    test('janela não comparável → notComparable', () {
      expect(
        classify(
          const CellState(
            applicable: true,
            built: true,
            validRuns: 10,
            comparable: false,
          ),
        ).verdict,
        Verdict.notComparable,
      );
    });

    test('tudo certo → o mesmo de compareCell', () {
      final c = classify(
        const CellState(applicable: true, built: true, validRuns: 10),
      );
      final d = compareCell(galley100, other300, stats, margin: margin);
      expect(c.verdict, d.verdict);
      expect(c.ci!.lower, d.ci!.lower);
      expect(c.factor, d.factor);
    });

    test('combine: Galley failed → failed; outro não compilou vence', () {
      const ok = CellState(applicable: true, built: true, validRuns: 10);
      const gFailed = CellState(applicable: true, built: true, validRuns: 4);
      const notBuilt = CellState(applicable: true, built: false, validRuns: 0);
      expect(classify(CellState.combine(gFailed, ok)).verdict, Verdict.failed);
      expect(
        classify(CellState.combine(gFailed, notBuilt)).verdict,
        Verdict.notApplicable,
      );
      const noWindow = CellState(
        applicable: true,
        built: true,
        validRuns: 10,
        comparable: false,
      );
      const window = CellState(
        applicable: true,
        built: true,
        validRuns: 10,
        comparable: true,
      );
      expect(
        classify(CellState.combine(window, noWindow)).verdict,
        Verdict.notComparable,
      );
      expect(CellState.combine(window, window).comparable, isTrue);
      expect(CellState.combine(ok, ok).comparable, isNull);
    });

    test('unavailable só com vereditos sem comparação', () {
      expect(
        () => CellComparison.unavailable(Verdict.galleyBetter),
        throwsArgumentError,
      );
      expect(
        () => CellComparison.unavailable(Verdict.noClearDifference),
        throwsArgumentError,
      );
      final u = CellComparison.unavailable(Verdict.notComparable);
      expect(u.ratio, isNull);
      expect(u.ci, isNull);
      expect(u.factor, isNull);
    });
  });

  group('cellJankComparable', () {
    test('mediana dos esperados abaixo do mínimo → false', () {
      expect(
        cellJankComparable([2, 3, 2, 2, 3, 2, 2, 3, 2, 2], thresholds),
        isFalse,
      );
    });

    test('19 quadros esperados → true', () {
      expect(cellJankComparable(List.filled(10, 19), thresholds), isTrue);
    });

    test('sem execução → false', () {
      expect(cellJankComparable(const [], thresholds), isFalse);
    });
  });

  group('CellKey', () {
    test('mesma métrica em cenários diferentes são células distintas', () {
      const d = CellKey(Scenario.d, 'dropped-rate', 'large', 'x');
      const e = CellKey(Scenario.ePerfetto, 'dropped-rate', 'large', 'x');
      expect(d == e, isFalse);
      expect(d, const CellKey(Scenario.d, 'dropped-rate', 'large', 'x'));
      expect({d: 1, e: 2}, hasLength(2));
    });
  });
}
