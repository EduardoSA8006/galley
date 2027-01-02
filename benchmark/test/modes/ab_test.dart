import 'dart:convert';
import 'dart:io';

import 'package:galley_benchmark/src/catalog.dart';
import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/orchestration.dart';
import 'package:galley_benchmark/src/modes/stats.dart';
import 'package:test/test.dart';

AbSamples _s(double ns, {int checksum = 7, double spread = 0}) => AbSamples(
  iterations: 5,
  checksum: checksum,
  nsPerIteration: [for (var i = -2; i <= 2; i++) ns + i * spread],
);

/// Amostras em [means].length variantes (5 por variante, ruído ±0,5).
AbSamples _v(List<double> means) => AbSamples(
  iterations: 5,
  checksum: 7,
  nsPerIteration: [
    for (final m in means)
      for (var i = -2; i <= 2; i++) m + i * 0.25,
  ],
  variants: [
    for (var v = 0; v < means.length; v++)
      for (var i = 0; i < 5; i++) v,
  ],
);

void main() {
  group('abBenchEnvironment', () {
    test('só os benchmarks de abVmOptions levam flags da VM', () {
      expect(
        abBenchEnvironment('layout/scroll-first-window')['DART_VM_OPTIONS'],
        '--new_gen_semi_initial_size=8,--new_gen_semi_max_size=8',
      );
      expect(
        abBenchEnvironment('layout/table-large'),
        isNot(contains('DART_VM_OPTIONS')),
      );
    });

    test('os ids de abVmOptions estão no catálogo', () {
      final ids = {for (final b in Catalog.all()) b.id};
      expect(ids, containsAll(abVmOptions.keys));
    });
  });

  group('parseTimedRun', () {
    test('lê ns e checksum', () {
      final r = parseTimedRun('ns=123456\nchecksum=-9\n');
      expect(r.ns, 123456);
      expect(r.checksum, -9);
    });
    test('saída sem ns lança FormatException', () {
      expect(() => parseTimedRun('checksum=1\n'), throwsFormatException);
      expect(() => parseTimedRun('ns=5\n'), throwsFormatException);
    });
  });

  group('calibrateIterations', () {
    test('~100 ms por amostra: k = 1 + 100ms / ns por iteração', () {
      expect(calibrateIterations(2e6), 51); // 2 ms -> 50 medidas
      expect(calibrateIterations(10e6), 11); // 10 ms -> 10 medidas
    });
    test('iteração longa: ao menos 8 medidas, para diluir a fase do GC', () {
      expect(calibrateIterations(25e6), 9);
      // `layout/table-large` no CI: 60 a 70 ms caía entre 1 e 2 medidas.
      expect(calibrateIterations(60e6), calibrateIterations(70e6));
      expect(calibrateIterations(900e6), 9);
    });
    test('minMeasured: 1 aceita uma medida só', () {
      expect(calibrateIterations(900e6, minMeasured: 1), 2);
    });
    test('iteração minúscula é limitada', () {
      expect(calibrateIterations(1), maxAbIterations);
      expect(calibrateIterations(0), maxAbIterations);
    });
  });

  group('evaluateAb', () {
    final result = evaluateAb(
      base: {
        'fast': _s(1000, spread: 10),
        'slow': _s(1000, spread: 10),
        'same': _s(1000, spread: 10),
        'gone': _s(5),
        'sum': _s(1000, checksum: 1),
      },
      head: {
        'fast': _s(800, spread: 10),
        'slow': _s(1300, spread: 10),
        'same': _s(1000, spread: 10),
        'new': _s(9),
        'sum': _s(1000, checksum: 2),
      },
    );
    final rows = {for (final r in result.rows) r.benchId: r};

    test('classifica cada benchmark', () {
      expect(rows['fast']!.verdict, AbVerdict.improved);
      expect(rows['slow']!.verdict, AbVerdict.regressed);
      expect(rows['same']!.verdict, AbVerdict.inconclusiveOrOk);
      expect(rows['gone']!.verdict, AbVerdict.removed);
      expect(rows['new']!.verdict, AbVerdict.added);
      expect(rows['new']!.ci, isNull);
    });
    test('checksums divergentes saem em checksumMismatches', () {
      expect(result.checksumMismatches, ['sum']);
    });
    test('exitCode: 2 com checksum divergente, 1 com regressão, 0 sem', () {
      expect(result.exitCode, 2);
      final noSum = evaluateAb(
        base: {'a': _s(1000, spread: 10)},
        head: {'a': _s(1300, spread: 10)},
      );
      expect(noSum.exitCode, 1);
      final ok = evaluateAb(
        base: {'a': _s(1000, spread: 10)},
        head: {'a': _s(1000, spread: 10), 'b': _s(3)},
      );
      expect(ok.exitCode, 0);
    });
    test('BMF: wall-time-ns do head com limites absolutos; sem removed', () {
      final json =
          jsonDecode(jsonEncode(result.toBmf())) as Map<String, Object?>;
      expect(json.keys, containsAll(['fast', 'slow', 'same', 'new', 'sum']));
      expect(json.containsKey('gone'), isFalse);
      final slow = (json['slow']! as Map)['wall-time-ns']! as Map;
      expect(slow['value'], 1300);
      expect(slow['lower_value'], lessThan(1300));
      expect(slow['upper_value'], greaterThan(1300));
      expect(
        slow['lower_value'],
        closeTo(1000 * rows['slow']!.ci!.lower, 1e-6),
      );
      final added = (json['new']! as Map)['wall-time-ns']! as Map;
      expect(added['value'], 9);
      expect(added.containsKey('lower_value'), isFalse);
    });
  });

  test('relatório: tabela com razão, IC e status', () {
    final r = evaluateAb(
      base: {'a/b': _s(1000, spread: 10)},
      head: {'a/b': _s(1300, spread: 10)},
      notes: const ['nota de teste'],
    );
    final md = renderAbReport(r, rounds: 15);
    expect(md, contains('# Comparação de tempo (A/B)'));
    expect(md, contains('15 rodadas'));
    expect(md, contains('> nota de teste'));
    expect(md, contains('`a/b`'));
    expect(md, contains('regressed'));
    expect(md, contains('+30,0%'));
  });

  test('BMF: lower_value ≤ value ≤ upper_value mesmo se o IC não envolve o ponto', () {
    // Mediana do head acima do IC (IC todo abaixo do ponto): o limite superior
    // é ajustado para o valor.
    const row = AbRow(
      benchId: 'x',
      base: 1000,
      head: 1100,
      ci: (lower: 0.9, point: 1.1, upper: 1.05),
      verdict: AbVerdict.inconclusiveOrOk,
    );
    final m =
        (AbResult(
                  rows: const [row],
                  checksumMismatches: const [],
                  notes: const [],
                  threshold: 0.05,
                ).toBmf()['x']!
                as Map)['wall-time-ns']!
            as Map;
    expect(m['lower_value'], lessThanOrEqualTo(m['value'] as num));
    expect(m['upper_value'], greaterThanOrEqualTo(m['value'] as num));
  });

  group('timedRun', () {
    // O executável devolve no checksum o tamanho das flags que recebeu.
    Future<int> flagsLength(String id) async {
      final tmp = await Directory.systemTemp.createTemp('galley-ab-test-');
      try {
        final exe = File('${tmp.path}/runner')
          ..writeAsStringSync(
            '#!/bin/sh\n'
            'echo ns=1\n'
            'echo "checksum=\${#DART_VM_OPTIONS}"\n',
          );
        await Process.run('chmod', ['+x', exe.path]);
        final r = await timedRun(exe, id, 2, tmp, const Duration(seconds: 30));
        return r.checksum;
      } finally {
        await tmp.delete(recursive: true);
      }
    }

    test('as flags de abVmOptions chegam ao processo medido', () async {
      for (final e in abVmOptions.entries) {
        expect(await flagsLength(e.key), e.value.length, reason: e.key);
      }
      expect(await flagsLength('layout/table-large'), 0);
    }, testOn: '!windows');
  });

  group('baseSupportsTiming', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('ab-fake-'));
    tearDown(() => tmp.delete(recursive: true));

    File fake(String body) {
      final f = File('${tmp.path}/runner')
        ..writeAsStringSync('#!/bin/sh\n$body\n');
      Process.runSync('chmod', ['+x', f.path]);
      return f;
    }

    test('exit 0 -> aceita', () async {
      expect(await baseSupportsTiming(fake('echo ns=1'), tmp), isTrue);
    });
    test('exit 64 citando --timing -> não aceita (tudo added)', () async {
      final exe = fake(
        'echo \'Could not find an option "--timing"\' >&2; exit 64',
      );
      expect(await baseSupportsTiming(exe, tmp), isFalse);
    });
    test('exit 64 sem citar --timing -> falha (70)', () async {
      final exe = fake('echo outro >&2; exit 64');
      await expectLater(
        baseSupportsTiming(exe, tmp),
        throwsA(isA<MeasurementFailure>()),
      );
    });
    test('queda (exit 70) -> falha, não "sem suporte"', () async {
      await expectLater(
        baseSupportsTiming(fake('echo boom >&2; exit 70'), tmp),
        throwsA(isA<MeasurementFailure>()),
      );
    });
    test('travamento estoura o timeout e vira falha', () async {
      await expectLater(
        baseSupportsTiming(
          fake('sleep 30'),
          tmp,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(isA<MeasurementFailure>()),
      );
    });
  });

  group('evaluateAb com deslocamentos', () {
    test('layout trocado entre os lados não reprova', () {
      final r = evaluateAb(
        base: {
          'x': _v([100, 100, 100, 108]),
        },
        head: {
          'x': _v([108, 100, 100, 100]),
        },
      );
      expect(r.rows.single.verdict, isNot(AbVerdict.regressed));
      // Mesmos layouts nos dois lados: mesma média aparada (com 4 grupos, o
      // corte de 12,5% não tira nenhum), razão 1.
      expect(r.rows.single.base, closeTo(102, 1e-9));
      expect(r.rows.single.head, closeTo(102, 1e-9));
    });
    test('regressão em todas as variantes reprova', () {
      final r = evaluateAb(
        base: {
          'x': _v([100, 100, 100, 100]),
        },
        head: {
          'x': _v([108, 108, 108, 108]),
        },
      );
      expect(r.rows.single.verdict, AbVerdict.regressed);
      expect(r.exitCode, 1);
    });
    test('uma variante só = gate antigo (bootstrapMedianRatio)', () {
      final b = _s(1000, spread: 10);
      final h = _s(1040, spread: 10);
      final r = evaluateAb(base: {'x': b}, head: {'x': h});
      final ci = bootstrapMedianRatio(b.nsPerIteration, h.nsPerIteration);
      expect(
        (r.rows.single.ci!.lower, r.rows.single.ci!.upper),
        (ci.lower, ci.upper),
      );
    });
    test('relatório cita os deslocamentos', () {
      final r = evaluateAb(
        base: {
          'x': _v([100, 100, 100, 100]),
        },
        head: {
          'x': _v([100, 100, 100, 100]),
        },
      );
      final md = renderAbReport(r, rounds: 16, layoutVariants: 4);
      expect(
        md,
        contains(
          '4 deslocamentos de código, os mesmos nos dois lados; média aparada '
          '(12,5% de cada ponta) das medianas por deslocamento',
        ),
      );
      expect(
        renderAbReport(r, rounds: 16),
        isNot(contains('deslocamentos de código')),
      );
    });
  });

  group('CLI ab', () {
    Future<ProcessResult> cli(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      ['run', 'tool/bench.dart', 'ab', ...args],
    );
    test('--rounds 2 sai com 64', () async {
      final r = await cli([
        '--base',
        'HEAD',
        '--head',
        'HEAD',
        '--rounds',
        '2',
      ]);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
    test('--rounds 15 com --layout-variants 4 sai com 64', () async {
      final r = await cli([
        '--base',
        'HEAD',
        '--head',
        'HEAD',
        '--rounds',
        '15',
        '--layout-variants',
        '4',
      ]);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
    test('--rounds 4 com --layout-variants 4 sai com 64 (< 2 × 4)', () async {
      final r = await cli([
        '--base',
        'HEAD',
        '--head',
        'HEAD',
        '--rounds',
        '4',
        '--layout-variants',
        '4',
      ]);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
    test('--layout-variants 0 sai com 64', () async {
      final r = await cli([
        '--base',
        'HEAD',
        '--head',
        'HEAD',
        '--layout-variants',
        '0',
      ]);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
    test('--layout-variants 17 sai com 64 (só 16 restos módulo 64)', () async {
      final r = await cli([
        '--base',
        'HEAD',
        '--head',
        'HEAD',
        '--rounds',
        '34',
        '--layout-variants',
        '17',
      ]);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
    test('sem --base sai com 64', () async {
      final r = await cli(['--head', 'HEAD']);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
  });
}
