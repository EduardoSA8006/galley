import 'dart:io';

import 'package:args/args.dart';
import 'package:galley_benchmark/src/corpus/pg_wide.dart';
import 'package:galley_benchmark/src/modes/ab.dart';
import 'package:galley_benchmark/src/modes/compare.dart';
import 'package:galley_benchmark/src/modes/docdiff.dart';
import 'package:galley_benchmark/src/modes/flutter_layout.dart';
import 'package:galley_benchmark/src/modes/instructions.dart';
import 'package:galley_benchmark/src/modes/build.dart' show repoRoot;
import 'package:galley_benchmark/src/modes/local.dart';
import 'package:galley_benchmark/src/modes/orchestration.dart' show Shard;
import 'package:galley_benchmark/src/modes/size.dart';
import 'package:galley_benchmark/src/modes/wide.dart';

/// Orquestrador dos benchmarks: `dart run tool/bench.dart <modo> [opções]`.
///
/// Modos:
/// - `instructions`: gate de instruções entre `--base` e `--head` (refs git),
///   com `--counter valgrind|perf`, `--out` (BMF), `--report` (Markdown) e
///   `--bench` (repetível, restringe os ids), `--shard i/n` (só a fatia i de
///   n do catálogo, para jobs paralelos) e `--threshold` (fração; padrão
///   0.005). Sai com 1 em regressão acima do limite (0,5% no PR; o noturno
///   usa `--base bench-baseline --threshold 0.10`) e com 2 se os checksums
///   da base e do head divergirem.
/// - `ab`: comparação de tempo de parede entre `--base` e `--head`, em
///   `--rounds` rodadas intercaladas (padrão 32) e IC 95% bootstrap da razão
///   das medianas. Os dois lados são compilados nos mesmos
///   `--layout-variants` deslocamentos de código (padrão 16, os restos
///   módulo 64, máximo 16; a rodada i usa o deslocamento i mod n) e a razão
///   é a das médias aparadas das medianas por deslocamento, com bootstrap de
///   resíduos; `--layout-variants 1` é o gate antigo. O `ab` confere com
///   `nm` que todo o código desloca e falha (70) se não. `--rounds` precisa
///   ser múltiplo de `--layout-variants` e ≥ 2 × `--layout-variants`.
///   Aceita `--out`, `--report`, `--bench` e `--shard i/n`.
///   Sai com 1 se o IC de algum benchmark fica inteiro acima de +5%, com 2
///   se os checksums divergem e com 70 em falha.
/// - `flutter-layout`: layout com o medidor real (`dart:ui`), informativo.
///   Compila o app de `benchmark/flutter_layout/` em perfil
///   (`flutter build linux --profile`) em `--base` e `--head` e compara o
///   tempo em `--rounds` rodadas intercaladas (padrão 9), com a estatística
///   do `ab` (IC 95% bootstrap da razão das medianas). Sem display, roda o
///   app sob `xvfb-run -a`. Aceita `--out` (BMF `wall-time-ns` e, no
///   `flutter/steps-4ms`, `count` dos estouros e o maior passo) e
///   `--report`. **Nunca reprova**: sai com 0 mesmo com `regressed` e com
///   70 só em falha de medição.
/// - `local`: mede o checkout atual na máquina do mantenedor (tempo absoluto,
///   RSS de pico e instruções nativas com `perf`) em livros sintéticos de 50 e
///   300 MiB, no corpus público e no privado (`GALLEY_PRIVATE_CORPUS`,
///   anonimizado). Aceita `--out`, `--report`, `--upload` (envia ao
///   Bencher com o commit e o branch atuais; sem `BENCHER_API_KEY` pula com
///   aviso; com a árvore suja recusa com aviso) e `--allow-dirty`. Sai com
///   70 se algum livro falha.
/// - `compare`: Galley contra `epubx`, `epub_plus` e `epub_pro` (abrir, ler o
///   spine inteiro, ler um recurso do livro de 50 MiB e RSS de pico) nos
///   livros escritos à mão, no sintético de 50 MiB e no corpus público.
///   Aceita `--out`, `--report` e `--runs` (padrão 5). Não reprova antes da
///   1.0: falha de parser vira `falhou` na tabela; sai com 70 só se a
///   preparação falha.
///
/// - `size`: compila os apps de `benchmark/size/` (release, split por ABI,
///   arm64) com e sem o Galley e mede a diferença do conteúdo do
///   `libapp.so` (`.rodata` + `.text`; APK e brotli informativos). Aceita
///   `--out` (BMF). Sai com 1 se passar de 3.600 KiB e com 70 se a compilação
///   ou a leitura falha.
///
/// - `wide`: robustez no corpus amplo do Project Gutenberg
///   (`corpus/pg-wide.json`, 300 livros; cache em `.corpus-cache/pg-wide/`):
///   abre cada livro, lê todos os recursos do manifest, parseia e estiliza
///   os documentos do spine (os do modo tolerante são contados) e pagina o
///   spine conferindo a conservação de elementos, classificando em
///   `ok`, `diagnostics-error`, `failed`, `crashed`, `drift` e `unavailable`.
///   Aceita `--out` (BMF com `wide/<classe>`, páginas e conservação) e
///   `--report`. Sai com 1 se houver `crashed`, falha de conservação (bug
///   do Galley) ou contador acima de `corpus/pg-wide-limites.json` (catraca)
///   e com 70 em falha de preparação.
/// - `docdiff`: diferencial de documentos no corpus público
///   (`corpus/manifest.json`, cache em `.corpus-cache/`): compara, em cada
///   documento do spine, a sequência de eventos da árvore do Galley com a do
///   DOM do `package:xml`. Documentos no modo tolerante ficam fora e são
///   contados. Aceita `--out` (BMF com `docdiff/mismatch`,
///   `docdiff/internal-error` e `docdiff/tolerant-dom-parsed`) e `--report`.
///   Sai com 1 se houver divergência ou erro interno do Galley e com 70 se
///   nenhum documento foi comparado.
/// - `wide-refresh`: escolhe `--count` (300) livros do catálogo do PG com
///   `Random(--seed)` (2026), baixa e grava `corpus/pg-wide.json`. Só
///   manualmente; faz 1 requisição a cada 2 s ao espelho oficial.
///
/// Argumentos inválidos saem com 64.
Future<void> main(List<String> args) async {
  final instructions = ArgParser()
    ..addOption('base', mandatory: true, help: 'Ref git da base.')
    ..addOption('head', mandatory: true, help: 'Ref git do head.')
    ..addOption(
      'counter',
      allowed: ['valgrind', 'perf'],
      defaultsTo: 'valgrind',
      help: 'Contador de instruções.',
    )
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em Markdown.')
    ..addMultiOption('bench', help: 'Restringe aos ids dados.')
    ..addOption(
      'shard',
      defaultsTo: '1/1',
      help: 'Mede só a fatia i/n do catálogo (jobs paralelos do CI).',
    )
    ..addOption(
      'threshold',
      defaultsTo: '$defaultThreshold',
      help:
          'Regressão que reprova, em fração (0,005 = 0,5%; o noturno usa '
          '0.10 contra a tag bench-baseline).',
    )
    ..addOption(
      'low-iterations',
      defaultsTo: '$defaultLowIterations',
      help: 'Iterações da execução curta (n1).',
    )
    ..addOption(
      'high-iterations',
      defaultsTo: '$defaultHighIterations',
      help: 'Iterações da execução longa (n2 > n1).',
    )
    ..addOption(
      'timeout-minutes',
      defaultsTo: '${defaultRunTimeout.inMinutes}',
      help: 'Tempo máximo de cada execução do bench_runner sob o contador.',
    );
  final ab = ArgParser()
    ..addOption('base', mandatory: true, help: 'Ref git da base.')
    ..addOption('head', mandatory: true, help: 'Ref git do head.')
    ..addOption(
      'rounds',
      defaultsTo: '$defaultRounds',
      help:
          'Rodadas intercaladas por benchmark (≥ 3, múltiplo de '
          '--layout-variants e ≥ 2 × --layout-variants).',
    )
    ..addOption(
      'layout-variants',
      defaultsTo: '$defaultLayoutVariants',
      help:
          'Deslocamentos de código, os mesmos nos dois lados (até 16; 1 = '
          'gate antigo: o bench_runner normal, mediana simples).',
    )
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em Markdown.')
    ..addMultiOption('bench', help: 'Restringe aos ids dados.')
    ..addOption(
      'shard',
      defaultsTo: '1/1',
      help: 'Mede só a fatia i/n do catálogo (jobs paralelos do CI).',
    )
    ..addOption(
      'timeout-minutes',
      defaultsTo: '${defaultAbTimeout.inMinutes}',
      help: 'Tempo máximo de cada execução do bench_runner.',
    );
  final flutterLayout = ArgParser()
    ..addOption('base', mandatory: true, help: 'Ref git da base.')
    ..addOption('head', mandatory: true, help: 'Ref git do head.')
    ..addOption(
      'rounds',
      defaultsTo: '$defaultFlutterLayoutRounds',
      help: 'Rodadas intercaladas por benchmark (≥ 3).',
    )
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em Markdown.')
    ..addOption(
      'timeout-minutes',
      defaultsTo: '${defaultFlutterLayoutTimeout.inMinutes}',
      help: 'Tempo máximo de cada execução do app.',
    );
  final local = ArgParser()
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em Markdown.')
    ..addFlag(
      'upload',
      negatable: false,
      help:
          'Envia o BMF ao Bencher (testbed local-dev, com o commit e o '
          'branch atuais).',
    )
    ..addFlag(
      'allow-dirty',
      negatable: false,
      help: 'Permite o --upload com mudanças não commitadas.',
    );
  final compare = ArgParser()
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em Markdown.')
    ..addOption(
      'runs',
      defaultsTo: '$defaultCompareRuns',
      help: 'Execuções (processos) por célula para a mediana do tempo.',
    );
  final size = ArgParser()
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.');
  final wide = ArgParser()
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em texto (Markdown).');
  final docdiff = ArgParser()
    ..addOption('out', help: 'Arquivo BMF (JSON) de saída.')
    ..addOption('report', help: 'Relatório em texto (Markdown).');
  final wideRefresh = ArgParser()
    ..addOption('count', defaultsTo: '300', help: 'Livros a escolher.')
    ..addOption('seed', defaultsTo: '2026', help: 'Semente do sorteio.');
  final parser = ArgParser()
    ..addCommand('wide', wide)
    ..addCommand('docdiff', docdiff)
    ..addCommand('wide-refresh', wideRefresh)
    ..addCommand('size', size)
    ..addCommand('compare', compare)
    ..addCommand('local', local)
    ..addCommand('instructions', instructions)
    ..addCommand('ab', ab)
    ..addCommand('flutter-layout', flutterLayout);

  final usages = {
    'instructions': instructions,
    'ab': ab,
    'flutter-layout': flutterLayout,
    'local': local,
    'compare': compare,
    'size': size,
    'wide': wide,
    'docdiff': docdiff,
  };

  final int code;
  try {
    final parsed = parser.parse(args);
    final command = parsed.command;
    if (command == null) {
      throw const FormatException(
        'informe o modo (instructions, ab, flutter-layout, local, compare, '
        'size, wide, docdiff ou wide-refresh)',
      );
    }
    if (command.name == 'wide') {
      final root = await repoRoot();
      code = await runWideMode(
        manifestPath: '${root.path}/corpus/pg-wide.json',
        limitsPath: '${root.path}/corpus/pg-wide-limites.json',
        cacheDir: Directory('${root.path}/.corpus-cache/pg-wide'),
        outPath: command.option('out'),
        reportPath: command.option('report'),
      );
    } else if (command.name == 'docdiff') {
      final root = await repoRoot();
      code = await runDocDiffMode(
        manifestPath: '${root.path}/corpus/manifest.json',
        cacheDir: Directory('${root.path}/.corpus-cache'),
        outPath: command.option('out'),
        reportPath: command.option('report'),
      );
    } else if (command.name == 'wide-refresh') {
      final count = int.parse(command.option('count')!);
      final seed = int.parse(command.option('seed')!);
      if (count < 1) throw const FormatException('count < 1');
      final root = await repoRoot();
      var refreshCode = 0;
      try {
        final entries = await refreshPgWide(
          count: count,
          seed: seed,
          cacheDir: Directory('${root.path}/.corpus-cache/pg-wide'),
          outPath: '${root.path}/corpus/pg-wide.json',
        );
        stderr.writeln('corpus/pg-wide.json: ${entries.length} livros');
      } on Object catch (e) {
        stderr.writeln('Falha no wide-refresh: $e');
        refreshCode = 70;
      }
      code = refreshCode;
    } else if (command.name == 'size') {
      code = await runSize(outPath: command.option('out'));
    } else if (command.name == 'compare') {
      final runs = int.parse(command.option('runs')!);
      if (runs < 1) throw const FormatException('runs < 1');
      code = await runCompare(
        outPath: command.option('out'),
        reportPath: command.option('report'),
        runs: runs,
      );
    } else if (command.name == 'local') {
      code = await runLocal(
        outPath: command.option('out'),
        reportPath: command.option('report'),
        upload: command.flag('upload'),
        allowDirty: command.flag('allow-dirty'),
      );
    } else if (command.name == 'flutter-layout') {
      final rounds = int.parse(command.option('rounds')!);
      final minutes = int.parse(command.option('timeout-minutes')!);
      if (rounds < 3) throw const FormatException('rounds < 3');
      if (minutes < 1) throw const FormatException('timeout-minutes < 1');
      code = await runFlutterLayout(
        baseRef: command.option('base')!,
        headRef: command.option('head')!,
        rounds: rounds,
        outPath: command.option('out'),
        reportPath: command.option('report'),
        timeout: Duration(minutes: minutes),
      );
    } else if (command.name == 'ab') {
      final rounds = int.parse(command.option('rounds')!);
      final variants = int.parse(command.option('layout-variants')!);
      final minutes = int.parse(command.option('timeout-minutes')!);
      final problem = checkAbRounds(rounds, variants);
      if (problem != null) throw FormatException(problem);
      if (minutes < 1) throw const FormatException('timeout-minutes < 1');
      code = await runAb(
        baseRef: command.option('base')!,
        headRef: command.option('head')!,
        rounds: rounds,
        outPath: command.option('out'),
        reportPath: command.option('report'),
        only: command.multiOption('bench'),
        shard: Shard.parse(command.option('shard')!),
        timeout: Duration(minutes: minutes),
        layoutVariants: variants,
      );
    } else {
      final low = int.parse(command.option('low-iterations')!);
      final high = int.parse(command.option('high-iterations')!);
      final minutes = int.parse(command.option('timeout-minutes')!);
      if (minutes < 1) throw const FormatException('timeout-minutes < 1');
      if (low < 1 || high <= low) {
        throw const FormatException(
          'exige 1 ≤ low-iterations < high-iterations',
        );
      }
      code = await runInstructions(
        baseRef: command.option('base')!,
        headRef: command.option('head')!,
        counter: Counter.values.byName(command.option('counter')!),
        outPath: command.option('out'),
        reportPath: command.option('report'),
        only: command.multiOption('bench'),
        shard: Shard.parse(command.option('shard')!),
        threshold: parseThreshold(command.option('threshold')!),
        lowIterations: low,
        highIterations: high,
        timeout: Duration(minutes: minutes),
      );
    }
  } on FormatException catch (e) {
    await _invalidArgs(e.message, usages);
  } on ArgumentError catch (e) {
    // Opção obrigatória ausente ou valor fora da lista permitida.
    await _invalidArgs('${e.message}', usages);
  }
  await stdout.flush();
  await stderr.flush();
  exit(code);
}

/// Escreve o erro de argumentos e o uso de cada modo de [usages] no stderr
/// e sai com 64.
Future<Never> _invalidArgs(
  String message,
  Map<String, ArgParser> usages,
) async {
  stderr.writeln(
    'Argumentos inválidos: $message\n'
    'Uso: dart run tool/bench.dart '
    '<instructions|ab|flutter-layout|local|compare|size|wide|docdiff|'
    'wide-refresh> [opções]\n'
    '${[for (final e in usages.entries) '${e.key}:\n${e.value.usage}'].join('\n')}',
  );
  await stderr.flush();
  exit(64);
}
