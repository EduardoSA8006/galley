import 'dart:convert';
import 'dart:io';

import '../bmf.dart' as bmf;
import 'ab.dart';
import 'orchestration.dart';
import 'stats.dart';

/// Caminho, dentro de um checkout, do app Flutter do modo `flutter-layout`.
const String flutterLayoutAppPath = 'benchmark/flutter_layout';

/// Nome do executável do app (o `name` do `pubspec.yaml`).
const String flutterLayoutExecutable = 'galley_flutter_layout';

/// Rodadas intercaladas padrão do modo `flutter-layout`.
const int defaultFlutterLayoutRounds = 9;

/// Duração alvo das iterações medidas de cada execução do app: as
/// iterações aqui são longas (de dezenas de ms a segundos), então `k`
/// costuma ser 2 (aquecimento + 1 medida).
const Duration flutterLayoutTargetSample = Duration(milliseconds: 500);

/// Máximo de iterações `k` por execução do app.
const int maxFlutterLayoutIterations = 50;

/// Tempo máximo de cada execução do app.
const Duration defaultFlutterLayoutTimeout = Duration(minutes: 5);

/// Tempo máximo de cada `flutter build linux`.
const Duration _buildTimeout = Duration(minutes: 30);

/// Iterações da execução de calibração (1 de aquecimento + 2 medidas).
const int _calibrationIterations = 3;

/// Resultado de uma execução do app (`--timing`): o de [parseTimedRun] e,
/// nos benchmarks com orçamento por passo, os passos que estouraram
/// (`overruns=`, o pior das iterações medidas) e o maior passo
/// (`max-step-ns=`).
typedef FlutterRun = ({int ns, int checksum, int? overruns, int? maxStepNs});

/// Lê a saída do app: `ns=` e `checksum=` (obrigatórios, como em
/// [parseTimedRun]) e `overruns=`/`max-step-ns=` (opcionais).
///
/// Lança [FormatException] se `ns=` ou `checksum=` faltar.
FlutterRun parseFlutterRun(String out) {
  final t = parseTimedRun(out);
  int? field(String name) {
    final m = RegExp('^$name=(\\d+)\\s*\$', multiLine: true).firstMatch(out);
    return m == null ? null : int.parse(m[1]!);
  }

  return (
    ns: t.ns,
    checksum: t.checksum,
    overruns: field('overruns'),
    maxStepNs: field('max-step-ns'),
  );
}

/// Um lado (base ou head) do modo: o app compilado de um checkout.
abstract interface class FlutterLayoutApp {
  /// Ids dos benchmarks do app (`--list`).
  Future<List<String>> list();

  /// Roda [id] por [iterations] iterações com `--timing` e devolve o
  /// stdout. Lança [MeasurementFailure] se o app falhar.
  Future<String> run(String id, int iterations);
}

/// O app compilado em [executable], rodado sob `xvfb-run -a` quando
/// [xvfb] (o GTK precisa de um display; no CI não há).
final class ProcessFlutterLayoutApp implements FlutterLayoutApp {
  /// Cria o lado.
  ProcessFlutterLayoutApp(
    this.executable, {
    required this.xvfb,
    this.timeout = defaultFlutterLayoutTimeout,
  });

  /// Executável do bundle de perfil.
  final File executable;

  /// Se roda sob `xvfb-run -a`.
  final bool xvfb;

  /// Tempo máximo de cada execução.
  final Duration timeout;

  Future<String> _exec(List<String> args, String what) async {
    final r = await runWithTimeout(
      xvfb ? 'xvfb-run' : executable.path,
      [
        if (xvfb) ...['-a', executable.path],
        ...args,
      ],
      environment: abEnvironment(),
      includeParentEnvironment: false,
      workingDirectory: executable.parent.path,
      timeout: timeout,
      what: what,
    );
    if (r.exitCode != 0) {
      throw MeasurementFailure(
        '$what saiu com código ${r.exitCode}:\n${r.stdout}\n${r.stderr}'
            .trimRight(),
        exitCode: r.exitCode,
      );
    }
    return r.stdout as String;
  }

  @override
  Future<List<String>> list() async => const LineSplitter()
      .convert(await _exec(['--list'], '--list do app'))
      .map((l) => l.trim())
      .where((l) => l.startsWith('flutter/'))
      .toList();

  @override
  Future<String> run(String id, int iterations) =>
      _exec(['--bench', id, '--iterations', '$iterations', '--timing'], id);
}

/// Se há display para o GTK sem `xvfb-run`.
bool _hasDisplay() {
  final env = Platform.environment;
  return (env['DISPLAY'] ?? '').isNotEmpty ||
      (env['WAYLAND_DISPLAY'] ?? '').isNotEmpty;
}

/// Compila o app de [checkout] (`flutter build linux --profile`) e devolve
/// o executável, ou `null` se o checkout não tem o app.
///
/// Lança [MeasurementFailure] se a compilação falhar.
Future<File?> buildFlutterLayoutApp(Directory checkout, StringSink log) async {
  final app = Directory('${checkout.path}/$flutterLayoutAppPath');
  if (!File('${app.path}/pubspec.yaml').existsSync()) return null;
  for (final args in [
    ['pub', 'get'],
    ['build', 'linux', '--profile'],
  ]) {
    log.writeln('flutter ${args.join(' ')} em ${app.path}…');
    final r = await runWithTimeout(
      'flutter',
      args,
      environment: Platform.environment,
      workingDirectory: app.path,
      timeout: _buildTimeout,
      what: 'flutter ${args.join(' ')}',
    );
    if (r.exitCode != 0) {
      throw MeasurementFailure(
        'flutter ${args.join(' ')} falhou em ${app.path}:\n'
                '${r.stdout}\n${r.stderr}'
            .trimRight(),
      );
    }
  }
  // build/linux/<x64|arm64>/profile/bundle/<executável>
  final linux = Directory('${app.path}/build/linux');
  if (linux.existsSync()) {
    for (final arch in linux.listSync().whereType<Directory>()) {
      final exe = File('${arch.path}/profile/bundle/$flutterLayoutExecutable');
      if (exe.existsSync()) return exe;
    }
  }
  throw MeasurementFailure('executável do app não encontrado em ${linux.path}');
}

/// Amostras de um lado: tempo por iteração e, se o app os imprime, os
/// estouros e o maior passo de cada rodada.
final class _Side {
  final List<double> ns = [];
  final List<double> overruns = [];
  final List<double> maxStep = [];
  int? checksum;

  void add(String id, String side, FlutterRun r, int k) {
    if (checksum != null && checksum != r.checksum) {
      throw MeasurementFailure(
        '$id: checksum instável na $side entre rodadas '
        '($checksum e ${r.checksum})',
      );
    }
    checksum = r.checksum;
    ns.add(r.ns / (k - 1));
    if (r.overruns != null) overruns.add(r.overruns!.toDouble());
    if (r.maxStepNs != null) maxStep.add(r.maxStepNs!.toDouble());
  }
}

Future<FlutterRun> _timed(FlutterLayoutApp app, String id, int k) async {
  final out = await app.run(id, k);
  try {
    return parseFlutterRun(out);
  } on FormatException catch (e) {
    throw MeasurementFailure('$id: ${e.message}');
  }
}

String _ms(double? ns) => ns == null
    ? '—'
    : '${(ns / 1e6).toStringAsFixed(2).replaceAll('.', ',')} ms';

String _count(double? n) => n == null ? '—' : n.toStringAsFixed(0);

/// Mede [head] e [base] (`null` = a base não tem o app: tudo `added`) em
/// [rounds] rodadas intercaladas, com a estatística do modo `ab` (mediana
/// por iteração, IC 95% bootstrap da razão das medianas, um executável por
/// lado), e escreve o relatório em [reportPath] e o BMF em [outPath].
///
/// Informativo: devolve 0 mesmo com `regressed` ou checksum divergente
/// entre base e head; [exitMeasurementFailure] só se a medição falhar
/// (app que cai, saída inesperada, checksum instável num lado).
///
/// BMF: `wall-time-ns` por benchmark (como o `ab`) e, nos que imprimem os
/// campos de orçamento, `<id>/budget-overruns` (`count`, mediana do head)
/// e `<id>/max-step` (`wall-time-ns`, mediana do maior passo do head).
Future<int> runFlutterLayoutOn({
  required FlutterLayoutApp? base,
  required FlutterLayoutApp head,
  required String baseRef,
  int rounds = defaultFlutterLayoutRounds,
  String? outPath,
  String? reportPath,
  List<String> notes = const [],
  StringSink? log,
}) async {
  final logSink = log ?? stderr;
  if (rounds < 3) throw ArgumentError.value(rounds, 'rounds', 'deve ser ≥ 3');
  try {
    final allNotes = [
      ...notes,
      if (base == null)
        'A base ($baseRef) não tem `$flutterLayoutAppPath/`: todos os '
            'benchmarks do head entram como `added`.',
    ];
    final headIds = (await head.list())..sort();
    final baseIds = base == null ? const <String>[] : await base.list();
    final baseSamples = <String, AbSamples>{};
    final headSamples = <String, AbSamples>{};
    final baseSides = <String, _Side>{};
    final headSides = <String, _Side>{};
    for (final id in headIds) {
      logSink.writeln('flutter-layout  $id');
      final probe = await _timed(head, id, _calibrationIterations);
      final k = calibrateIterations(
        probe.ns / (_calibrationIterations - 1),
        target: flutterLayoutTargetSample,
      ).clamp(2, maxFlutterLayoutIterations);
      final onBase = base != null && baseIds.contains(id);
      final b = _Side();
      final h = _Side();
      // Aquecimento da base (simétrico à calibração do head), descartado.
      if (onBase) await _timed(base, id, k);
      for (var i = 0; i < rounds; i++) {
        // Ordem alternada (ABBA) para cancelar efeitos de posição.
        if (i.isEven) {
          if (onBase) b.add(id, 'base', await _timed(base, id, k), k);
          h.add(id, 'head', await _timed(head, id, k), k);
        } else {
          h.add(id, 'head', await _timed(head, id, k), k);
          if (onBase) b.add(id, 'base', await _timed(base, id, k), k);
        }
      }
      headSides[id] = h;
      headSamples[id] = AbSamples(
        iterations: k,
        checksum: h.checksum!,
        nsPerIteration: h.ns,
      );
      if (onBase) {
        baseSides[id] = b;
        baseSamples[id] = AbSamples(
          iterations: k,
          checksum: b.checksum!,
          nsPerIteration: b.ns,
        );
      }
    }
    for (final id in baseIds) {
      if (!headIds.contains(id)) {
        baseSamples[id] = const AbSamples(
          iterations: 0,
          checksum: 0,
          nsPerIteration: [],
        );
      }
    }

    final result = evaluateAb(
      base: baseSamples,
      head: headSamples,
      notes: allNotes,
    );
    final report = StringBuffer(
      renderAbReport(
        result,
        rounds: rounds,
        title: 'Layout com o medidor real (Flutter, informativo)',
        informative: true,
      ),
    );
    final budgeted = [
      for (final id in headIds)
        if (headSides[id]!.overruns.isNotEmpty ||
            headSides[id]!.maxStep.isNotEmpty)
          id,
    ];
    if (budgeted.isNotEmpty) {
      report
        ..writeln()
        ..writeln('## Orçamento por passo')
        ..writeln()
        ..writeln(
          'Medianas das rodadas: passos acima do orçamento e o maior passo '
          'de cada execução (o pior das iterações medidas; com 1 iteração '
          'medida, o valor dela).',
        )
        ..writeln()
        ..writeln(
          '| benchmark | iterações medidas | estouros base | estouros head | '
          'maior passo base | maior passo head |',
        )
        ..writeln('|---|---:|---:|---:|---:|---:|');
      double? med(List<double>? xs) =>
          xs == null || xs.isEmpty ? null : median(xs);
      for (final id in budgeted) {
        final b = baseSides[id];
        final h = headSides[id]!;
        report.writeln(
          '| `$id` | ${headSamples[id]!.iterations - 1} | '
          '${_count(med(b?.overruns))} | '
          '${_count(med(h.overruns))} | ${_ms(med(b?.maxStep))} | '
          '${_ms(med(h.maxStep))} |',
        );
      }
    }
    if (result.checksumMismatches.isNotEmpty) {
      logSink.writeln(
        'Checksums divergentes entre base e head (informativo): '
        '${result.checksumMismatches.join(', ')}',
      );
    }

    final out = <String, Object>{...result.toBmf()};
    for (final id in budgeted) {
      final h = headSides[id]!;
      if (h.overruns.isNotEmpty) {
        out.addAll(
          bmf.toBmf({
            '$id/budget-overruns': [
              bmf.Measure(
                slug: bmf.MeasureSlug.count,
                value: median(h.overruns),
              ),
            ],
          }),
        );
      }
      if (h.maxStep.isNotEmpty) {
        out.addAll(
          bmf.toBmf({
            '$id/max-step': [
              bmf.Measure(
                slug: bmf.MeasureSlug.wallTimeNs,
                value: median(h.maxStep),
              ),
            ],
          }),
        );
      }
    }
    if (outPath != null) {
      await File(outPath)
          .writeAsString(const JsonEncoder.withIndent('  ').convert(out));
    }
    if (reportPath != null) {
      await File(reportPath).writeAsString(report.toString());
    }
    stdout.write(report);
    return 0;
  } on MeasurementFailure catch (e) {
    logSink.writeln('Falha na medição: ${e.message}');
    return exitMeasurementFailure;
  }
}

/// Executa o modo `flutter-layout`: compila o app de
/// `benchmark/flutter_layout/` em perfil (`flutter build linux --profile`)
/// nos checkouts de [baseRef] e [headRef] e compara com
/// [runFlutterLayoutOn] (informativo: nunca reprova; 70 só em falha).
///
/// Sem display, roda o app sob `xvfb-run -a` (o do CI); com
/// `DISPLAY`/`WAYLAND_DISPLAY`, direto. Base sem o app → tudo `added`.
Future<int> runFlutterLayout({
  required String baseRef,
  required String headRef,
  int rounds = defaultFlutterLayoutRounds,
  String? outPath,
  String? reportPath,
  Duration timeout = defaultFlutterLayoutTimeout,
  bool? xvfb,
  StringSink? log,
}) {
  final logSink = log ?? stderr;
  return runSession('galley-flutter-layout-', log: logSink, (session) async {
    final useXvfb = xvfb ?? !_hasDisplay();
    final headDir = await session.checkout(headRef);
    final headExe = await buildFlutterLayoutApp(headDir, logSink);
    if (headExe == null) {
      throw MeasurementFailure(
        'o head ($headRef) não tem $flutterLayoutAppPath',
      );
    }
    final baseDir = await session.checkout(baseRef);
    final baseExe = await buildFlutterLayoutApp(baseDir, logSink);
    ProcessFlutterLayoutApp side(File exe) =>
        ProcessFlutterLayoutApp(exe, xvfb: useXvfb, timeout: timeout);
    return runFlutterLayoutOn(
      base: baseExe == null ? null : side(baseExe),
      head: side(headExe),
      baseRef: baseRef,
      rounds: rounds,
      outPath: outPath,
      reportPath: reportPath,
      log: logSink,
    );
  });
}
