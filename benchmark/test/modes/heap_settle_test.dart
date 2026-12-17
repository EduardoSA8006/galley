// Experimento de controle do gate de instruções: um `setUp` que deixa o
// heap noutro formato (aqui, 40 mil listas pequenas vivas) não pode mudar
// as instruções por iteração. Compila o `bench_runner` e roda o contador
// (perf, ou Valgrind se o perf não contar; `GALLEY_SETTLE_COUNTER` fixa um
// deles), por isso `slow`. Roda no CI na
// 1ª fatia do gate de instruções (`bench-pr.yml`), onde já há Valgrind.
@Tags(['slow'])
library;

import 'dart:io';

import 'package:galley_benchmark/src/modes/instructions.dart';
import 'package:test/test.dart';

const _bench = 'layout/table-large';
const _ballast = '40000';

void main() {
  late Directory dir;
  late File exe;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('galley-settle-');
    exe = File('${dir.path}/runner');
    final c = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'exe',
      'bin/bench_runner.dart',
      '-o',
      exe.path,
    ]);
    expect(c.exitCode, 0, reason: '${c.stderr}');
  });

  tearDownAll(() => dir.deleteSync(recursive: true));

  Future<int> perIteration(Counter counter, List<String> extra) async {
    Future<int> count(int n) async => (await runCounted(
      exe,
      _bench,
      n,
      counter,
      runnerArgs: ['--bench', _bench, '--iterations', '$n', ...extra],
    )).instructions;
    final low = await count(defaultLowIterations);
    final high = await count(defaultHighIterations);
    return ((high - low) / (defaultHighIterations - defaultLowIterations))
        .round();
  }

  test('o formato do heap deixado pelo setUp não muda a contagem', () async {
    Counter? counter;
    var base = 0;
    // `GALLEY_SETTLE_COUNTER=valgrind` fixa o contador do gate do CI.
    final forced = Platform.environment['GALLEY_SETTLE_COUNTER'];
    final counters = forced == null
        ? [Counter.perf, Counter.valgrind]
        : [Counter.values.byName(forced)];
    for (final c in counters) {
      try {
        base = await perIteration(c, const []);
        counter = c;
        break;
      } on CounterUnavailable {
        continue;
      }
    }
    if (counter == null) {
      markTestSkipped('nem perf nem valgrind disponíveis');
      return;
    }

    double drift(int base, int other) => other / base - 1;

    // Sem o settleHeap o experimento é sensível (+0,46% com Valgrind e
    // +0,47% com perf, flags do gate, Dart 3.14): prova que o lastro
    // realmente muda o estado do GC. As contagens não dependem de rodarem
    // juntas, então as três medições restantes vão em paralelo.
    final [rawBase, rawBallast, ballast] = await Future.wait([
      perIteration(counter, ['--no-settle-heap']),
      perIteration(counter, ['--no-settle-heap', '--heap-ballast', _ballast]),
      perIteration(counter, ['--heap-ballast', _ballast]),
    ]);
    expect(
      drift(rawBase, rawBallast).abs(),
      greaterThan(0.001),
      reason:
          'o lastro deixou de mexer no GC: o experimento perdeu a força '
          '($rawBase → $rawBallast)',
    );

    expect(
      drift(base, ballast).abs(),
      lessThan(0.001),
      reason: 'com settleHeap: $base → $ballast',
    );
  }, timeout: const Timeout(Duration(minutes: 15)));
}
