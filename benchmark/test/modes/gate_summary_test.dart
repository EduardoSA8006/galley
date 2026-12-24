import 'dart:io';

import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/instructions.dart';
import 'package:test/test.dart';

InstructionCount _count(int perIteration, int checksum) => InstructionCount(
  lowIterations: 1,
  highIterations: 4,
  low: 100,
  high: 100 + perIteration * 3,
  checksum: checksum,
);

AbSamples _samples(double ns, int checksum) => AbSamples(
  iterations: 5,
  checksum: checksum,
  nsPerIteration: [for (var i = -2; i <= 2; i++) ns + i * 0.1],
);

typedef _Gate = ({int exitCode, String report});

/// `lento` regride se [slower]; `mudou` diverge no checksum se [changed].
_Gate _instructions({required bool slower, required bool changed}) {
  final r = evaluateGate(
    base: {'x/lento': _count(1000, 1), 'x/mudou': _count(1000, 1)},
    head: {
      'x/lento': _count(slower ? 1100 : 1000, 1),
      'x/mudou': _count(1000, changed ? 2 : 1),
    },
  );
  return (exitCode: r.exitCode, report: renderReport(r));
}

_Gate _ab({required bool slower, required bool changed}) {
  final r = evaluateAb(
    base: {'x/lento': _samples(1000, 1), 'x/mudou': _samples(1000, 1)},
    head: {
      'x/lento': _samples(slower ? 1300 : 1000, 1),
      'x/mudou': _samples(1000, changed ? 2 : 1),
    },
    resamples: 500,
  );
  return (exitCode: r.exitCode, report: renderAbReport(r, rounds: 5));
}

/// Roda o agregador do CI com o relatório real de uma fatia só e o rótulo
/// `output-change-accepted`.
Future<ProcessResult> _aggregate(_Gate gate) async {
  final dir = await Directory.systemTemp.createTemp('galley-aggregate-');
  addTearDown(() => dir.delete(recursive: true));
  final shard = await Directory('${dir.path}/shards/s1')
      .create(recursive: true);
  await File('${shard.path}/shard').writeAsString('1/1\n');
  await File('${shard.path}/exit-code').writeAsString('${gate.exitCode}\n');
  await File('${shard.path}/bmf.json').writeAsString('{}');
  await File('${shard.path}/report.md').writeAsString(gate.report);
  return Process.run(
    'bash',
    [
      '../.github/scripts/bench-aggregate.sh',
      '${dir.path}/shards',
      '${dir.path}/out',
    ],
    environment: {
      'ACCEPT_REGRESSION': 'false',
      'ACCEPT_OUTPUT_CHANGE': 'true',
      'NEEDS_RESULT': 'failure',
      'GITHUB_STEP_SUMMARY': '${dir.path}/summary',
    },
  );
}

void main() {
  for (final (name, gate) in [('instructions', _instructions), ('ab', _ab)]) {
    group('resumo do gate $name', () {
      test('informa regressão e checksum em separado', () {
        final both = gate(slower: true, changed: true);
        expect(both.exitCode, 2);
        expect(
          both.report.trimRight(),
          endsWith('<!-- galley-gate regressed=1 checksum=1 -->'),
        );
        expect(
          gate(slower: false, changed: false).report.trimRight(),
          endsWith('<!-- galley-gate regressed=0 checksum=0 -->'),
        );
      });

      test('o agregador lê o relatório real', () async {
        final changed = await _aggregate(gate(slower: false, changed: true));
        expect(changed.exitCode, 0, reason: '${changed.stdout}');
        final both = await _aggregate(gate(slower: true, changed: true));
        expect(both.exitCode, 1, reason: '${both.stdout}');
        expect(both.stdout, contains('perf-regression-accepted'));
        expect(both.stdout, isNot(contains('não dá para separar')));
      }, testOn: 'linux');
    });
  }

  test('o custo é comparado mesmo com checksum divergente', () {
    final i = evaluateGate(
      base: {'x': _count(1000, 1)},
      head: {'x': _count(1100, 2)},
    );
    expect(i.checksumMismatches, ['x']);
    expect(i.rows.single.status, GateStatus.regressed);
    final a = evaluateAb(
      base: {'x': _samples(1000, 1)},
      head: {'x': _samples(1300, 2)},
      resamples: 500,
    );
    expect(a.checksumMismatches, ['x']);
    expect(a.rows.single.verdict.name, 'regressed');
  });

  test('o relatório informativo do ab não leva o resumo do gate', () {
    final r = evaluateAb(base: const {}, head: {'x': _samples(10, 1)});
    expect(
      renderAbReport(r, rounds: 5, informative: true),
      isNot(contains('galley-gate')),
    );
  });
}
