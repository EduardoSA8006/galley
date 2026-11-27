/// Leitura de recursos do livro para o layout (imagens, fontes).
library;

import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';

/// [ResourceBytes] sobre [book]: usa `EpubBook.resource`, que **desofusca**
/// as fontes IDPF/Adobe listadas no `encryption.xml` (carry da Task 15 —
/// nunca ler o zip cru para o registro de fontes).
///
/// Recurso ausente ou com a entrada corrompida → `null` (a imagem ou a fonte
/// fica ilegível, o capítulo segue); as demais `GalleyException` (ex.:
/// livro fechado) propagam.
ResourceBytes epubResourceBytes(EpubBook book) => (path) async {
  try {
    return await book.resource(path);
  } on ResourceNotFoundException {
    return null;
  } on CorruptArchiveException {
    return null;
  }
};
