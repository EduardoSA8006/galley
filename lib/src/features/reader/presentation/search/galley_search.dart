/// A busca no livro (SP7b): os pedidos por capítulo do worker
/// (`ChapterSource.search`) viram resultados em ordem do livro, com
/// andamento, teto e cancelamento. O controller a cria
/// (`GalleyController.search`).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

/// Uma busca no livro, do primeiro capítulo ao último (sem dar a volta a
/// partir da posição atual).
///
/// - [results]: os resultados em ordem do livro, no máximo
///   `SearchOptions.maxResults` (os **primeiros**). Assinatura única, com
///   buffer: quem assina depois de criar a busca não perde resultado.
/// - [progress]: um andamento por capítulo varrido.
/// - [done]: o resumo, quando a busca acaba, é cancelada ([cancel], uma
///   busca nova do mesmo controller) ou atinge o teto (`truncated`).
/// - Livro fechado ou controller descartado: [done] falha com
///   [BookClosedException]; falha fatal do worker: com a
///   [WorkerFailedException]. Nos dois casos, [results] fecha com o mesmo
///   erro. Ninguém precisa ouvir [done] nem [results]: o erro não escapa
///   como erro não tratado.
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

  /// Os resultados, em ordem do livro (assinatura única, com buffer).
  Stream<SearchHit> get results => _results.stream;

  /// O andamento: capítulos varridos, total do spine, achados e teto.
  ValueListenable<SearchProgress> get progress => _progress;

  /// O resumo final (ver [GalleySearch]).
  Future<SearchSummary> get done => _done.future;

  /// Cancela a busca: os pedidos ainda na fila do worker saem dela, [done]
  /// completa com `cancelled: true` e [results] fecha sem erro. Depois do
  /// fim, nada.
  void cancel() {
    if (_finished) return;
    _complete(SearchSummary(total: _found, truncated: false, cancelled: true));
  }

  void _complete(SearchSummary summary) {
    if (_finished) return;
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
    // Com buffer: sem ouvinte, o erro fica guardado (não escapa).
    _results.addError(error);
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

  /// O livro fechou ou o leitor falhou: [error] em `done` e `results`.
  void fail(Object error) => search._failWith(error);
}

/// Uma busca já terminada com [error] (sem livro aberto).
@internal
GalleySearch failedSearch(Object error) => GalleySearch._(0).._failWith(error);

/// Começa a busca de [query] com [options] em [source], cujo spine tem
/// [chapterCount] itens; [chapterOf] dá o capítulo de cada resultado e
/// [onHits] recebe os de cada capítulo (o destaque de `highlightAll`).
///
/// Consulta vazia depois de [normalizeQuery] → [GalleySearch.done] com
/// `total: 0`, sem ir ao worker.
@internal
SearchRun startSearch({
  required ChapterSource source,
  required String query,
  required SearchOptions options,
  required int chapterCount,
  required ReaderChapter Function(int spine) chapterOf,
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
    search._complete(
      const SearchSummary(total: 0, truncated: false, cancelled: false),
    );
    return run;
  }
  final max = options.maxResults;
  void onChapter(ChapterSearchResult result) {
    if (search._finished) return;
    final hits = <SearchHit>[];
    var truncated = false;
    final spine = result.spine;
    for (final m in result.matches) {
      if (search._found == max) {
        // O resultado `max + 1`: há mais além do teto.
        truncated = true;
        break;
      }
      search._found++;
      hits.add(
        SearchHit(
          start: m.start,
          end: m.end,
          spineIndex: spine,
          chapter: chapterOf(spine),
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
      search._complete(
        SearchSummary(total: search._found, truncated: true, cancelled: false),
      );
    }
  }

  search._chapters = source
      .search(query, options)
      .listen(
        onChapter,
        onError: (Object e) => search._failWith(
          e is GalleyException ? e : WorkerFailedException('Busca: $e'),
        ),
        onDone: () => search._complete(
          SearchSummary(
            total: search._found,
            truncated: false,
            cancelled: false,
          ),
        ),
        cancelOnError: true,
      );
  return run;
}
