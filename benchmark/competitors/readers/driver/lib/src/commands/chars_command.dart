import 'dart:io';

import 'package:archive/archive.dart';
import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../books/chars.dart';
import '../books/epub_package.dart';
import '../paths.dart';
import 'command_failure.dart';

/// Conta os caracteres visíveis por tela de um leitor (§7.4).
///
/// `chars --book small --from "<primeiras palavras>" --to "<últimas>"`
/// `[--href <capítulo>]`: lê o livro preparado (`readers/.books/<id>.epub`) e
/// conta os caracteres sem espaço entre as palavras lidas na captura. O
/// capítulo padrão é o da primeira página de texto (o primeiro item linear
/// do spine da edição de benchmark, sem a capa).
final class CharsCommand extends Command<int> {
  /// [root] é a pasta `readers/` (padrão: a achada por `readersRoot()`).
  CharsCommand({this._root}) {
    argParser
      ..addOption('book', help: 'Id do livro (small, large, ja, ar).')
      ..addOption('from', help: 'Primeiras palavras visíveis na tela.')
      ..addOption('to', help: 'Últimas palavras visíveis na tela.')
      ..addOption(
        'href',
        help:
            'Capítulo (caminho no ZIP ou seu final); padrão: o primeiro '
            'item linear do spine.',
      )
      ..addOption(
        'books-dir',
        help: 'Pasta dos livros preparados (padrão: readers/.books).',
      );
  }

  final Directory? _root;

  @override
  String get name => 'chars';

  @override
  String get description =>
      'Conta os caracteres visíveis por tela de cada leitor (§7.4).';

  @override
  Future<int> run() async {
    final args = argResults!;
    String need(String k) =>
        (args[k] as String?) ?? usageException('Falta --$k.');
    final book = need('book');
    final from = need('from');
    final to = need('to');
    final dir =
        (args['books-dir'] as String?) ??
        p.join((_root ?? readersRoot()).path, '.books');
    final file = File(p.join(dir, '$book.epub'));
    if (!file.existsSync()) {
      throw CommandFailure(
        '${file.path} não existe; rode `prepare-books --out $dir`.',
      );
    }
    final bytes = file.readAsBytesSync();
    final href = (args['href'] as String?) ?? _firstLinear(bytes);
    try {
      final n = charsBetween(chapterText(bytes, href), from, to);
      stdout.writeln('$book $href: $n caracteres');
      return 0;
    } on ArgumentError catch (e) {
      throw CommandFailure('chars: ${e.message} (${e.invalidValue})');
    }
  }

  String _firstLinear(List<int> bytes) {
    final pkg = EpubPackage.open(ZipDecoder().decodeBytes(bytes));
    final id = pkg.firstLinearIdref;
    final path = id == null ? null : pkg.zipPathOf(id);
    if (path == null) throw CommandFailure('Spine sem item linear.');
    return path;
  }
}
