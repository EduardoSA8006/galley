/// Opções e resultados agregados da busca no livro e da leitura em voz alta
/// (SP7b). Dart puro.
library;

import 'package:meta/meta.dart';

/// Opções de uma busca no livro.
@immutable
final class SearchOptions {
  /// Cria as opções; [maxResults] é pelo menos 1.
  const SearchOptions({
    this.matchCase = false,
    this.matchDiacritics = false,
    this.maxResults = 1000,
    this.highlightAll = false,
  }) : assert(maxResults >= 1, 'maxResults deve ser pelo menos 1');

  /// Diferencia maiúsculas de minúsculas.
  final bool matchCase;

  /// Diferencia letras com e sem acento ("acao" não acha "ação").
  final bool matchDiacritics;

  /// Teto de resultados: valem os primeiros do livro.
  final int maxResults;

  /// Pinta também, mais fraco, os resultados das páginas visíveis.
  final bool highlightAll;

  @override
  bool operator ==(Object other) =>
      other is SearchOptions &&
      other.matchCase == matchCase &&
      other.matchDiacritics == matchDiacritics &&
      other.maxResults == maxResults &&
      other.highlightAll == highlightAll;

  @override
  int get hashCode =>
      Object.hash(matchCase, matchDiacritics, maxResults, highlightAll);

  @override
  String toString() =>
      'SearchOptions(matchCase: $matchCase, matchDiacritics: $matchDiacritics, '
      'maxResults: $maxResults, highlightAll: $highlightAll)';
}

/// Andamento de uma busca.
@immutable
final class SearchProgress {
  /// Cria o andamento.
  const SearchProgress({
    required this.chaptersDone,
    required this.chaptersTotal,
    required this.found,
    required this.truncated,
  });

  /// Capítulos já varridos.
  final int chaptersDone;

  /// Capítulos a varrer.
  final int chaptersTotal;

  /// Resultados achados até agora.
  final int found;

  /// `true` se o teto de resultados já foi atingido.
  final bool truncated;

  @override
  bool operator ==(Object other) =>
      other is SearchProgress &&
      other.chaptersDone == chaptersDone &&
      other.chaptersTotal == chaptersTotal &&
      other.found == found &&
      other.truncated == truncated;

  @override
  int get hashCode =>
      Object.hash(chaptersDone, chaptersTotal, found, truncated);

  @override
  String toString() =>
      'SearchProgress(chaptersDone: $chaptersDone, '
      'chaptersTotal: $chaptersTotal, found: $found, truncated: $truncated)';
}

/// Resumo final de uma busca.
///
/// Se o worker caiu e foi reiniciado no meio da busca (uma queda **não
/// fatal**, anunciada como `reader.workerRestarted`), os resultados do
/// capítulo que estava sendo varrido podem ter se perdido: o resumo sai
/// sem erro, mas [total] pode ficar abaixo do que o livro tem.
@immutable
final class SearchSummary {
  /// Cria o resumo.
  const SearchSummary({
    required this.total,
    required this.truncated,
    required this.cancelled,
  });

  /// Total de resultados entregues.
  final int total;

  /// `true` se há mais resultados além do teto.
  final bool truncated;

  /// `true` se a busca foi cancelada antes de varrer o livro.
  final bool cancelled;

  @override
  bool operator ==(Object other) =>
      other is SearchSummary &&
      other.total == total &&
      other.truncated == truncated &&
      other.cancelled == cancelled;

  @override
  int get hashCode => Object.hash(total, truncated, cancelled);

  @override
  String toString() =>
      'SearchSummary(total: $total, truncated: $truncated, '
      'cancelled: $cancelled)';
}

/// Opções da leitura em voz alta.
@immutable
final class SpeechOptions {
  /// Cria as opções.
  const SpeechOptions({
    this.skipNotes = true,
    this.skipRubyAnnotations = true,
    this.readImageAlt = false,
  });

  /// Pula chamadas e corpos de nota.
  final bool skipNotes;

  /// Pula as anotações de ruby (lê só o texto base).
  final bool skipRubyAnnotations;

  /// Lê o texto alternativo das imagens.
  final bool readImageAlt;

  @override
  bool operator ==(Object other) =>
      other is SpeechOptions &&
      other.skipNotes == skipNotes &&
      other.skipRubyAnnotations == skipRubyAnnotations &&
      other.readImageAlt == readImageAlt;

  @override
  int get hashCode => Object.hash(skipNotes, skipRubyAnnotations, readImageAlt);

  @override
  String toString() =>
      'SpeechOptions(skipNotes: $skipNotes, '
      'skipRubyAnnotations: $skipRubyAnnotations, '
      'readImageAlt: $readImageAlt)';
}
