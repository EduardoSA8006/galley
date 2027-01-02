import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../bmf.dart' as bmf;
import 'layout_variants.dart';
import 'orchestration.dart';
import 'stats.dart';

/// Rodadas intercaladas (base, head) por benchmark: 2 por deslocamento
/// ([kAbLayoutVariants]), uma em cada ordem.
const int defaultRounds = 32;

/// Deslocamentos de código por lado no modo `ab` (o tamanho de
/// [kAbLayoutVariants]: os 16 restos módulo 64).
const int defaultLayoutVariants = 16;

/// Duração alvo de cada amostra (as iterações medidas de uma execução).
///
/// 100 ms com 32 rodadas mede o mesmo tempo por lado que os 200 ms com 16
/// rodadas do gate de 4 deslocamentos.
const Duration targetSampleTime = Duration(milliseconds: 100);

/// Mínimo de iterações medidas por execução, mesmo que passem de
/// [targetSampleTime].
///
/// Em qual iteração cai a primeira coleta da geração velha depende do lixo que
/// o `setUp` deixou. Com 1 ou 2 medidas, um lado podia
/// pagar uma coleta a mais em todas as execuções: no PR #193 o
/// `layout/table-large` marcava a geração velha dentro da única iteração
/// medida no head e logo depois dela na base. A diferença é de uma coleta por
/// execução, então cai na proporção das medidas.
const int minMeasuredIterations = 8;

/// Máximo de iterações `k` por execução, para benchmarks minúsculos.
const int maxAbIterations = 100000;

/// Tempo máximo de cada execução do `bench_runner` no modo `ab`.
const Duration defaultAbTimeout = Duration(minutes: 5);

/// Iterações da execução de calibração (1 de aquecimento + 2 medidas).
const int _calibrationIterations = 3;

/// Resultado de uma execução `bench_runner --timing`.
typedef TimedRun = ({int ns, int checksum});

/// Lê `ns=` e `checksum=` da saída de `bench_runner --timing`.
///
/// Lança [FormatException] se alguma das linhas faltar.
TimedRun parseTimedRun(String out) {
  final ns = RegExp(r'^ns=(\d+)\s*$', multiLine: true).firstMatch(out);
  final sum = checksumPattern.firstMatch(out);
  if (ns == null || sum == null) {
    throw FormatException('saída sem ns= e checksum=:\n$out');
  }
  return (ns: int.parse(ns[1]!), checksum: int.parse(sum[1]!));
}

/// Iterações `k` para uma execução durar cerca de [target] medida.
///
/// A primeira iteração só aquece e não conta, então `k = 1 + medidas`, com
/// `medidas = target / perIterationNs`, de [minMeasured] para cima, com `k`
/// até [maxAbIterations].
int calibrateIterations(
  double perIterationNs, {
  Duration target = targetSampleTime,
  int minMeasured = minMeasuredIterations,
}) {
  if (perIterationNs <= 0) return maxAbIterations;
  final measured = (target.inMicroseconds * 1000 / perIterationNs).round();
  return (1 + measured).clamp(1 + minMeasured, maxAbIterations);
}

/// Amostras de tempo de um benchmark numa versão.
final class AbSamples {
  /// Cria o conjunto.
  const AbSamples({
    required this.iterations,
    required this.checksum,
    required this.nsPerIteration,
    this.variants = const [],
  });

  /// `k` usado em cada execução.
  final int iterations;

  /// Checksum devolvido pelo benchmark.
  final int checksum;

  /// Uma amostra por rodada: ns por iteração medida.
  final List<double> nsPerIteration;

  /// Deslocamento de código de cada amostra (paralelo a [nsPerIteration]);
  /// vazia = todas da variante 0.
  final List<int> variants;

  /// Amostras agrupadas por deslocamento, em ordem crescente de variante.
  List<List<double>> get byVariant {
    if (variants.isEmpty) return [nsPerIteration];
    if (variants.length != nsPerIteration.length) {
      throw ArgumentError('variants e nsPerIteration com tamanhos diferentes');
    }
    final groups = <int, List<double>>{};
    for (var i = 0; i < variants.length; i++) {
      (groups[variants[i]] ??= []).add(nsPerIteration[i]);
    }
    final keys = groups.keys.toList()..sort();
    return [for (final k in keys) groups[k]!];
  }

  /// Valor central: a mediana com um deslocamento só; com vários, a mediana
  /// das medianas por deslocamento aparada ([layoutCenter]).
  double get center {
    final groups = byVariant;
    return groups.length == 1 ? median(groups.single) : layoutCenter(groups);
  }
}

/// Uma linha da comparação A/B.
final class AbRow {
  /// Cria a linha.
  const AbRow({
    required this.benchId,
    required this.base,
    required this.head,
    required this.ci,
    required this.verdict,
  });

  /// Id do benchmark.
  final String benchId;

  /// Valor central da base (ns por iteração; ver [AbSamples.center]), se
  /// medida.
  final double? base;

  /// Valor central do head (ns por iteração), se existir.
  final double? head;

  /// IC da razão head/base; `null` em `added` e `removed`.
  final RatioInterval? ci;

  /// Veredito.
  final AbVerdict verdict;
}

/// Resultado do modo `ab`.
final class AbResult {
  /// Cria o resultado.
  const AbResult({
    required this.rows,
    required this.checksumMismatches,
    required this.notes,
    required this.threshold,
  });

  /// Linhas ordenadas por id.
  final List<AbRow> rows;

  /// Ids com checksums diferentes entre base e head.
  final List<String> checksumMismatches;

  /// Observações para o relatório.
  final List<String> notes;

  /// Limite de regressão usado.
  final double threshold;

  /// 2 se algum checksum diverge (mesmo que algum benchmark também tenha
  /// regredido; ver [gateSummaryLine]), 1 se só houve regressão, 0 se não.
  int get exitCode {
    if (checksumMismatches.isNotEmpty) return 2;
    if (rows.any((r) => r.verdict == AbVerdict.regressed)) return 1;
    return 0;
  }

  /// BMF `wall-time-ns`: valor = mediana do head; `lower`/`upper` = limites
  /// do IC da razão aplicados à mediana da base. Benchmarks removidos ficam
  /// de fora.
  Map<String, Object> toBmf() => bmf.toBmf({
    for (final r in rows)
      if (r.head != null)
        r.benchId: [
          bmf.Measure(
            slug: bmf.MeasureSlug.wallTimeNs,
            value: r.head!,
            // O percentil do bootstrap pode não envolver o ponto; os limites
            // são ajustados para valer lower ≤ value ≤ upper.
            lower: r.ci == null ? null : min(r.head!, r.base! * r.ci!.lower),
            upper: r.ci == null ? null : max(r.head!, r.base! * r.ci!.upper),
          ),
        ],
  });
}

/// Compara as amostras de [base] e [head], por id.
///
/// Com um deslocamento de código só, o IC é o [bootstrapMedianRatio] das
/// amostras; com mais de um (em qualquer lado), o
/// [bootstrapLayoutRatio] (bootstrap de resíduos por deslocamento).
AbResult evaluateAb({
  required Map<String, AbSamples> base,
  required Map<String, AbSamples> head,
  List<String> notes = const [],
  double threshold = 0.05,
  int resamples = 10000,
}) {
  final ids = {...base.keys, ...head.keys}.toList()..sort();
  final rows = <AbRow>[];
  final mismatches = <String>[];
  for (final id in ids) {
    final b = base[id];
    final h = head[id];
    final bm = b == null || b.nsPerIteration.isEmpty ? null : b.center;
    if (h == null) {
      rows.add(
        AbRow(
          benchId: id,
          base: bm,
          head: null,
          ci: null,
          verdict: AbVerdict.removed,
        ),
      );
    } else if (b == null) {
      rows.add(
        AbRow(
          benchId: id,
          base: null,
          head: h.center,
          ci: null,
          verdict: AbVerdict.added,
        ),
      );
    } else {
      if (b.checksum != h.checksum) mismatches.add(id);
      final bg = b.byVariant;
      final hg = h.byVariant;
      final ci = bg.length == 1 && hg.length == 1
          ? bootstrapMedianRatio(bg.single, hg.single, resamples: resamples)
          : bootstrapLayoutRatio(bg, hg, resamples: resamples);
      rows.add(
        AbRow(
          benchId: id,
          base: bm,
          head: h.center,
          ci: ci,
          verdict: decideAb(ci, threshold: threshold),
        ),
      );
    }
  }
  return AbResult(
    rows: rows,
    checksumMismatches: mismatches,
    notes: notes,
    threshold: threshold,
  );
}

String _pct(double ratio) {
  final v = (ratio - 1) * 100;
  final s = v.abs().toStringAsFixed(1).replaceAll('.', ',');
  return '${v < 0 ? '−' : '+'}$s%';
}

String _time(double? ns) {
  if (ns == null) return '—';
  if (ns >= 1e6) return '${(ns / 1e6).toStringAsFixed(3)} ms';
  if (ns >= 1e3) return '${(ns / 1e3).toStringAsFixed(3)} µs';
  return '${ns.toStringAsFixed(0)} ns';
}

/// Relatório Markdown do modo `ab`; com [layoutVariants] > 1, cita os
/// deslocamentos de código. [title] troca o título; com [informative], o
/// critério diz que `regressed` só informa (o modo não reprova).
String renderAbReport(
  AbResult r, {
  required int rounds,
  int layoutVariants = 1,
  String title = 'Comparação de tempo (A/B)',
  bool informative = false,
}) {
  final limit = '+${(r.threshold * 100).toStringAsFixed(0)}%';
  final b = StringBuffer()
    ..writeln('# $title')
    ..writeln()
    ..writeln(
      '$rounds rodadas intercaladas · mediana por iteração · '
      'IC 95% bootstrap da razão head/base · '
      '${informative ? 'informativo: `regressed` (IC inteiro acima de $limit) não reprova' : 'reprova se o IC fica inteiro acima de $limit'}',
    )
    ..writeln();
  if (layoutVariants > 1) {
    b
      ..writeln(
        '$layoutVariants deslocamentos de código, os mesmos nos dois lados; '
        'média aparada (12,5% de cada ponta) das medianas por deslocamento',
      )
      ..writeln();
  }
  for (final note in r.notes) {
    b.writeln('> $note');
  }
  if (r.notes.isNotEmpty) b.writeln();
  b
    ..writeln('| benchmark | base | head | variação | IC 95% | status |')
    ..writeln('|---|---:|---:|---:|---|---|');
  for (final row in r.rows) {
    final ci = row.ci;
    b.writeln(
      '| `${row.benchId}` | ${_time(row.base)} | ${_time(row.head)} | '
      '${ci == null ? '—' : _pct(ci.point)} | '
      '${ci == null ? '—' : '${_pct(ci.lower)} … ${_pct(ci.upper)}'} | '
      '${_verdictName(row.verdict)} |',
    );
  }
  if (r.checksumMismatches.isNotEmpty) {
    b
      ..writeln()
      ..writeln('## Checksums divergentes')
      ..writeln();
    for (final id in r.checksumMismatches) {
      b.writeln('- `$id`');
    }
  }
  if (!informative) {
    b
      ..writeln()
      ..writeln(
        gateSummaryLine(
          regressed: r.rows
              .where((x) => x.verdict == AbVerdict.regressed)
              .length,
          checksum: r.checksumMismatches.length,
        ),
      );
  }
  return b.toString();
}

String _verdictName(AbVerdict v) =>
    v == AbVerdict.inconclusiveOrOk ? 'inconclusive_or_ok' : v.name;

/// Ambiente do `bench_runner` no modo `ab`: o do processo atual sem
/// `DART_VM_OPTIONS`, para medir com o comportamento da VM de produção
/// (GC concorrente incluído). Base e head usam exatamente o mesmo.
Map<String, String> abEnvironment() => {
  for (final e in Platform.environment.entries)
    if (e.key != 'DART_VM_OPTIONS') e.key: e.value,
};

/// Flags da VM de um benchmark no modo `ab`, iguais nos dois lados, para os
/// casos em que o `setUp` decidiria o tempo das iterações.
///
/// `layout/scroll-first-window` prepara o capítulo no `setUp` e mede só a
/// primeira tela, com quase nada vivo por iteração. A geração nova cresce
/// quando mais de ~10% sobrevive a uma coleta e não encolhe: o tamanho dela
/// nas iterações (8 ou 32 MB) saía da última coleta do `setUp`. Ao crescer
/// para 32 MB, o primeiro uso de cada página nova (~6 mil faltas de página,
/// uma vez por processo) caía nos ~100 ms medidos. No PR #193, outro `setUp`
/// passou de 8 para 32 MB, e o tempo subiu 13 a 21% sem mudança no layout.
/// 8 MB é o tamanho que ele tinha até ali; as coletas das iterações
/// continuam na medida.
const Map<String, String> abVmOptions = {
  'layout/scroll-first-window':
      '--new_gen_semi_initial_size=8,--new_gen_semi_max_size=8',
};

/// Segundos de cada benchmark caro numa execução do gate (32 rodadas, base e
/// head, com partida e `setUp`), para repartir as fatias do `ab`.
///
/// Medidos pela hora das linhas `ab  <id>` nos logs da corrida 53308047236
/// (PR #193) e levados à CPU mais lenta do runner (EPYC 7763). Só os de 25 s
/// ou mais; os outros ficam perto da média deles, 13 s. Não precisa ser
/// exato: um valor velho desequilibra as fatias, mas não tira caso nenhum.
/// Um caso novo bem acima de 25 s merece entrar.
const ShardCosts abShardCosts = ShardCosts({
  'layout/tables-many': 243,
  'layout/table-large': 67,
  'reading/search-rare-cold': 67,
  'layout/chapter-large-256kib': 56,
  'style/full-large-1mib': 55,
  'style/match-descendant-heavy': 55,
  'layout/steps-4ms': 54,
  'layout/repaginate-font-size': 49,
  'layout/fragment-many-breaks': 48,
  'layout/hyphenate-long-text': 36,
  'layout/scroll-floats-800': 30,
  'reading/search-common': 29,
  'reading/quotes-1m-500-mix': 28,
  'reading/search-rare': 28,
  'layout/spine-hm-tables': 26,
  'reading/text-build-large': 26,
}, fallback: 13);

/// [abEnvironment] com as flags de [id] em [abVmOptions], se houver.
Map<String, String> abBenchEnvironment(String id) => {
  ...abEnvironment(),
  'DART_VM_OPTIONS': ?abVmOptions[id],
};

/// Uma execução medida de [id] em [exe], com as flags de [abBenchEnvironment].
Future<TimedRun> timedRun(
  File exe,
  String id,
  int iterations,
  Directory workDir,
  Duration timeout,
) async {
  final r = await runWithTimeout(
    exe.path,
    ['--bench', id, '--iterations', '$iterations', '--timing'],
    environment: abBenchEnvironment(id),
    includeParentEnvironment: false,
    workingDirectory: workDir.path,
    timeout: timeout,
    what: id,
  );
  if (r.exitCode != 0) {
    throw MeasurementFailure(
      '$id saiu com código ${r.exitCode}:\n${r.stderr}'.trimRight(),
      exitCode: r.exitCode,
    );
  }
  try {
    return parseTimedRun(r.stdout as String);
  } on FormatException catch (e) {
    throw MeasurementFailure('$id: ${e.message}');
  }
}

/// Confere que o checksum de [id] não muda entre rodadas do mesmo lado.
int _sameChecksum(String id, String side, int? previous, int current) {
  if (previous != null && previous != current) {
    throw MeasurementFailure(
      '$id: checksum instável na $side entre rodadas ou deslocamentos ($previous e $current)',
    );
  }
  return current;
}

/// Se o `bench_runner` de [exe] aceita `--timing`.
///
/// Só o código 64 com `--timing` no stderr (opção desconhecida de um runner
/// antigo) significa "não aceita". Qualquer outra falha (queda, corpus
/// ausente, sinal, tempo esgotado) lança [MeasurementFailure], para não
/// mascarar uma base quebrada como "tudo `added`". Usa [abEnvironment] e
/// [timeout], como as medições.
Future<bool> baseSupportsTiming(
  File exe,
  Directory workDir, {
  Duration timeout = defaultAbTimeout,
}) async {
  final r = await runWithTimeout(
    exe.path,
    ['--bench', 'harness/noop', '--iterations', '2', '--timing'],
    environment: abEnvironment(),
    includeParentEnvironment: false,
    workingDirectory: workDir.path,
    timeout: timeout,
    what: 'sonda de --timing',
  );
  if (r.exitCode == 0) return true;
  if (r.exitCode == 64 && (r.stderr as String).contains('--timing')) {
    return false;
  }
  throw MeasurementFailure(
    'sonda de --timing saiu com código ${r.exitCode}:\n${r.stderr}'.trimRight(),
    exitCode: r.exitCode,
  );
}

/// Confere [rounds] e [layoutVariants] do modo `ab`: `layoutVariants` entre
/// 1 e 16 (os restos módulo 64; ver `layout_variants.dart`), `rounds ≥ 3`,
/// múltiplo de `layoutVariants` e ≥ `2 × layoutVariants` (cada deslocamento
/// com rodadas nas duas ordens). Devolve a mensagem do problema, ou `null` se
/// válidos.
String? checkAbRounds(int rounds, int layoutVariants) {
  if (layoutVariants < 1) return 'layout-variants < 1';
  if (layoutVariants > kAbLayoutVariants.length) {
    return 'layout-variants > ${kAbLayoutVariants.length}';
  }
  if (rounds < 3) return 'rounds < 3';
  if (rounds % layoutVariants != 0 || rounds < 2 * layoutVariants) {
    return 'rounds ($rounds) deve ser múltiplo de layout-variants '
        '($layoutVariants) e ≥ ${2 * layoutVariants}';
  }
  return null;
}

/// Executa o modo `ab`: mede [baseRef] e [headRef] em [rounds] rodadas
/// intercaladas e decide o gate.
///
/// Os dois lados são compilados nos mesmos [layoutVariants] deslocamentos de
/// código (ver `layout_variants.dart`; com 16, todos os restos módulo 64); a
/// rodada `i` usa a variante `i % layoutVariants` nos dois lados, e o gate
/// compara a média aparada das medianas por deslocamento ([evaluateAb]). Com
/// `layoutVariants = 1`, é o gate antigo (o `bench_runner` normal, um por
/// lado, mediana simples). [rounds] precisa passar em [checkAbRounds].
///
/// Para cada benchmark, `k` é calibrado na variante 0 do head para ~100 ms
/// por amostra (a mesma `k` nos dois lados e em todas as variantes). A ordem
/// alterna entre base → head e head → base a cada rodada do mesmo
/// deslocamento (ABBA dentro de cada variante). O checksum precisa ser o
/// mesmo em todas as rodadas e variantes de um lado.
/// Cada amostra é o tempo de relógio das iterações 2 a `k`, medido dentro do
/// `bench_runner` (`--timing`): partida do processo, `setUp` e a iteração de
/// aquecimento ficam fora, então não há `noop` a descontar. [shard] mede só
/// a sua fatia do catálogo, repartido por [abShardCosts] (ver [Shard]).
/// Escreve o BMF `wall-time-ns` em
/// [outPath] e o relatório em [reportPath]. Devolve 0 (aprovado),
/// 1 (regressão), 2 (checksums divergentes) ou 70 (falha).
Future<int> runAb({
  required String baseRef,
  required String headRef,
  int rounds = defaultRounds,
  String? outPath,
  String? reportPath,
  List<String> only = const [],
  Shard shard = Shard.all,
  Duration timeout = defaultAbTimeout,
  int layoutVariants = defaultLayoutVariants,
  StringSink? log,
}) {
  final logSink = log ?? stderr;
  return runSession('galley-ab-', log: logSink, (session) async {
    final problem = checkAbRounds(rounds, layoutVariants);
    if (problem != null) throw ArgumentError(problem);
    final v = await session.prepare(
      baseRef: baseRef,
      headRef: headRef,
      only: only,
      shard: shard,
      shardCosts: abShardCosts,
      layoutVariants: layoutVariants,
    );
    final notes = [...v.notes];
    var baseExes = v.baseExes;
    if (baseExes != null &&
        !await baseSupportsTiming(
          baseExes.first,
          v.baseWorkDir,
          timeout: timeout,
        )) {
      notes.add(
        'O bench_runner da base ($baseRef) não aceita `--timing`: todos os '
        'benchmarks do head entram como `added`.',
      );
      baseExes = null;
    }

    final base = <String, AbSamples>{};
    final head = <String, AbSamples>{};
    for (final id in v.headIds) {
      logSink.writeln('ab  $id');
      final probe = await timedRun(
        v.headExe,
        id,
        _calibrationIterations,
        v.headWorkDir,
        timeout,
      );
      final k = calibrateIterations(probe.ns / (_calibrationIterations - 1));
      // Quem aceita --timing também tem --list (Task 5), logo baseIds existe.
      final onBase = baseExes != null && (v.baseIds?.contains(id) ?? false);
      final baseSamples = <double>[];
      final headSamples = <double>[];
      final baseVariants = <int>[];
      final headVariants = <int>[];
      int? baseSum;
      int? headSum;
      // Aquecimento da base (simétrico à calibração do head), descartado.
      if (onBase) await timedRun(baseExes.first, id, k, v.baseWorkDir, timeout);
      Future<void> sampleBase(int variant) async {
        final r = await timedRun(
          baseExes![variant],
          id,
          k,
          v.baseWorkDir,
          timeout,
        );
        baseSum = _sameChecksum(id, 'base', baseSum, r.checksum);
        baseSamples.add(r.ns / (k - 1));
        baseVariants.add(variant);
      }

      Future<void> sampleHead(int variant) async {
        final r = await timedRun(
          v.headExes[variant],
          id,
          k,
          v.headWorkDir,
          timeout,
        );
        headSum = _sameChecksum(id, 'head', headSum, r.checksum);
        headSamples.add(r.ns / (k - 1));
        headVariants.add(variant);
      }

      for (var i = 0; i < rounds; i++) {
        final variant = i % layoutVariants;
        // ABBA dentro de cada deslocamento: a ordem alterna a cada rodada da
        // mesma variante, para cancelar efeitos de posição sem amarrar uma
        // ordem a uma variante.
        if ((i ~/ layoutVariants).isEven) {
          if (onBase) await sampleBase(variant);
          await sampleHead(variant);
        } else {
          await sampleHead(variant);
          if (onBase) await sampleBase(variant);
        }
      }
      head[id] = AbSamples(
        iterations: k,
        checksum: headSum!,
        nsPerIteration: headSamples,
        variants: headVariants,
      );
      if (baseSamples.isNotEmpty) {
        base[id] = AbSamples(
          iterations: k,
          checksum: baseSum!,
          nsPerIteration: baseSamples,
          variants: baseVariants,
        );
      }
    }
    // Só na base: aparecem como `removed`, sem medição.
    for (final id in v.baseIds ?? const <String>[]) {
      if (!v.headIds.contains(id)) {
        base[id] = const AbSamples(
          iterations: 0,
          checksum: 0,
          nsPerIteration: [],
        );
      }
    }

    final result = evaluateAb(base: base, head: head, notes: notes);
    final report = renderAbReport(
      result,
      rounds: rounds,
      layoutVariants: layoutVariants,
    );
    if (outPath != null) {
      await File(outPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(result.toBmf()),
      );
    }
    if (reportPath != null) await File(reportPath).writeAsString(report);
    stdout.write(report);
    if (result.checksumMismatches.isNotEmpty) {
      logSink.writeln(
        'Checksums divergentes entre base e head: '
        '${result.checksumMismatches.join(', ')}',
      );
    }
    return result.exitCode;
  });
}
