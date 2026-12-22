import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/paginator_factory.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';
import '../../../support/worker_faults.dart';
import 'support/fault_worker.dart';
import 'support/manual_supervisor_clock.dart';

const LayoutConfig _config = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

Future<InProcessChapterSource> _open(EpubBook book) =>
    InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
      respawnWaits: kNoRespawnWaits,
    );

/// Pool que monta no isolate atual (determinístico nos testes).
HyphenatorPool _pool() =>
    HyphenatorPool(build: (key) async => HyphenationCatalog.buildForKey(key));

void main() {
  late EpubBook book;
  late InProcessChapterSource inner;
  late ProbeChapterSource source;

  Future<void> open({int chapters = 5, int lines = 10, String css = ''}) async {
    book = await readerBook(
      chapters: chapters,
      linesPerChapter: lines,
      css: css,
    );
    inner = await _open(book);
    source = ProbeChapterSource(inner);
  }

  tearDown(() async {
    await source.dispose();
    await book.close();
  });

  group('chapterProviderOver', () {
    test('pede pela prioridade dada; um capítulo target pré-busca o '
        'seguinte com prefetch, entregue sem novo pedido', () async {
      await open();
      final provider = chapterProviderOver(
        source,
        _pool(),
        chapterCount: 5,
        priorityOf: (s) =>
            s == 2 ? ChapterPriority.target : ChapterPriority.background,
        onFatal: (_) => fail('sem falha fatal'),
      );
      await provider(2);
      expect(source.chapterCalls, [
        (spine: 2, priority: ChapterPriority.target),
        (spine: 3, priority: ChapterPriority.prefetch),
      ]);
      await provider(3);
      await provider(0);
      expect(source.chapterCalls, [
        (spine: 2, priority: ChapterPriority.target),
        (spine: 3, priority: ChapterPriority.prefetch),
        (spine: 0, priority: ChapterPriority.background),
      ]);
    });

    test('o último capítulo não pré-busca além do spine', () async {
      await open();
      final provider = chapterProviderOver(
        source,
        _pool(),
        chapterCount: 5,
        priorityOf: (_) => ChapterPriority.target,
        onFatal: (_) => fail('sem falha fatal'),
      );
      await provider(4);
      await pumpEventQueue();
      expect(source.chapterCalls.map((c) => c.spine), [4]);
    });

    test('guarda no máximo 2 pré-buscas; a mais antiga sai e a época dela '
        'é liberada no worker', () async {
      await open(chapters: 10);
      final provider = chapterProviderOver(
        source,
        _pool(),
        chapterCount: 10,
        priorityOf: (_) => ChapterPriority.target,
        onFatal: (_) => fail('sem falha fatal'),
        release: inner.release,
      );
      await provider(0); // pré-busca 1
      await provider(4); // pré-busca 5
      await provider(7); // pré-busca 8; a do 1 sai
      await pumpEventQueue();
      final before = inner.liveEpochs;
      expect(before, 5, reason: '0, 4, 7 entregues e 5, 8 guardados');
      await provider(1);
      expect(
        source.chapterCalls.where((c) => c.spine == 1),
        hasLength(2),
        reason: 'a pré-busca descartada não serve mais',
      );
      // A do 1 pediu o 2 (target): a do 5 saiu; a do 8 continua.
      await provider(8);
      expect(source.chapterCalls.where((c) => c.spine == 8), hasLength(1));
    });

    test('onInput recebe cada capítulo entregue', () async {
      await open();
      final seen = <(int, int)>[];
      final provider = chapterProviderOver(
        source,
        _pool(),
        chapterCount: 5,
        priorityOf: (_) => ChapterPriority.background,
        onFatal: (_) => fail('sem falha fatal'),
        onInput: (spine, input) => seen.add((spine, input.styleEpoch)),
      );
      final a = await provider(1);
      final b = await provider(3);
      expect(seen, [(1, a.styleEpoch), (3, b.styleEpoch)]);
      expect(a.colors, isNotNull);
    });

    test('worker que esgota o orçamento: a falha fatal vai ao onFatal uma '
        'vez e é relançada', () async {
      await open();
      final fatal = <WorkerFailedException>[];
      final provider = chapterProviderOver(
        source,
        _pool(),
        chapterCount: 5,
        priorityOf: (_) => ChapterPriority.background,
        onFatal: fatal.add,
      );
      // Queda durante o pedido: repetido no worker recriado.
      inner.crashForTest(duringRequest: true);
      await provider(0);
      expect(fatal, isEmpty);
      await provider(1);
      await spendBlamelessBudget(inner, pumpEventQueue);
      expect(fatal, isEmpty);
      crashBlamelessNext(inner);
      await expectLater(
        provider(3),
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', true),
        ),
      );
      await expectLater(provider(2), throwsA(isA<WorkerFailedException>()));
      expect(fatal, hasLength(1));
      expect(fatal.single.fatal, isTrue);
    });

    test('prefetch do capítulo envenenado não vai ao worker; o provedor '
        'falha sem ser fatal', () async {
      book = await readerBook(chapters: 5, linesPerChapter: 10);
      final plan = FaultPlan();
      final fault = await FaultChapterSource.open(
        book,
        plan,
        ManualSupervisorClock(),
      );
      source = ProbeChapterSource(fault);
      // Envenena o 3: duas quedas atribuídas.
      plan.crashOn(3, times: 2);
      await expectLater(
        fault.chapter(3),
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
        ),
      );
      await pumpEventQueue();
      final sent = <WorkerRequest>[];
      fault.onSendForTest = sent.add;
      final fatal = <WorkerFailedException>[];
      final provider = chapterProviderOver(
        source,
        _pool(),
        chapterCount: 5,
        priorityOf: (_) => ChapterPriority.target,
        onFatal: fatal.add,
      );
      await provider(2); // pré-busca o 3
      await pumpEventQueue();
      expect(source.chapterCalls, [
        (spine: 2, priority: ChapterPriority.target),
        (spine: 3, priority: ChapterPriority.prefetch),
      ]);
      await expectLater(
        provider(3),
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
        ),
      );
      expect(fatal, isEmpty);
      expect(sent.where((r) => requestSpine(r) == 3), isEmpty);
      // Controle positivo: a pré-busca de um capítulo são vai ao worker.
      await provider(0); // pré-busca o 1
      await pumpEventQueue();
      expect(
        [
          for (final r in sent)
            if (r is ChapterRequest) r.spine,
        ],
        [2, 0, 1],
      );
    });

    test(
      'languages com queda não fatal: entrega o capítulo; fatal sobe',
      () async {
        await open();
        final fatal = <WorkerFailedException>[];
        final provider = chapterProviderOver(
          source,
          _pool(),
          chapterCount: 5,
          priorityOf: (_) => ChapterPriority.background,
          onFatal: fatal.add,
        );
        source.languagesError = WorkerFailedException('x', fatal: false);
        final input = await provider(0);
        expect(input.styleEpoch, greaterThan(0));
        expect(fatal, isEmpty);
        source.languagesError = WorkerFailedException('y');
        await expectLater(provider(1), throwsA(isA<WorkerFailedException>()));
        expect(fatal, hasLength(1));
        source.languagesError = null;
      },
    );

    test('prepara a hifenização antes de entregar: livro lang="de" com '
        'hyphens:auto não monta trie no quadro (syncBuilds == 0)', () async {
      HyphenationCatalog.resetForTest();
      addTearDown(HyphenationCatalog.resetForTest);
      book = await readerBook(
        chapters: 2,
        css: 'p { hyphens: auto }',
        extra: {
          for (var i = 0; i < 2; i++)
            readerChapterPath(i): readerChapter(
              '<p lang="de">Donaudampfschifffahrtsgesellschaftskapitän '
              '${wordsForLines(20)}</p>',
            ),
        },
      );
      inner = await _open(book);
      source = ProbeChapterSource(inner);
      final pool = _pool();
      final paginator = buildPaginator(
        book: book,
        source: source,
        pool: pool,
        config: _config,
        measurer: FakeTextMeasurer(),
        priorityOf: (_) => ChapterPriority.target,
      );
      while (!paginator.complete) {
        await paginator.step(target: const DocumentPosition(0, 0, 0));
      }
      expect(pool.syncBuilds, 0);
      expect(HyphenationCatalog.peek('de-1996'), isNotNull);
    });

    test('languages com queda não fatal: os idiomas saem do próprio '
        'capítulo, a trie é montada fora do raiz antes do layout e o '
        'capítulo sai hifenizado', () async {
      HyphenationCatalog.resetForTest();
      addTearDown(HyphenationCatalog.resetForTest);
      book = await readerBook(
        chapters: 2,
        css: 'p { hyphens: auto }',
        extra: {
          for (var i = 0; i < 2; i++)
            readerChapterPath(i): readerChapter(
              '<p lang="de">Donaudampfschifffahrtsgesellschaftskapitän '
              '${wordsForLines(20)}</p>',
            ),
        },
      );
      inner = await _open(book);
      source = ProbeChapterSource(inner)
        ..languagesError = WorkerFailedException('x', fatal: false);
      // Monta num isolate: [LiangHyphenator.buildSteps] conta só o raiz.
      final pool = HyphenatorPool();
      final sink = CollectingDiagnosticSink();
      final before = LiangHyphenator.buildSteps;
      final paginator = buildPaginator(
        book: book,
        source: source,
        pool: pool,
        config: _config,
        measurer: FakeTextMeasurer(),
        priorityOf: (_) => ChapterPriority.target,
        sink: sink,
      );
      while (!paginator.complete) {
        await paginator.step(target: const DocumentPosition(0, 0, 0));
      }
      expect(LiangHyphenator.buildSteps, before, reason: 'nada no raiz');
      expect(pool.syncBuilds, 0, reason: 'todo lookup achou a trie pronta');
      expect(HyphenationCatalog.peek('de-1996'), isNotNull);
      expect(
        sink.diagnostics.map((d) => d.code),
        isNot(contains(DiagnosticCodes.layoutHyphenationUnavailable)),
      );
      source.languagesError = null;
    });

    test('idioma sem padrões: layout.hyphenationUnavailable uma vez, sem '
        'pedir montagem', () async {
      HyphenationCatalog.resetForTest();
      addTearDown(HyphenationCatalog.resetForTest);
      book = await readerBook(
        chapters: 2,
        css: 'p { hyphens: auto }',
        extra: {
          for (var i = 0; i < 2; i++)
            readerChapterPath(i): readerChapter(
              '<p lang="it">Precipitevolissimevolmente ${wordsForLines(20)}'
              '</p><p lang="de">Donaudampfschifffahrtsgesellschaftskapitän '
              '${wordsForLines(5)}</p>',
            ),
        },
      );
      inner = await _open(book);
      source = ProbeChapterSource(inner);
      final builds = <String>[];
      final pool = HyphenatorPool(
        build: (key) async {
          builds.add(key);
          return HyphenationCatalog.buildForKey(key);
        },
      );
      final sink = CollectingDiagnosticSink();
      final paginator = buildPaginator(
        book: book,
        source: source,
        pool: pool,
        config: _config,
        measurer: FakeTextMeasurer(),
        priorityOf: (_) => ChapterPriority.target,
        sink: sink,
      );
      while (!paginator.complete) {
        await paginator.step(target: const DocumentPosition(0, 0, 0));
      }
      final unavailable = sink.diagnostics
          .where((d) => d.code == DiagnosticCodes.layoutHyphenationUnavailable)
          .toList();
      expect(unavailable, hasLength(1));
      expect(unavailable.single.message, contains('"it"'));
      // Controle: o alemão do capítulo e o português do livro foram
      // montados, uma vez cada.
      expect(builds, unorderedEquals(['de-1996', 'pt']));
      expect(pool.syncBuilds, 0);
    });

    test('falha ao montar a trie: o capítulo sai sem hifenização, com '
        'diagnóstico, e o quadro não monta a trie', () async {
      HyphenationCatalog.resetForTest();
      addTearDown(HyphenationCatalog.resetForTest);
      book = await readerBook(
        chapters: 1,
        css: 'p { hyphens: auto }',
        extra: {
          readerChapterPath(0): readerChapter(
            '<p lang="de">Donaudampfschifffahrtsgesellschaftskapitän '
            '${wordsForLines(20)}</p>',
          ),
        },
      );
      inner = await _open(book);
      source = ProbeChapterSource(inner);
      final pool = HyphenatorPool(
        build: (key) async => throw StateError('sem memória'),
      );
      final sink = CollectingDiagnosticSink();
      final provider = chapterProviderOver(
        source,
        pool,
        chapterCount: 1,
        priorityOf: (_) => ChapterPriority.target,
        onFatal: (_) => fail('sem falha fatal'),
        sink: sink,
      );
      final input = await provider(0);
      expect(input.styleEpoch, greaterThan(0));
      expect(sink.diagnostics.map((d) => d.code), [
        DiagnosticCodes.readerHyphenationUnavailable,
      ]);
      expect(pool.lookup('de'), isNull);
      expect(pool.syncBuilds, 0);
    });

    test('controle: sem o ensure do provedor, o mesmo livro chega ao '
        'lookup sem a trie pronta', () async {
      HyphenationCatalog.resetForTest();
      addTearDown(HyphenationCatalog.resetForTest);
      book = await readerBook(
        chapters: 1,
        css: 'p { hyphens: auto }',
        extra: {
          readerChapterPath(0): readerChapter(
            '<p lang="de">Donaudampfschifffahrtsgesellschaftskapitän '
            '${wordsForLines(20)}</p>',
          ),
        },
      );
      inner = await _open(book);
      source = ProbeChapterSource(inner);
      final pool = _pool();
      final paginator = BookPaginator(
        chapterCount: 1,
        provider: source.chapter,
        measurer: FakeTextMeasurer(),
        config: _config,
        resources: source.resource,
        imageSizes: (paths, _) => source.imageSizes(paths.toList()),
        hyphenators: pool.lookup,
      );
      while (!paginator.complete) {
        await paginator.step(target: const DocumentPosition(0, 0, 0));
      }
      expect(pool.syncBuilds, greaterThan(0));
    });
  });

  group('hyphenationLanguagesOf', () {
    Future<Set<String>> of(int spine) async => hyphenationLanguagesOf(
      source,
      spine,
      await source.chapter(spine, priority: ChapterPriority.target),
      bookLanguage: 'pt-BR',
    );

    test('com o worker: os idiomas dele; sem a resposta (queda não fatal ou '
        'outra GalleyException): os do próprio capítulo; fatal sobe', () async {
      book = await readerBook(
        chapters: 1,
        extra: {
          readerChapterPath(0): readerChapter(
            '<p lang="de">Silbentrennung</p><p xml:lang="fr">césure</p>',
          ),
        },
      );
      inner = await _open(book);
      source = ProbeChapterSource(inner);
      final fromWorker = await of(0);
      expect(fromWorker, containsAll(['de', 'fr', 'pt-BR']));
      source.languagesError = WorkerFailedException('x', fatal: false);
      expect(await of(0), fromWorker);
      source.languagesError = const ResourceNotFoundException('c.xhtml');
      expect(await of(0), fromWorker);
      source.languagesError = WorkerFailedException('y');
      await expectLater(of(0), throwsA(isA<WorkerFailedException>()));
      source.languagesError = null;
    });
  });

  group('buildPaginator', () {
    test('monta sobre o worker: capítulos, resumos, idioma e direção do '
        'livro', () async {
      await open(lines: 50);
      BookPaginator.debugSummaryBuilds = 0;
      BookPaginator.debugBoxTreeBuilds = 0;
      final paginator = buildPaginator(
        book: book,
        source: source,
        pool: _pool(),
        config: _config,
        measurer: FakeTextMeasurer(),
        priorityOf: (_) => ChapterPriority.background,
      );
      expect(paginator.chapterCount, 5);
      expect(paginator.bookLanguage, 'pt-BR');
      expect(paginator.direction, book.spine.direction);
      while (!paginator.complete) {
        await paginator.step(target: const DocumentPosition(0, 0, 0));
      }
      expect(paginator.index.length, greaterThanOrEqualTo(5));
      expect(BookPaginator.debugSummaryBuilds, 0);
      expect(BookPaginator.debugBoxTreeBuilds, 0);
    });
  });
}
