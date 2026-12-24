/// Uma tabela do livro ativada no leitor.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:meta/meta.dart';

/// A table of the book.
///
/// Two values are equal when they are the same place of the same book.
@immutable
final class ReaderTable {
  /// Creates the table.
  const ReaderTable({
    required this.position,
    required this.naturalWidth,
    required this.isSqueezed,
    @internal this.bookFingerprint,
  });

  /// Start of the table in the book.
  final DocumentPosition position;

  /// Width at which no cell of the table wraps, in logical pixels, when the
  /// table was activated.
  final double naturalWidth;

  /// Whether words could break because the table did not fit the page when it
  /// was activated.
  final bool isSqueezed;

  /// The `EpubBook.contentFingerprint` of the book; `null` in a table created
  /// by the app.
  @internal
  final String? bookFingerprint;

  @override
  bool operator ==(Object other) =>
      other is ReaderTable &&
      other.bookFingerprint == bookFingerprint &&
      other.position == position;

  @override
  int get hashCode => Object.hash(bookFingerprint, position);

  @override
  String toString() => 'ReaderTable($position)';
}
