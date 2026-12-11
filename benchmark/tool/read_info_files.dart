// ignore_for_file: implementation_imports

import 'dart:io';

import 'package:galley/src/engine.dart';
import 'package:galley_benchmark/src/corpus/private_corpus.dart';

/// Custo do `EpubBook.readInfo` por livro, para comparar base x head à mão:
///
/// `dart compile exe tool/read_info_files.dart -o /tmp/ri`
/// `/tmp/ri [--reps N] [--warmup W] <livro.epub>...` (padrões 200 e 20)
///
/// Usa só API que já existe na `main`, então compila igual nos dois lados.
/// Por livro imprime uma linha, só com o id anônimo (nunca caminho nem
/// título):
///
/// `id=<12 hex> mib=<x.xx> items=<n> images=<n> median-us=<x> p90-us=<x>`
///
/// `items` é `manifest.length` e `images` os itens com `mediaType` `image/*`
/// (contados com um `open` antes de medir). O tempo é o de
/// `readInfo(path)` sem capa, depois do aquecimento.
Future<void> main(List<String> args) async {
  var reps = 200;
  var warmup = 20;
  final paths = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--reps' && i + 1 < args.length) {
      reps = int.parse(args[++i]);
    } else if (args[i] == '--warmup' && i + 1 < args.length) {
      warmup = int.parse(args[++i]);
    } else {
      paths.add(args[i]);
    }
  }
  if (paths.isEmpty || reps < 1 || warmup < 0) {
    stderr.writeln(
      'uso: read_info_files [--reps N] [--warmup W] <livro.epub>...',
    );
    exit(64);
  }

  for (final path in paths) {
    final file = File(path);
    final id = anonymousId(file);
    final book = await EpubBook.open(path);
    final items = book.manifest.length;
    final images = book.manifest.values
        .where((i) => i.mediaType.startsWith('image/'))
        .length;
    await book.close();

    for (var i = 0; i < warmup; i++) {
      await EpubBook.readInfo(path);
    }
    final micros = <int>[];
    final watch = Stopwatch();
    for (var i = 0; i < reps; i++) {
      watch
        ..reset()
        ..start();
      await EpubBook.readInfo(path);
      watch.stop();
      micros.add(watch.elapsedMicroseconds);
    }
    micros.sort();
    double at(double p) =>
        micros[(p * micros.length).ceil().clamp(1, micros.length) - 1]
            .toDouble();
    final mib = (file.lengthSync() / 1048576).toStringAsFixed(2);
    stdout.writeln(
      'id=$id mib=$mib items=$items images=$images '
      'median-us=${at(.5).toStringAsFixed(1)} '
      'p90-us=${at(.9).toStringAsFixed(1)}',
    );
  }
}
