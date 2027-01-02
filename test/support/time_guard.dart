/// Guardas de tempo de parede dos testes "em tempo linear".
///
/// Com a CPU disputada (outros processos, testes em paralelo), o ruído só
/// soma tempo: o menor de algumas execuções é o estimador estável, não a
/// média nem uma execução só. E a razão entre dois tamanhos não depende da
/// velocidade da máquina, ao contrário de um teto absoluto: um laço
/// quadrático multiplica o tempo pelo quadrado da razão dos tamanhos, longe
/// da folga dada ao linear.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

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

@Native<Int Function(Int, Pointer<Int64>)>(
  symbol: 'clock_gettime',
  isLeaf: true,
)
external int _clockGettime(int clock, Pointer<Int64> time);

/// Tempo de CPU da thread atual, em µs (`CLOCK_THREAD_CPUTIME_ID`), ou `null`
/// onde não há (Windows). Não anda enquanto outro processo está na CPU.
int? threadCpuMicros() {
  final clock = switch (Platform.operatingSystem) {
    'linux' || 'android' => 3,
    'macos' || 'ios' => 16,
    _ => null,
  };
  if (clock == null) return null;
  final time = Int64List(2);
  if (_clockGettime(clock, time.address) != 0) return null;
  return time[0] * 1000000 + time[1] ~/ 1000;
}

/// Menor tempo de CPU, em µs, de [runs] execuções de [body], síncrono; de
/// parede, onde não há o de CPU ([threadCpuMicros]).
int bestCpuMicros(void Function() body, {int runs = 3}) {
  if (threadCpuMicros() == null) return bestMicros(body, runs: runs);
  var best = -1;
  for (var i = 0; i < runs; i++) {
    final start = threadCpuMicros()!;
    body();
    final t = threadCpuMicros()! - start;
    if (best < 0 || t < best) best = t;
  }
  return best;
}

/// Confere que [run], síncrono, termina em até [limit].
///
/// O `timeout` do teste não serve para isso: código síncrono não é
/// interrompido por ele, e o teste passa mesmo depois do prazo.
void expectWithin(Duration limit, void Function() run) {
  final watch = Stopwatch()..start();
  run();
  watch.stop();
  expect(watch.elapsed, lessThan(limit));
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
  expect(
    tBig,
    lessThan(limit),
    reason:
        'n=$small: $tSmall µs; n=$big: $tBig µs '
        '(limite ${limit.round()} µs, razão ${(tBig / tSmall).toStringAsFixed(1)})',
  );
}

/// Confere que [run] é linear pela razão `t(16n)/t(n) < 64` (linear ≈ 16,
/// quadrático ≈ 256: margem de 4× para os dois lados).
///
/// Mede o tempo de CPU da thread, não o de parede: com a CPU disputada, uma
/// medida curta cabe inteira na vez do processo e a longa não, e a razão de
/// um caso linear passava de 64 sem defeito nenhum.
///
/// n começa em [start] e dobra até `t(n)` passar de 10 ms (abaixo disso, o
/// ruído domina a razão) ou n chegar a [maxN]: numa máquina rápida, sem esse
/// teto, 16n pode passar do que o motor de regex aguenta na pilha. As medidas de n e 16n são intercaladas (uma
/// rajada de carga atinge as duas), com o mínimo de 3 de cada; se a razão
/// passar do limite, mede de novo até 2 vezes: um caso quadrático falha
/// sempre, um pico de carga raramente se repete três vezes.
void expectSixteenfoldLinear(
  String Function(int n) build,
  void Function(String input) run, {
  int start = 1000,
  int maxN = 1 << 20,
}) {
  var n = start;
  var small = build(n);
  run(small); // aquece
  var tn = bestCpuMicros(() => run(small));
  while (tn < 10000 && n < maxN) {
    n *= 2;
    small = build(n);
    tn = bestCpuMicros(() => run(small));
  }
  final big = build(16 * n);
  for (var attempt = 0; ; attempt++) {
    var tSmall = -1;
    var tBig = -1;
    for (var i = 0; i < 3; i++) {
      final s = bestCpuMicros(() => run(small), runs: 1);
      final b = bestCpuMicros(() => run(big), runs: 1);
      if (tSmall < 0 || s < tSmall) tSmall = s;
      if (tBig < 0 || b < tBig) tBig = b;
    }
    final ratio = tBig / tSmall;
    if (ratio < 64 || attempt == 2) {
      expect(
        ratio,
        lessThan(64),
        reason: 'n=$n, t(n)=$tSmall µs, t(16n)=$tBig µs, tentativa $attempt',
      );
      return;
    }
  }
}
