/// Uma imagem do livro ativada no leitor.
library;

import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// An image of the book.
///
/// Two values are equal when they are the same place of the same book.
@immutable
final class ReaderImage {
  /// Creates the image.
  const ReaderImage({
    required this.href,
    required this.position,
    required this.naturalSize,
    required this.load,
    this.alt,
    @internal this.bookFingerprint,
  });

  /// Path of the image inside the EPUB.
  final String href;

  /// Where the image is in the book.
  final DocumentPosition position;

  /// Size stored in the image file, in pixels.
  final Size naturalSize;

  /// Alternative text; `null` when the book has none.
  final String? alt;

  /// Reads the original bytes of the image. Nothing is read before the call,
  /// and the result is not cached: keep it if you need it again.
  ///
  /// Throws `BookClosedException` if the book is closed before the bytes
  /// arrive, and otherwise the same exceptions as `EpubBook.resource`. The
  /// bytes are those of the file: they do not go through
  /// `GalleyImageDecoder`, and Flutter may not support their format.
  final Future<Uint8List> Function() load;

  /// The `EpubBook.contentFingerprint` of the book; `null` in an image
  /// created by the app.
  @internal
  final String? bookFingerprint;

  @override
  bool operator ==(Object other) =>
      other is ReaderImage &&
      other.bookFingerprint == bookFingerprint &&
      other.href == href &&
      other.position == position;

  @override
  int get hashCode => Object.hash(bookFingerprint, href, position);

  @override
  String toString() => 'ReaderImage($href, $position)';
}

/// Cria os [ReaderImage] de um livro.
@internal
typedef ReaderImageFactory = ReaderImage Function({
  required String href,
  required DocumentPosition position,
  required Size naturalSize,
  required String? alt,
});

/// A fábrica das imagens de [book]. O que o app guarda só segura o livro
/// (que é dele), nunca a sessão nem as páginas do leitor.
@internal
ReaderImageFactory readerImagesOf(EpubBook book) =>
    ({required href, required position, required naturalSize, required alt}) =>
        ReaderImage(
          href: href,
          position: position,
          naturalSize: naturalSize,
          alt: alt,
          load: () => book.resourceDetached(href),
          bookFingerprint: book.contentFingerprint,
        );
