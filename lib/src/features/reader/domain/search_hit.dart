/// Um resultado de busca no livro (SP7b). Dart puro.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:meta/meta.dart';

/// A search result: the matched range, its chapter and a context excerpt.
@immutable
final class SearchHit {
  /// Creates a search result.
  const SearchHit({
    required this.start,
    required this.end,
    required this.spineIndex,
    required this.chapter,
    required this.excerpt,
    required this.matchStart,
    required this.matchEnd,
  });

  /// Start of the matched range.
  final DocumentPosition start;

  /// End of the matched range (exclusive).
  final DocumentPosition end;

  /// Index of the chapter in the spine.
  final int spineIndex;

  /// The chapter, with its table-of-contents entry.
  final ReaderChapter chapter;

  /// Context excerpt (about 40 characters before the match and 80 after).
  final String excerpt;

  /// Start of the match within [excerpt].
  final int matchStart;

  /// End of the match within [excerpt] (exclusive).
  final int matchEnd;

  @override
  bool operator ==(Object other) =>
      other is SearchHit &&
      other.start == start &&
      other.end == end &&
      other.spineIndex == spineIndex &&
      other.chapter == chapter &&
      other.excerpt == excerpt &&
      other.matchStart == matchStart &&
      other.matchEnd == matchEnd;

  @override
  int get hashCode => Object.hash(
    start,
    end,
    spineIndex,
    chapter,
    excerpt,
    matchStart,
    matchEnd,
  );

  @override
  String toString() =>
      'SearchHit(spine: $spineIndex, $start..$end, "$excerpt" '
      '[$matchStart,$matchEnd])';
}
