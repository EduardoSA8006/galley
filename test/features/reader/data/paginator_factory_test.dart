import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/paginator_factory.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/memory_probe.dart' show pngHeader;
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

/// Falha as próximas [failures] leituras que tocam o arquivo [name] do zip
/// (erro do disco, passageiro); as outras passam.
final class _FlakySource implements ByteSource {
  _FlakySource(Uint8List bytes, String name)
    : _inner = MemoryByteSource(bytes),
      _start = _indexOf(bytes, utf8.encode(name)) - 30,
      _end = _indexOf(bytes, utf8.encode(name));

  final MemoryByteSource _inner;

  /// O cabeçalho local do arquivo (30 bytes antes do nome).
  final int _start;
  final int _end;
  int failures = 0;
  int failed = 0;

  static int _indexOf(Uint8List bytes, List<int> name) {
    for (var i = 0; i + name.length <= bytes.length; i++) {
      var k = 0;
      while (k < name.length && bytes[i + k] == name[k]) {
        k++;
      }
      if (k == name.length) return i;
    }
    throw StateError('arquivo ausente no zip');
  }

  @override
  int get length => _inner.length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    if (failures > 0 && offset < _end && offset + length > _start) {
      failures--;
      failed++;
      throw const FileSystemException('disco ocupado');
    }
    return _inner.read(offset, length);
  }

  @override
  Future<void> close() => _inner.close();
}

/// Sonda cujos pedidos de um capítulo falham com os erros de [chapterErrors]
/// (spine → erro de cada pedido, em ordem; acabada a lista, passa).
final class _ScriptedSource extends ProbeChapterSource {
  _ScriptedSource(super.inner);

  final Map<int, List<Object>> chapterErrors = {};

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    final errors = chapterErrors[spine];
    if (errors == null || errors.isEmpty) {
      return super.chapter(spine, priority: priority);
    }
    chapterCalls.add((spine: spine, priority: priority));
    throw errors.removeAt(0);
  }

  /// As prioridades dos pedidos do capítulo [spine], em ordem.
  List<ChapterPriority> prioritiesOf(int spine) => [
    for (final c in chapterCalls)
      if (c.spine == spine) c.priority,
  ];
}

/// Aceita toda fonte.
final class _AnyFontLoader implements FontLoader {
  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async => true;
}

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

    test('capítulo envenenado durante a pré-busca: o pedido de verdade falha '
        'sem ir de novo ao worker', () async {
      book = await readerBook(chapters: 5, linesPerChapter: 10);
      final plan = FaultPlan();
      final fault = await FaultChapterSource.open(
        book,
        plan,
        ManualSupervisorClock(),
      );
      source = ProbeChapterSource(fault);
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
      plan.crashOn(3, times: 2);
      await provider(2); // pré-busca o 3, que derruba o worker duas vezes
      await pumpEventQueue();
      expect(fault.isUnavailable(3), isTrue, reason: 'controle');
      final before = sent.where((r) => requestSpine(r) == 3).length;
      expect(before, 2, reason: 'controle: as duas quedas');
      await expectLater(
        provider(3),
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
        ),
      );
      expect(sent.where((r) => requestSpine(r) == 3), hasLength(before));
      expect(plan.spawns, 3, reason: 'nenhuma queda a mais');
      expect(fatal, isEmpty);
    });

    group('pré-busca que falhou', () {
      late _ScriptedSource scripted;
      late List<WorkerFailedException> fatal;
      late ChapterProvider provider;

      Future<void> prefetchFailing(List<Object> errors) async {
        await open();
        source = scripted = _ScriptedSource(inner);
        scripted.chapterErrors[1] = errors;
        fatal = [];
        provider = chapterProviderOver(
          source,
          _pool(),
          chapterCount: 5,
          priorityOf: (s) =>
              s == 0 ? ChapterPriority.target : ChapterPriority.background,
          onFatal: fatal.add,
        );
        await provider(0);
        await pumpEventQueue();
        expect(scripted.prioritiesOf(1), [ChapterPriority.prefetch]);
      }

      test('falha passageira: um pedido novo, com a prioridade de quem '
          'pede', () async {
        await prefetchFailing([const CorruptArchiveException('disco')]);
        expect((await provider(1)).styleEpoch, greaterThan(0));
        expect(scripted.prioritiesOf(1), [
          ChapterPriority.prefetch,
          ChapterPriority.background,
        ]);
        expect(fatal, isEmpty);
      });

      test('arquivo inacessível por um momento (#35): também é pedido de '
          'novo', () async {
        await prefetchFailing([
          const BookFileUnavailableException('/livro.epub', 'disco ocupado'),
        ]);
        expect((await provider(1)).styleEpoch, greaterThan(0));
        expect(scripted.prioritiesOf(1), hasLength(2));
        expect(fatal, isEmpty);
      });

      test('falha que persiste: dois pedidos ao todo, e o erro sobe', () async {
        await prefetchFailing([
          for (var i = 0; i < 10; i++) const CorruptArchiveException('disco'),
        ]);
        await expectLater(provider(1), throwsA(isA<CorruptArchiveException>()));
        expect(scripted.prioritiesOf(1), hasLength(2));
        expect(fatal, isEmpty);
      });

      test('livro fechado: não é repetida', () async {
        await prefetchFailing([const BookClosedException()]);
        await expectLater(provider(1), throwsA(isA<BookClosedException>()));
        expect(scripted.prioritiesOf(1), hasLength(1));
      });

      test('falha fatal: não é repetida, e vai uma vez ao onFatal', () async {
        await prefetchFailing([WorkerFailedException('x')]);
        await expectLater(provider(1), throwsA(isA<WorkerFailedException>()));
        expect(scripted.prioritiesOf(1), hasLength(1));
        expect(fatal, hasLength(1));
      });

      test('a repetição que cai na falha fatal vai ao onFatal', () async {
        await prefetchFailing([
          const CorruptArchiveException('disco'),
          WorkerFailedException('x'),
        ]);
        await expectLater(provider(1), throwsA(isA<WorkerFailedException>()));
        expect(fatal, hasLength(1));
      });

      test('pedido direto que falha não é repetido', () async {
        await prefetchFailing([]);
        scripted.chapterErrors[3] = [const CorruptArchiveException('disco')];
        await expectLater(provider(3), throwsA(isA<CorruptArchiveException>()));
        expect(scripted.prioritiesOf(3), hasLength(1));
      });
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

    test('pré-busca com falha que persiste: dois pedidos, uma página de '
        'aviso e um diagnóstico', () async {
      await open(chapters: 3);
      final scripted = source = _ScriptedSource(inner);
      scripted.chapterErrors[1] = [
        for (var i = 0; i < 10; i++) const CorruptArchiveException('disco'),
      ];
      final sink = CollectingDiagnosticSink();
      final paginator = buildPaginator(
        book: book,
        source: source,
        pool: _pool(),
        config: _config,
        measurer: FakeTextMeasurer(),
        priorityOf: (s) =>
            s == 0 ? ChapterPriority.target : ChapterPriority.background,
        sink: sink,
      );
      while (!paginator.complete) {
        await paginator.step(target: const DocumentPosition(0, 0, 0));
      }
      expect(paginator.index.pageCountOf(1), 1);
      final n = paginator.index.firstPageOfChapter(1);
      expect((await paginator.page(n)).unavailableSpine, 1);
      expect(scripted.prioritiesOf(1), hasLength(2));
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutChapterUnavailable,
        ),
        hasLength(1),
      );
    });

    // A pré-busca lê o capítulo numa falha passageira do disco; quando o
    // paginador o pede de verdade, a leitura já passaria.
    test('pré-busca que falhou por causa passageira é pedida de novo: sem '
        'página de aviso', () async {
      final base = await readerBook(chapters: 3, linesPerChapter: 10);
      final flaky = _FlakySource(await base.readAllBytes(), 'OEBPS/ch1.xhtml');
      await base.close();
      book = await EpubBook.fromSource(flaky);
      inner = await _open(book);
      source = ProbeChapterSource(inner);
      flaky.failures = 1;
      final sink = CollectingDiagnosticSink();
      final paginator = buildPaginator(
        book: book,
        source: source,
        pool: _pool(),
        config: _config,
        measurer: FakeTextMeasurer(),
        // Só o 0 é alvo: o 1 vem da pré-busca dele.
        priorityOf: (s) =>
            s == 0 ? ChapterPriority.target : ChapterPriority.background,
        sink: sink,
      );
      const target = DocumentPosition(0, 0, 0);
      while (!paginator.complete) {
        await paginator.step(target: target);
      }
      expect(flaky.failed, 1, reason: 'controle: a pré-busca falhou');
      expect(source.chapterCalls.first.spine, 0);
      expect(source.chapterCalls[1], (
        spine: 1,
        priority: ChapterPriority.prefetch,
      ));
      // Controle: o capítulo abre agora.
      expect((await inner.chapter(1)).styleEpoch, greaterThan(0));
      final n = paginator.index.firstPageOfChapter(1);
      expect((await paginator.page(n)).unavailable, isFalse);
      expect(
        sink.diagnostics.map((d) => d.code),
        isNot(contains(DiagnosticCodes.layoutChapterUnavailable)),
      );
    });
  });

  // O documento do capítulo abre, mas o pedido das fontes ou dos tamanhos
  // das imagens se perde numa queda do worker: o texto não pode sumir.
  group('pedido de recursos que falha: o capítulo segue com o texto', () {
    for (final (name, css, image) in [
      ('imagens', '', '<img src="a.png" alt="Mapa"/>'),
      (
        'fontes',
        '@font-face{font-family:F;src:url(f.ttf)} p{font-family:F}',
        '',
      ),
    ]) {
      test(name, () async {
        book = await readerBook(
          chapters: 2,
          css: css,
          body: (i) => i == 0
              ? '<p>${wordsForLines(10)}</p>$image'
              : '<h1>${wordsForLines(1)}</h1>',
          extra: {
            'OEBPS/a.png': pngHeader(100, 80),
            'OEBPS/f.ttf': [0, 1, 0, 0, ...List.filled(60, 0)],
          },
        );
        final plan = FaultPlan();
        final clock = ManualSupervisorClock();
        final fault = await FaultChapterSource.open(book, plan, clock);
        source = ProbeChapterSource(fault);
        final fatal = <WorkerFailedException>[];
        // O primeiro pedido sem capítulo: os tamanhos, ou o digest da fonte.
        plan.hangWithoutChapter(times: 1);
        final paginator = buildPaginator(
          book: book,
          source: source,
          pool: _pool(),
          config: _config,
          measurer: FakeTextMeasurer(),
          priorityOf: (_) => ChapterPriority.background,
          onFatal: fatal.add,
          fontLoader: _AnyFontLoader(),
          fontCache: FontLoadCache(),
        );
        var done = false;
        unawaited(() async {
          while (!paginator.complete) {
            await paginator.step(target: const DocumentPosition(0, 0, 0));
          }
          done = true;
        }());
        for (var i = 0; i < 20 && !done; i++) {
          await clock.advanceAsync(const Duration(seconds: 15));
        }
        expect(done, isTrue, reason: 'a paginação terminou');
        expect(plan.spawns, 2, reason: 'controle: o worker caiu uma vez');
        expect(fatal, isEmpty);
        // Controle: o capítulo sem o pedido perdido está lá.
        expect(paginator.index.pageCountOf(1), 1);

        expect(paginator.index.pageCountOf(0), greaterThan(0));
        final page = await paginator.page(0);
        expect(page.unavailable, isFalse);
        expect(page.items.whereType<TextLinesItem>(), isNotEmpty);
      });
    }

    /// O leitor de [chapters] capítulos com a imagem no 0 e a fonte em
    /// todos, sobre o worker com as falhas de [plan]; com [distinct], cada
    /// capítulo tem a sua imagem e a sua fonte.
    Future<BookPaginator> faulty(
      FaultPlan plan,
      ManualSupervisorClock clock,
      CollectingDiagnosticSink sink, {
      required int chapters,
      required List<WorkerFailedException> fatal,
      bool distinct = false,
    }) async {
      final names = distinct ? [for (var i = 0; i < chapters; i++) '$i'] : [''];
      book = await readerBook(
        chapters: chapters,
        css: [
          for (final n in names)
            '@font-face{font-family:F$n;src:url(f$n.ttf)} '
                '.c$n{font-family:F$n}',
        ].join(' '),
        body: (i) {
          final n = names[i % names.length];
          return '<p class="c$n">${wordsForLines(10)}</p>'
              '<img src="a$n.png" alt="Mapa"/>';
        },
        extra: {
          for (final n in names) ...{
            'OEBPS/a$n.png': pngHeader(100, 80),
            'OEBPS/f$n.ttf': [0, 1, 0, 0, ...List.filled(60, 0)],
          },
        },
      );
      source = ProbeChapterSource(
        await FaultChapterSource.open(book, plan, clock),
      );
      return buildPaginator(
        book: book,
        source: source,
        pool: _pool(),
        config: _config,
        measurer: FakeTextMeasurer(),
        priorityOf: (_) => ChapterPriority.background,
        onFatal: fatal.add,
        sink: sink,
        fontLoader: _AnyFontLoader(),
        fontCache: FontLoadCache(),
      );
    }

    test('livro fechado enquanto a repetição espera o worker novo: nada é '
        'posto na fonte reserva', () async {
      final plan = FaultPlan();
      final clock = ManualSupervisorClock();
      final sink = CollectingDiagnosticSink();
      final fatal = <WorkerFailedException>[];
      final paginator = await faulty(
        plan,
        clock,
        sink,
        chapters: 1,
        fatal: fatal,
      );
      plan.hangWithoutChapter();
      final step = paginator.step(target: const DocumentPosition(0, 0, 0));
      await clock.advanceAsync(const Duration(seconds: 15));
      await clock.advanceAsync(const Duration(seconds: 1));
      expect(plan.spawns, 2, reason: 'controle: a repetição está em voo');
      await source.dispose();
      await step;
      expect(paginator.index.pageCountOf(0), 0);
      expect(fatal, isEmpty);
      expect(sink.diagnostics.map((d) => d.code), [
        DiagnosticCodes.layoutChapterUnavailable,
      ]);
    });

    /// Pagina até o fim, com o relógio manual andando.
    Future<void> finish(BookPaginator p, ManualSupervisorClock clock) async {
      var done = false;
      unawaited(() async {
        while (!p.complete) {
          await p.step(target: const DocumentPosition(0, 0, 0));
        }
        done = true;
      }());
      for (var i = 0; i < 40 && !done; i++) {
        await clock.advanceAsync(const Duration(seconds: 15));
      }
      expect(done, isTrue, reason: 'a paginação terminou');
    }

    for (final (name, killer) in [
      ('imagem', 'OEBPS/a.png'),
      ('fonte', 'OEBPS/f.ttf'),
    ]) {
      for (final chapters in [4, 8]) {
        test('$name que sempre derruba o worker, em $chapters capítulos: 2 '
            'quedas no livro inteiro, também depois do reconfigure', () async {
          final plan = FaultPlan()..killerPaths.add(killer);
          final clock = ManualSupervisorClock();
          final sink = CollectingDiagnosticSink();
          final fatal = <WorkerFailedException>[];
          final paginator = await faulty(
            plan,
            clock,
            sink,
            chapters: chapters,
            fatal: fatal,
          );
          Future<void> check() async {
            expect(fatal, isEmpty);
            expect(plan.spawns, 3, reason: '2 quedas');
            for (var c = 0; c < chapters; c++) {
              expect(paginator.index.pageCountOf(c), greaterThan(0));
              final n = paginator.index.firstPageOfChapter(c);
              final page = await paginator.page(n);
              expect(page.items.whereType<TextLinesItem>(), isNotEmpty);
              // Controle: o recurso são não se perde junto.
              expect(
                page.items.whereType<ImageItem>(),
                hasLength(name == 'fonte' ? 1 : 0),
              );
            }
          }

          await finish(paginator, clock);
          await check();
          await paginator.reconfigure(
            config: const LayoutConfig(viewportWidth: 500, viewportHeight: 624),
            keep: const DocumentPosition(0, 0, 0),
          );
          await finish(paginator, clock);
          await check();
          expect(
            sink.diagnostics.where(
              (d) => d.code == DiagnosticCodes.layoutFontUnusable,
            ),
            hasLength(name == 'fonte' ? 1 : 0),
          );
        });
      }
    }

    for (final kind in ['imagem', 'fonte']) {
      for (final (culprits, deaths) in [(1, 2), (2, 3), (3, 4), (5, 4)]) {
        test('$culprits capítulos, cada um com a sua $kind que derruba o '
            'worker: $deaths quedas, também depois do reconfigure, e todo '
            'capítulo com texto', () async {
          final plan = FaultPlan()
            ..killerPaths.addAll([
              for (var i = 0; i < culprits; i++)
                kind == 'imagem' ? 'OEBPS/a$i.png' : 'OEBPS/f$i.ttf',
            ]);
          final clock = ManualSupervisorClock();
          final fatal = <WorkerFailedException>[];
          final paginator = await faulty(
            plan,
            clock,
            CollectingDiagnosticSink(),
            chapters: 6,
            fatal: fatal,
            distinct: true,
          );
          Future<void> check() async {
            expect(fatal, isEmpty);
            expect(plan.spawns, deaths + 1);
            for (var c = 0; c < 6; c++) {
              expect(paginator.index.pageCountOf(c), greaterThan(0));
              final page = await paginator.page(
                paginator.index.firstPageOfChapter(c),
              );
              expect(page.items.whereType<TextLinesItem>(), isNotEmpty);
            }
          }

          await finish(paginator, clock);
          await check();
          await paginator.reconfigure(
            config: const LayoutConfig(viewportWidth: 500, viewportHeight: 624),
            keep: const DocumentPosition(0, 0, 0),
          );
          await finish(paginator, clock);
          await check();
        });
      }
    }

    test('todo pedido de recurso trava: 3 quedas no livro inteiro, '
        'e o livro segue inteiro', () async {
      final plan = FaultPlan();
      final clock = ManualSupervisorClock();
      final fatal = <WorkerFailedException>[];
      final paginator = await faulty(
        plan,
        clock,
        CollectingDiagnosticSink(),
        chapters: 6,
        fatal: fatal,
      );
      plan.hangWithoutChapter();
      await finish(paginator, clock);
      expect(plan.spawns, 4, reason: '3 quedas');
      expect(fatal, isEmpty);
      for (var c = 0; c < 6; c++) {
        expect(paginator.index.pageCountOf(c), greaterThan(0));
      }
    });
  });
}
