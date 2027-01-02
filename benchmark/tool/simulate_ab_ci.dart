// Simulação do IC do modo `ab` com 16 deslocamentos de código.
//
// Uso: dart run tool/simulate_ab_ci.dart [tentativas]
//
// Modelo: 16 restos de alinhamento com efeito fixo por resto (log-normal,
// dispersão `layout`), os mesmos 16 nos dois lados, o que só vale
// para o alinhamento à linha de cache (ver o README) (cada lado começa num
// resto sorteado); cada amostra tem ruído log-normal `noise`; o head é a base
// vezes `ratio`. Compara o bootstrap estratificado comum da mediana das
// medianas (reamostra dentro de cada grupo) com o de resíduos
// (`bootstrapLayoutRatio`) para vários cortes da média aparada (0,5 =
// mediana das medianas) e mede:
// cobertura do IC de 95% (contém `ratio`), `regressed` falso com razão 1,05
// (o IC inteiro acima de +5% quando a mudança é de 5%) e poder com 1,07 e
// 1,10.
import 'dart:math';

import 'package:galley_benchmark/src/modes/stats.dart';

const int _variants = 16;

/// IC do bootstrap estratificado comum (o método anterior).
RatioInterval _stratified(
  List<List<double>> base,
  List<List<double>> head,
  int resamples,
) {
  final rng = Random(42);
  final b = [for (final g in base) List<double>.filled(g.length, 0)];
  final h = [for (final g in head) List<double>.filled(g.length, 0)];
  void resample(List<List<double>> from, List<List<double>> into) {
    for (var g = 0; g < from.length; g++) {
      for (var j = 0; j < into[g].length; j++) {
        into[g][j] = from[g][rng.nextInt(from[g].length)];
      }
    }
  }

  final ratios = List<double>.filled(resamples, 0);
  for (var i = 0; i < resamples; i++) {
    resample(base, b);
    resample(head, h);
    ratios[i] = medianOfMedians(h) / medianOfMedians(b);
  }
  ratios.sort();
  return (
    lower: ratios[(0.025 * resamples).floor()],
    point: medianOfMedians(head) / medianOfMedians(base),
    upper: ratios[(0.975 * resamples).ceil() - 1],
  );
}

double _gauss(Random r) {
  final u = 1 - r.nextDouble();
  return sqrt(-2 * log(u)) * cos(2 * pi * r.nextDouble());
}

void main(List<String> args) {
  final trials = args.isEmpty ? 1000 : int.parse(args.first);
  const resamples = 1000;
  const layout = 0.08;
  for (final noise in [0.03, 0.06]) {
    for (final perVariant in [2]) {
      for (final method in [
        'estratificado',
        'resíduos 0,5',
        'resíduos 0,375',
        'resíduos 0,25',
        'resíduos 0,125',
        'resíduos 0',
      ]) {
        final trim = method == 'estratificado'
            ? 0.5
            : double.parse(method.split(' ').last.replaceAll(',', '.'));
        final line = StringBuffer(
          'ruído ${(noise * 100).round()}%, 16×$perVariant, $method:',
        );
        for (final ratio in [1.0, 1.05, 1.07, 1.10]) {
          final rng = Random(7);
          var covered = 0;
          var regressed = 0;
          for (var t = 0; t < trials; t++) {
            final effect = [
              for (var k = 0; k < _variants; k++) exp(layout * _gauss(rng)),
            ];
            final b0 = rng.nextInt(_variants);
            final h0 = rng.nextInt(_variants);
            List<List<double>> side(int start, double scale) => [
              for (var v = 0; v < _variants; v++)
                [
                  for (var j = 0; j < perVariant; j++)
                    scale *
                        effect[(start + v) % _variants] *
                        exp(noise * _gauss(rng)),
                ],
            ];
            final base = side(b0, 1);
            final head = side(h0, ratio);
            final ci = method == 'estratificado'
                ? _stratified(base, head, resamples)
                : bootstrapLayoutRatio(
                    base,
                    head,
                    resamples: resamples,
                    seed: t,
                    trim: trim,
                  );
            if (ci.lower <= ratio && ratio <= ci.upper) covered++;
            if (decideAb(ci) == AbVerdict.regressed) regressed++;
          }
          final pct = (int n) => (100 * n / trials).toStringAsFixed(1);
          line.write(
            ' razão ${ratio.toStringAsFixed(2)}: cobertura ${pct(covered)}%, '
            'regressed ${pct(regressed)}%;',
          );
        }
        print(line);
      }
    }
  }
}
