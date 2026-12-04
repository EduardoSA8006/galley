// ignore_for_file: implementation_imports

import 'dart:io';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart'
    show kSearchTextCacheBytes;
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

/// Custos da busca (7b) em livros reais, reproduzíveis:
///
/// `dart compile exe tool/search_costs.dart -o /tmp/search_costs`
/// `/tmp/search_costs [--term <t>] <livro.epub | diretório>...`
///
/// Imprime:
/// - `normalize-query-first-us`: a primeira `normalizeQuery` do processo
///   (desempacota a tabela de dobra); compilado com `dart compile exe`, que
///   é o que vale (no JIT o número é maior);
/// - por livro: capítulos, caracteres, bytes do cache de texto (o que o
///   worker guarda: `ReadingText` + 48 por link + `StyledDocument`, a
///   conta de `_TextEntry`) contra o teto [kSearchTextCacheBytes];
/// - o custo FRIO por capítulo (normalizar + varrer, o que o worker faz na
///   primeira busca do capítulo) e o QUENTE (só varrer), em percentis, com o
///   tamanho do capítulo.
///
/// Um diretório vira todos os `.epub` dele (ex.: `.corpus-cache/pg-wide`).
Future<void> main(List<String> args) async {
  var term = 'e';
  final paths = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--term' && i + 1 < args.length) {
      term = args[++i];
    } else {
      paths.add(args[i]);
    }
  }
  final files = <File>[
    for (final p in paths)
      if (FileSystemEntity.isDirectorySync(p))
        ...Directory(p)
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.epub'))
      else
        File(p),
  ]..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) {
    stderr.writeln('uso: search_costs [--term t] <livro.epub|diretório>...');
    exit(64);
  }

  final watch = Stopwatch()..start();
  final query = normalizeQuery(
    'Ação',
    kFoldTable,
    foldCase: true,
    foldDiacritics: true,
  );
  stdout.writeln('normalize-query-first-us=${watch.elapsedMicroseconds}');
  watch
    ..reset()
    ..start();
  normalizeQuery('Ação', kFoldTable, foldCase: true, foldDiacritics: true);
  stdout.writeln(
    'normalize-query-second-us=${watch.elapsedMicroseconds} '
    '(consulta normalizada: "$query")',
  );

  final cold = <int>[]; // µs por capítulo: normalizar + varrer
  final warm = <int>[]; // µs por capítulo: só varrer
  final sizes = <int>[]; // caracteres por capítulo
  var overCap = 0;
  var failed = 0;
  var biggestCache = (path: '', bytes: 0);
  for (final file in files) {
    try {
      final book = await EpubBook.fromBytes(file.readAsBytesSync());
      final css = <String, Uint8List>{};
      for (final item in book.manifest.values) {
        if (item.mediaType == 'text/css') {
          css[item.path] = await book.resource(item.path);
        }
      }
      final context = BookStyleContext(resolve: (p) => css[p], bookKey: 'x');
      const env = StyleEnvironment(pageWidth: 412, pageHeight: 720);
      var cache = 0;
      var chars = 0;
      var spine = 0;
      for (final item in book.spine.items) {
        final document = parseDocumentBytes(
          await book.resource(item.item.path),
          path: item.item.path,
          mediaType: item.item.mediaType,
        );
        final links = linkPass(document.tree, path: item.item.path);
        final styled = restyle(
          matchDocument(context, document, env),
          ReaderPreferences.none,
        );
        final text = buildReadingText(spine++, document.tree, styled, links);
        cache +=
            text.retainedBytes +
            links.entries.length * 48 +
            styled.retainedBytes;
        chars += text.text.length;
        final sw = Stopwatch()..start();
        final normalized = normalizeForSearch(
          text.text,
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
          isBlockBreak: text.isBlockBreak,
        );
        final normalizeUs = sw.elapsedMicroseconds;
        sw
          ..reset()
          ..start();
        searchChapter(text, normalized, term, limit: 1001);
        final searchUs = sw.elapsedMicroseconds;
        cold.add(normalizeUs + searchUs);
        warm.add(searchUs);
        sizes.add(text.text.length);
      }
      await book.close();
      if (cache > kSearchTextCacheBytes) overCap++;
      if (cache > biggestCache.bytes) {
        biggestCache = (path: file.path, bytes: cache);
      }
      if (files.length == 1) {
        stdout.writeln(
          'livro ${file.path}: capitulos=$spine caracteres=$chars '
          'cache-de-texto-bytes=$cache '
          '(${(cache / 1048576).toStringAsFixed(2)} MiB; teto '
          '${kSearchTextCacheBytes >> 20} MiB)',
        );
      }
    } on Object catch (e) {
      failed++;
      stderr.writeln('falhou ${file.path}: $e');
    }
  }

  String pct(List<int> xs, double p, {double scale = 1000}) {
    final s = [...xs]..sort();
    final i = (p * s.length).ceil().clamp(1, s.length) - 1;
    return (s[i] / scale).toStringAsFixed(2);
  }

  stdout
    ..writeln(
      'livros=${files.length} falhas=$failed capitulos=${cold.length} '
      'livros-acima-do-teto=$overCap '
      'maior-cache=${biggestCache.bytes} (${biggestCache.path})',
    )
    ..writeln(
      'caracteres/capitulo p50=${pct(sizes, .5, scale: 1)} '
      'p90=${pct(sizes, .9, scale: 1)} p99=${pct(sizes, .99, scale: 1)} '
      'max=${pct(sizes, 1, scale: 1)}',
    )
    ..writeln(
      'frio ms/capitulo (normalizar+varrer) p50=${pct(cold, .5)} '
      'p90=${pct(cold, .9)} p99=${pct(cold, .99)} max=${pct(cold, 1)}',
    )
    ..writeln(
      'quente ms/capitulo (so varrer) p50=${pct(warm, .5)} '
      'p90=${pct(warm, .9)} p99=${pct(warm, .99)} max=${pct(warm, 1)}',
    );
}
