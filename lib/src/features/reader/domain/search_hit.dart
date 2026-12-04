/// Um resultado de busca no livro (SP7b). Dart puro.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:meta/meta.dart';

/// Um resultado de busca: a faixa achada, o capítulo e um trecho de contexto.
@immutable
final class SearchHit {
  /// Cria o resultado.
  const SearchHit({
    required this.start,
    required this.end,
    required this.spineIndex,
    required this.chapter,
    required this.excerpt,
    required this.matchStart,
    required this.matchEnd,
  });

  /// Início da faixa achada.
  final DocumentPosition start;

  /// Fim da faixa achada (exclusivo).
  final DocumentPosition end;

  /// Índice do capítulo no spine.
  final int spineIndex;

  /// O capítulo, com a entrada do sumário.
  final ReaderChapter chapter;

  /// Trecho de contexto (cerca de 40 caracteres antes e 80 depois).
  final String excerpt;

  /// Início do achado dentro de [excerpt].
  final int matchStart;

  /// Fim do achado dentro de [excerpt] (exclusivo).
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
