import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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

/// Iterações `k` por execução: as de [calibrateIterations] para
/// [flutterLayoutTargetSample], até [maxFlutterLayoutIterations]. Uma medida
/// basta: o mínimo do `ab` é para as execuções curtas dele.
int flutterLayoutIterations(double perIterationNs) => calibrateIterations(
  perIterationNs,
  target: flutterLayoutTargetSample,
  minMeasured: 1,
).clamp(2, maxFlutterLayoutIterations);

/// Tempo máximo de cada execução do app.
const Duration defaultFlutterLayoutTimeout = Duration(minutes: 5);

/// Tempo máximo de cada `flutter build linux`.
const Duration _buildTimeout = Duration(minutes: 30);

/// Iterações da execução de calibração (1 de aquecimento + 2 medidas).
const int _calibrationIterations = 3;

/// Prefixo dos ids dos benchmarks de render (FPS, jank, abertura, recepção,
/// RSS; `render_benches.dart` do app): rodam uma vez por execução e
/// imprimem linhas `metric=`; não têm calibração nem tempo por iteração.
const String renderIdPrefix = 'render/';

/// Rodadas intercaladas dos benchmarks de render (cada execução leva de
/// segundos a meio minuto).
const int defaultRenderRounds = 3;

/// Uma medida de um benchmark de render: o valor e a unidade (`us`,
/// `count` ou `bytes`).
typedef RenderValue = ({double value, String unit});

/// Resultado de uma execução do app (`--timing`): o de [parseTimedRun] e,
/// nos benchmarks com orçamento por passo, os passos que estouraram
/// (`overruns=`, o pior das iterações medidas) e o maior passo
/// (`max-step-ns=`); nos de render, as medidas (`metric=ID/MEDIDA
/// value=N unit=UNIDADE`) por nome.
typedef FlutterRun = ({
  int ns,
  int checksum,
  int? overruns,
  int? maxStepNs,
  Map<String, RenderValue> metrics,
});

/// Lê a saída do app: `ns=` e `checksum=` (obrigatórios, como em
/// [parseTimedRun]), `overruns=`/`max-step-ns=` e as linhas `metric=`
/// (opcionais).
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
    metrics: {
      for (final m in _metricLine.allMatches(out))
        m[1]!: (value: double.parse(m[2]!), unit: m[3]!),
    },
  );
}

final RegExp _metricLine = RegExp(
  r'^metric=(\S+) value=(-?\d+(?:\.\d+)?) unit=(us|count|bytes)\s*$',
  multiLine: true,
);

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
      .where((l) => l.startsWith('flutter/') || l.startsWith(renderIdPrefix))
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
    final allHeadIds = (await head.list())..sort();
    final allBaseIds = base == null ? const <String>[] : await base.list();
    bool isRender(String id) => id.startsWith(renderIdPrefix);
    final headIds = allHeadIds.where((id) => !isRender(id)).toList();
    final baseIds = allBaseIds.where((id) => !isRender(id)).toList();
    final renderIds = allHeadIds.where(isRender).toList();
    final baseSamples = <String, AbSamples>{};
    final headSamples = <String, AbSamples>{};
    final baseSides = <String, _Side>{};
    final headSides = <String, _Side>{};
    for (final id in headIds) {
      logSink.writeln('flutter-layout  $id');
      final probe = await _timed(head, id, _calibrationIterations);
      final k = flutterLayoutIterations(
        probe.ns / (_calibrationIterations - 1),
      );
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

    // Render: uma execução por lado e rodada (sem calibração), as medidas
    // de cada uma guardadas por nome.
    final renderBase = <String, Map<String, List<double>>>{};
    final renderHead = <String, Map<String, List<double>>>{};
    final renderRounds = math.min(rounds, defaultRenderRounds);
    for (final id in renderIds) {
      logSink.writeln('flutter-layout  $id');
      final onBase = base != null && allBaseIds.contains(id);
      final b = renderBase[id] = {};
      final h = renderHead[id] = {};
      Future<void> once(
        FlutterLayoutApp app,
        Map<String, List<double>> into,
      ) async {
        final r = await _timed(app, id, 2);
        if (r.metrics.isEmpty) {
          throw MeasurementFailure('$id: a saída não tem linhas metric=');
        }
        for (final e in r.metrics.entries) {
          (into[e.key] ??= []).add(e.value.value);
        }
      }

      for (var i = 0; i < renderRounds; i++) {
        if (i.isEven) {
          if (onBase) await once(base, b);
          await once(head, h);
        } else {
          await once(head, h);
          if (onBase) await once(base, b);
        }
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
    if (renderIds.isNotEmpty) {
      report.write(
        renderReport(renderIds, renderBase, renderHead, rounds: renderRounds),
      );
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
    for (final id in renderIds) {
      out.addAll(
        renderBmf({
          for (final e in renderHead[id]!.entries) e.key: median(e.value),
        }),
      );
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

/// Unidade da medida [name] (`<id>/<medida>`), só para formatar.
String _renderUnit(String name) {
  final m = name.split('/').last;
  if (m.startsWith('jank-') ||
      m.endsWith('frames') ||
      m == 'turns' ||
      m == 'opens' ||
      m == 'screens' ||
      m == 'slice-overruns' ||
      m == 'mounted-pages') {
    return 'count';
  }
  if (name.startsWith('render/rss/')) return 'bytes';
  return 'us';
}

String _renderValue(double? v, String unit) {
  if (v == null) return '—';
  switch (unit) {
    case 'us':
      return '${(v / 1000).toStringAsFixed(2).replaceAll('.', ',')} ms';
    case 'bytes':
      final mib = (v / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',');
      return '$mib MiB';
    default:
      return v.toStringAsFixed(0);
  }
}

/// Medidas de render em que **mais** é pior e que sinalizam `regressed`:
/// quadros com jank e estouros de fatia.
bool _isRenderRegressionMetric(String name) {
  final m = name.split('/').last;
  return m == 'jank-frames' || m == 'slice-overruns';
}

/// `true` se o head passa da base além do ruído: acima dela em pelo menos
/// 2 e 10%.
bool renderRegressed(double base, double head) =>
    head > base && head - base >= 2 && head >= base * 1.1;

/// Seção "Render" do relatório: por benchmark, a mediana de cada medida em
/// base e head. Informativo: `regressed` marca jank ou estouros de fatia
/// do head acima da base ([renderRegressed]) e nada reprova.
String renderReport(
  List<String> ids,
  Map<String, Map<String, List<double>>> base,
  Map<String, Map<String, List<double>>> head, {
  required int rounds,
}) {
  final out = StringBuffer()
    ..writeln()
    ..writeln('## Render (FPS, jank, abertura, recepção, RSS)')
    ..writeln()
    ..writeln(
      'Medianas de $rounds execuções por lado (cada execução abre o livro '
      'grande sintético num app de perfil sob `xvfb-run`; o raster é por '
      'software, então o jank absoluto vale só para comparar base e head). '
      '`regressed` (informativo): jank ou estouros de fatia do head acima '
      'da base em pelo menos 2 e 10%. Estouros de fatia incluem o tempo '
      'dos ouvintes de `changes`; `max-slice` é o maior desde a abertura.',
    );
  for (final id in ids) {
    final h = head[id]!;
    final b = base[id] ?? const <String, List<double>>{};
    out
      ..writeln()
      ..writeln('### `$id`')
      ..writeln()
      ..writeln('| medida | base | head | |')
      ..writeln('|---|---:|---:|---|');
    for (final name in h.keys) {
      final unit = _renderUnit(name);
      final hv = median(h[name]!);
      final bv = b[name] == null ? null : median(b[name]!);
      final String flag;
      if (bv == null) {
        flag = 'added';
      } else if (_isRenderRegressionMetric(name) && renderRegressed(bv, hv)) {
        flag = 'regressed';
      } else {
        flag = '';
      }
      out.writeln(
        '| `${name.startsWith('$id/') ? name.substring(id.length + 1) : name}` | '
        '${_renderValue(bv, unit)} | '
        '${_renderValue(hv, unit)} | $flag |',
      );
    }
  }
  return out.toString();
}

/// BMF de uma medida de render: `metric` → (benchmark, slug), ou `null`
/// se a medida só vai no relatório.
({String bench, String slug})? bmfTargetOf(String metric) {
  final parts = metric.split('/');
  if (parts.length != 3 || parts[0] != 'render') return null;
  final id = 'render/${parts[1]}';
  final m = parts[2];
  switch ((parts[1], m)) {
    case ('first-page', 'first-page'):
      return (bench: id, slug: bmf.MeasureSlug.firstPageUs);
    case ('open-jank', 'jank-frames'):
      return (bench: id, slug: bmf.MeasureSlug.openJankFrames);
    case ('theme-switch', 'max-frame'):
      return (bench: id, slug: bmf.MeasureSlug.themeSwitchMaxFrameUs);
    case ('page-turn' || 'scroll' || 'theme-switch', 'jank-frames'):
      return (bench: id, slug: bmf.MeasureSlug.jankFrames);
    case ('page-turn' || 'scroll', 'build-p90'):
      return (bench: id, slug: bmf.MeasureSlug.frameBuildP90Us);
    case ('page-turn' || 'scroll', 'raster-p90'):
      return (bench: id, slug: bmf.MeasureSlug.frameRasterP90Us);
    case (
      'open-jank' || 'page-turn' || 'scroll' || 'theme-switch',
      'slice-overruns',
    ):
      return (bench: '$id/slice-overruns', slug: bmf.MeasureSlug.count);
    case ('rss', 'after-turns'):
      return (bench: id, slug: bmf.MeasureSlug.rssBytes);
    case ('rss', 'after-open'):
      return (bench: '$id-after-open', slug: bmf.MeasureSlug.rssBytes);
  }
  if (parts[1] == 'chapter-receive' && m.startsWith('receive-')) {
    return (
      bench: '$id-${m.substring('receive-'.length)}',
      slug: bmf.MeasureSlug.chapterReceiveUs,
    );
  }
  return null;
}

/// BMF das medidas de render de [medians] (nome → mediana do head).
Map<String, Object> renderBmf(Map<String, double> medians) {
  final byBench = <String, List<bmf.Measure>>{};
  for (final e in medians.entries) {
    final t = bmfTargetOf(e.key);
    if (t == null) continue;
    (byBench[t.bench] ??= []).add(bmf.Measure(slug: t.slug, value: e.value));
  }
  return bmf.toBmf(byBench);
}
