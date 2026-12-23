/// Opções e resultados agregados da busca no livro e da leitura em voz alta
/// (SP7b). Dart puro.
library;

import 'package:galley/src/core/equality/deep_equality.dart';
import 'package:meta/meta.dart';

/// Options for a book search.
///
/// Matching folds case and accents with Unicode 16 data, so by default `"acao"`
/// finds `"ação"` and `"ABC"` finds `"abc"`. With any options, straight and
/// typographic apostrophes and single quotation marks match each other
/// (`"don't"` finds `"don’t"`), and so do double ones; single and double
/// marks stay distinct. The invisible characters U+200B, U+2060 and U+FEFF
/// are ignored.
@immutable
final class SearchOptions {
  /// Creates the options; [maxResults] must be at least 1.
  const SearchOptions({
    this.matchCase = false,
    this.matchDiacritics = false,
    this.maxResults = 1000,
    this.highlightAll = false,
  }) : assert(maxResults >= 1, 'maxResults deve ser pelo menos 1');

  /// Whether the search distinguishes upper case from lower case.
  final bool matchCase;

  /// Whether the search distinguishes letters with and without accents (when
  /// `false`, `"acao"` finds `"ação"`).
  final bool matchDiacritics;

  /// Cap on the number of results: the first ones in book order are kept.
  final int maxResults;

  /// Whether to also paint the results on the visible pages, more faintly.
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

/// The progress of a search.
@immutable
final class SearchProgress {
  /// Creates the progress.
  const SearchProgress({
    required this.chaptersDone,
    required this.chaptersTotal,
    required this.found,
    required this.truncated,
  });

  /// Chapters scanned so far.
  final int chaptersDone;

  /// Chapters to scan in total.
  final int chaptersTotal;

  /// Results found so far.
  final int found;

  /// Whether the results cap has been reached.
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

/// The final summary of a search.
///
/// A chapter that cannot be read does not stop the search: the summary
/// arrives without an error, but [total] may be lower than what the book
/// contains, and [skippedChapters] says which chapters were left out.
@immutable
final class SearchSummary {
  /// Creates the summary.
  const SearchSummary({
    required this.total,
    required this.truncated,
    required this.cancelled,
    this.skippedChapters = const [],
  });

  /// Total number of results delivered.
  final int total;

  /// Whether there are more results beyond the cap.
  final bool truncated;

  /// Whether the search was cancelled before scanning the whole book.
  final bool cancelled;

  /// The chapters (spine indices, in ascending order) that could not be read,
  /// among those the search reached before it ended; empty when none of them
  /// failed. A damaged file that can still be opened counts as read, even if
  /// part of its text is missing. The list delivered by Galley is
  /// unmodifiable.
  final List<int> skippedChapters;

  @override
  bool operator ==(Object other) =>
      other is SearchSummary &&
      other.total == total &&
      other.truncated == truncated &&
      other.cancelled == cancelled &&
      deepListEquals(other.skippedChapters, skippedChapters);

  @override
  int get hashCode =>
      Object.hash(total, truncated, cancelled, deepListHash(skippedChapters));

  @override
  String toString() =>
      'SearchSummary(total: $total, truncated: $truncated, '
      'cancelled: $cancelled, skippedChapters: $skippedChapters)';
}

/// Options for reading the book aloud.
@immutable
final class SpeechOptions {
  /// Creates the options.
  const SpeechOptions({
    this.skipNotes = true,
    this.skipRubyAnnotations = true,
    this.readImageAlt = false,
  });

  /// Whether to skip note calls and note bodies.
  final bool skipNotes;

  /// Whether to skip ruby annotations (reading only the base text).
  final bool skipRubyAnnotations;

  /// Whether to read the alternative text of images.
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
