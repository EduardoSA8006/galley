import 'dart:convert';
import 'dart:io';

import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/flutter_layout.dart';
import 'package:galley_benchmark/src/modes/orchestration.dart';
import 'package:galley_benchmark/src/modes/stats.dart';
import 'package:test/test.dart';

/// App falso: cada execução devolve `ns = iterações medidas × nsPorIteração`
/// (com um ruído determinístico pequeno), o checksum fixo e, se dados, os
/// estouros e o maior passo.
final class _FakeApp implements FlutterLayoutApp {
  _FakeApp(
    this.nsPerIteration, {
    this.overruns,
    this.maxStepNs,
    this.checksumSalt = 0,
    this.unstableChecksum = false,
  });

  /// ns por iteração de cada benchmark.
  final Map<String, double> nsPerIteration;
  final int? overruns;
  final int? maxStepNs;
  final int checksumSalt;

  /// Checksum muda a cada execução (pedaços de medição dependentes do
  /// relógio, como no defeito da revisão da Task 19).
  final bool unstableChecksum;
  final List<String> calls = [];
  var _tick = 0;

  @override
  Future<List<String>> list() async => nsPerIteration.keys.toList();

  @override
  Future<String> run(String id, int iterations) async {
    calls.add('$id×$iterations');
    final noise = 1 + ((_tick++ % 5) - 2) * 0.002;
    final ns = (nsPerIteration[id]! * (iterations - 1) * noise).round();
    return [
      'ns=$ns',
      'checksum=${id.length * 31 + checksumSalt + (unstableChecksum ? _tick : 0)}',
      if (overruns != null) 'overruns=$overruns',
      if (maxStepNs != null) 'max-step-ns=$maxStepNs',
      '',
    ].join('\n');
  }
}

void main() {
  group('parseTimedRun / parseFlutterRun', () {
    const out =
        'flutter: algo do motor\n'
        'ns=123456789\n'
        'checksum=-42\n'
        'overruns=3\n'
        'max-step-ns=9100000\n';

    test('parseTimedRun lê ns e checksum da saída do app', () {
      final r = parseTimedRun(out);
      expect(r.ns, 123456789);
      expect(r.checksum, -42);
    });

    test('parseFlutterRun lê também overruns e o maior passo', () {
      final r = parseFlutterRun(out);
      expect(r.ns, 123456789);
      expect(r.checksum, -42);
      expect(r.overruns, 3);
      expect(r.maxStepNs, 9100000);
    });

    test('sem overruns: campos nulos', () {
      final r = parseFlutterRun('ns=10\nchecksum=1\n');
      expect(r.overruns, isNull);
      expect(r.maxStepNs, isNull);
    });

    test('sem ns lança FormatException', () {
      expect(() => parseFlutterRun('checksum=1\n'), throwsFormatException);
    });
  });

  group('runFlutterLayoutOn', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('flutter-layout-test-');
    });
    tearDown(() => tmp.delete(recursive: true));

    test('base sem o app: tudo added, saída 0', () async {
      final head = _FakeApp(
        {'flutter/chapter-large': 2e8, 'flutter/steps-4ms': 1e8},
        overruns: 2,
        maxStepNs: 7000000,
      );
      final code = await runFlutterLayoutOn(
        base: null,
        head: head,
        baseRef: 'base',
        rounds: 3,
        outPath: '${tmp.path}/bmf.json',
        reportPath: '${tmp.path}/report.md',
        log: StringBuffer(),
      );
      expect(code, 0);
      final report = File('${tmp.path}/report.md').readAsStringSync();
      expect(report, contains('`flutter/chapter-large`'));
      expect(report, contains('added'));
      expect(report, contains('não tem `benchmark/flutter_layout/`'));
      expect(report, contains('informativo'));
      final bmf = jsonDecode(
        File('${tmp.path}/bmf.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(
        (bmf['flutter/chapter-large']! as Map)['wall-time-ns'],
        isA<Map<String, Object?>>(),
      );
      expect(
        ((bmf['flutter/steps-4ms/budget-overruns']! as Map)['count']!
            as Map)['value'],
        2,
      );
      expect(
        ((bmf['flutter/steps-4ms/max-step']! as Map)['wall-time-ns']!
            as Map)['value'],
        7000000,
      );
    });

    test('regressão de 20%: relatório marca regressed e a saída é 0', () async {
      final base = _FakeApp({'flutter/chapter-large': 1e8});
      final head = _FakeApp({'flutter/chapter-large': 1.2e8});
      final code = await runFlutterLayoutOn(
        base: base,
        head: head,
        baseRef: 'base',
        rounds: 9,
        reportPath: '${tmp.path}/report.md',
        log: StringBuffer(),
      );
      expect(code, 0);
      final report = File('${tmp.path}/report.md').readAsStringSync();
      expect(report, contains('regressed'));
      expect(report, contains('+20,0%'));
      // Rodadas intercaladas: 9 no head e 9 na base, mais a calibração do
      // head e o aquecimento da base.
      expect(head.calls, hasLength(10));
      expect(base.calls, hasLength(10));
    });

    test('checksum divergente entre base e head: saída 0', () async {
      final code = await runFlutterLayoutOn(
        base: _FakeApp({'flutter/x': 1e8}),
        head: _FakeApp({'flutter/x': 1e8}, checksumSalt: 1),
        baseRef: 'base',
        rounds: 3,
        reportPath: '${tmp.path}/report.md',
        log: StringBuffer(),
      );
      expect(code, 0);
      final report = File('${tmp.path}/report.md').readAsStringSync();
      expect(report, contains('Checksums divergentes'));
    });

    test('ids diferentes: removed e added, saída 0', () async {
      final base = _FakeApp({'flutter/x': 1e8});
      final head = _FakeApp({'flutter/xy': 1e8});
      final code = await runFlutterLayoutOn(
        base: base,
        head: head,
        baseRef: 'base',
        rounds: 3,
        reportPath: '${tmp.path}/report.md',
        log: StringBuffer(),
      );
      expect(code, 0);
      final report = File('${tmp.path}/report.md').readAsStringSync();
      expect(report, contains('removed'));
      expect(report, contains('added'));
    });

    test('checksum instável entre rodadas de um lado: saída 70', () async {
      final log = StringBuffer();
      final code = await runFlutterLayoutOn(
        base: null,
        head: _FakeApp({'flutter/steps-4ms': 1e8}, unstableChecksum: true),
        baseRef: 'base',
        rounds: 3,
        log: log,
      );
      expect(code, exitMeasurementFailure);
      expect(log.toString(), contains('checksum instável'));
    });

    test('falha de medição: saída 70', () async {
      final code = await runFlutterLayoutOn(
        base: null,
        head: _BrokenApp(),
        baseRef: 'base',
        rounds: 3,
        log: StringBuffer(),
      );
      expect(code, exitMeasurementFailure);
    });
  });

  group('CLI flutter-layout', () {
    Future<ProcessResult> cli(List<String> args) => Process.run(
      Platform.resolvedExecutable,
      ['run', 'tool/bench.dart', 'flutter-layout', ...args],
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
    test('sem --base sai com 64', () async {
      final r = await cli(['--head', 'HEAD']);
      expect(r.exitCode, 64, reason: '${r.stderr}');
    });
  });

  test('evaluateAb + decideAb: a mesma estatística do modo ab', () {
    // Sanidade: o modo usa o IC 95% bootstrap da razão das medianas.
    final r = evaluateAb(
      base: {
        'a': const AbSamples(
          iterations: 2,
          checksum: 1,
          nsPerIteration: [100, 101, 99],
        ),
      },
      head: {
        'a': const AbSamples(
          iterations: 2,
          checksum: 1,
          nsPerIteration: [120, 121, 119],
        ),
      },
    );
    expect(r.rows.single.verdict, AbVerdict.regressed);
  });
}

final class _BrokenApp implements FlutterLayoutApp {
  @override
  Future<List<String>> list() async => ['flutter/chapter-large'];

  @override
  Future<String> run(String id, int iterations) async =>
      throw const MeasurementFailure('o app caiu');
}
