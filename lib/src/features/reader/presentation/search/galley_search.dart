/// A busca no livro (SP7b): os pedidos por capítulo do worker
/// (`ChapterSource.search`) viram resultados em ordem do livro, com
/// andamento, teto e cancelamento. O controller a cria
/// (`GalleyController.search`).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

/// A search through the book, from the first chapter to the last (without
/// wrapping around from the current position).
///
/// Case and accent folding follows Unicode 16 and is controlled by
/// [SearchOptions]. Create one with `GalleyController.search`.
///
/// - [results]: the results in book order, at most `SearchOptions.maxResults`
///   (the **first** ones). It is a single-subscription stream with a buffer, so
///   listening after creating the search loses nothing.
/// - [progress]: one update per chapter scanned.
/// - [done]: the final summary, available when the search ends: it runs to
///   the end of the book, is cancelled ([cancel], or a new search from the
///   same controller) or reaches the cap (`truncated`).
/// - Book closed or controller disposed: [done] fails with
///   [BookClosedException] and [results] closes **without** an error (the
///   common case of leaving the reader screen mid-search).
/// - Fatal worker failure (or reader failure): [done] fails with
///   [WorkerFailedException] (or the reader error) and [results] closes with
///   the same error. Pass an `onError` when listening to [results] to handle
///   it;
///   with no listener the error is kept and does not escape.
/// - Nobody has to listen to [done]: its error does not become an unhandled
///   error.
/// - A chapter that cannot be read (its file is missing or over the
///   `ZipLimits`, or it brought the worker down repeatedly) does not stop the
///   search: it carries on with the next chapters, and
///   [SearchSummary.skippedChapters] lists the ones left out. A request lost
///   in the first **non-fatal** worker crash (`reader.workerRestarted`) of a
///   chapter is repeated, and nothing is lost.
final class GalleySearch {
  GalleySearch._(int chaptersTotal)
    : _progress = ValueNotifier(
        SearchProgress(
          chaptersDone: 0,
          chaptersTotal: chaptersTotal,
          found: 0,
          truncated: false,
        ),
      ) {
    // Ninguém é obrigado a esperar o `done`: o erro dele (livro fechado,
    // worker caído) não vira erro não tratado.
    _done.future.ignore();
  }

  final StreamController<SearchHit> _results = StreamController<SearchHit>();
  final ValueNotifier<SearchProgress> _progress;
  final Completer<SearchSummary> _done = Completer<SearchSummary>();
  StreamSubscription<ChapterSearchResult>? _chapters;
  bool _finished = false;
  int _found = 0;

  /// Os capítulos que não puderam ser lidos até aqui, em ordem de spine;
  /// `null` sem nenhum.
  List<int>? _skipped;

  /// The results in book order (single-subscription, buffered).
  Stream<SearchHit> get results => _results.stream;

  /// The progress: chapters scanned, total in the spine, hits found and
  /// whether the cap was reached.
  ValueListenable<SearchProgress> get progress => _progress;

  /// The final summary (see [GalleySearch] for the failure cases).
  Future<SearchSummary> get done => _done.future;

  /// Cancels the search: pending chapter requests leave the worker queue,
  /// [done] completes with `cancelled: true` and [results] closes without an
  /// error. Does nothing after the search has ended.
  void cancel() {
    if (_finished) return;
    _complete(cancelled: true);
  }

  void _complete({bool truncated = false, bool cancelled = false}) {
    if (_finished) return;
    final skipped = _skipped;
    final summary = SearchSummary(
      total: _found,
      truncated: truncated,
      cancelled: cancelled,
      skippedChapters: skipped == null ? const [] : List.unmodifiable(skipped),
    );
    _finished = true;
    final chapters = _chapters;
    _chapters = null;
    if (chapters != null) unawaited(chapters.cancel());
    _done.complete(summary);
    // Sem ouvinte, o `close` nunca completa: não se espera por ele.
    unawaited(_results.close());
  }

  void _failWith(Object error) {
    if (_finished) return;
    _finished = true;
    final chapters = _chapters;
    _chapters = null;
    if (chapters != null) unawaited(chapters.cancel());
    _done.completeError(error);
    // Livro fechado não é erro para quem só lista os resultados: fecha
    // limpo, e o motivo fica em `done`. Nas outras falhas, com buffer: sem
    // ouvinte, o erro fica guardado (não escapa).
    if (error is! BookClosedException) _results.addError(error);
    unawaited(_results.close());
  }
}

/// Liga uma [GalleySearch] à fonte de capítulos e ao dono dela (interno).
@internal
final class SearchRun {
  SearchRun._(this.search);

  /// A busca entregue ao app.
  final GalleySearch search;

  /// Cancela (busca nova do mesmo controller).
  void cancel() => search.cancel();

  /// O livro fechou ou o leitor falhou: [error] em `done` (e em `results`,
  /// salvo [BookClosedException]).
  void fail(Object error) => search._failWith(error);
}

/// Uma busca já terminada com [error] (sem livro aberto).
@internal
GalleySearch failedSearch(Object error) => GalleySearch._(0).._failWith(error);

/// Começa a busca de [query] com [options] em [source], cujo spine tem
/// [chapterCount] itens; [chapterOf] dá o capítulo do começo de cada resultado
/// e [onHits] recebe os de cada capítulo (o destaque de `highlightAll`).
///
/// Consulta vazia depois de [normalizeQuery] → [GalleySearch.done] com
/// `total: 0`, sem ir ao worker.
@internal
SearchRun startSearch({
  required ChapterSource source,
  required String query,
  required SearchOptions options,
  required int chapterCount,
  required ReaderChapter Function(DocumentPosition position) chapterOf,
  void Function(List<SearchHit> hits)? onHits,
}) {
  final search = GalleySearch._(chapterCount);
  final run = SearchRun._(search);
  final normalized = normalizeQuery(
    query,
    kFoldTable,
    foldCase: !options.matchCase,
    foldDiacritics: !options.matchDiacritics,
  );
  if (normalized.isEmpty || chapterCount == 0) {
    search._complete();
    return run;
  }
  final max = options.maxResults;
  void onChapter(ChapterSearchResult result) {
    if (search._finished) return;
    final hits = <SearchHit>[];
    var truncated = false;
    final spine = result.spine;
    if (result.failed) (search._skipped ??= []).add(spine);
    for (final m in result.matches) {
      if (search._found == max) {
        // O resultado `max + 1`: há mais além do teto.
        truncated = true;
        break;
      }
      search._found++;
      final chapter = chapterOf(m.start);
      final href = chapter.item.item.path;
      hits.add(
        SearchHit(
          start: m.start.withHref(href),
          end: m.end.withHref(href),
          spineIndex: spine,
          chapter: chapter,
          excerpt: m.excerpt,
          matchStart: m.matchStart,
          matchEnd: m.matchEnd,
        ),
      );
    }
    hits.forEach(search._results.add);
    if (hits.isNotEmpty) onHits?.call(hits);
    search._progress.value = SearchProgress(
      chaptersDone: spine + 1,
      chaptersTotal: chapterCount,
      found: search._found,
      truncated: truncated,
    );
    if (truncated) {
      search._complete(truncated: true);
    }
  }

  search._chapters = source
      .search(query, options)
      .listen(
        onChapter,
        onError: (Object e) => search._failWith(
          e is GalleyException ? e : WorkerFailedException('Search failed: $e'),
        ),
        onDone: search._complete,
        cancelOnError: true,
      );
  return run;
}
