// ignore_for_file: implementation_imports, prefer_initializing_formals

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/command_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:galley_benchmark/src/corpus/fetcher.dart';
import 'package:galley_benchmark/src/corpus/manifest.dart';
import 'package:path/path.dart' as p;

import '../books/book_checks.dart';
import '../books/prepare_book.dart';
import '../config/campaign_config.dart';
import '../paths.dart';
import 'command_failure.dart';

/// Prepara a edição de benchmark dos livros (sem a capa só-imagem) e confere
/// o `sha256` contra `books/manifest.json` (§8).
final class PrepareBooksCommand extends Command<int> {
  /// [root] é a pasta `readers/` (padrão: a achada por `readersRoot()`);
  /// [books] substitui os livros do `campaign.yaml` (testes).
  PrepareBooksCommand({Directory? root, List<BookSpec>? books})
    : _root = root,
      _books = books {
    argParser
      ..addOption(
        'out',
        help: 'Pasta de saída (grava <id>.epub).',
        mandatory: true,
      )
      ..addFlag(
        'update-manifest',
        negatable: false,
        help: 'Regrava books/manifest.json com os hashes calculados.',
      )
      ..addOption(
        'cache-dir',
        help: 'Cache do corpus (padrão: <raiz do repositório>/.corpus-cache).',
      )
      ..addOption(
        'corpus-manifest',
        help: 'corpus/manifest.json (padrão: o da raiz do repositório).',
      );
  }

  final Directory? _root;
  final List<BookSpec>? _books;

  @override
  String get name => 'prepare-books';

  @override
  String get description =>
      'Prepara a edição de benchmark dos livros (sem a capa só-imagem).';

  @override
  Future<int> run() async {
    final args = argResults!;
    final readers = (_root ?? readersRoot()).path;
    // readers -> competitors -> benchmark -> raiz do repositório.
    final repo = p.dirname(p.dirname(p.dirname(readers)));
    final update = args['update-manifest'] as bool;
    final outDir = Directory(args['out'] as String)
      ..createSync(recursive: true);
    final cacheDir = Directory(
      (args['cache-dir'] as String?) ?? p.join(repo, '.corpus-cache'),
    );
    final corpusPath =
        (args['corpus-manifest'] as String?) ??
        p.join(repo, 'corpus', 'manifest.json');
    final manifestFile = File(p.join(readers, 'books', 'manifest.json'));

    final books =
        _books ?? CampaignConfig.load(p.join(readers, 'campaign.yaml')).books;
    final corpus = {for (final e in loadManifest(corpusPath)) e.id: e};
    final expected = _loadBenchManifest(manifestFile);

    final fetcher = CorpusFetcher(cacheDir: cacheDir);
    final entries = <Map<String, Object?>>[];
    final problems = <String>[];
    try {
      for (final book in books) {
        final source = corpus[book.corpusId];
        if (source == null) {
          throw CommandFailure(
            'Livro "${book.id}": corpusId "${book.corpusId}" não está no '
            'manifesto do corpus.',
          );
        }
        final file = await fetcher.fetch(source);
        final sourceBytes = file.readAsBytesSync();
        final prepared = removeImageOnlyCover(sourceBytes);
        final benchSha = sha256.convert(prepared.bytes).toString();
        File(p.join(outDir.path, '${book.id}.epub'))
            .writeAsBytesSync(prepared.bytes);

        problems.addAll(_checks(book.id, prepared.bytes));
        final want = expected[book.id];
        if (!update && (want == null || want['benchSha256'] != benchSha)) {
          problems.add(
            '${book.id}: benchSha256 diverge '
            '(manifesto: ${want?['benchSha256']}, calculado: $benchSha). '
            'Use --update-manifest se a mudança for intencional.',
          );
        }
        stdout.writeln(
          '${book.id}: ${prepared.bytes.length} bytes, sha256 $benchSha, '
          'capa removida: ${prepared.removedIdref ?? '(nenhuma)'}',
        );
        entries.add({
          'id': book.id,
          'corpusId': book.corpusId,
          'sourceSha256': source.sha256,
          'benchSha256': benchSha,
          'removedIdref': prepared.removedIdref,
          'removed': prepared.removed,
          'bytes': prepared.bytes.length,
        });
      }
    } finally {
      fetcher.close();
    }

    if (problems.isNotEmpty) {
      stderr.writeAll(problems.map((m) => 'ERRO: $m'), '\n');
      stderr.writeln();
      return 1;
    }
    if (update) {
      manifestFile.parent.createSync(recursive: true);
      manifestFile.writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert({'books': entries})}\n',
      );
      stdout.writeln('books/manifest.json atualizado.');
    }
    return 0;
  }
}

Map<String, Map<String, Object?>> _loadBenchManifest(File file) {
  if (!file.existsSync()) return const {};
  final root = jsonDecode(file.readAsStringSync());
  if (root is! Map || root['books'] is! List) {
    throw FormatException('${file.path}: sem a lista "books"');
  }
  return {
    for (final b in (root['books'] as List).cast<Map<String, Object?>>())
      b['id']! as String: b,
  };
}

/// Conferências da §8 sobre a edição de benchmark.
List<String> _checks(String id, Uint8List epub) {
  final out = <String>[];
  if (id == 'ja' && declaresVerticalWriting(epub)) {
    out.add('ja: declara writing-mode vertical (o Galley não faz vertical).');
  }
  if (id == 'ar') {
    final dir = pageProgressionDirection(epub);
    if (dir != 'rtl') {
      out.add('ar: page-progression-direction é "$dir" (esperado "rtl").');
    }
  }
  return out;
}
