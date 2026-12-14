/// Guardas de tempo de parede dos testes "em tempo linear".
///
/// Com a CPU disputada (outros processos, testes em paralelo), o ruído só
/// soma tempo: o menor de algumas execuções é o estimador estável, não a
/// média nem uma execução só. E a razão entre dois tamanhos não depende da
/// velocidade da máquina, ao contrário de um teto absoluto: um laço
/// quadrático multiplica o tempo pelo quadrado da razão dos tamanhos, longe
/// da folga dada ao linear.
library;

import 'package:flutter_test/flutter_test.dart';

/// Menor tempo, em µs, de [runs] execuções de [body].
int bestMicros(void Function() body, {int runs = 3}) {
  var best = -1;
  final watch = Stopwatch();
  for (var i = 0; i < runs; i++) {
    watch
      ..reset()
      ..start();
    body();
    watch.stop();
    final t = watch.elapsedMicroseconds;
    if (best < 0 || t < best) best = t;
  }
  return best;
}

/// Confere que [run] escala no máximo linearmente de [small] para [big].
///
/// Mede o melhor de [runs] execuções de cada tamanho, intercaladas (uma
/// rajada de carga atinge os dois), depois de uma execução de aquecimento
/// do JIT com [small]. O grande não pode passar de
/// `slack × (big / small) × t(small) + floor`: o piso aditivo [floor]
/// absorve o ruído quando `t(small)` é pequeno.
///
/// Use `big / small = 8`: sob carga (load ~30) o GC e a cache deixam o
/// linear em até ~15× (folga 2,5: limite 20×); um termo quadrático cresce
/// 64× e reprova assim que, no tamanho grande, passa de ~2× o custo
/// linear. Com razão 4, a folga que a carga pede só reprovaria acima de
/// ~8×.
void expectScalesLinearly(
  void Function(int n) run, {
  required int small,
  required int big,
  double slack = 2.5,
  Duration floor = const Duration(milliseconds: 100),
  int runs = 3,
}) {
  assert(0 < small && small < big);
  run(small);
  var tSmall = -1;
  var tBig = -1;
  for (var i = 0; i < runs; i++) {
    final s = bestMicros(() => run(small), runs: 1);
    final b = bestMicros(() => run(big), runs: 1);
    if (tSmall < 0 || s < tSmall) tSmall = s;
    if (tBig < 0 || b < tBig) tBig = b;
  }
  final limit = slack * (big / small) * tSmall + floor.inMicroseconds;
  // ignore: avoid_print
  print(
    'ZZ $small:$tSmall $big:$tBig lim=${limit.round()} r=${(tBig / tSmall).toStringAsFixed(2)}',
  );
  expect(
    tBig,
    lessThan(limit),
    reason:
        'n=$small: $tSmall µs; n=$big: $tBig µs '
        '(limite ${limit.round()} µs, razão ${(tBig / tSmall).toStringAsFixed(1)})',
  );
}
