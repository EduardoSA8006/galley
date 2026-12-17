/// Leitura de recursos do livro para o layout (imagens, fontes).
library;

import 'dart:typed_data';

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/image_header.dart'
    show ResourcePrefix;
import 'package:galley/src/features/layout/domain/image_size.dart';

/// [ResourceBytes] sobre [book]: usa `EpubBook.resource`, que **desofusca**
/// as fontes IDPF/Adobe listadas no `encryption.xml` (carry da Task 15 —
/// nunca ler o zip cru para o registro de fontes). Ver
/// [resourceBytesOver].
ResourceBytes epubResourceBytes(EpubBook book) =>
    resourceBytesOver(book.resource);

/// [ResourceBytes] sobre [read]: só `BookClosedException` escapa (o livro
/// inteiro acabou); qualquer outra `Exception` de uma entrada (ausente,
/// corrompida, cifrada, acima dos limites) vira `null` e o recurso fica
/// ilegível (a imagem vira o `alt` com `layout.imageUnreadable`; a fonte,
/// inutilizável com `layout.fontUnusable`) e o capítulo segue. Um `Error`
/// propaga.
ResourceBytes resourceBytesOver(Future<Uint8List> Function(String path) read) =>
    (path) async {
      try {
        return await read(path);
      } on BookClosedException {
        rethrow;
      } on Exception {
        // Um `Error` (bug de programação) não vira recurso ilegível calado.
        return null;
      }
    };

/// [ResourcePrefix] sobre [read] (ex.: `EpubBook.resourcePrefix`), com o
/// mesmo tratamento de erro de [resourceBytesOver].
ResourcePrefix resourcePrefixOver(
  Future<Uint8List> Function(String path, int maxBytes) read,
) => (path, maxBytes) async {
  try {
    return await read(path, maxBytes);
  } on BookClosedException {
    rethrow;
  } on Exception {
    return null;
  }
};
