import 'dart:math';

import 'package:galley_benchmark/src/modes/stats.dart';
import 'package:test/test.dart';

/// [n] amostras de média [mean] com ruído gaussiano relativo [noise].
List<double> _samples(Random rng, int n, double mean, double noise) => [
  for (var i = 0; i < n; i++)
    mean *
        (1 +
            noise *
                sqrt(-2 * log(1 - rng.nextDouble())) *
                cos(2 * pi * rng.nextDouble())),
];

void main() {
  group('median', () {
    test('ímpar, par e sem alterar a lista', () {
      final xs = [3.0, 1.0, 2.0];
      expect(median(xs), 2.0);
      expect(xs, [3.0, 1.0, 2.0]);
      expect(median([4.0, 1.0, 3.0, 2.0]), 2.5);
      expect(median([5.0]), 5.0);
    });
    test('lista vazia lança ArgumentError', () {
      expect(() => median([]), throwsArgumentError);
    });
  });

  group('bootstrapMedianRatio + decideAb', () {
    const n = 15;
    late Random rng;
    setUp(() => rng = Random(7));

    AbVerdict verdict(double headMean, double headNoise) {
      final base = _samples(rng, n, 1000, 0.02);
      final head = _samples(rng, n, 1000 * headMean, headNoise);
      return decideAb(bootstrapMedianRatio(base, head));
    }

    test('duas amostras independentes da mesma distribuição: IC contém 1', () {
      final a = _samples(rng, n, 1000, 0.02);
      final b = _samples(rng, n, 1000, 0.02);
      final ci = bootstrapMedianRatio(a, b);
      expect(ci.lower, lessThanOrEqualTo(1.0));
      expect(ci.upper, greaterThanOrEqualTo(1.0));
      expect(decideAb(ci), AbVerdict.inconclusiveOrOk);
    });

    test('head 10% mais lento com ruído de 2% reprova', () {
      expect(verdict(1.10, 0.02), AbVerdict.regressed);
    });

    test('head 3% mais lento com ruído de 5% não reprova', () {
      final base = _samples(rng, n, 1000, 0.05);
      final head = _samples(rng, n, 1030, 0.05);
      expect(
        decideAb(bootstrapMedianRatio(base, head)),
        AbVerdict.inconclusiveOrOk,
      );
    });

    test('head 10% mais rápido é melhoria', () {
      expect(verdict(0.90, 0.02), AbVerdict.improved);
    });

    test('mesma seed dá o mesmo IC; seed diferente, outro', () {
      final base = _samples(rng, n, 1000, 0.03);
      final head = _samples(rng, n, 1050, 0.03);
      final a = bootstrapMedianRatio(base, head);
      final b = bootstrapMedianRatio(base, head);
      expect((a.lower, a.point, a.upper), (b.lower, b.point, b.upper));
      final c = bootstrapMedianRatio(base, head, seed: 1);
      expect(c.lower == a.lower && c.upper == a.upper, isFalse);
    });

    test('lower ≤ point ≤ upper e point = mediana(head)/mediana(base)', () {
      final base = _samples(rng, n, 1000, 0.03);
      final head = _samples(rng, n, 1100, 0.03);
      final ci = bootstrapMedianRatio(base, head);
      expect(ci.point, closeTo(median(head) / median(base), 1e-12));
      expect(ci.lower, lessThanOrEqualTo(ci.point));
      expect(ci.upper, greaterThanOrEqualTo(ci.point));
    });

    test('listas vazias lançam ArgumentError', () {
      expect(() => bootstrapMedianRatio([], [1.0]), throwsArgumentError);
      expect(() => bootstrapMedianRatio([1.0], []), throwsArgumentError);
    });
  });

  group('decideAb', () {
    test('fronteiras: lower exatamente 1,05 não reprova', () {
      expect(
        decideAb((lower: 1.05, point: 1.1, upper: 1.2)),
        AbVerdict.inconclusiveOrOk,
      );
      expect(
        decideAb((lower: 1.0501, point: 1.1, upper: 1.2)),
        AbVerdict.regressed,
      );
      expect(
        decideAb((lower: 0.8, point: 0.9, upper: 0.95)),
        AbVerdict.inconclusiveOrOk,
      );
      expect(
        decideAb((lower: 0.8, point: 0.9, upper: 0.9499)),
        AbVerdict.improved,
      );
    });
  });

  group('medianOfMedians', () {
    test('mediana das medianas de cada grupo', () {
      expect(
        medianOfMedians([
          [1, 2, 3],
          [10, 11, 12],
          [4, 5, 6],
        ]),
        5,
      );
      expect(
        medianOfMedians([
          [1],
          [3],
        ]),
        2,
      );
    });
    test('sem grupos ou grupo vazio lança ArgumentError', () {
      expect(() => medianOfMedians([]), throwsArgumentError);
      expect(
        () => medianOfMedians([
          [1],
          [],
        ]),
        throwsArgumentError,
      );
    });
  });

  group('layoutCenter', () {
    test('média aparada das medianas, 25% de cada ponta', () {
      final groups = [
        for (final m in [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 100.0]) [m, m],
      ];
      // Tira 2 de cada ponta: média de 3, 4, 5 e 6.
      expect(layoutCenter(groups, trim: 0.25), 4.5);
      // Padrão (12,5%): tira 1 de cada ponta, média de 2 a 7.
      expect(kLayoutTrim, 0.125);
      expect(layoutCenter(groups), 4.5);
      expect(layoutCenter(groups, trim: 0), closeTo(128 / 8, 1e-12));
      expect(layoutCenter(groups, trim: 0.5), medianOfMedians(groups));
    });
    test('corte negativo ou sem grupos lança ArgumentError', () {
      expect(() => layoutCenter([], trim: 0.25), throwsArgumentError);
      expect(
        () => layoutCenter([
          [1.0],
        ], trim: -0.1),
        throwsArgumentError,
      );
    });
  });

  group('bootstrapLayoutRatio', () {
    /// Quatro variantes com as medianas [means], 5 amostras cada, ruído ±0,5.
    List<List<double>> variants(List<double> means) => [
      for (final m in means) [for (var i = -2; i <= 2; i++) m + i * 0.25],
    ];

    test('layout trocado entre os lados (caso do SP4) não reprova', () {
      final ci = bootstrapLayoutRatio(
        variants([100, 100, 100, 108]),
        variants([108, 100, 100, 100]),
      );
      expect(decideAb(ci), isNot(AbVerdict.regressed));
      expect(ci.point, closeTo(1.0, 1e-12));
    });
    test('regressão em todas as variantes reprova', () {
      final ci = bootstrapLayoutRatio(
        variants([100, 100, 100, 100]),
        variants([108, 108, 108, 108]),
      );
      expect(decideAb(ci), AbVerdict.regressed);
      expect(ci.point, closeTo(1.08, 1e-12));
    });
    test('mesma seed dá o mesmo IC', () {
      final base = variants([100, 101, 99, 104]);
      final head = variants([103, 100, 102, 101]);
      final a = bootstrapLayoutRatio(base, head);
      final b = bootstrapLayoutRatio(base, head);
      expect((a.lower, a.point, a.upper), (b.lower, b.point, b.upper));
      expect(a.lower, lessThanOrEqualTo(a.point));
      expect(a.upper, greaterThanOrEqualTo(a.point));
    });
    test('16 grupos de 2: resíduos juntos dão IC com a largura do ruído', () {
      // Ruído de ±1% em torno de cada centro, centros com 8% de dispersão,
      // os mesmos nos dois lados em outra ordem (mesmos alinhamentos).
      final centers = [for (var v = 0; v < 16; v++) 100.0 + (v * 7) % 9];
      final base = [
        for (final c in centers) [c * 0.99, c * 1.01],
      ];
      final head = [
        for (var v = 0; v < 16; v++)
          [centers[(v + 5) % 16] * 0.99, centers[(v + 5) % 16] * 1.01],
      ];
      final ci = bootstrapLayoutRatio(base, head);
      expect(ci.point, closeTo(1, 1e-12));
      expect(ci.lower, lessThan(1));
      expect(ci.upper, greaterThan(1));
      // Um ruído de ±1% por amostra não pode dar IC mais largo que ±3%.
      expect(ci.upper - ci.lower, lessThan(0.06));
    });
    test('amostra não positiva lança ArgumentError', () {
      expect(
        () => bootstrapLayoutRatio([
          [0.0, 1.0],
        ], variants([1])),
        throwsArgumentError,
      );
    });
    test('grupos vazios ou parâmetros inválidos lançam ArgumentError', () {
      expect(
        () => bootstrapLayoutRatio([], variants([1])),
        throwsArgumentError,
      );
      expect(
        () => bootstrapLayoutRatio(variants([1]), variants([1]), resamples: 0),
        throwsArgumentError,
      );
    });
  });
}
