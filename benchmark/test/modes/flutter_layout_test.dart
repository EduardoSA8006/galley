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
    this.render = const {},
  });

  /// Medidas dos benchmarks de render: id → (`<id>/<medida>` → valor).
  /// Os ids entram em `list()`; a saída é só `ns=`, `checksum=` e as linhas
  /// `metric=`.
  final Map<String, Map<String, num>> render;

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
  Future<List<String>> list() async => [...nsPerIteration.keys, ...render.keys];

  @override
  Future<String> run(String id, int iterations) async {
    calls.add('$id×$iterations');
    final metrics = render[id];
    if (metrics != null) {
      return [
        'ns=1000',
        'checksum=0',
        for (final e in metrics.entries)
          'metric=${e.key} value=${e.value} unit=${_unit(e.key)}',
        '',
      ].join('\n');
    }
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

String _unit(String name) =>
    name.contains('jank') || name.contains('overruns') ? 'count' : 'us';

void main() {
  test('flutterLayoutIterations: uma medida basta num caso lento', () {
    expect(flutterLayoutIterations(900e6), 2);
    expect(flutterLayoutIterations(50e6), 11);
    expect(flutterLayoutIterations(1e6), maxFlutterLayoutIterations);
  });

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

    test('parseTimedRun e parseFlutterRun leem as linhas metric=', () {
      const run =
          'ruído do motor\n'
          'ns=5\nchecksum=0\n'
          'metric=render/page-turn/jank-frames value=73 unit=count\n'
          'metric=render/page-turn/build-p90 value=1304.5 unit=us\n'
          'metric=render/rss/max value=812345678 unit=bytes\n'
          'metric=lixo sem valor\n';
      expect(parseTimedRun(run).ns, 5);
      final m = parseFlutterRun(run).metrics;
      expect(m.keys, [
        'render/page-turn/jank-frames',
        'render/page-turn/build-p90',
        'render/rss/max',
      ]);
      expect(m['render/page-turn/jank-frames'], (value: 73.0, unit: 'count'));
      expect(m['render/page-turn/build-p90'], (value: 1304.5, unit: 'us'));
      expect(m['render/rss/max']!.unit, 'bytes');
      expect(parseFlutterRun('ns=1\nchecksum=2\n').metrics, isEmpty);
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

  group('benchmarks de render', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('flutter-render-test-');
    });
    tearDown(() => tmp.delete(recursive: true));

    const metrics = {
      'render/first-page/first-page': 1800000,
      'render/open-jank/jank-frames': 5,
      'render/open-jank/slice-overruns': 18,
      'render/chapter-receive/receive-100k': 900,
      'render/chapter-receive/receive-1m': 4200,
      'render/page-turn/jank-frames': 10,
      'render/page-turn/build-p90': 1300,
      'render/page-turn/raster-p90': 1700,
      'render/scroll/jank-frames': 4,
      'render/theme-switch/jank-frames': 1,
      'render/theme-switch/max-frame': 20000,
      'render/rss/after-open': 400000000,
      'render/rss/after-turns': 450000000,
    };

    test('jank acima da base marca regressed e a saída é 0', () async {
      final base = _FakeApp({}, render: {'render/page-turn': metrics});
      final head = _FakeApp(
        {},
        render: {
          'render/page-turn': {...metrics, 'render/page-turn/jank-frames': 40},
        },
      );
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
      expect(report, contains('### `render/page-turn`'));
      expect(
        RegExp(r'`jank-frames` \| 10 \| 40 \| regressed').hasMatch(report),
        isTrue,
        reason: report,
      );
      // Uma execução por lado e rodada, sem calibração (`k = 2`).
      expect(head.calls, everyElement('render/page-turn×2'));
      expect(head.calls, hasLength(3));
    });

    test('jank igual ou dentro do ruído não marca regressed', () async {
      final base = _FakeApp({}, render: {'render/scroll': metrics});
      final head = _FakeApp(
        {},
        render: {
          'render/scroll': {...metrics, 'render/scroll/jank-frames': 5},
        },
      );
      final code = await runFlutterLayoutOn(
        base: base,
        head: head,
        baseRef: 'base',
        rounds: 3,
        reportPath: '${tmp.path}/report.md',
        log: StringBuffer(),
      );
      expect(code, 0);
      expect(
        File('${tmp.path}/report.md').readAsStringSync(),
        isNot(contains('| regressed |')),
      );
    });

    test('BMF com os slugs do render; base sem render: added', () async {
      final head = _FakeApp({}, render: {'render/all': metrics});
      final code = await runFlutterLayoutOn(
        base: _FakeApp({}),
        head: head,
        baseRef: 'base',
        rounds: 3,
        outPath: '${tmp.path}/bmf.json',
        reportPath: '${tmp.path}/report.md',
        log: StringBuffer(),
      );
      expect(code, 0);
      expect(
        File('${tmp.path}/report.md').readAsStringSync(),
        contains('added'),
      );
      final bmf = jsonDecode(
        File('${tmp.path}/bmf.json').readAsStringSync(),
      ) as Map<String, Object?>;
      num value(String bench, String slug) =>
          (((bmf[bench]! as Map)[slug]! as Map)['value']! as num);
      expect(value('render/first-page', 'first-page-us'), 1800000);
      expect(value('render/open-jank', 'open-jank-frames'), 5);
      expect(value('render/chapter-receive-100k', 'chapter-receive-us'), 900);
      expect(value('render/chapter-receive-1m', 'chapter-receive-us'), 4200);
      expect(value('render/theme-switch', 'theme-switch-max-frame-us'), 20000);
      expect(value('render/theme-switch', 'jank-frames'), 1);
      expect(value('render/page-turn', 'frame-build-p90-us'), 1300);
      expect(value('render/page-turn', 'frame-raster-p90-us'), 1700);
      expect(value('render/scroll', 'jank-frames'), 4);
      expect(value('render/rss', 'rss-bytes'), 450000000);
      expect(value('render/rss-after-open', 'rss-bytes'), 400000000);
      expect(value('render/open-jank/slice-overruns', 'count'), 18);
    });

    test('saída de render sem metric= é falha de medição', () async {
      final head = _FakeApp({}, render: {'render/page-turn': const {}});
      final code = await runFlutterLayoutOn(
        base: null,
        head: head,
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
