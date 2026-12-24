/// Razão pareada entre duas variantes, com intervalo de confiança.
library;

import 'dart:math';

import 'package:galley_device_meter/src/shared/rules.dart';

/// A razão B/A e o intervalo dela.
typedef Ratio = ({double point, double low, double high});

/// Mediana de [values], que não pode ser vazia.
double median(Iterable<double> values) {
  final v = [...values]..sort();
  if (v.isEmpty) throw ArgumentError('mediana de lista vazia');
  final mid = v.length ~/ 2;
  return v.length.isOdd ? v[mid] : (v[mid - 1] + v[mid]) / 2;
}

/// Quantos pares são precisos para um intervalo com [confidence]: com menos,
/// nem do menor ao maior valor ele chega lá.
const int fewestPairs = 7;

/// A mediana das razões `b[i] / a[i]`, com o intervalo dela. A razão é por
/// par: o que muda de um par para outro (temperatura, tarefas do sistema)
/// atinge os dois lados e se cancela.
///
/// O intervalo sai dos postos das razões, com interpolação entre dois deles
/// (Hettmansperger e Sheather, 1986), sem supor a forma do ruído. A
/// reamostragem da mediana, com 12 pares, acusava diferença entre versões
/// iguais em 3,7% das vezes, o dobro do prometido; assim fica em ~2%.
Ratio pairedRatio(
  List<double> a,
  List<double> b, {
  double confidence = confidence,
}) {
  final n = a.length;
  bool usable(double v) => v.isFinite && v > 0;
  if (n < fewestPairs || b.length != n || ![...a, ...b].every(usable)) {
    throw ArgumentError('esperado $fewestPairs pares ou mais, positivos');
  }
  final r = [for (var i = 0; i < n; i++) b[i] / a[i]]..sort();

  // Chance de a mediana verdadeira ficar entre o k-ésimo menor e o k-ésimo
  // maior: 1 − 2·P(Binomial(n, ½) < k).
  double coverage(int k) {
    var term = 1.0, sum = 0.0;
    for (var i = 0; i < k; i++) {
      sum += term;
      term = term * (n - i) / (i + 1);
    }
    return 1 - 2 * sum / pow(2, n);
  }

  var k = 1;
  while (coverage(k + 1) >= confidence) {
    k++;
  }
  final share = (coverage(k) - confidence) / (coverage(k) - coverage(k + 1));
  final inner = (n - k) * share / (k + (n - 2 * k) * share);
  double between(double outer, double next) =>
      outer == next ? outer : outer + inner * (next - outer);
  return (
    point: median(r),
    low: between(r[k - 1], r[k]),
    high: between(r[n - k], r[n - k - 1]),
  );
}
