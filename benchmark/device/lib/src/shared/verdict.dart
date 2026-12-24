/// O que dá para afirmar a partir de uma razão.
library;

import 'package:galley_device_meter/src/shared/rules.dart';
import 'package:galley_device_meter/src/shared/stats.dart';

/// O veredito de uma medida, de B em relação a A.
enum Verdict {
  /// O intervalo inteiro fica abaixo de 1: B gasta menos.
  faster,

  /// O intervalo inteiro fica acima de 1: B gasta mais.
  slower,

  /// O intervalo cabe na faixa de "sem diferença".
  equivalent,

  /// Não dá para afirmar.
  unclear,

  /// Nem se tenta afirmar: os lados não são comparáveis ou faltam pares.
  withheld,
}

/// Se só um dos lados troca a página depois de mostrá-la. Um lado "troca"
/// quando metade ou mais das execuções válidas dele troca.
bool contentChangedDiffers(List<bool> a, List<bool> b) {
  bool changes(List<bool> side) =>
      side.isNotEmpty && side.where((c) => c).length * 2 >= side.length;
  return changes(a) != changes(b);
}

/// O veredito de [r]. [comparable] falso (página trocada de um lado só, ou
/// menos pares que o combinado) segura qualquer afirmação.
Verdict judge(Ratio? r, {bool comparable = true}) {
  if (r == null || !comparable) return Verdict.withheld;
  if (r.high < 1) return Verdict.faster;
  if (r.low > 1) return Verdict.slower;
  if (r.low >= equivalence.low && r.high <= equivalence.high) {
    return Verdict.equivalent;
  }
  return Verdict.unclear;
}
