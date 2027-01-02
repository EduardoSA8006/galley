import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'build.dart';
import 'layout_variants.dart';

/// Código de saída quando a preparação ou a medição falha (EX_SOFTWARE).
const int exitMeasurementFailure = 70;

/// Última linha do relatório de um gate: quantos benchmarks regrediram e
/// quantos checksums divergem, em separado (o código de saída 2 encobre uma
/// regressão).
///
/// É um comentário HTML, invisível no resumo do job. O agregador do CI
/// (`.github/scripts/bench-aggregate.sh`) a confere com o relatório.
String gateSummaryLine({required int regressed, required int checksum}) =>
    '<!-- galley-gate regressed=$regressed checksum=$checksum -->';

/// Linha `checksum=<int>` impressa pelo `bench_runner`.
final RegExp checksumPattern = RegExp(
  r'^checksum=(-?\d+)\s*$',
  multiLine: true,
);

/// Falha ao medir um benchmark (o `bench_runner` falhou ou a saída é
/// inesperada).
final class MeasurementFailure implements Exception {
  /// Cria a falha.
  const MeasurementFailure(this.message, {this.exitCode});

  /// Descrição da falha.
  final String message;

  /// Código de saída do `bench_runner`, se ele chegou a sair.
  final int? exitCode;

  @override
  String toString() => 'MeasurementFailure: $message';
}

/// Roda [executable] e espera até [timeout]; ao estourar, mata o processo e
/// todos os descendentes e lança [MeasurementFailure] citando [what].
Future<ProcessResult> runWithTimeout(
  String executable,
  List<String> args, {
  required Map<String, String> environment,
  required String? workingDirectory,
  required Duration timeout,
  required String what,
  bool includeParentEnvironment = true,
}) async {
  final p = await Process.start(
    executable,
    args,
    environment: environment,
    includeParentEnvironment: includeParentEnvironment,
    workingDirectory: workingDirectory,
  );
  final out = p.stdout.transform(utf8.decoder).join();
  final err = p.stderr.transform(utf8.decoder).join();
  final int code;
  try {
    code = await p.exitCode.timeout(timeout);
  } on TimeoutException {
    await _killTree(p.pid);
    await p.exitCode;
    // Netos órfãos podem segurar os pipes; não esperamos pela saída.
    unawaited(out.then((_) {}, onError: (_) {}));
    unawaited(err.then((_) {}, onError: (_) {}));
    throw MeasurementFailure(
      '$what: tempo esgotado após ${timeout.inSeconds} s; processo morto',
    );
  }
  return ProcessResult(p.pid, code, await out, await err);
}

/// Mata [pid] e os descendentes (via `pgrep -P`), dos netos para cima.
Future<void> _killTree(int pid) async {
  final children = <int>[];
  try {
    final r = await Process.run('pgrep', ['-P', '$pid']);
    children.addAll(
      const LineSplitter().convert(r.stdout as String).map(int.parse),
    );
  } on Object {
    // Sem pgrep: mata só o processo direto.
  }
  // Para os filhos antes de descer, para não renascerem netos.
  Process.killPid(pid, ProcessSignal.sigstop);
  for (final child in children) {
    await _killTree(child);
  }
  Process.killPid(pid, ProcessSignal.sigkill);
}

/// Ids do catálogo de [exe] (`bench_runner --list`), ou `null` se esse
/// `bench_runner` não tiver `--list` (versões antigas).
Future<List<String>?> listBenches(File exe) async {
  final r = await Process.run(exe.path, ['--list']);
  if (r.exitCode != 0) return null;
  return const LineSplitter()
      .convert(r.stdout as String)
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

/// Fatia `index/count` do catálogo, para repartir um modo entre jobs
/// paralelos do CI (`--shard i/n`).
///
/// Sem custos, os ids são ordenados e repartidos em rodízio: a fatia `i` fica
/// com as posições `i − 1`, `i − 1 + n`, … Com [ShardCosts], pelo custo de
/// cada um. Nos dois casos, as `n` fatias cobrem o catálogo sem repetir ids.
final class Shard {
  /// Cria a fatia [index] (de 1 a [count]) de [count].
  const Shard(this.index, this.count)
    : assert(count >= 1 && index >= 1 && index <= count);

  /// O catálogo inteiro (`1/1`).
  static const Shard all = Shard(1, 1);

  /// Lê `i/n` de [text]; lança [FormatException] se o formato ou a faixa
  /// (1 ≤ i ≤ n) for inválido.
  static Shard parse(String text) {
    final m = RegExp(r'^(\d+)/(\d+)$').firstMatch(text.trim());
    final index = m == null ? null : int.tryParse(m[1]!);
    final count = m == null ? null : int.tryParse(m[2]!);
    if (index == null ||
        count == null ||
        count < 1 ||
        index < 1 ||
        index > count) {
      throw FormatException('shard deve ser i/n com 1 ≤ i ≤ n: "$text"');
    }
    return Shard(index, count);
  }

  /// Posição desta fatia, de 1 a [count].
  final int index;

  /// Quantidade de fatias.
  final int count;

  /// Ids de [ids] que pertencem a esta fatia, ordenados.
  ///
  /// Com [costs], cada id, do mais caro ao mais barato, vai para a fatia
  /// menos carregada até ali. A divisão só depende de [ids] e de [costs]:
  /// cada job a refaz igual.
  List<String> select(Iterable<String> ids, {ShardCosts? costs}) {
    final sorted = ids.toSet().toList()..sort();
    if (costs == null) {
      return [for (var i = index - 1; i < sorted.length; i += count) sorted[i]];
    }
    final byCost = [...sorted]
      ..sort((a, b) {
        final order = costs.of(b).compareTo(costs.of(a));
        return order != 0 ? order : a.compareTo(b);
      });
    final loads = List.filled(count, 0);
    final mine = <String>[];
    for (final id in byCost) {
      final least = loads.indexOf(loads.reduce(min));
      loads[least] += costs.of(id);
      if (least == index - 1) mine.add(id);
    }
    return mine..sort();
  }

  @override
  String toString() => '$index/$count';
}

/// Custo de cada benchmark, para repartir o catálogo ([Shard.select]).
final class ShardCosts {
  /// Cria os custos [measured]; quem não está lá custa [fallback].
  const ShardCosts(this.measured, {required this.fallback});

  /// Custo por id.
  final Map<String, int> measured;

  /// Custo de um id fora de [measured] (um caso novo, por exemplo).
  final int fallback;

  /// Custo de [id].
  int of(String id) => measured[id] ?? fallback;
}

/// Base e head prontos para medir: checkouts, `bench_runner` compilados e
/// ids selecionados.
final class Versions {
  /// Cria o conjunto.
  const Versions({
    required this.headDir,
    required this.baseDir,
    required this.headExes,
    required this.baseExes,
    required this.headIds,
    required this.baseIds,
    required this.notes,
  });

  /// Checkout do head.
  final Directory headDir;

  /// Checkout da base.
  final Directory baseDir;

  /// `bench_runner` do head, um por deslocamento de código (índice =
  /// variante; ver `layout_variants.dart`).
  final List<File> headExes;

  /// `bench_runner` da base, um por deslocamento, ou `null` se a base não tem
  /// `benchmark/`.
  final List<File>? baseExes;

  /// `bench_runner` do head sem deslocamento (variante 0).
  File get headExe => headExes.first;

  /// `bench_runner` da base sem deslocamento (variante 0), ou `null`.
  File? get baseExe => baseExes?.first;

  /// Ids medidos no head.
  final List<String> headIds;

  /// Ids da base; `null` se a base tem `bench_runner` sem `--list`; vazia se
  /// não tem `bench_runner`.
  final List<String>? baseIds;

  /// Observações para o relatório.
  final List<String> notes;

  /// Diretório de trabalho do head (o `bench_runner` acha o corpus daqui).
  Directory get headWorkDir => Directory('${headDir.path}/benchmark');

  /// Diretório de trabalho da base.
  Directory get baseWorkDir => Directory('${baseDir.path}/benchmark');

  /// Se o benchmark [id] deve ser medido na base (`baseIds == null` significa
  /// "tente": o código 64 do runner indica que não existe lá).
  bool baseMayHave(String id) =>
      baseExe != null && (baseIds == null || baseIds!.contains(id));

  /// Ids da união base ∪ head, ordenados.
  List<String> get allIds => {...headIds, ...?baseIds}.toList()..sort();
}

/// Compilações AOT simultâneas por lado: uma por processador, até 8 (cada
/// `dart compile exe` usa ~1 núcleo e alguns GB no pico).
int compileParallelism() => Platform.numberOfProcessors.clamp(1, 8);

/// Como desligar os deslocamentos quando a conferência não é possível.
const String _layoutFallback =
    'use --layout-variants 1 (sem deslocamentos) para medir mesmo assim';

/// Símbolos de código do ELF [debugInfo] ([parseCodeSymbols]). Lança
/// [BuildFailure] se o `nm` não existe ou falha: sem ele não há como
/// conferir os deslocamentos.
Future<Map<String, int>> _codeSymbols(String debugInfo) async {
  final ProcessResult r;
  try {
    r = await Process.run('nm', [debugInfo]);
  } on ProcessException {
    throw const BuildFailure(
      'sem `nm` (binutils) não dá para conferir os deslocamentos de código; '
      '$_layoutFallback',
    );
  }
  if (r.exitCode != 0) {
    throw BuildFailure(
      'nm $debugInfo falhou (${(r.stderr as String).trim()}); '
      '$_layoutFallback',
    );
  }
  return parseCodeSymbols(r.stdout as String);
}

/// Diretório temporário e checkouts de uma execução de modo, com a limpeza.
///
/// Use [runSession], que cria a sessão, converte as falhas em código de saída
/// e limpa tudo no fim.
final class Session {
  Session._(this.workDir, this.log);

  /// Diretório temporário da execução.
  final Directory workDir;

  /// Destino das mensagens de progresso.
  final StringSink log;

  final List<Directory> _checkouts = [];
  Directory? _repo;

  /// Cria o checkout de [ref] em [workDir].
  Future<Directory> checkout(String ref) async {
    log.writeln('Preparando $ref…');
    final dir = await prepareCheckout(
      ref,
      workDir,
      repo: _repo ??= await repoRoot(),
    );
    _checkouts.add(dir);
    return dir;
  }

  /// Prepara [baseRef] e [headRef]: checkouts, compilação AOT dos
  /// `bench_runner` e seleção dos ids.
  ///
  /// Cada lado é compilado em [layoutVariants] deslocamentos de código
  /// (variantes 0 a `layoutVariants − 1`; ver `layout_variants.dart`), em
  /// paralelo dentro do lado. Ids `harness/*` ficam fora; [only], se não
  /// vazio, restringe aos ids dados (que precisam existir no head) e [shard]
  /// fica só com a sua fatia da união base ∪ head, repartida por [shardCosts]
  /// se houver (ver [Shard]). Base sem
  /// `benchmark/` não é erro: vira uma nota e todos os ids do head entram
  /// como `added`. Lança [BuildFailure] se o head não tem `bench_runner` ou
  /// `--list`.
  Future<Versions> prepare({
    required String baseRef,
    required String headRef,
    List<String> only = const [],
    Shard shard = Shard.all,
    ShardCosts? shardCosts,
    int layoutVariants = 1,
  }) async {
    if (layoutVariants < 1) {
      throw ArgumentError.value(
        layoutVariants,
        'layoutVariants',
        'deve ser ≥ 1',
      );
    }
    final headDir = await checkout(headRef);
    if (!hasBenchRunner(headDir)) {
      throw BuildFailure('o head ($headRef) não tem $benchRunnerPath');
    }
    final baseDir = await checkout(baseRef);
    final notes = <String>[];

    Future<List<File>> compileSide(
      Directory dir,
      String side,
      String label,
    ) async {
      if (layoutVariants == 1) {
        log.writeln('Compilando o bench_runner $label…');
        return [
          await compileRunner(
            checkout: dir,
            outPath: '${workDir.path}/$side-runner',
          ),
        ];
      }
      log.writeln(
        'Compilando o bench_runner $label em $layoutVariants deslocamentos…',
      );
      final exes = List<File?>.filled(layoutVariants, null);
      final symbols = List<Map<String, int>?>.filled(layoutVariants, null);
      Future<void> compile(int v, String grow) async {
        final exe = '${workDir.path}/$side-runner-layout-$v';
        exes[v] = await compileRunner(
          checkout: dir,
          outPath: exe,
          layoutVariant: v,
          layoutGrow: grow,
          debugInfoPath: '$exe.sym',
        );
        symbols[v] = await _codeSymbols('$exe.sym');
      }

      // A variante 0 diz qual método de enchimento o AOT pôs em primeiro;
      // é ele que cresce nas outras.
      await compile(0, defaultLayoutGrow);
      final grow = firstLayoutPad(symbols[0]!);
      if (grow == null) {
        throw BuildFailure(
          'o enchimento não é a primeira função do código $label (outro Dart '
          'ou outra arquitetura?); $_layoutFallback',
        );
      }
      var next = 1;
      Future<void> worker() async {
        while (next < layoutVariants) {
          await compile(next++, grow);
        }
      }

      await Future.wait([
        for (var i = 0; i < min(compileParallelism(), layoutVariants - 1); i++)
          worker(),
      ]);
      final check = checkLayoutShifts(symbols.cast<Map<String, int>>());
      if (check.problem != null) {
        throw BuildFailure(
          'deslocamentos de código $label fora do esperado: ${check.problem}. '
          'O enchimento não ficou no início do código, não se espalhou ou o '
          'passo mudou (outro Dart ou outra arquitetura); $_layoutFallback',
        );
      }
      notes.add(
        'Deslocamentos $label conferidos com `nm` (cresce `$grow`): '
        '${check.shifted} de ${check.total} funções deslocam '
        '$layoutPadStepBytes bytes por variante mais linhas de '
        '$layoutScatterBytes bytes, entre elas '
        '${check.hot.map((h) => '`$h`').join(', ')}. '
        '${check.segments} trechos mudam de distância entre si; quentes que '
        'nunca se separam: '
        '${check.together.isEmpty ? 'nenhuma' : check.together.map((g) => g.map((h) => '`$h`').join(' e ')).join('; ')}.',
      );
      if (check.missing.isNotEmpty) {
        notes.add(
          '**Atenção:** funções quentes conhecidas ausentes do executável '
          '$label, sem conferência: '
          '${check.missing.map((h) => '`$h`').join(', ')}. Se foram '
          'renomeadas, atualize `kLayoutHotSymbols`.',
        );
      }
      return exes.cast<File>();
    }

    final headExes = await compileSide(headDir, 'head', 'do head');
    List<File>? baseExes;
    if (hasBenchRunner(baseDir)) {
      baseExes = await compileSide(baseDir, 'base', 'da base');
    } else {
      notes.add(
        'A base ($baseRef) não tem `benchmark/`: todos os benchmarks do head '
        'entram como `added`.',
      );
    }
    final headExe = headExes.first;
    final baseExe = baseExes?.first;

    bool selected(String id) =>
        !id.startsWith('harness/') && (only.isEmpty || only.contains(id));
    final listed = (await listBenches(headExe))?.where(selected).toList();
    if (listed == null) {
      throw const BuildFailure('o bench_runner do head não aceitou --list');
    }
    var headIds = listed;
    final unknown = only.where((id) => !listed.contains(id)).toList();
    if (unknown.isNotEmpty) {
      throw BuildFailure('benchmarks desconhecidos no head: $unknown');
    }
    var baseIds = baseExe == null
        ? const <String>[]
        : (await listBenches(baseExe))?.where(selected).toList();
    if (shard.count > 1) {
      final mine = shard.select({
        ...headIds,
        ...?baseIds,
      }, costs: shardCosts).toSet();
      final total = {...headIds, ...?baseIds}.length;
      headIds = headIds.where(mine.contains).toList();
      baseIds = baseIds?.where(mine.contains).toList();
      notes.add('Fatia $shard: ${mine.length} de $total benchmarks.');
    }
    return Versions(
      headDir: headDir,
      baseDir: baseDir,
      headExes: headExes,
      baseExes: baseExes,
      headIds: headIds,
      baseIds: baseIds,
      notes: notes,
    );
  }

  Future<void> _dispose() async {
    for (final dir in _checkouts) {
      await removeCheckout(dir, repo: _repo);
    }
    try {
      await workDir.delete(recursive: true);
    } on FileSystemException {
      // Diretório temporário: o sistema limpa depois.
    }
  }
}

/// Executa [body] numa [Session] nova (diretório temporário com prefixo
/// [prefix]) e devolve o código de saída.
///
/// Falhas de preparação, medição, processo, arquivo e argumento viram uma
/// mensagem em [log] (sem stack trace) e [exitMeasurementFailure]. Os
/// checkouts e o diretório temporário são removidos sempre.
Future<int> runSession(
  String prefix,
  Future<int> Function(Session session) body, {
  StringSink? log,
}) async {
  final logSink = log ?? stderr;
  final session = Session._(
    await Directory.systemTemp.createTemp(prefix),
    logSink,
  );
  try {
    return await body(session);
  } on BuildFailure catch (e) {
    logSink.writeln('Falha na preparação: ${e.message}');
    return exitMeasurementFailure;
  } on MeasurementFailure catch (e) {
    logSink.writeln('Falha na medição: ${e.message}');
    return exitMeasurementFailure;
  } on ProcessException catch (e) {
    logSink.writeln(
      'Falha ao executar ${e.executable}: ${e.message} '
      '(está instalado e no PATH?)',
    );
    return exitMeasurementFailure;
  } on FileSystemException catch (e) {
    logSink.writeln(
      'Falha de arquivo: ${e.message}${e.path == null ? '' : ' (${e.path})'}'
      '${e.osError == null ? '' : ': ${e.osError!.message}'}',
    );
    return exitMeasurementFailure;
  } on ArgumentError catch (e) {
    // Parâmetros inválidos (ex.: iterações) viram mensagem, sem stack trace.
    logSink.writeln('Argumento inválido: ${e.message}');
    return exitMeasurementFailure;
  } finally {
    await session._dispose();
  }
}
