/// Montagem do paginador sobre o worker (spec §8.6, §8.14.1): o
/// `ChapterProvider` vira uma fila de pedidos à `ChapterSource`, com
/// prioridade para o capítulo da página-alvo e pré-busca do seguinte.
library;

import 'dart:async';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/document_languages.dart';

/// Pré-buscas guardadas por provedor (§8.14.1 "pré-busca do seguinte").
const int kMaxPrefetchedChapters = 2;

/// Idiomas de [spine] a preparar no `HyphenatorPool` antes do layout de
/// [input]: os do worker (`source.languages`) ou, se esse pedido se perdeu
/// (queda não fatal, outra `GalleyException`), os declarados no próprio
/// [input] e [bookLanguage] — o pool não monta no quadro, e um idioma sem
/// preparo sairia sem hifenizar. A queda fatal sobe.
Future<Set<String>> hyphenationLanguagesOf(
  ChapterSource source,
  int spine,
  ChapterInput input, {
  String? bookLanguage,
}) async {
  try {
    return await source.languages(spine);
  } on WorkerFailedException catch (e) {
    // Só o fatal sobe; a queda não fatal perdeu só este pedido.
    if (e.fatal) rethrow;
  } on GalleyException {
    // Sem a resposta do worker: lê do capítulo que já chegou.
  }
  return documentLanguages(input.document, bookLanguage: bookLanguage);
}

/// `ChapterProvider` sobre [source]: pede `source.chapter(i, priority:
/// priorityOf(i))`, prepara os hifenizadores dos idiomas do capítulo
/// (`pool.ensure(await source.languages(i))`, fora do quadro; ver
/// [hyphenationLanguagesOf], com [bookLanguage]) e só então entrega.
/// Quando chega um capítulo pedido como `target`, já pede o
/// seguinte (até [chapterCount], se dado) como `prefetch`; guarda até
/// [kMaxPrefetchedChapters] pré-buscas — a mais antiga sai, e a época de
/// estilo dela vai a [release] (ninguém pôs página com ela; em produção,
/// `SupervisedChapterSource.release`). Uma pré-busca que falhou é pedida de
/// novo uma vez, quando o capítulo é pedido de verdade (menos com o livro
/// fechado ou na falha fatal).
///
/// [onInput] recebe cada capítulo entregue (o controller guarda paleta e
/// representantes por `(spine, styleEpoch)`; o paginador não sabe de cor).
///
/// `WorkerFailedException(fatal: true)` vai ao [onFatal] (uma vez; o
/// controller vira `ReaderFailed`) e é relançada, como as outras
/// `GalleyException` (o paginador deixa o capítulo com a página do aviso).
///
/// As pré-buscas são do estilo de quando foram pedidas: depois de um
/// `restyle` de **métricas**, monte um provedor novo (o antigo e as
/// pré-buscas dele são largados; o worker já descartou as épocas). Depois
/// de um `restyle` só de cor, o mesmo provedor serve ao `recolor`.
ChapterProvider chapterProviderOver(
  ChapterSource source,
  HyphenatorPool pool, {
  required ChapterPriority Function(int spine) priorityOf,
  required void Function(WorkerFailedException error) onFatal,
  void Function(int spine, ChapterInput input)? onInput,
  void Function(int styleEpoch)? release,
  int? chapterCount,
  String? bookLanguage,
  DiagnosticSink? sink,
}) {
  // Pré-buscas, em ordem de pedido (o mapa mantém a inserção).
  final prefetched = <int, Future<ChapterInput>>{};
  var failed = false;

  void forget(Future<ChapterInput> f) {
    // A época de uma pré-busca descartada não pôs página nenhuma.
    if (release == null) return;
    f.then<void>((input) => release(input.styleEpoch), onError: (Object _) {});
  }

  void prefetch(int spine) {
    if (spine < 0) return;
    if (chapterCount != null && spine >= chapterCount) return;
    if (prefetched.containsKey(spine)) return;
    final f = source.chapter(spine, priority: ChapterPriority.prefetch);
    // O erro aparece para quem a consumir; sem consumidor, não é "não
    // tratado".
    f.ignore();
    prefetched[spine] = f;
    while (prefetched.length > kMaxPrefetchedChapters) {
      final oldest = prefetched.keys.first;
      forget(prefetched.remove(oldest)!);
    }
  }

  return (spine) async {
    try {
      final priority = priorityOf(spine);
      final ready = prefetched.remove(spine);
      ChapterInput input;
      try {
        input = await (ready ?? source.chapter(spine, priority: priority));
      } on GalleyException catch (e) {
        // A falha da pré-busca é de antes: agora o capítulo pode abrir. Uma
        // vez só; o envenenado falha na supervisão, sem ir ao worker.
        if (ready == null ||
            e is BookClosedException ||
            (e is WorkerFailedException && e.fatal)) {
          rethrow;
        }
        input = await source.chapter(spine, priority: priority);
      }
      if (priority == ChapterPriority.target) prefetch(spine + 1);
      final languages = await hyphenationLanguagesOf(
        source,
        spine,
        input,
        bookLanguage: bookLanguage,
      );
      try {
        await pool.ensure(languages);
      } on Object catch (e) {
        // Falha de hifenização não apaga o capítulo: ele sai sem hifenizar
        // nos idiomas que falharam (o pool não monta no quadro).
        sink?.report(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: DiagnosticCodes.readerHyphenationUnavailable,
            message:
                'Hifenização indisponível no capítulo $spine '
                '(${languages.join(', ')}): $e',
          ),
        );
      }
      onInput?.call(spine, input);
      return input;
    } on WorkerFailedException catch (e) {
      if (e.fatal && !failed) {
        failed = true;
        onFatal(e);
      }
      rethrow;
    }
  };
}

/// O paginador de [book] sobre [source]: capítulos pelo
/// [chapterProviderOver] (com [priorityOf], [onFatal] e [onInput]),
/// resumos (`source.summary`), recursos e tamanhos das imagens pelo
/// worker, hifenizadores de [pool] (um por processo —
/// `HyphenatorPool.process`), idioma (`dc:language`) e direção do livro, e
/// as fontes do livro registradas uma vez por processo
/// (`FontLoadCache.process`, pelo digest calculado no worker) com
/// [fontLoader] (o `FlutterFontLoader`; só os testes trocam, com o
/// [fontCache] deles).
///
/// Amarração com o agendador: ver `LayoutScheduler`.
BookPaginator buildPaginator({
  required EpubBook book,
  required ChapterSource source,
  required HyphenatorPool pool,
  required LayoutConfig config,
  required TextMeasurer measurer,
  required ChapterPriority Function(int spine) priorityOf,
  void Function(WorkerFailedException error)? onFatal,
  void Function(int spine, ChapterInput input)? onInput,
  DiagnosticSink? sink,
  LayoutClock? clock,
  FontLoader fontLoader = const FlutterFontLoader(),
  FontLoadCache? fontCache,
}) {
  final count = book.spine.items.length;
  return BookPaginator(
    chapterCount: count,
    provider: chapterProviderOver(
      source,
      pool,
      priorityOf: priorityOf,
      onFatal: onFatal ?? (_) {},
      onInput: onInput,
      release: source is SupervisedChapterSource ? source.release : null,
      chapterCount: count,
      bookLanguage: book.metadata.language,
      sink: sink,
    ),
    measurer: measurer,
    config: config,
    resources: source.resource,
    imageSizes: (paths, _) => source.imageSizes(paths.toList()),
    summaries: source.summary,
    hyphenators: pool.lookup,
    bookLanguage: book.metadata.language,
    direction: book.spine.direction,
    sink: sink,
    clock: clock,
    fonts: FontRegistry(
      fontLoader,
      source.resource,
      sink: sink,
      cache: fontCache ?? FontLoadCache.process,
      digest: source.digest,
    ),
  );
}
