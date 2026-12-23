// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:io';
import 'dart:math' as math;

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/container/domain/spine_content.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley_benchmark/src/corpus/pg_wide.dart';

const StyleEnvironment _env = StyleEnvironment(pageWidth: 500, pageHeight: 800);

/// O prazo do vigia, em ms, para um capítulo de [bytes] de XHTML: 15 s +
/// 4 s/MiB, até 90 s. Cópia dos padrões do `WatchdogDeadlines`
/// (`reader/data/worker_watchdog.dart`), que o benchmark não importa: ao
/// mudar lá, mudar aqui.
int _deadlineMs(int bytes) =>
    math.min(15000 + 4000 * bytes ~/ (1 << 20), 90000);

/// Calibração dos tetos de conteúdo do worker (`ZipLimits.maxContentDocumentSize`
/// e `ZipLimits.maxDocumentNodes`) no corpus amplo (`corpus/pg-wide.json`).
///
/// `cd benchmark && dart run tool/content_limits.dart [--cache <dir>]
/// [--manifest <pg-wide.json>]`
///
/// Por item do spine de cada livro do cache, mede:
/// - o tamanho declarado (descomprimido) do documento no zip;
/// - os nós da árvore (`parseDocumentBytes(..., maxNodes: 1 << 30)`);
/// - o tempo do capítulo no `ChapterPipeline` (o trabalho de um pedido
///   `chapter` no worker, sem isolate, com os limites padrão), comparado
///   com o prazo do vigia para o tamanho dele (sem o ×4 de depuração).
///
/// Imprime o máximo de cada medida, com o livro e o capítulo, e a contagem
/// de itens acima dos tetos padrão (inclusive os que o worker recusou com
/// `ArchiveLimitExceededException`). Sai com 1 se algum item passou de um
/// teto ou se o maior valor ×8 não cabe no teto.
///
/// O cache padrão é `<repo>/.corpus-cache/pg-wide`; numa worktree sem ele,
/// o do checkout principal (o diretório pai do `git-common-dir`).
Future<void> main(List<String> args) async {
  String? cache;
  String? manifest;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--cache':
        cache = args[++i];
      case '--manifest':
        manifest = args[++i];
      default:
        stderr.writeln('argumento desconhecido: ${args[i]}');
        exit(64);
    }
  }
  final root = _git(['rev-parse', '--show-toplevel']);
  manifest ??= '$root/corpus/pg-wide.json';
  cache ??= _defaultCache(root);
  stderr.writeln('manifest: $manifest\ncache: $cache');

  const limits = ZipLimits();
  final size = _Max('tamanho declarado (bytes)');
  final nodes = _Max('nós da árvore');
  final time = _Max('tempo do capítulo no worker (ms)');
  final ratio = _Max('tempo ÷ prazo do vigia (%)');
  var books = 0;
  var items = 0;
  var missing = 0;
  var overSize = 0;
  var overNodes = 0;
  var refused = 0;
  var failedBooks = 0;
  final failures = <String>[];

  final entries = loadPgWide(manifest);
  for (final e in entries) {
    final file = File('$cache/${e.sha256}.epub');
    if (!file.existsSync()) {
      missing++;
      continue;
    }
    final label = 'pg${e.ebookNo}';
    Future<void> measureBook(String label) async {
      final book = await EpubBook.open(file.path);
      books++;
      ChapterPipeline? pipeline;
      try {
        // Reabre o livro pela origem, como o worker.
        const sink = NullDiagnosticSink();
        pipeline = await ChapterPipeline.start(
          await reopenBook(book.origin!, sink),
          preferences: ReaderPreferences.none,
          environment: _env,
          sink: sink,
          ownsBook: true,
        );
        final spine = book.spine.items;
        for (var i = 0; i < spine.length; i++) {
          final content = spineContentOf(spine[i].item, book.manifest);
          final item = content?.item ?? spine[i].item;
          final where = '$label #$i ${item.path}';
          items++;
          final declared = book.resourceStamp(item.path)?.size ?? 0;
          size.add(declared, where);
          if (declared > limits.maxContentDocumentSize) overSize++;
          if (content != null && !content.image) {
            try {
              final doc = parseDocumentBytes(
                await book.resource(item.path),
                path: item.path,
                mediaType: normalizeMediaType(item.mediaType),
                maxNodes: 1 << 30,
              );
              final n = doc.tree.nodeCount;
              nodes.add(n, where);
              if (n > limits.maxDocumentNodes) overNodes++;
            } on Object catch (x) {
              failures.add('$where: parse ($x)');
            }
          }
          final watch = Stopwatch()..start();
          try {
            await pipeline.chapter(i, epoch: i + 1);
          } on ArchiveLimitExceededException catch (x) {
            refused++;
            failures.add('$where: recusado ($x)');
          } on Object catch (x) {
            failures.add('$where: $x');
          }
          final ms = watch.elapsedMicroseconds / 1000;
          time.add(ms, where);
          ratio.add(100 * ms / _deadlineMs(declared), where);
        }
      } finally {
        await pipeline?.close();
        await book.close();
      }
    }

    // Uma falha de um livro (ao abrir, no worker ou fora das exceções do
    // Galley) é relatada com o nome dele; a calibração segue com os outros.
    try {
      await measureBook(label);
    } on Object catch (x) {
      failedBooks++;
      failures.add('$label: livro abortado (${x.runtimeType}: $x)');
    }
  }

  final out = StringBuffer()
    ..writeln(
      'livros medidos: $books de ${entries.length} '
      '(sem cache: $missing); itens do spine: $items',
    )
    ..writeln(size)
    ..writeln(nodes)
    ..writeln(time)
    ..writeln(ratio)
    ..writeln(
      'acima do teto de tamanho (${limits.maxContentDocumentSize}): '
      '$overSize',
    )
    ..writeln('acima do teto de nós (${limits.maxDocumentNodes}): $overNodes')
    ..writeln('recusados pelo worker (ArchiveLimitExceeded): $refused')
    ..writeln('livros abortados por falha: $failedBooks');
  final sizeX8 = size.value * 8;
  final nodesX8 = nodes.value * 8;
  out
    ..writeln(
      'maior tamanho ×8 = ${sizeX8.toStringAsFixed(0)} '
      '(teto ${limits.maxContentDocumentSize}): '
      '${sizeX8 <= limits.maxContentDocumentSize ? 'cabe' : 'NÃO CABE'}',
    )
    ..writeln(
      'maior nós ×8 = ${nodesX8.toStringAsFixed(0)} '
      '(teto ${limits.maxDocumentNodes}): '
      '${nodesX8 <= limits.maxDocumentNodes ? 'cabe' : 'NÃO CABE'}',
    );
  if (failures.isNotEmpty) {
    out.writeln('falhas (${failures.length}):');
    for (final f in failures) {
      out.writeln('  $f');
    }
  }
  stdout.write(out);
  final over = overSize + overNodes + refused + failedBooks;
  if (over > 0 ||
      sizeX8 > limits.maxContentDocumentSize ||
      nodesX8 > limits.maxDocumentNodes) {
    exitCode = 1;
  }
}

/// O maior valor visto e onde.
final class _Max {
  _Max(this.name);

  final String name;
  double value = 0;
  String where = '-';

  void add(num v, String at) {
    if (v > value) {
      value = v.toDouble();
      where = at;
    }
  }

  @override
  String toString() {
    final shown = value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(1);
    return 'máx $name: $shown em $where';
  }
}

String _git(List<String> args) {
  final r = Process.runSync('git', args);
  if (r.exitCode != 0) {
    stderr.writeln('git ${args.join(' ')} falhou: ${r.stderr}');
    exit(1);
  }
  return (r.stdout as String).trim();
}

/// `<repo>/.corpus-cache/pg-wide`, ou, se não existe (numa worktree), o do
/// checkout principal.
String _defaultCache(String root) {
  final local = '$root/.corpus-cache/pg-wide';
  if (Directory(local).existsSync()) return local;
  final common = Directory(
    _git(['rev-parse', '--path-format=absolute', '--git-common-dir']),
  );
  return '${common.parent.path}/.corpus-cache/pg-wide';
}
