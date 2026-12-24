import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../bmf.dart' as bmf;
import 'orchestration.dart';

/// Contador de instruções usado no modo `instructions`.
enum Counter {
  /// `valgrind --tool=cachegrind` (CI; não precisa de contadores de hardware).
  valgrind,

  /// `perf stat -e instructions:u` (local, em velocidade nativa).
  perf,
}

/// Iterações da execução curta: exclui a primeira iteração (inicializações
/// preguiçosas, caches estáticos) da diferença, porque ela roda nas duas.
const int defaultLowIterations = 1;

/// Iterações da execução longa: a diferença cobre 3 iterações em regime,
/// o que dilui oscilações pontuais (ex.: coleta de lixo) sem encarecer
/// demais o Valgrind no CI.
const int defaultHighIterations = 4;

/// Flags da VM aplicadas ao `bench_runner` via `DART_VM_OPTIONS` (separadas
/// por vírgula) durante a contagem, para a contagem ser determinística.
///
/// - GC sem marcação/varredura concorrentes e com uma tarefa por fase: com
///   os padrões, as threads auxiliares do GC fazem esperas que dependem do
///   tempo de relógio, e o mesmo binário variou ~3% sob o Valgrind.
/// - `--old_gen_growth_time_ratio=100`: o crescimento do heap velho também
///   depende da fração de tempo gasta em GC; com o padrão (3%), o número de
///   mark-sweeps mudava entre execuções (saltos de ~5% em
///   `container/deobfuscate-idpf`). Com 100, só o espaço decide.
/// - `--old_gen_growth_space_ratio=99` com `--old_gen_growth_rate=400`: folga
///   fixa de 400 páginas (~200 MB) no heap velho antes do primeiro
///   mark-sweep (o limite vira `usado + 400 páginas`, porque `usado ÷ 1%` é
///   maior). Sem isso o heap velho ficava no mínimo (~5 MB) e cada alocação
///   grande disparava mark-sweeps; o custo de cada um cresce com os objetos
///   do próprio programa AOT no heap, e crescer o executável (código que o
///   benchmark nem executa) mudava benchmarks de outro subsistema (+5% em
///   `container/deobfuscate-idpf` no SP3). Com a folga, nenhum benchmark do
///   catálogo faz mark-sweep nas execuções medidas; o limite não depende do
///   tamanho do programa.
/// - `--new_gen_semi_initial_size=32` com `--new_gen_semi_max_size=32`:
///   geração nova fixa no máximo a que a VM chega sozinha. É o tamanho em que
///   o `settleHeap` do `bench_runner` já a deixa; a flag o garante também
///   numa base cujo runner ainda não tem `settleHeap` (sem ela,
///   `style/parse-sheet-256kib` dava +25% contra uma base dessas, só por
///   começar com 2 MB).
/// - `--random_seed` fixo: os hash codes de identidade vêm de um gerador
///   aleatório da VM; sem semente, as colisões nos mapas mudam a cada
///   execução (~0,1% de variação).
///
/// Com isso, execuções repetidas variam ~0,001%. A contagem inclui a
/// alocação (e a cópia ou inicialização do que é alocado) e as coletas da
/// geração nova (scavenges, cujo custo não depende do tamanho do programa),
/// mas não o mark-sweep do heap velho, que só roda em quem aloca no heap
/// velho, em 4 iterações, mais que a folga deixada pelo mark-sweep do
/// `settleHeap` do `bench_runner` (pelo menos ~200 MB; em geral mais de
/// 1 GB), que também tira da contagem o estado em que o `setUp` deixa o GC.
/// O custo real do GC em tempo de parede fica com o gate `ab`, que roda com
/// as flags padrão da VM.
/// `--marker_tasks=0` não serve: a VM aborta no primeiro mark-sweep
/// (`expected: num_tasks > 0`).
const String deterministicVmOptions =
    '--no_concurrent_mark,--no_concurrent_sweep,'
    '--marker_tasks=1,--scavenger_tasks=1,'
    '--old_gen_growth_time_ratio=100,'
    '--old_gen_growth_space_ratio=99,--old_gen_growth_rate=400,'
    '--new_gen_semi_initial_size=32,--new_gen_semi_max_size=32,'
    '--random_seed=42';

/// Ajuste do `malloc` da glibc aplicado ao `bench_runner` durante a
/// contagem: uma arena só e um tcache de 1000 blocos por tamanho.
///
/// Com várias arenas, a arena de cada thread da VM depende do tempo das
/// threads (sob o Valgrind também) e muda de máquina para máquina. Com uma
/// arena só, o `malloc`/`free` das iterações cai nas listas da arena, que o
/// `settleHeap` deixa noutro estado: na glibc 2.43 do Ubuntu 26.04 (CI),
/// +0,60% em `layout/hyphenate-long-text` (2,9 M de instruções por
/// iteração, todas em `_int_malloc`/`_int_free`). Com 1000 blocos por
/// tamanho no tcache (o padrão é 7), esse vai-e-vem fica no tcache da
/// thread e não depende do estado da arena: −0,03% no CI e na glibc 2.44.
const String deterministicGlibcTunables =
    'glibc.malloc.arena_max=1:glibc.malloc.tcache_count=1000';

/// Ambiente acrescentado ao do processo para o `bench_runner` sob o
/// contador: [environment], as flags da VM ([deterministicVmOptions]) e
/// [deterministicGlibcTunables] somado a um `GLIBC_TUNABLES` que já exista
/// em [environment] ou em [parent] (padrão: o ambiente do processo),
/// separado por `:`.
Map<String, String> countedEnvironment(
  Map<String, String>? environment, {
  Map<String, String>? parent,
}) {
  final existing =
      environment?['GLIBC_TUNABLES'] ??
      (parent ?? Platform.environment)['GLIBC_TUNABLES'];
  return {
    ...?environment,
    'DART_VM_OPTIONS': deterministicVmOptions,
    'GLIBC_TUNABLES': existing == null || existing.isEmpty
        ? deterministicGlibcTunables
        : '$existing:$deterministicGlibcTunables',
  };
}

/// Tempo máximo de cada execução do `bench_runner` sob o contador.
const Duration defaultRunTimeout = Duration(minutes: 10);

/// Limite do gate: regressão acima de 0,5% reprova.
const double defaultThreshold = 0.005;

/// Lê o limite de regressão de [text] (fração em (0, 1], p.ex. `0.10`).
///
/// Lança [FormatException] se não for número ou estiver fora do intervalo.
double parseThreshold(String text) {
  final v = double.tryParse(text);
  if (v == null || !v.isFinite || v <= 0 || v > 1) {
    throw FormatException('threshold deve ser uma fração em (0, 1]: "$text"');
  }
  return v;
}

/// O contador pedido não está disponível nesta máquina.
final class CounterUnavailable implements Exception {
  /// Cria o erro com uma [message] que diz como corrigir.
  const CounterUnavailable(this.message);

  /// Valgrind não encontrado no `PATH`.
  const CounterUnavailable.valgrindMissing()
    : message = 'instale valgrind (ex.: sudo apt-get install -y valgrind)';

  /// `perf` não encontrado no `PATH`.
  const CounterUnavailable.perfMissing()
    : message =
          'instale perf (ex.: sudo apt-get install -y linux-tools-generic) '
          'ou use --counter valgrind';

  /// O perf roda, mas a máquina (ou VM) não expõe o contador de instruções.
  const CounterUnavailable.perfUnsupported()
    : message =
          'contador de instruções indisponível nesta máquina/VM; '
          'use --counter valgrind';

  /// `perf` bloqueado pelo `kernel.perf_event_paranoid` de valor [paranoid].
  CounterUnavailable.perfBlocked(Object paranoid)
    : message =
          'perf_event_paranoid=$paranoid; rode: sudo sysctl '
          'kernel.perf_event_paranoid=1 ou use --counter valgrind';

  /// Mensagem com a correção sugerida.
  final String message;

  @override
  String toString() => 'CounterUnavailable: $message';
}

final _iRefs = RegExp(r'I\s+refs:\s+([\d,]+)');

/// Lê a contagem `I refs` do stderr do cachegrind.
///
/// Lança [FormatException] se a linha não existir.
int parseCachegrindInstructions(String stderrText) {
  final m = _iRefs.firstMatch(stderrText);
  if (m == null) {
    throw const FormatException('linha "I refs" ausente na saída do Valgrind');
  }
  return int.parse(m[1]!.replaceAll(',', ''));
}

/// Lê a contagem de `perf stat -x, -e instructions:u`.
///
/// Soma todas as linhas CSV cujo evento é de instruções: em CPUs híbridas o
/// perf separa `cpu_core/instructions:u/` e `cpu_atom/instructions:u/`. Uma
/// linha `<not counted>` (núcleo onde o processo não rodou) conta 0 se outra
/// linha contou. Lança [FormatException] se nenhuma linha contou ou se
/// alguma é `<not supported>`.
int parsePerfInstructions(String stderrText) {
  var total = 0;
  var counted = false;
  var seen = false;
  for (final line in const LineSplitter().convert(stderrText)) {
    final fields = line.split(',');
    if (fields.length < 3 || !fields[2].contains('instructions')) continue;
    seen = true;
    final raw = fields[0].trim();
    final value = int.tryParse(raw);
    if (value != null) {
      total += value;
      counted = true;
    } else if (raw != '<not counted>') {
      throw FormatException('perf não contou instruções: $raw');
    }
  }
  if (!seen) {
    throw const FormatException(
      'linha de instructions ausente na saída do perf',
    );
  }
  if (!counted) {
    throw const FormatException('perf não contou instruções: <not counted>');
  }
  return total;
}

/// Uma execução do `bench_runner` sob o contador.
final class CountedRun {
  /// Cria o resultado.
  const CountedRun({required this.instructions, required this.checksum});

  /// Instruções do processo inteiro (partida, `setUp` e iterações).
  final int instructions;

  /// Checksum impresso pelo `bench_runner`.
  final int checksum;
}

String? _which(String name, Map<String, String> env) {
  for (final dir in (env['PATH'] ?? '').split(':')) {
    if (dir.isEmpty) continue;
    final f = File('$dir/$name');
    if (f.existsSync() && f.statSync().mode & 0x49 != 0) return f.path;
  }
  return null;
}

/// Caminho do executável de [counter], ou [CounterUnavailable] se faltar no
/// `PATH` de [environment] (padrão: o ambiente do processo).
String counterExecutable(Counter counter, {Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  return switch (counter) {
    Counter.valgrind =>
      _which('valgrind', env) ??
          (throw const CounterUnavailable.valgrindMissing()),
    Counter.perf =>
      _which('perf', env) ?? (throw const CounterUnavailable.perfMissing()),
  };
}

String _paranoid() {
  try {
    return File('/proc/sys/kernel/perf_event_paranoid')
        .readAsStringSync()
        .trim();
  } on FileSystemException {
    return '?';
  }
}

/// Executa [benchId] por [iterations] ciclos sob [counter] e devolve as
/// instruções do processo inteiro e o checksum.
///
/// O processo herda o ambiente atual mais o de [countedEnvironment] (flags
/// da VM e da glibc), e roda em [workingDirectory] (o `benchmark/`
/// do checkout, de onde o `bench_runner` acha o `corpus/`). Se passar de
/// [timeout], o processo e os filhos são mortos e a execução falha com
/// [MeasurementFailure]. Com [runnerArgs], o `bench_runner` recebe esses
/// argumentos no lugar de `--bench <benchId> --iterations <n>` (e [benchId]
/// serve só de rótulo nas mensagens, então pode ser um id anônimo).
Future<CountedRun> runCounted(
  File exe,
  String benchId,
  int iterations,
  Counter counter, {
  Map<String, String>? environment,
  Directory? workingDirectory,
  Duration timeout = defaultRunTimeout,
  List<String>? runnerArgs,
}) async {
  final tool = counterExecutable(counter, environment: environment);
  final runner = [
    exe.path,
    ...runnerArgs ?? ['--bench', benchId, '--iterations', '$iterations'],
  ];
  final args = switch (counter) {
    Counter.valgrind => [
      '--tool=cachegrind',
      '--cache-sim=no',
      '--cachegrind-out-file=/dev/null',
      ...runner,
    ],
    Counter.perf => ['stat', '-x,', '-e', 'instructions:u', '--', ...runner],
  };
  final r = await runWithTimeout(
    tool,
    args,
    environment: countedEnvironment(environment),
    workingDirectory: workingDirectory?.path,
    timeout: timeout,
    what: benchId,
  );
  final out = r.stdout as String;
  final err = r.stderr as String;

  int? count;
  try {
    count = counter == Counter.valgrind
        ? parseCachegrindInstructions(err)
        : parsePerfInstructions(err);
  } on FormatException {
    if (counter == Counter.perf) {
      final unavailable = _perfUnavailable(r.exitCode, err);
      if (unavailable != null) throw unavailable;
    }
  }
  if (r.exitCode != 0) {
    throw MeasurementFailure(
      '$benchId saiu com código ${r.exitCode}:\n$err'.trimRight(),
      exitCode: r.exitCode,
    );
  }
  if (count == null) {
    throw MeasurementFailure('$benchId: contagem ausente na saída:\n$err');
  }
  final m = checksumPattern.firstMatch(out);
  if (m == null) {
    throw MeasurementFailure('$benchId: checksum ausente na saída:\n$out');
  }
  return CountedRun(instructions: count, checksum: int.parse(m[1]!));
}

/// Classifica uma falha do perf sem contagem: contador inexistente na
/// máquina, permissão negada, ou `null` (falha do próprio benchmark).
CounterUnavailable? _perfUnavailable(int exitCode, String err) {
  if (err.contains('<not supported>')) {
    return const CounterUnavailable.perfUnsupported();
  }
  if (err.contains('perf_event_paranoid') ||
      err.contains('Permission denied') ||
      err.contains('Access to performance monitoring') ||
      (exitCode == 0 && err.contains('<not counted>'))) {
    return CounterUnavailable.perfBlocked(_paranoid());
  }
  return null;
}

/// Contagem de instruções de um benchmark numa versão, com os dados brutos.
final class InstructionCount {
  /// Cria a contagem.
  const InstructionCount({
    required this.lowIterations,
    required this.highIterations,
    required this.low,
    required this.high,
    required this.checksum,
  });

  /// Iterações da execução curta (n1).
  final int lowIterations;

  /// Iterações da execução longa (n2).
  final int highIterations;

  /// Instruções do processo com [lowIterations] iterações, I(n1).
  final int low;

  /// Instruções do processo com [highIterations] iterações, I(n2).
  final int high;

  /// Checksum do benchmark (igual nas duas execuções).
  final int checksum;

  /// Instruções por iteração: (I(n2) − I(n1)) / (n2 − n1).
  ///
  /// A diferença cancela a partida do processo e o `setUp`, que entram nas
  /// duas execuções.
  int get perIteration =>
      ((high - low) / (highIterations - lowIterations)).round();
}

/// Conta as instruções por iteração de [benchId] no executável [exe].
///
/// Roda o benchmark com [lowIterations] e [highIterations] iterações e
/// devolve a diferença por iteração (ver [InstructionCount.perIteration]).
/// Lança [CounterUnavailable] se o contador faltar ou estiver bloqueado e
/// [MeasurementFailure] se o benchmark falhar, se os checksums das duas
/// execuções divergirem ou se a contagem não crescer com as iterações.
/// [environment], [workingDirectory] e [timeout] seguem [runCounted].
Future<InstructionCount> countInstructions(
  File exe,
  String benchId,
  Counter counter, {
  int lowIterations = defaultLowIterations,
  int highIterations = defaultHighIterations,
  Map<String, String>? environment,
  Directory? workingDirectory,
  Duration timeout = defaultRunTimeout,
}) async {
  if (lowIterations < 1 || highIterations <= lowIterations) {
    throw ArgumentError(
      'iterações inválidas: n1=$lowIterations, n2=$highIterations',
    );
  }
  counterExecutable(counter, environment: environment);
  final a = await runCounted(
    exe,
    benchId,
    lowIterations,
    counter,
    environment: environment,
    workingDirectory: workingDirectory,
    timeout: timeout,
  );
  final b = await runCounted(
    exe,
    benchId,
    highIterations,
    counter,
    environment: environment,
    workingDirectory: workingDirectory,
    timeout: timeout,
  );
  if (a.checksum != b.checksum) {
    throw MeasurementFailure(
      '$benchId: checksum instável na mesma versão '
      '(${a.checksum} com n=$lowIterations, ${b.checksum} com '
      'n=$highIterations)',
    );
  }
  if (b.instructions <= a.instructions) {
    throw MeasurementFailure(
      '$benchId: I(n2)=${b.instructions} não é maior que '
      'I(n1)=${a.instructions}',
    );
  }
  return InstructionCount(
    lowIterations: lowIterations,
    highIterations: highIterations,
    low: a.instructions,
    high: b.instructions,
    checksum: b.checksum,
  );
}

/// Situação de um benchmark no gate.
enum GateStatus {
  /// Dentro do limite.
  ok,

  /// Caiu mais que o limite.
  improved,

  /// Subiu mais que o limite: reprova.
  regressed,

  /// Só existe no head (não reprova).
  added,

  /// Só existe na base (não reprova).
  removed,
}

/// Uma linha da comparação base × head.
final class GateRow {
  /// Cria a linha.
  const GateRow({
    required this.benchId,
    required this.base,
    required this.head,
    required this.ratio,
    required this.status,
  });

  /// Id do benchmark.
  final String benchId;

  /// Instruções por iteração na base, se existir.
  final double? base;

  /// Instruções por iteração no head, se existir.
  final double? head;

  /// head / base, quando os dois existem e a base é positiva.
  final double? ratio;

  /// Resultado do gate.
  final GateStatus status;
}

/// Compara as instruções por benchmark da [base] e do [head].
///
/// Reprova (`regressed`) quando head/base > 1 + [threshold]; marca
/// `improved` quando head/base < 1 − [threshold]. As linhas saem ordenadas
/// por id.
List<GateRow> compareInstructions(
  Map<String, int> base,
  Map<String, int> head, {
  double threshold = defaultThreshold,
}) {
  final ids = {...base.keys, ...head.keys}.toList()..sort();
  return [for (final id in ids) _row(id, base[id], head[id], threshold)];
}

GateRow _row(String id, int? base, int? head, double threshold) {
  if (base == null) {
    return GateRow(
      benchId: id,
      base: null,
      head: head!.toDouble(),
      ratio: null,
      status: GateStatus.added,
    );
  }
  if (head == null) {
    return GateRow(
      benchId: id,
      base: base.toDouble(),
      head: null,
      ratio: null,
      status: GateStatus.removed,
    );
  }
  final ratio = base > 0 ? head / base : null;
  final GateStatus status;
  if (ratio == null) {
    status = head > base ? GateStatus.regressed : GateStatus.ok;
  } else if (ratio > 1 + threshold) {
    status = GateStatus.regressed;
  } else if (ratio < 1 - threshold) {
    status = GateStatus.improved;
  } else {
    status = GateStatus.ok;
  }
  return GateRow(
    benchId: id,
    base: base.toDouble(),
    head: head.toDouble(),
    ratio: ratio,
    status: status,
  );
}

/// Resultado do gate de instruções.
final class GateResult {
  /// Cria o resultado.
  const GateResult({
    required this.rows,
    required this.base,
    required this.head,
    required this.checksumMismatches,
    required this.notes,
    required this.threshold,
  });

  /// Comparação por benchmark, ordenada por id.
  final List<GateRow> rows;

  /// Contagens da base, por id.
  final Map<String, InstructionCount> base;

  /// Contagens do head, por id.
  final Map<String, InstructionCount> head;

  /// Ids presentes nas duas versões cujos checksums divergem.
  final List<String> checksumMismatches;

  /// Observações para o relatório (ex.: base sem `benchmark/`).
  final List<String> notes;

  /// Limite usado na comparação.
  final double threshold;

  /// 2 se algum checksum diverge (mesmo que algum benchmark também tenha
  /// regredido; ver [gateSummaryLine]), 1 se só houve regressão, 0 se não.
  int get exitCode {
    if (checksumMismatches.isNotEmpty) return 2;
    if (rows.any((r) => r.status == GateStatus.regressed)) return 1;
    return 0;
  }

  /// BMF com as instruções por iteração do head.
  Map<String, Object> toBmf() => bmf.toBmf({
    for (final e in head.entries)
      e.key: [
        bmf.Measure(
          slug: bmf.MeasureSlug.instructions,
          value: e.value.perIteration.toDouble(),
        ),
      ],
  });
}

/// Monta o [GateResult] a partir das contagens de [base] e [head].
GateResult evaluateGate({
  required Map<String, InstructionCount> base,
  required Map<String, InstructionCount> head,
  List<String> notes = const [],
  double threshold = defaultThreshold,
}) {
  final mismatches = [
    for (final id in head.keys)
      if (base[id] != null && base[id]!.checksum != head[id]!.checksum) id,
  ]..sort();
  return GateResult(
    rows: compareInstructions(
      {for (final e in base.entries) e.key: e.value.perIteration},
      {for (final e in head.entries) e.key: e.value.perIteration},
      threshold: threshold,
    ),
    base: base,
    head: head,
    checksumMismatches: mismatches,
    notes: notes,
    threshold: threshold,
  );
}

String _int(double? v) => v == null ? '—' : v.round().toString();

String _percent(double v, {bool sign = true}) {
  final s = (v * 100).abs().toStringAsFixed(3).replaceAll('.', ',');
  if (!sign) return '$s%';
  return '${v < 0 ? '−' : '+'}$s%';
}

/// Relatório em Markdown do gate (tabela, checksums divergentes e contagens
/// brutas para depuração).
String renderReport(GateResult r, {Counter? counter}) {
  final b = StringBuffer()
    ..writeln('# Gate de instruções')
    ..writeln();
  final any = [...r.head.values, ...r.base.values].firstOrNull;
  b.writeln(
    [
      if (counter != null) 'Contador: `${counter.name}`',
      'limite: +${_percent(r.threshold, sign: false)}',
      if (any != null)
        'instruções por iteração = (I(n2) − I(n1)) / (n2 − n1), '
            'n1=${any.lowIterations}, n2=${any.highIterations}',
    ].join(' · '),
  );
  b.writeln();
  for (final note in r.notes) {
    b.writeln('> $note');
  }
  if (r.notes.isNotEmpty) b.writeln();
  b
    ..writeln('| benchmark | base | head | variação | status |')
    ..writeln('|---|---:|---:|---:|---|');
  for (final row in r.rows) {
    final ratio = row.ratio;
    b.writeln(
      '| `${row.benchId}` | ${_int(row.base)} | ${_int(row.head)} | '
      '${ratio == null ? '—' : _percent(ratio - 1)} | ${row.status.name} |',
    );
  }
  if (r.checksumMismatches.isNotEmpty) {
    b
      ..writeln()
      ..writeln('## Checksums divergentes')
      ..writeln();
    for (final id in r.checksumMismatches) {
      b.writeln(
        '- `$id`: base ${r.base[id]!.checksum}, head ${r.head[id]!.checksum}',
      );
    }
  }
  b
    ..writeln()
    ..writeln('## Contagens brutas')
    ..writeln()
    ..writeln('| benchmark | versão | I(n1) | I(n2) | checksum |')
    ..writeln('|---|---|---:|---:|---:|');
  for (final row in r.rows) {
    for (final (label, c) in [
      ('base', r.base[row.benchId]),
      ('head', r.head[row.benchId]),
    ]) {
      if (c == null) continue;
      b.writeln(
        '| `${row.benchId}` | $label | ${c.low} | ${c.high} | ${c.checksum} |',
      );
    }
  }
  b
    ..writeln()
    ..writeln(
      gateSummaryLine(
        regressed: r.rows.where((x) => x.status == GateStatus.regressed).length,
        checksum: r.checksumMismatches.length,
      ),
    );
  return b.toString();
}

/// Código de saída quando o contador não está disponível (EX_UNAVAILABLE).
const int exitCounterUnavailable = 69;

/// Código de saída quando a preparação ou a medição falha (EX_SOFTWARE).
const int exitInstructionsFailure = exitMeasurementFailure;

/// Executa o modo `instructions`: mede [baseRef] e [headRef] no mesmo
/// processo e decide o gate.
///
/// Cada ref vira um `git worktree` temporário com o `bench_runner` compilado
/// em AOT; os benchmarks rodam intercalados (base, head) por benchmark. Os
/// ids `harness/*` ficam fora. [only], se não vazio, restringe aos ids
/// dados, e [shard] mede só a sua fatia (ver [Shard]). Escreve o BMF em
/// [outPath] e o relatório em [reportPath] (quando dados). [threshold] é a
/// regressão que reprova (padrão 0,5%). Cada execução sob o contador tem o
/// limite [timeout]. Devolve o código de saída: 0 aprovado, 1 regressão,
/// 2 checksums divergentes, [exitCounterUnavailable] ou
/// [exitInstructionsFailure].
Future<int> runInstructions({
  required String baseRef,
  required String headRef,
  required Counter counter,
  String? outPath,
  String? reportPath,
  List<String> only = const [],
  Shard shard = Shard.all,
  double threshold = defaultThreshold,
  int lowIterations = defaultLowIterations,
  int highIterations = defaultHighIterations,
  Duration timeout = defaultRunTimeout,
  StringSink? log,
}) {
  final logSink = log ?? stderr;
  return runSession('galley-instr-', log: logSink, (session) async {
    try {
      counterExecutable(counter);
      final v = await session.prepare(
        baseRef: baseRef,
        headRef: headRef,
        only: only,
        shard: shard,
      );
      final base = <String, InstructionCount>{};
      final head = <String, InstructionCount>{};
      for (final id in v.allIds) {
        if (v.baseMayHave(id)) {
          logSink.writeln('base  $id');
          try {
            base[id] = await countInstructions(
              v.baseExe!,
              id,
              counter,
              workingDirectory: v.baseWorkDir,
              lowIterations: lowIterations,
              highIterations: highIterations,
              timeout: timeout,
            );
          } on MeasurementFailure catch (e) {
            if (v.baseIds != null || e.exitCode != 64) rethrow;
          }
        }
        if (v.headIds.contains(id)) {
          logSink.writeln('head  $id');
          head[id] = await countInstructions(
            v.headExe,
            id,
            counter,
            workingDirectory: v.headWorkDir,
            lowIterations: lowIterations,
            highIterations: highIterations,
            timeout: timeout,
          );
        }
      }

      final result = evaluateGate(
        base: base,
        head: head,
        notes: v.notes,
        threshold: threshold,
      );
      final report = renderReport(result, counter: counter);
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
    } on CounterUnavailable catch (e) {
      logSink.writeln('Contador indisponível: ${e.message}');
      return exitCounterUnavailable;
    }
  });
}
