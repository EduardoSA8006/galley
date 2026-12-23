import 'dart:io';

import 'package:args/args.dart';
import 'package:galley_benchmark/src/corpus/handmade.dart';
import 'package:galley_benchmark/src/modes/ab.dart' show abEnvironment;
import 'package:galley_benchmark/src/modes/build.dart';
import 'package:galley_benchmark/src/modes/instructions.dart'
    show Counter, CounterUnavailable, counterExecutable, parsePerfInstructions;
import 'package:galley_benchmark/src/modes/local.dart' show parseMeasureOpen;
import 'package:galley_benchmark/src/modes/orchestration.dart';
import 'package:galley_benchmark/src/modes/stats.dart' as stats;

import 'cold_probe.dart' show probeSteps;

const List<String> _adapters = ['galley', 'epub_plus'];
const List<String> _books = ['hm/epub2-ncx', 'hm/typography'];
const Duration _timeout = Duration(minutes: 1);

/// Abertura a frio de livro pequeno, Galley × `epub_plus`: AOT, um processo
/// por abertura, os dois alternados a cada rodada.
///
/// `dart run tool/cold_open.dart --metric instructions|time [--runs N]
/// [--steps] [--wait-quiet <min>]`
///
/// - `instructions`: `perf stat -e instructions:u`, mediana de 5, menos a do
///   processo que sai antes de abrir o livro. Com `--steps`, também o custo de
///   cada etapa no Galley (ver `cold_probe.dart`); `resto` é a abertura
///   inteira menos as etapas (a capa e a montagem do livro).
/// - `time`: mediana de 200 do tempo de `open`. Só vale com a máquina quieta:
///   antes de medir (nunca no meio, porque a própria medição eleva a carga),
///   espera a carga de 1 min cair, até `--wait-quiet` minutos; passou disso,
///   sai com 1.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('metric', allowed: ['instructions', 'time'])
    ..addOption('runs', help: 'Execuções (padrão: 5; 200 no time).')
    ..addFlag('steps', negatable: false, help: 'Custo por etapa do Galley.')
    ..addOption('wait-quiet', defaultsTo: '15', help: 'Espera, em minutos.');
  final bool time;
  final bool steps;
  final int runs;
  final int waitMinutes;
  try {
    final parsed = parser.parse(args);
    final metric = parsed.option('metric');
    if (metric == null) throw const FormatException('--metric é obrigatório');
    time = metric == 'time';
    steps = parsed.flag('steps');
    if (time && steps) {
      throw const FormatException('--steps só vale com --metric instructions');
    }
    runs = int.parse(parsed.option('runs') ?? (time ? '200' : '5'));
    waitMinutes = int.parse(parsed.option('wait-quiet')!);
    if (runs < 1 || waitMinutes < 0) {
      throw const FormatException('--runs ≥ 1 e --wait-quiet ≥ 0');
    }
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n${parser.usage}');
    exitCode = 64;
    return;
  }

  final temp = await Directory.systemTemp.createTemp('galley-cold-open-');
  try {
    final root = await repoRoot();
    stderr.writeln('compilando...');
    final runner = await compileRunner(
      checkout: root,
      outPath: '${temp.path}/bench_runner',
    );
    final probe = steps ? await _compileProbe(root, temp) : null;
    final corpus = await buildHandmadeCorpus();
    final books = {
      for (final (i, name) in _books.indexed)
        name: File('${temp.path}/$i.epub')..writeAsBytesSync(corpus[name]!),
    };
    if (time) {
      final quiet = await waitQuiet(
        load: _loadAverage,
        limit: Duration(minutes: waitMinutes),
        sleep: Future<void>.delayed,
      );
      if (!quiet) {
        stderr.writeln(
          'a máquina não ficou quieta em $waitMinutes min '
          '(carga ${_loadAverage()}); nada foi medido',
        );
        exitCode = 1;
        return;
      }
      await _measureTime(runner, books, runs);
    } else {
      await _measureInstructions(runner, probe, books, runs);
    }
  } on CounterUnavailable catch (e) {
    stderr.writeln('$e');
    exitCode = exitMeasurementFailure;
  } on MeasurementFailure catch (e) {
    stderr.writeln('$e');
    exitCode = exitMeasurementFailure;
  } on BuildFailure catch (e) {
    stderr.writeln('$e');
    exitCode = exitMeasurementFailure;
  } finally {
    await temp.delete(recursive: true);
  }
}

/// Mediana de [values].
double median(List<num> values) =>
    stats.median([for (final v in values) v.toDouble()]);

/// Custo de cada etapa a partir do acumulado de [cumulative], na ordem do
/// mapa: a diferença para a anterior. A primeira é a base e não sai.
Map<String, double> stepCosts(Map<String, double> cumulative) {
  final costs = <String, double>{};
  double? previous;
  for (final MapEntry(key: step, :value) in cumulative.entries) {
    if (previous != null) costs[step] = value - previous;
    previous = value;
  }
  return costs;
}

/// Espera [load] (a carga de 1 min) cair a [max], conferindo a cada 10 s com
/// [sleep]. Devolve `false` se não cair em [limit].
Future<bool> waitQuiet({
  required double Function() load,
  required Duration limit,
  required Future<void> Function(Duration) sleep,
  double max = 0.5,
}) async {
  const interval = Duration(seconds: 10);
  var waited = Duration.zero;
  while (load() > max) {
    if (waited >= limit) return false;
    await sleep(interval);
    waited += interval;
  }
  return true;
}

double _loadAverage() =>
    double.parse(File('/proc/loadavg').readAsStringSync().split(' ').first);

Future<File> _compileProbe(Directory root, Directory temp) async {
  final out = '${temp.path}/cold_probe';
  final r = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'exe',
    'tool/cold_probe.dart',
    '-o',
    out,
  ], workingDirectory: '${root.path}/benchmark');
  if (r.exitCode != 0) {
    throw BuildFailure('dart compile exe do cold_probe falhou:\n${r.stderr}');
  }
  return File(out);
}

/// Os adaptadores na ordem da rodada [round]: quem vai primeiro alterna.
Iterable<String> _order(int round) =>
    round.isEven ? _adapters : _adapters.reversed;

List<String> _openArgs(String adapter, File book) => [
  '--adapter',
  adapter,
  '--measure',
  'open',
  book.path,
];

Future<void> _measureTime(
  File runner,
  Map<String, File> books,
  int runs,
) async {
  for (final MapEntry(key: name, value: book) in books.entries) {
    final ns = {for (final a in _adapters) a: <int>[]};
    // A rodada −1 aquece o cache de arquivos e é descartada.
    for (var round = -1; round < runs; round++) {
      for (final adapter in _order(round)) {
        final r = await _run(runner.path, _openArgs(adapter, book));
        _check(r, '$adapter $name');
        final sample = parseMeasureOpen(r.stdout as String).ns;
        if (round >= 0) ns[adapter]!.add(sample);
      }
    }
    for (final adapter in _adapters) {
      final ms = (median(ns[adapter]!) / 1e6).toStringAsFixed(3);
      stdout.writeln('$name $adapter: $ms ms (mediana de $runs)');
    }
  }
}

Future<void> _measureInstructions(
  File runner,
  File? probe,
  Map<String, File> books,
  int runs,
) async {
  final perf = counterExecutable(Counter.perf);
  Future<int> count(File exe, List<String> args, {int expected = 0}) async {
    final r = await _run(perf, [
      ...['stat', '-x,', '-e', 'instructions:u', '--', exe.path],
      ...args,
    ]);
    _check(r, args.join(' '), expected: expected);
    try {
      return parsePerfInstructions(r.stderr as String);
    } on FormatException catch (e) {
      throw MeasurementFailure(e.message);
    }
  }

  for (final MapEntry(key: name, value: book) in books.entries) {
    final base = {for (final a in _adapters) a: <int>[]};
    final open = {for (final a in _adapters) a: <int>[]};
    final byStep = {for (final s in probeSteps) s: <int>[]};
    for (var round = 0; round < runs; round++) {
      for (final adapter in _order(round)) {
        // `read-one` sem `--resource` sai com 64 antes de abrir o livro.
        base[adapter]!.add(
          await count(runner, [
            ...['--adapter', adapter, '--measure', 'read-one', book.path],
          ], expected: 64),
        );
        open[adapter]!.add(await count(runner, _openArgs(adapter, book)));
      }
      if (probe == null) continue;
      for (final step in probeSteps) {
        byStep[step]!.add(await count(probe, ['--step', step, book.path]));
      }
    }
    final whole = {
      for (final a in _adapters) a: median(open[a]!) - median(base[a]!),
    };
    for (final adapter in _adapters) {
      stdout.writeln('$name $adapter: ${_millions(whole[adapter]!)}');
    }
    if (probe == null) continue;
    final costs = stepCosts({
      for (final s in probeSteps) s: median(byStep[s]!),
    });
    costs['resto'] =
        whole['galley']! - costs.values.fold<double>(0, (a, b) => a + b);
    for (final MapEntry(key: step, :value) in costs.entries) {
      stdout.writeln('  $step: ${_millions(value)}');
    }
  }
}

String _millions(double instructions) =>
    '${(instructions / 1e6).toStringAsFixed(3)} M de instruções';

Future<ProcessResult> _run(String executable, List<String> args) =>
    runWithTimeout(
      executable,
      args,
      environment: abEnvironment(),
      includeParentEnvironment: false,
      workingDirectory: null,
      timeout: _timeout,
      what: args.last,
    );

void _check(ProcessResult r, String what, {int expected = 0}) {
  if (r.exitCode == expected) return;
  throw MeasurementFailure(
    '$what saiu com código ${r.exitCode}:\n${r.stderr}'.trimRight(),
    exitCode: r.exitCode,
  );
}
