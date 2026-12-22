// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:galley/src/engine.dart';
import 'package:galley_benchmark/src/corpus/handmade.dart';
import 'package:galley_benchmark/src/corpus/private_corpus.dart';

/// Grava o que a abertura lê de cada livro, para comparar base x head à mão:
///
/// `dart run tool/open_dump.dart --out <arquivo> [--hm] [<dir|epub>...]`
///
/// Uma linha JSON por livro (ver [dumpBook]), ordenada pelo id anônimo; os
/// dois arquivos têm de sair iguais (`cmp`). `--hm` inclui o corpus escrito à
/// mão. Só usa funções que já existem na `main`, então compila igual nos dois
/// lados.
///
/// O arquivo traz metadados e sumário dos livros: não o publique se forem
/// privados. A saída no terminal é só a contagem.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('out', help: 'Arquivo de saída.')
    ..addFlag('hm', negatable: false, help: 'Inclui corpus/handmade.');
  final ArgResults parsed;
  try {
    parsed = parser.parse(args);
    if (parsed.option('out') == null) {
      throw const FormatException('--out é obrigatório');
    }
    if (!parsed.flag('hm') && parsed.rest.isEmpty) {
      throw const FormatException('passe --hm ou ao menos um livro');
    }
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n${parser.usage}');
    exitCode = 64;
    return;
  }

  final temp = await Directory.systemTemp.createTemp('galley-open-dump-');
  try {
    final books = <File>[
      if (parsed.flag('hm'))
        for (final (i, bytes) in (await buildHandmadeCorpus()).values.indexed)
          File('${temp.path}/$i.epub')..writeAsBytesSync(bytes),
      for (final path in parsed.rest) ..._epubs(path),
    ];
    final lines = <String, String>{};
    for (final book in books) {
      lines[anonymousId(book)] = jsonEncode(await dumpBook(book));
    }
    final ids = lines.keys.toList()..sort();
    File(parsed.option('out')!)
        .writeAsStringSync([for (final id in ids) '${lines[id]}\n'].join());
    stdout.writeln('${ids.length} livros');
  } finally {
    await temp.delete(recursive: true);
  }
}

/// Os livros em [path]: ele mesmo, ou os `.epub` do diretório (recursivo).
Iterable<File> _epubs(String path) {
  if (!Directory(path).existsSync()) return [File(path)];
  return Directory(path)
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => f.path.toLowerCase().endsWith('.epub'));
}

/// O que a abertura e o resumo com capa leem de [book], pronto para JSON.
///
/// A mensagem dos diagnósticos e das exceções fica de fora (o texto pode
/// mudar): do livro que não abre vai só o tipo da exceção.
Future<Map<String, Object?>> dumpBook(File book) async => {
  'id': anonymousId(book),
  'open': await _orError(() => _dumpOpen(book.path)),
  'info': await _orError(() => _dumpInfo(book.path)),
};

Future<Object?> _orError(Future<Object?> Function() read) async {
  try {
    return await read();
  } on Object catch (e) {
    // Também o que não é `GalleyException`: a comparação tem de mostrar.
    return {'error': '${e.runtimeType}'};
  }
}

Future<Object?> _dumpOpen(String path) async {
  final book = await EpubBook.open(path);
  try {
    return {
      'package': book.packagePath,
      'version': book.version.name,
      'metadata': book.metadata.toJson(),
      'descriptionText': book.metadata.descriptionText,
      'rendition': book.rendition.toJson(),
      'manifest': [for (final i in book.manifest.values) _item(i)],
      'direction': book.spine.direction.name,
      'spine': [
        for (final s in book.spine.items)
          [s.item.id, s.linear, s.properties.toList()],
      ],
      'toc': _points(book.navigation.toc),
      'pageList': _points(book.navigation.pageList),
      'landmarks': _points(book.navigation.landmarks),
      'cover': book.cover?.toJson(),
      // Antes dos diagnósticos, que incluem os desta leitura.
      'fonts': {
        for (final i in book.manifest.values)
          if (_isFont(i))
            i.path: await _orError(
              () async =>
                  '${crypto.sha256.convert(await book.resource(i.path))}',
            ),
      },
      'diagnostics': _diagnostics(book.diagnostics),
    };
  } finally {
    await book.close();
  }
}

Future<Object?> _dumpInfo(String path) async {
  final info = await EpubBook.readInfo(path, withCover: true);
  final image = info.coverImage;
  return {
    'cover': info.cover?.toJson(),
    'image': image == null
        ? null
        : {
            'mediaType': image.mediaType,
            'declaredMediaType': image.declaredMediaType,
            'width': image.width,
            'height': image.height,
            'sha256': '${crypto.sha256.convert(image.bytes)}',
          },
    'drm': info.drmProtected,
    'diagnostics': _diagnostics(info.diagnostics),
  };
}

/// Se [i] é uma fonte, pelo tipo ou pela extensão. O hash dos bytes que o
/// livro devolve muda se um `EncryptedData` do `encryption.xml` se perder: a
/// fonte sairia ofuscada.
bool _isFont(ManifestItem i) =>
    i.mediaType.contains('font') ||
    i.mediaType.contains('opentype') ||
    const [
      '.otf',
      '.ttf',
      '.woff',
      '.woff2',
    ].any(i.path.toLowerCase().endsWith);

List<Object?> _item(ManifestItem i) => [
  i.id,
  i.path,
  i.mediaType,
  i.properties.toList(),
  i.fallbackId,
];

List<Object?> _points(List<NavPoint> points) => [
  for (final p in points)
    [p.label, p.path, p.fragment, p.type, p.hidden, _points(p.children)],
];

List<String> _diagnostics(List<Diagnostic> diagnostics) => [
  for (final d in diagnostics) '${d.code}|${d.severity.name}|${d.location}',
];
