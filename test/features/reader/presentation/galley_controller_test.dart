// Controller do leitor (SP6, Task 17): estados, eventos, navegação em
// `PageKey`, preferências e layout (só cor × repaginação), tamanho de tela
// degenerado ou mudando, interação mais rápida que o layout, bordas do livro
// e posição salva que não casa. Tudo sobre os fakes (`FakeFrameDriver`,
// `FakeClock`, `InProcessChapterSource`).
import 'dart:async';

import 'package:flutter/widgets.dart'
    show AppLifecycleState, Directionality, SizedBox, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/memory_probe.dart' show TrackingMeasurer;
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;
import '../../../support/worker_faults.dart';
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

const ReaderTheme _dark = ReaderTheme(
  background: 0xFF000000,
  text: 0xFFEEEEEE,
  link: 0xFF88AAFF,
);

/// 3 capítulos de 100 linhas: 4 páginas cada (30 linhas por página).
Future<EpubBook> _book({
  int chapters = 3,
  int lines = 100,
  String css = kRigCss,
  String Function(int spine)? body,
}) => readerBook(
  chapters: chapters,
  linesPerChapter: lines,
  css: css,
  body: body,
);

/// Livro de dois arquivos (60 linhas cada) com os itens [spine], em ordem:
/// um arquivo pode repetir, e o spine pode ser vazio.
Future<EpubBook> _spineBook(List<int> spine) => EpubBook.fromBytes(
  buildEpub({
    readerStylePath: kRigCss,
    for (var i = 0; i < 2; i++)
      readerChapterPath(i): readerChapter('<p>${wordsForLines(60)}</p>'),
    'OEBPS/content.opf': opf3(
      manifest:
          '<item id="css" href="style.css" media-type="text/css"/>'
          '<item id="c0" href="ch0.xhtml" '
          'media-type="application/xhtml+xml"/>'
          '<item id="c1" href="ch1.xhtml" '
          'media-type="application/xhtml+xml"/>',
      spine: [for (final i in spine) '<itemref idref="c$i"/>'].join(),
    ),
  }),
);

ControllerHarness _harness({
  GalleyLayout layout = const GalleyLayout(),
  ReaderPreferences preferences = ReaderPreferences.none,
  ProbeChapterSource Function(ChapterSource inner)? wrap,
  Object? failSource,
  bool trackMeasurer = false,
}) {
  final h = ControllerHarness(
    layout: layout,
    preferences: preferences,
    wrap: wrap,
    failSource: failSource,
    trackMeasurer: trackMeasurer,
  );
  addTearDown(h.close);
  return h;
}

/// Sonda cujo `chapter` lança sempre.
final class _Unreadable extends ProbeChapterSource {
  _Unreadable(super.inner) {
    chapterError = const ResourceNotFoundException('OEBPS/ch.xhtml');
  }
}

/// Sonda cujo `chapter` do capítulo [slow] só sai quando [gate] completa.
final class _Gated extends ProbeChapterSource {
  _Gated(super.inner, this.slow, {this.gate = true});
  final int slow;
  bool gate;

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    while (spine == slow && gate) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return super.chapter(spine, priority: priority);
  }
}

/// Sonda que segura o `nodeOfId` até [gate] completar.
final class _GatedIds extends ProbeChapterSource {
  _GatedIds(super.inner);
  final Completer<void> gate = Completer<void>();
  int calls = 0;

  @override
  Future<int?> nodeOfId(int spine, String id) async {
    calls++;
    await gate.future;
    return inner.nodeOfId(spine, id);
  }
}

void main() {
  group('estados', () {
    test('idle → opening → ready; sem tamanho fica em opening', () async {
      final book = await _book();
      final h = _harness();
      expect(h.state.status, isA<ReaderIdle>());
      expect(h.state, ReaderState.initial);
      final f = h.controller.open(book);
      expect(h.state.status, isA<ReaderOpening>());
      await f; // sem tamanho, o open devolve logo
      for (var i = 0; i < 20; i++) {
        await h.settle();
        await h.driver.pump();
      }
      expect(h.state.status, isA<ReaderOpening>());
      expect(h.sources, isEmpty, reason: 'o worker espera o tamanho');

      h.controller.engineAttach(448, 624);
      await h.untilReady();
      expect(h.state.status, isA<ReaderReady>());
      expect(h.state.page, 1);
      expect(h.state.position, h.visibleStart);
      expect(h.state.position!.href, readerChapterPath(0));
      expect(h.state.chapter!.spineIndex, 0);
      expect(h.state.isFirstPage, isTrue);
      expect(h.state.estimatedTotalPages, greaterThan(0));
      await h.settle();
      expect(h.pageChanges.single.origin, PageChangeOrigin.program);
      // A ordem dos estados.
      final statuses = [for (final s in h.states) s.status.runtimeType];
      expect(statuses.first, ReaderOpening);
      expect(statuses.last, ReaderReady);
    });

    test('sourceFactory que lança NotAnEpubException → ReaderFailed', () async {
      final book = await _book();
      const error = NotAnEpubException('não é zip');
      final h = _harness(failSource: error);
      h.controller.engineAttach(448, 624);
      await h.controller.open(book);
      await h.settle();
      final status = h.state.status;
      expect(status, isA<ReaderFailed>());
      expect((status as ReaderFailed).error, same(error));
    });

    test('worker que cai até esgotar o orçamento → ReaderFailed e 1 '
        'workerFailed', () async {
      final book = await _book(chapters: 6);
      final h = _harness();
      await h.openReady(book);
      final inner = h.inners.single;
      inner.crashForTest();
      await h.settle();
      expect(
        h.diagnostics(DiagnosticCodes.readerWorkerRestarted),
        hasLength(1),
      );
      // Uma queda só não derruba o leitor (antes da A2, a 2ª derrubava).
      await h.drain();
      expect(h.state.status, isA<ReaderReady>());
      // A 1ª já foi: faltam as 4 restantes do orçamento (todas ociosas).
      expect(await crashUntilFailed(inner, h.settle), kSessionDeathBudget);
      await h.drain();
      final status = h.state.status;
      expect(status, isA<ReaderFailed>());
      expect((status as ReaderFailed).error, isA<WorkerFailedException>());
      expect(h.diagnostics(DiagnosticCodes.readerWorkerFailed), hasLength(1));
      // Parado: navegar não faz nada nem lança.
      await h.run(h.controller.next);
      expect(h.state.status, isA<ReaderFailed>());
    });
  });

  group('navegação e eventos', () {
    test('open(at:) → restore; next → program, page + 1, href', () async {
      final book = await _book();
      final h = _harness();
      final at = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      await h.openReady(book, at: at);
      await h.settle();
      expect(h.pageChanges.single.origin, PageChangeOrigin.restore);
      expect(h.state.position, h.visibleStart);
      expect(h.anchor, at);
      expect(h.showing(at), isTrue);
      final page = h.state.page!;
      expect(h.currentPage, const PageKey(1, 0, 0));

      await h.run(h.controller.next);
      expect(h.pageChanges, hasLength(2));
      final last = h.pageChanges.last;
      expect(last.origin, PageChangeOrigin.program);
      expect(last.page, page + 1);
      expect(last.position.href, readerChapterPath(1));
      expect(h.state.page, page + 1);
      expect(h.currentPage, const PageKey(1, 1, 0));
    });

    test('próxima na última página: nada, isLastPage', () async {
      final book = await _book(chapters: 2);
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      for (var i = 0; i < 20 && !h.state.isLastPage; i++) {
        await h.run(h.controller.next);
      }
      expect(h.state.isLastPage, isTrue);
      final events = h.pageChanges.length;
      final key = h.currentPage;
      await h.run(h.controller.next);
      expect(h.pageChanges, hasLength(events));
      expect(h.currentPage, key);
      expect(h.state.isLastPage, isTrue);
      expect(h.state.pagesLeftInChapter, 0);
      // Anterior na primeira.
      await h.run(() => h.controller.goToSpine(0));
      expect(h.state.isFirstPage, isTrue);
      final n = h.pageChanges.length;
      await h.run(h.controller.previous);
      expect(h.pageChanges, hasLength(n));
    });

    test('lado a lado por capítulo: (0,1) → (2,·) → (3,4)', () async {
      final book = await _book(
        chapters: 2,
        body: (i) => '<p>${wordsForLines(i == 0 ? 75 : 45)}</p>',
      );
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.spread));
      await h.openReady(book, width: 896);
      await h.drain();
      final paginator = readerPaginatorOf(h.controller)!;
      expect(paginator.index.pageCountOf(0), 3);
      expect(paginator.index.pageCountOf(1), 2);
      final session = h.engine.session!;
      expect(session.currentView, (
        left: const PageKey(0, 0, 0),
        right: const PageKey(0, 1, 0),
      ));
      await h.run(h.controller.next);
      expect(session.currentView, (left: const PageKey(0, 2, 0), right: null));
      await h.run(h.controller.next);
      expect(session.currentView, (
        left: const PageKey(1, 0, 0),
        right: const PageKey(1, 1, 0),
      ));
      expect(h.state.isLastPage, isTrue);
      await h.settle();
      expect(h.pageChanges, hasLength(3));
    });

    test(
      'goToTocEntry com fragmento → a página que mostra o elemento',
      () async {
        final book = await _book(
          body: (i) => i == 1
              ? '<p>${wordsForLines(60)}</p><p id="nota">nota aqui</p>'
                    '<p>${wordsForLines(30)}</p>'
              : '<p>${wordsForLines(100)}</p>',
        );
        final h = _harness();
        await h.openReady(book);
        await h.run(
          () => h.controller.goToTocEntry(
            NavPoint(label: '', path: readerChapterPath(1), fragment: 'nota'),
          ),
        );
        final node = await h.source.nodeOfId(1, 'nota');
        final paginator = readerPaginatorOf(h.controller)!;
        expect(h.currentPage!.spine, 1);
        expect(h.globalPage, paginator.pageOf(DocumentPosition(1, node!, 0)));
        expect(h.state.position!.spineIndex, 1);
        // Sem fragmento: início do item; caminho desconhecido: nada.
        await h.run(
          () => h.controller.goToTocEntry(
            NavPoint(label: '', path: readerChapterPath(2)),
          ),
        );
        expect(h.currentPage, const PageKey(2, 0, 0));
        await h.run(
          () => h.controller.goToTocEntry(NavPoint(label: '', path: 'x.xhtml')),
        );
        expect(h.currentPage, const PageKey(2, 0, 0));
      },
    );

    test(
      'I2: o ocioso termina os capítulos anteriores, a PageKey fica',
      () async {
        final book = await _book(chapters: 4);
        final h = _harness();
        h.controller.engineAttach(448, 624);
        final open = h.controller.open(
          book,
          at: DocumentPosition(3, 0, 0, href: readerChapterPath(3)),
        );
        await h.untilReady();
        await open;
        final key = h.currentPage;
        expect(key, const PageKey(3, 0, 0));
        // Os capítulos 0–2 ainda não foram paginados: no índice, a página
        // na tela é a 0 (o número exibido já vem da estimativa).
        final before = h.globalPage!;
        expect(before, lessThan(12));
        await h.drain();
        expect(readerPaginatorOf(h.controller)!.complete, isTrue);
        expect(h.currentPage, key);
        expect(h.globalPage, 12);
        expect(h.state.page, 13);
        expect(h.state.pageIsEstimate, isFalse);
      },
    );

    test('focusScroll com as três origens', () async {
      final book = await _book();
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      var n = h.pageChanges.length;
      for (final (i, origin) in [
        (1, PageChangeOrigin.gesture),
        (2, PageChangeOrigin.program),
        (3, PageChangeOrigin.accessibility),
      ]) {
        final key = PageKey(0, i, session.generation);
        final top = paginator.positionOf(i);
        session.focusScroll(top, [key], origin: origin, moved: true);
        await h.settle();
        expect(h.pageChanges, hasLength(++n));
        expect(h.pageChanges.last.origin, origin);
        expect(h.currentPage, key);
        expect(h.state.position, top);
        expect(h.state.position!.href, readerChapterPath(0));
      }
      // A mesma faixa no topo: sem evento.
      session.focusScroll(
        paginator.positionOf(3),
        [PageKey(0, 3, session.generation)],
        origin: PageChangeOrigin.gesture,
        moved: true,
      );
      await h.settle();
      expect(h.pageChanges, hasLength(n));
    });
  });

  group('#42: faixas visíveis da rolagem depois de um salto', () {
    /// Salta para [target] só com fatias urgentes (as ociosas — vizinhas,
    /// paginação do resto — ficam esperando, como com um app animando).
    Future<void> jumpUrgent(
      ControllerHarness h,
      Future<void> Function() action,
    ) async {
      var done = false;
      final f = action().whenComplete(() => done = true);
      for (var i = 0; i < 2000 && !done; i++) {
        await h.settle();
        await h.driver.urgentOnly();
      }
      await f;
      await h.settle();
    }

    /// Fatias urgentes até não haver mais, com os avisos entregues.
    Future<void> urgentSettle(ControllerHarness h) async {
      for (var i = 0; i < 20; i++) {
        await h.settle();
        await h.driver.urgentOnly();
      }
      await h.settle();
    }

    test('salto para o meio: a 2ª faixa visível é montada como urgente '
        '(sem fatia ociosa)', () async {
      final book = await _book(lines: 300);
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      final g = session.generation;
      final first = paginator.index.firstPageOfChapter(1);
      final target = paginator.positionOf(first + 5);
      await jumpUrgent(h, () => h.controller.goTo(target));
      final key = PageKey(1, 5, g);
      final below = PageKey(1, 6, g);
      expect(h.currentPage, key);
      // #42: a faixa de baixo sai do salto já pronta (a troca esperou a
      // snapshot dela, só com fatias urgentes), antes do primeiro relatório
      // da vista.
      expect(h.engine.pages!.snapshotOf(below), isNotNull);
      expect(session.mountedPages, containsAllInOrder([key, below]));
      // A vista informa as duas faixas visíveis (topo no meio da 1ª).
      session.focusScroll(
        target,
        [key, below],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      expect(session.mountedPages, containsAllInOrder([key, below]));
      expect(h.engine.pages!.snapshotOf(key), isNotNull);
      expect(h.engine.pages!.snapshotOf(below), isNotNull);
      // A seguinte fora da tela continua ociosa (sem custo urgente a mais).
      expect(h.engine.pages!.snapshotOf(PageKey(1, 7, g)), isNull);
    });

    test('salto para o começo da seção: uma faixa só, a seguinte fica '
        'ociosa', () async {
      final book = await _book(lines: 300);
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final g = session.generation;
      final target = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      await jumpUrgent(h, () => h.controller.goTo(target));
      final key = PageKey(1, 0, g);
      expect(h.currentPage, key);
      session.focusScroll(
        target,
        [key],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      expect(h.engine.pages!.snapshotOf(key), isNotNull);
      expect(h.engine.pages!.snapshotOf(PageKey(1, 1, g)), isNull);
      // Controle: com o ocioso, a vizinha chega.
      await h.drain();
      expect(h.engine.pages!.snapshotOf(PageKey(1, 1, g)), isNotNull);
    });

    test('rolagem do usuário depois do salto: a vista acompanha as faixas '
        'informadas', () async {
      final book = await _book(lines: 300);
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      final g = session.generation;
      final first = paginator.index.firstPageOfChapter(1);
      final target = paginator.positionOf(first + 5);
      await jumpUrgent(h, () => h.controller.goTo(target));
      session.focusScroll(
        target,
        [PageKey(1, 5, g), PageKey(1, 6, g)],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      final n = h.pageChanges.length;
      // O usuário rola: a 2ª faixa passa ao topo e a 3ª aparece embaixo.
      session.focusScroll(
        paginator.positionOf(first + 6),
        [PageKey(1, 6, g), PageKey(1, 7, g)],
        origin: PageChangeOrigin.gesture,
        moved: true,
      );
      await urgentSettle(h);
      expect(h.currentPage, PageKey(1, 6, g));
      expect(h.pageChanges, hasLength(n + 1));
      expect(h.pageChanges.last.origin, PageChangeOrigin.gesture);
      expect(h.engine.pages!.snapshotOf(PageKey(1, 7, g)), isNotNull);
      expect(h.engine.pages!.snapshotOf(PageKey(1, 8, g)), isNull);
      expect(
        session.mountedPages,
        containsAllInOrder([PageKey(1, 6, g), PageKey(1, 7, g)]),
      );
    });

    test('reconfiguração depois do salto: a vista de duas faixas da geração '
        'antiga não fica', () async {
      final book = await _book(lines: 300);
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      final g = session.generation;
      final first = paginator.index.firstPageOfChapter(1);
      final target = paginator.positionOf(first + 5);
      await jumpUrgent(h, () => h.controller.goTo(target));
      session.focusScroll(
        target,
        [PageKey(1, 5, g), PageKey(1, 6, g)],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      for (var i = 0; i < 2000 && h.currentPage!.generation == g; i++) {
        await h.settle();
        await h.driver.urgentOnly();
      }
      await urgentSettle(h);
      final key = h.currentPage!;
      expect(key.generation, g + 1);
      expect(key.spine, 1);
      expect(h.state.status, isA<ReaderReady>());
      expect(session.mountedPages, isNotEmpty);
      expect(session.mountedPages.every((k) => k.generation == g + 1), isTrue);
      expect(session.mountedPages, isNot(contains(PageKey(1, 6, g))));
      // A vista nova informa duas faixas: as duas são urgentes.
      final below = PageKey(key.spine, key.local + 1, key.generation);
      // #42: a âncora não é o começo da seção, e a troca da reconfiguração
      // já esperou a de baixo.
      expect(h.engine.pages!.snapshotOf(below), isNotNull);
      session.focusScroll(
        h.state.position!,
        [key, below],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      expect(h.engine.pages!.snapshotOf(below), isNotNull);
    });

    test('salto perto do fim da seção: a 2ª faixa visível, do capítulo '
        'seguinte, é montada', () async {
      final book = await _book(lines: 300);
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      final g = session.generation;
      final last = paginator.index.pageCountOf(1) - 1;
      final first = paginator.index.firstPageOfChapter(1);
      final target = paginator.positionOf(first + last);
      await jumpUrgent(h, () => h.controller.goTo(target));
      final key = PageKey(1, last, g);
      final below = PageKey(2, 0, g);
      expect(h.currentPage, key);
      // #42: a 1ª do capítulo seguinte sai do salto já pronta.
      expect(h.engine.pages!.snapshotOf(below), isNotNull);
      session.focusScroll(
        target,
        [key, below],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      expect(h.currentPage, key);
      expect(h.engine.pages!.snapshotOf(below), isNotNull);
      expect(h.engine.pages!.snapshotOf(PageKey(2, 1, g)), isNull);
    });

    test('rolagem → paginado com a vista de duas faixas: nenhuma faixa '
        'velha fica', () async {
      final book = await _book(lines: 300);
      final h = _harness(layout: const GalleyLayout(mode: ReadingMode.scroll));
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      final g = session.generation;
      final first = paginator.index.firstPageOfChapter(1);
      final target = paginator.positionOf(first + 5);
      await jumpUrgent(h, () => h.controller.goTo(target));
      session.focusScroll(
        target,
        [PageKey(1, 5, g), PageKey(1, 6, g)],
        origin: PageChangeOrigin.program,
        moved: false,
      );
      await urgentSettle(h);
      h.controller.layout = const GalleyLayout();
      for (var i = 0; i < 2000 && h.currentPage!.generation == g; i++) {
        await h.settle();
        await h.driver.urgentOnly();
      }
      await urgentSettle(h);
      final key = h.currentPage!;
      expect(key.generation, greaterThan(g));
      expect(h.state.status, isA<ReaderReady>());
      final mounted = session.mountedPages;
      expect(mounted.every((k) => k.generation == key.generation), isTrue);
      // Paginado: a vista é só a página; as outras são vizinhas ociosas.
      expect(mounted, contains(key));
      expect(mounted.length, lessThanOrEqualTo(3));
      final next = PageKey(key.spine, key.local + 1, key.generation);
      expect(mounted, contains(next));
      expect(h.engine.pages!.snapshotOf(key), isNotNull);
      expect(h.engine.pages!.snapshotOf(next), isNull);
      await h.drain();
      expect(h.engine.pages!.snapshotOf(next), isNotNull);
    });

    test('paginado: a página seguinte continua vizinha ociosa', () async {
      final book = await _book(lines: 300);
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final session = h.engine.session!;
      final paginator = readerPaginatorOf(h.controller)!;
      final g = session.generation;
      final first = paginator.index.firstPageOfChapter(1);
      await jumpUrgent(
        h,
        () => h.controller.goTo(paginator.positionOf(first + 5)),
      );
      await urgentSettle(h);
      expect(h.currentPage, PageKey(1, 5, g));
      expect(h.engine.pages!.snapshotOf(PageKey(1, 5, g)), isNotNull);
      expect(h.engine.pages!.snapshotOf(PageKey(1, 6, g)), isNull);
      expect(session.mountedPages, [
        PageKey(1, 4, g),
        PageKey(1, 5, g),
        PageKey(1, 6, g),
      ]);
      await h.drain();
      expect(h.engine.pages!.snapshotOf(PageKey(1, 6, g)), isNotNull);
    });
  });

  group('Fix round 1', () {
    test('goTo + next antes de pronto: vale o goTo e mais uma', () async {
      final book = await _book(chapters: 4);
      final h = _harness();
      h.controller.engineAttach(448, 624);
      final open = h.controller.open(book);
      final a = h.controller.goTo(
        DocumentPosition(2, 0, 0, href: readerChapterPath(2)),
      );
      final b = h.controller.next();
      await h.untilReady();
      await open;
      await h.drain();
      await Future.wait([a, b]);
      expect(h.currentPage, const PageKey(2, 1, 0));
    });

    test('goTo + next e goToSpine + previous em sequência síncrona', () async {
      final book = await _book(chapters: 4);
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      await h.run(() {
        final a = h.controller.goTo(
          DocumentPosition(3, 0, 0, href: readerChapterPath(3)),
        );
        return Future.wait([a, h.controller.next()]);
      });
      expect(h.currentPage, const PageKey(3, 1, 0));
      await h.run(() {
        final a = h.controller.goToSpine(1);
        return Future.wait([a, h.controller.previous()]);
      });
      expect(h.currentPage, const PageKey(0, 3, 0));
    });

    test('goTo no meio da página: posição = início da página; a fonte '
        'muda e a página ainda mostra a pedida', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final paginator = readerPaginatorOf(h.controller)!;
      final start = paginator.positionOf(
        paginator.index.firstPageOfChapter(1) + 1,
      );
      final asked = DocumentPosition(
        start.spineIndex,
        start.node,
        start.offset + 200,
        href: readerChapterPath(1),
      );
      await h.run(() => h.controller.goTo(asked));
      expect(h.state.position, h.visibleStart);
      expect(h.state.position, isNot(asked));
      expect(h.state.position!.href, readerChapterPath(1));
      expect(h.showing(asked), isTrue);
      for (final size in [1.2, 0.8, 1.5]) {
        h.controller.preferences = ReaderPreferences(
          fontSize: Preference(size),
        );
        await h.drain();
        expect(h.anchor, asked);
        expect(h.showing(asked), isTrue, reason: 'fonte $size');
        expect(h.state.position, h.visibleStart);
      }
    });

    test(
      'épocas: liberadas com a fonte supervisionada, a vigente fica',
      () async {
        final book = await _book(chapters: 4);
        final h = ControllerHarness(raw: true);
        addTearDown(h.close);
        await h.openReady(book);
        await h.drain();
        final inner = h.inners.single;
        for (var i = 0; i < 8; i++) {
          h.controller.preferences = i.isEven
              ? const ReaderPreferences(theme: Preference(_dark))
              : ReaderPreferences.none;
          await h.drain();
          // Ida e volta pelo livro: capítulos pedidos de novo, épocas novas.
          await h.run(() => h.controller.goToSpine(3 - i % 4));
          await h.run(h.controller.next);
          final snap = h.engine.pages!.snapshotOf(h.currentPage!)!;
          expect(snap.colorGeneration, i + 1, reason: 'troca $i');
        }
        expect(h.state.status, isA<ReaderReady>());
        expect(h.diagnostics(DiagnosticCodes.readerPaintFailed), isEmpty);
        // A primeira época (o capítulo 0 da abertura) saiu de uso e foi
        // liberada de fato: a paleta dela não existe mais no worker.
        final paginator = readerPaginatorOf(h.controller)!;
        expect(paginator.liveEpochs, isNot(contains(1)));
        await expectLater(inner.colors(0, 1), throwsA(isA<StateError>()));
        // A vigente da página na tela ainda responde.
        final current = h.engine.pages!.snapshotOf(h.currentPage!)!.content;
        await expectLater(
          inner.colors(current.start.spineIndex, current.styleEpoch),
          completes,
        );
        expect(
          inner.liveEpochs,
          lessThanOrEqualTo(12),
          reason: 'épocas antigas liberadas',
        );
      },
    );
  });

  group('conteúdo jogado para fora da tela', () {
    const css =
        '$kRigCss h2{position:absolute;left:-999em;'
        'page-break-before:always;page-break-after:always}';
    Future<EpubBook> book() => _book(
      chapters: 1,
      css: css,
      body: (_) => '<p>Antes</p><h2 id="t">Oculto</h2><p>Visível</p>',
    );

    test('a busca não acha; o resto do capítulo sim', () async {
      final h = _harness();
      await h.openReady(await book());
      Future<int> count(String query) async {
        final search = h.controller.search(query);
        final hits = search.results.toList();
        await h.run(() => search.done);
        return (await hits).length;
      }

      expect(await count('Oculto'), 0);
      expect(await count('Visível'), 1);
    });

    test('a âncora e a posição salva no nó escondido caem na página do '
        'texto seguinte, no meio de um capítulo longo', () async {
      Future<EpubBook> long() => _book(
        chapters: 1,
        css: css,
        body: (_) =>
            '<p>${wordsForLines(100)}</p><h2 id="t">Oculto</h2>'
            '<p id="v">Visível</p><p>${wordsForLines(100)}</p>',
      );
      final h = _harness();
      await h.openReady(await long());
      await h.drain();
      final hidden = (await h.source.nodeOfId(0, 't'))!;
      final visible = (await h.source.nodeOfId(0, 'v'))!;
      final expected = readerPaginatorOf(h.controller)!
          .pageOf(DocumentPosition(0, visible, 0))!;
      expect(expected, greaterThan(0), reason: 'longe do começo');

      await h.run(
        () => h.controller.goToTocEntry(
          NavPoint(label: '', path: readerChapterPath(0), fragment: 't'),
        ),
      );
      expect(h.globalPage, expected);

      // O nó de texto de "Oculto" vem logo depois do `h2`.
      final saved = DocumentPosition(
        0,
        hidden + 1,
        2,
        href: readerChapterPath(0),
      );
      final other = _harness();
      await other.openReady(await long(), at: saved);
      await other.drain();
      expect(other.state.status, isA<ReaderReady>());
      expect(other.globalPage, expected);
    });

    testWidgets('a semântica da página não tem o texto escondido', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final epub = (await tester.runAsync(book))!;
      final h = _harness()..settler = tester.pump;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: h.controller),
        ),
      );
      await h.openReady(epub, width: 800, height: 600);
      await h.drain();
      await tester.pumpAndSettle();
      final label = tester.getSemantics(find.byType(GalleyPage)).label;
      expect(label, contains('Antes'));
      expect(label, contains('Visível'));
      expect(label, isNot(contains('Oculto')));
      await tester.pumpWidget(const SizedBox());
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
      handle.dispose();
    });
  });

  group('preferências e layout', () {
    test('layout = margens 40 → posição mantida, geração + 1', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(
        book,
        at: DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      );
      await h.run(h.controller.next);
      final position = h.state.position;
      final key = h.currentPage!;
      h.controller.layout = const GalleyLayout(margins: PageInsets.all(40));
      await h.drain();
      expect(h.anchor, position);
      expect(h.showing(position!), isTrue);
      expect(h.state.position, h.visibleStart);
      expect(h.state.position!.href, readerChapterPath(1));
      expect(h.currentPage!.generation, key.generation + 1);
      expect(readerPaginatorOf(h.controller)!.config.margins.top, 40);
      expect(h.state.status, isA<ReaderReady>());
    });

    test('tema claro → escuro só troca cor; fontSize 1,2 repagina', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final measurer = h.measurer as FakeTextMeasurer;
      final calls = measurer.layoutCalls;
      final key = h.currentPage!;
      final store = h.engine.pages!;
      final before = store.snapshotOf(key)!;
      expect(before.colorGeneration, 0);

      h.controller.preferences = const ReaderPreferences(
        theme: Preference(_dark),
      );
      await h.drain();
      expect(measurer.layoutCalls, calls, reason: 'só cor: nada medido');
      expect(h.currentPage, key);
      final after = store.snapshotOf(key)!;
      expect(after.colorGeneration, 1);
      expect(identical(after.content, before.content), isTrue);
      expect(after.colors.textColor(0), isNot(before.colors.textColor(0)));
      expect(h.engine.paintContext.fallbackBackground, _dark.background);
      expect(h.engine.paintContext.fallbackText, _dark.text);
      expect(h.source.restyleEnvironments.last.colorScheme, ColorScheme.dark);

      h.controller.preferences = const ReaderPreferences(
        theme: Preference(_dark),
        fontSize: Preference(1.2),
      );
      await h.drain();
      expect(measurer.layoutCalls, greaterThan(calls));
      expect(h.currentPage!.generation, key.generation + 1);
      expect(h.state.status, isA<ReaderReady>());
    });

    // O layout não vê o tema: as páginas postas depois da troca são as do
    // índice de antes dela. Margens grandes, para a borda da página cair
    // nelas; o fundo do `body` e o das caixas são os que o tema troca.
    for (final (name, css) in [
      ('livro sem fundo', ''),
      ('fundo no body', 'body{background:#faebd7}'),
      ('fundo nas caixas', '.f{background:#dde;padding:20px 0}'),
    ]) {
      test('sem tema → tema → sem tema com o livro aberto: nenhuma linha '
          'perdida ou repetida, nenhuma página vazia ($name)', () async {
        final book = await _book(
          css: 'body,p,div{margin:0} p{margin-bottom:61px} $css',
          body: (spine) => [
            for (var i = 1; i < 24; i++)
              '<div class="f"><p>${wordsForLines(i % 7 + 1)}</p>'
                  '<p>${wordsForLines(i % 5 + 1)}</p></div>'
                  '<p>${wordsForLines(i % 11 + 1)}</p>',
          ].join(),
        );
        final h = _harness();
        await h.openReady(book);
        await h.drain();

        List<String> shown() {
          final key = h.currentPage!;
          return [
            for (final s in h.engine.pages!.snapshotOf(key)!.content.positions)
              '${key.spine}/${s.node}:${s.start}-${s.end} ${s.rect}',
          ];
        }

        // O livro todo, página a página, como quem lê; volta a [at] no fim.
        Future<List<List<String>>> read(DocumentPosition at) async {
          await h.run(() => h.controller.goTo(const DocumentPosition(0, 0, 0)));
          final pages = [shown()];
          while (!h.state.isLastPage) {
            await h.run(h.controller.next);
            pages.add(shown());
          }
          await h.run(() => h.controller.goTo(at));
          return pages;
        }

        await h.run(() => h.controller.goToSpine(1));
        await h.run(h.controller.next);
        await h.run(h.controller.next);
        final at = h.state.position!;
        final page = h.state.page;
        final before = await read(at);
        expect(before.length, greaterThan(15));

        for (final prefs in const [
          ReaderPreferences(theme: Preference(_dark)),
          ReaderPreferences.none,
        ]) {
          h.controller.preferences = prefs;
          await h.drain();
          expect(h.state.position, at);
          expect(h.state.page, page);
          final after = await read(at);
          expect(after.where((p) => p.isEmpty), isEmpty);
          expect(after, before);
          expect(h.state.position, at);
          expect(h.state.page, page);
        }
      });
    }

    // O livro que muda o fundo pelo esquema de cores (o do tema) muda onde a
    // página quebra: o índice guardado de um esquema não serve ao outro.
    for (final mode in ReadingMode.values) {
      for (final (name, css) in [
        (
          'html e body',
          '@media (prefers-color-scheme: dark){html,body{background:#111}}',
        ),
        (
          'só o html',
          'body{background:#fff} '
              '@media (prefers-color-scheme: dark){html{background:#111}}',
        ),
        (
          'as caixas',
          '@media (prefers-color-scheme: dark){.f{background:#222}}',
        ),
      ]) {
        test('claro → escuro → claro num livro com prefers-color-scheme: '
            'nenhuma linha perdida ou repetida, nenhuma página vazia '
            '($name, ${mode.name})', () async {
          const light = ReaderPreferences(
            theme: Preference(
              ReaderTheme(
                background: 0xFFFFFFFF,
                text: 0xFF111111,
                link: 0xFF0000EE,
              ),
            ),
          );
          const dark = ReaderPreferences(theme: Preference(_dark));
          final book = await _book(
            chapters: 2,
            css: 'body,p,div{margin:0} p{margin-bottom:61px} $css',
            body: (spine) => [
              for (var i = 1; i < 24; i++)
                '<div class="f"><p>${wordsForLines(i % 7 + 1)}</p>'
                    '<p>${wordsForLines(i % 5 + 1)}</p></div>',
            ].join(),
          );
          Future<ControllerHarness> open(ReaderPreferences prefs) async {
            final h = _harness(
              layout: GalleyLayout(mode: mode),
              preferences: prefs,
            );
            await h.openReady(
              book,
              width: mode == ReadingMode.spread ? 896 : 448,
            );
            await h.drain();
            return h;
          }

          // O conteúdo de cada página do índice, como quem lê a encontra.
          // O topo é arredondado: na rolagem ele sai de outra soma.
          Future<List<List<String>>> read(ControllerHarness h) async {
            final paginator = readerPaginatorOf(h.controller)!;
            final pages = <List<String>>[];
            for (var spine = 0; spine < 2; spine++) {
              await h.run(() => h.controller.goToSpine(spine));
              final first = paginator.index.firstPageOfChapter(spine);
              for (var i = 0; i < paginator.index.pageCountOf(spine); i++) {
                await h.run(
                  () => h.controller.goTo(paginator.positionOf(first + i)),
                );
                final key = PageKey(spine, i, h.engine.session!.generation);
                pages.add([
                  for (final s
                      in h.engine.pages!.snapshotOf(key)!.content.positions)
                    '$spine/${s.node}:${s.start}-${s.end} '
                        'em ${s.rect.top.toStringAsFixed(2)}',
                ]);
              }
            }
            return pages;
          }

          final inLight = await read(await open(light));
          final inDark = await read(await open(dark));
          final h = await open(light);
          for (final (prefs, expected) in [
            (dark, inDark),
            (light, inLight),
            (ReaderPreferences.none, inLight),
            (dark, inDark),
          ]) {
            h.controller.preferences = prefs;
            await h.drain();
            final got = await read(h);
            expect(got.where((p) => p.isEmpty), isEmpty);
            expect(got, expected);
          }
        });
      }
    }

    test('restyle que falha sem ser fatal: tenta de novo com recuo e, '
        'depois de 3 tentativas, ReaderFailed', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final calls = h.source.restyleEnvironments.length;
      h.source.restyleError = WorkerFailedException('caiu', fatal: false);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      await h.settle();
      await h.settle();
      expect(
        h.source.restyleEnvironments.length,
        calls + 1,
        reason: 'sem repetir na hora',
      );
      expect(h.state.status, isA<ReaderReady>());
      for (var i = 0; i < 100 && h.state.status is! ReaderFailed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await h.settle();
      }
      final status = h.state.status;
      expect(status, isA<ReaderFailed>());
      expect((status as ReaderFailed).error, isA<WorkerFailedException>());
      expect(h.source.restyleEnvironments.length, calls + 3);
      // Parado: nada mais é tentado.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await h.settle();
      expect(h.source.restyleEnvironments.length, calls + 3);
    });

    // O tema dá cor à borda transparente: a tabela que não cabe não pode
    // mudar por isso, senão o índice reaproveitado perde linhas.
    for (final mode in ReadingMode.values) {
      for (final collapse in ['separate', 'collapse']) {
        test('borda transparente em tabela que não cabe, sem tema → escuro → '
            'sem tema: nenhuma linha perdida, nenhuma página nova '
            '(${mode.name}, $collapse)', () async {
          final book = await _book(
            chapters: 2,
            css:
                'body,p{margin:0} table{border-collapse:$collapse} '
                'td{border:1px solid transparent;padding:4px 12px}',
            body: (spine) => [
              for (var t = 0; t < 6; t++)
                '<table>${[
                  for (var r = 0; r < 12; r++) '<tr>${[for (var c = 0; c < 4 + t % 3; c++) '<td>casa${'x' * ((r + c) % 7)} de campo</td>'].join()}</tr>',
                ].join()}</table>',
            ].join(),
          );
          Future<ControllerHarness> open(ReaderPreferences prefs) async {
            final h = _harness(
              layout: GalleyLayout(mode: mode),
              preferences: prefs,
            );
            await h.openReady(
              book,
              width: mode == ReadingMode.spread ? 896 : 448,
            );
            await h.drain();
            return h;
          }

          Future<List<List<String>>> read(ControllerHarness h) async {
            final paginator = readerPaginatorOf(h.controller)!;
            final pages = <List<String>>[];
            for (var spine = 0; spine < 2; spine++) {
              await h.run(() => h.controller.goToSpine(spine));
              final first = paginator.index.firstPageOfChapter(spine);
              for (var i = 0; i < paginator.index.pageCountOf(spine); i++) {
                await h.run(
                  () => h.controller.goTo(paginator.positionOf(first + i)),
                );
                final key = PageKey(spine, i, h.engine.session!.generation);
                pages.add([
                  for (final s
                      in h.engine.pages!.snapshotOf(key)!.content.positions)
                    '$spine/${s.node}:${s.start}-${s.end} '
                        'em ${s.rect.top.toStringAsFixed(2)}',
                ]);
              }
            }
            return pages;
          }

          const dark = ReaderPreferences(theme: Preference(_dark));
          final h = await open(ReaderPreferences.none);
          final before = await read(h);
          expect(before.length, greaterThan(4));
          expect(await read(await open(dark)), before);
          for (final prefs in [dark, ReaderPreferences.none]) {
            h.controller.preferences = prefs;
            await h.drain();
            expect(await read(h), before);
          }
        });
      }
    }

    test('restyle que falha uma vez sem ser fatal: a nova tentativa, '
        'depois do recuo, aplica a mudança', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final generation = h.currentPage!.generation;
      h.source.restyleError = WorkerFailedException('caiu', fatal: false);
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      await h.settle();
      h.source.restyleError = null;
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await h.drain();
        if (h.currentPage!.generation > generation) break;
      }
      expect(h.currentPage!.generation, generation + 1);
      expect(h.state.status, isA<ReaderReady>());
    });

    test('fontSize NaN → 1 invalidPreference e layout igual', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final key = h.currentPage;
      final restyles = h.source.restylePreferences.length;
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(double.nan),
      );
      await h.drain();
      expect(
        h.diagnostics(DiagnosticCodes.readerInvalidPreference),
        hasLength(1),
      );
      expect(h.currentPage, key);
      expect(h.source.restylePreferences, hasLength(restyles));
      expect(h.controller.preferences, ReaderPreferences.none);
    });

    test('I6: @media pela largura da página e do lado a lado', () async {
      final book = await _book(
        css: '$kRigCss @media (min-width: 600px) { p { font-size: 30px } }',
      );
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expect(h.sources.single.inner, isA<InProcessChapterSource>());
      h.controller.engineAttach(800, 624);
      await h.drain();
      expect(h.source.restyleEnvironments.last.pageWidth, 800);
      final snap = h.engine.pages!.snapshotOf(h.currentPage!)!;
      final para = snap.content.paragraphs.first;
      expect(para.spec.runs.first.style.fontSize, 30);

      h.controller.layout = const GalleyLayout(mode: ReadingMode.spread);
      h.controller.engineAttach(1600, 624);
      await h.drain();
      expect(h.source.restyleEnvironments.last.pageWidth, 800);
      expect(readerPaginatorOf(h.controller)!.config.pageWidth, 800);
    });

    test('três preferências seguidas: só a última', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final restyles = h.source.restylePreferences.length;
      const last = ReaderPreferences(fontSize: Preference(1.3));
      h.controller
        ..preferences = const ReaderPreferences(fontSize: Preference(1.1))
        ..preferences = const ReaderPreferences(fontSize: Preference(1.2))
        ..preferences = last;
      await h.drain();
      expect(h.source.restylePreferences.skip(restyles), [last]);
      expect(h.state.status, isA<ReaderReady>());
    });
  });

  group('capítulo envenenado (worker resiliente)', () {
    late FaultChapterSource fault;

    ControllerHarness faultHarness(FaultPlan plan) {
      final h = ControllerHarness(
        sourceFactory: (b, _, _) async => fault = await FaultChapterSource.open(
          b,
          plan,
          ManualSupervisorClock(),
        ),
      );
      addTearDown(h.close);
      return h;
    }

    test('capítulo que cai 2×: leitor segue ReaderReady, '
        'layout.chapterUnavailable, e o resto do livro abre', () async {
      final book = await _book(chapters: 4);
      final h = faultHarness(FaultPlan()..crashOn(1, times: 2));
      await h.openReady(book);
      await h.drain();
      expect(fault.debugPoisoned, {1});
      expect(h.state.status, isA<ReaderReady>());
      expect(
        h
            .diagnostics(DiagnosticCodes.layoutChapterUnavailable)
            .map((d) => d.location),
        contains('spine[1]'),
      );
      expect(h.diagnostics(DiagnosticCodes.readerWorkerFailed), isEmpty);
      await h.run(
        () => h.controller.goTo(
          DocumentPosition(2, 0, 0, href: readerChapterPath(2)),
        ),
      );
      expect(h.state.status, isA<ReaderReady>());
      expect(h.currentPage!.spine, 2);
    });

    // Guarda (Review Focus 1): o paginador já converte a falha do
    // envenenado em `layout.chapterUnavailable`, sem chegar ao
    // `_handleChangeError`. Relógio falso (`tester.pump`): o recuo de uma
    // eventual nova tentativa (100 ms, 200 ms…) passa sem tempo de parede.
    testWidgets('troca de preferências com capítulo envenenado: sem '
        'ReaderFailed e sem pedido dele ao worker', (tester) async {
      final book = (await tester.runAsync(() => _book(chapters: 4)))!;
      final h = faultHarness(FaultPlan()..crashOn(1, times: 2))
        ..settler = tester.pump;
      // Aberto no capítulo envenenado: cada relayout o pede de novo.
      await h.openReady(
        book,
        at: DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      );
      await h.drain();
      expect(fault.debugPoisoned, {1});
      int unavailable1() => h
          .diagnostics(DiagnosticCodes.layoutChapterUnavailable)
          .where((d) => d.location == 'spine[1]')
          .length;
      final before = unavailable1();
      final sent = <WorkerRequest>[];
      fault.onSendForTest = sent.add;
      // Mais trocas que o teto de tentativas do `_handleChangeError`.
      for (var i = 1; i <= kMaxChangeAttempts + 1; i++) {
        h.controller.preferences = ReaderPreferences(
          fontSize: Preference(1 + i / 10),
        );
        await h.drain();
        // Passa do recuo de uma eventual nova tentativa.
        await tester.pump(const Duration(seconds: 1));
        await h.drain();
        expect(h.state.status, isA<ReaderReady>(), reason: 'troca $i');
      }
      expect(h.diagnostics(DiagnosticCodes.readerWorkerFailed), isEmpty);
      // Cada repaginação pediu o envenenado de novo (e o deu indisponível).
      expect(unavailable1(), greaterThan(before));
      expect(
        sent.whereType<RestyleRequest>(),
        hasLength(kMaxChangeAttempts + 1),
      );
      expect(sent.where((r) => requestSpine(r) == 1), isEmpty);
      // Controle positivo: os vizinhos foram repaginados pelo worker.
      expect(sent.whereType<ChapterRequest>().map((r) => r.spine), isNotEmpty);
      // O envenenado segue com 1 página, a do leitor.
      expect(h.state.position!.spineIndex, 1);
      expect(readerPaginatorOf(h.controller)!.index.pageCountOf(1), 1);
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    });

    test(
      'lugar salvo no meio de um capítulo envenenado: abre na página '
      'dele, o lugar salvo não se perde e as viradas passam por ela',
      () async {
        final book = await _book(chapters: 4);
        final h = faultHarness(FaultPlan()..crashOn(1, times: 2));
        final saved = DocumentPosition(1, 5, 3, href: readerChapterPath(1));
        await h.openReady(book, at: saved);
        await h.drain();
        expect(fault.debugPoisoned, {1});
        expect(h.currentPage!.spine, 1);
        expect(h.state.position, DocumentPosition(1, 0, 0));
        expect(h.state.resumePosition, saved);
        expect(h.state.pagesLeftInChapter, 0);
        expect(h.state.isFirstPage, isFalse);
        expect(h.state.isLastPage, isFalse);

        await h.run(h.controller.next);
        expect(h.currentPage!.spine, 2);
        await h.run(h.controller.previous);
        expect(h.currentPage!.spine, 1);
        await h.run(h.controller.previous);
        expect(h.currentPage!.spine, 0);

        // Sem texto na página: nada a selecionar, nada lança.
        await h.run(h.controller.next);
        expect(h.engine.session!.wordAt(const Offset(100, 100)), isNull);
        expect(h.engine.session!.selectWordAt(const Offset(100, 100)), isNull);
        expect(h.state.status, isA<ReaderReady>());
      },
    );

    // Guarda, par do teste da rolagem (`galley_scroll_view_test.dart`).
    test('paginado: sair do capítulo envenenado e voltar troca o lugar salvo '
        'pelo começo dele', () async {
      final book = await _book(chapters: 4);
      final h = faultHarness(FaultPlan()..crashOn(1, times: 2));
      final saved = DocumentPosition(1, 5, 3, href: readerChapterPath(1));
      await h.openReady(book, at: saved);
      await h.drain();
      expect(h.state.resumePosition, saved);
      await h.run(h.controller.next);
      expect(h.state.resumePosition!.spineIndex, 2);
      // A vista assentou no 2: sem isto, voltar é a virada desfeita (D3),
      // que devolve o lugar salvo.
      h.engine.session!.viewSettled();
      await h.run(h.controller.previous);
      expect(
        h.state.resumePosition,
        DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      );
    });

    // Guarda, par do teste da rolagem.
    test('paginado: capítulo de várias páginas que cai depois de paginado: a '
        'posição acompanha as viradas', () async {
      final book = await _book(
        chapters: 8,
        body: (_) => '<p>${wordsForLines(200)}</p>',
      );
      final plan = FaultPlan();
      final h = faultHarness(plan);
      await h.openReady(
        book,
        at: DocumentPosition(7, 0, 0, href: readerChapterPath(7)),
      );
      await h.drain();
      final p = readerPaginatorOf(h.controller)!;
      final first = p.index.firstPageOfChapter(1);
      final count = p.index.pageCountOf(1);
      expect(count, greaterThan(3));
      expect(p.pageIfReady(first), isNull, reason: 'fora da memória');
      plan.crashOn(1, times: 2);
      await h.run(() => h.controller.goTo(p.positionOf(first)));
      final seen = <DocumentPosition>[];
      for (var l = 0; l < count; l++) {
        if (l > 0) await h.run(h.controller.next);
        expect(h.currentPage!.spine, 1);
        expect(h.currentPage!.local, l);
        final shown = h.engine.pages!.snapshotOf(h.currentPage!)!.content;
        expect(shown.unavailableSpine, 1, reason: 'página $l');
        final start = p.positionOf(first + l);
        expect(
          h.state.resumePosition,
          DocumentPosition(
            1,
            start.node,
            start.offset,
            href: readerChapterPath(1),
          ),
        );
        seen.add(h.state.resumePosition!);
      }
      expect(fault.debugPoisoned, {1});
      expect(seen.toSet(), hasLength(count));
    });

    test('tema com o capítulo envenenado na tela: só cor, sem '
        'repaginar', () async {
      final book = await _book(chapters: 4);
      final h = faultHarness(FaultPlan()..crashOn(1, times: 2));
      await h.openReady(
        book,
        at: DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      );
      await h.drain();
      final generation = h.currentPage!.generation;
      h.controller.preferences = const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF101010,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      );
      await h.drain();
      expect(h.currentPage!.spine, 1);
      expect(h.currentPage!.generation, generation);
      // Controle: a fonte repagina.
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      await h.drain();
      expect(h.currentPage!.spine, 1);
      expect(h.currentPage!.generation, isNot(generation));
    });
  });

  group('vigia e ciclo de vida do app (worker resiliente)', () {
    late FaultChapterSource fault;
    late List<FaultChapterSource> faults;
    late FaultPlan plan;
    late ManualSupervisorClock watch;

    ControllerHarness faultHarness(WidgetTester tester) {
      faults = [];
      final h = ControllerHarness(
        sourceFactory: (b, _, _) async {
          fault = await FaultChapterSource.open(
            b,
            plan = FaultPlan(),
            watch = ManualSupervisorClock(),
          );
          faults.add(fault);
          return fault;
        },
      )..settler = tester.pump;
      return h;
    }

    // As transições válidas do `AppLifecycleListener`, um passo por vez.
    const toPaused = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    const toResumed = [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ];

    void go(WidgetTester tester, List<AppLifecycleState> steps) {
      for (final s in steps) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    Future<EpubBook> book(WidgetTester tester) async =>
        (await tester.runAsync(() => _book(chapters: 2)))!;

    Future<void> close(WidgetTester tester, ControllerHarness h) async {
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('controller: fora de resumed → pauseWatchdog; resumed → '
        'resumeWatchdog', (tester) async {
      final h = faultHarness(tester);
      await h.openReady(await book(tester));
      expect(h.state.status, isA<ReaderReady>());
      expect(fault.debugWatchdogPaused, isFalse);
      go(tester, [AppLifecycleState.inactive]);
      expect(fault.debugWatchdogPaused, isTrue);
      go(tester, toPaused.skip(1).toList());
      expect(fault.debugWatchdogPaused, isTrue);
      go(tester, toResumed);
      expect(fault.debugWatchdogPaused, isFalse);
      await close(tester, h);
    });

    // Review Focus 2.
    testWidgets('abertura com o app já oculto: vigia nasce pausado', (
      tester,
    ) async {
      final b = await book(tester);
      go(tester, toPaused);
      addTearDown(() => go(tester, toResumed));
      final h = faultHarness(tester);
      await h.openReady(b);
      expect(h.state.status, isA<ReaderReady>());
      expect(fault.debugWatchdogPaused, isTrue);
      go(tester, toResumed);
      expect(fault.debugWatchdogPaused, isFalse);
      await close(tester, h);
    });

    testWidgets('dispose do controller solta o AppLifecycleListener', (
      tester,
    ) async {
      final h = faultHarness(tester);
      await h.openReady(await book(tester));
      // Controle positivo: vivo, o ouvinte pausa a fonte.
      go(tester, toPaused);
      expect(fault.debugWatchdogPaused, isTrue);
      go(tester, toResumed);
      expect(fault.debugWatchdogPaused, isFalse);
      await close(tester, h);
      go(tester, toPaused);
      addTearDown(() => go(tester, toResumed));
      expect(fault.debugWatchdogPaused, isFalse);
    });

    testWidgets('reabrir solta o ouvinte do livro anterior; o novo segue o '
        'app', (tester) async {
      final h = faultHarness(tester);
      await h.openReady(await book(tester));
      await h.openReady(await book(tester));
      expect(faults, hasLength(2));
      go(tester, toPaused);
      expect(faults.first.debugWatchdogPaused, isFalse);
      expect(faults.last.debugWatchdogPaused, isTrue);
      go(tester, toResumed);
      expect(faults.last.debugWatchdogPaused, isFalse);
      await close(tester, h);
    });

    /// Abre, para o leitor e deixa um `restyle` (preferência nova) travado
    /// no worker, com o prazo armado.
    Future<ControllerHarness> restyling(WidgetTester tester) async {
      final h = faultHarness(tester);
      await h.openReady(await book(tester));
      await h.drain();
      expect(watch.pending, 0);
      plan.hangWithoutChapter();
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.5),
      );
      await tester.pump();
      expect(watch.pending, 1);
      return h;
    }

    testWidgets('dispose durante um restyle desarma o vigia na hora', (
      tester,
    ) async {
      final h = await restyling(tester);
      h.controller.dispose();
      expect(watch.pending, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(watch.pending, 0);
      expect(plan.spawns, 1);
    });

    testWidgets('abrir outro livro durante um restyle desarma o vigia do '
        'anterior na hora', (tester) async {
      final h = await restyling(tester);
      final old = watch;
      final next = await book(tester);
      unawaited(h.controller.open(next));
      expect(old.pending, 0);
      await h.untilReady();
      expect(old.pending, 0);
      await close(tester, h);
      expect(watch.pending, 0);
    });
  });

  group('Review Focus', () {
    test('50 next() antes de pronto → página 50; um PageChanged', () async {
      final book = await _book(chapters: 5, lines: 400);
      final h = _harness();
      h.controller.engineAttach(448, 624);
      final open = h.controller.open(book);
      final turns = [for (var i = 0; i < 50; i++) h.controller.next()];
      await h.untilReady();
      await open;
      await Future.wait(turns);
      await h.drain();
      expect(h.globalPage, 50);
      expect(h.state.page, 51);
      await h.settle();
      expect(h.pageChanges, hasLength(1));
    });

    test('dispose durante o open: sem exceção, worker encerrado', () async {
      final book = await _book();
      final h = _harness();
      h.controller.engineAttach(448, 624);
      final open = h.controller.open(book);
      await h.settle();
      await h.driver.pump();
      h.controller.dispose();
      await open;
      await h.settle();
      expect(h.sources.every((s) => s.disposed), isTrue);
      expect(readerEngineOf(h.controller).session, isNull);
    });

    test('open de outro livro descarta o anterior; dispose libera', () async {
      final a = await _book();
      final b = await _book(chapters: 2);
      final h = _harness(trackMeasurer: true);
      final measurer = h.measurer as TrackingMeasurer;
      await h.openReady(a);
      await h.drain();
      final first = h.sources.single;
      final store = h.engine.pages!;
      expect(store.debugRetained, greaterThan(0));
      expect(measurer.live, greaterThan(0), reason: 'controle positivo');
      final open = h.controller.open(b);
      expect(first.disposed, isTrue);
      expect(store.debugRetained, 0);
      await h.untilReady();
      await open;
      expect(h.sources, hasLength(2));
      expect(h.state.status, isA<ReaderReady>());
      expect(h.state.chapter!.spineIndex, 0);
      final second = h.engine.pages!;
      h.controller.dispose();
      await h.settle();
      expect(h.sources.last.disposed, isTrue);
      expect(second.debugRetained, 0);
      expect(h.engine.pages, isNull);
      expect(measurer.live, 0, reason: 'parágrafos medidos após o dispose');
    });

    test('rotação durante a abertura: pronto, posição mantida', () async {
      final book = await _book();
      final h = _harness();
      final at = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      h.controller.engineAttach(448, 624);
      final open = h.controller.open(book, at: at);
      await h.settle();
      await h.driver.pump();
      h.controller.engineAttach(624, 448);
      await h.untilReady();
      await open;
      await h.drain();
      expect(h.state.status, isA<ReaderReady>());
      expect(h.anchor, at);
      expect(h.state.position, h.visibleStart);
      expect(h.currentPage!.spine, 1);
      expect(readerPaginatorOf(h.controller)!.config.pageWidth, 624);
      expect(h.source.restyleEnvironments.last.pageWidth, 624);
    });

    test('goTo longe durante a repaginação: vale o goTo', () async {
      final book = await _book(chapters: 4);
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      h.controller.layout = const GalleyLayout(margins: PageInsets.all(40));
      await h.settle();
      await h.driver.pump();
      final far = DocumentPosition(3, 0, 0, href: readerChapterPath(3));
      await h.run(() => h.controller.goTo(far));
      expect(h.anchor, far);
      expect(h.state.position, h.visibleStart);
      expect(h.currentPage!.spine, 3);
      expect(h.currentPage!.generation, 1);
      await h.settle();
      expect(h.pageChanges.last.origin, PageChangeOrigin.program);
      expect(h.pageChanges.last.position, h.visibleStart);
    });

    test('tamanho 0×0, NaN e depois 448×624 → pronto', () async {
      final book = await _book();
      final h = _harness();
      h.controller.engineAttach(0, 0);
      final open = h.controller.open(book);
      await h.settle();
      await h.driver.pump(frames: 3);
      h.controller.engineAttach(double.nan, 600);
      await h.settle();
      await h.driver.pump(frames: 3);
      h.controller.engineAttach(448, 624);
      await h.untilReady();
      await open;
      await h.drain();
      expect(h.state.status, isA<ReaderReady>());
      expect(readerPaginatorOf(h.controller)!.config.pageWidth, 448);
      // 0×0 e NaN não são tamanho útil: a abertura esperou o 448×624.
      expect(h.currentPage!.generation, 0);
      expect(h.anchor, const DocumentPosition(0, 0, 0));
    });

    test(
      'área de conteúdo abaixo do mínimo útil (1×1, margens maiores que '
      'a tela) não repagina; o tamanho útil volta e o leitor segue',
      () async {
        final book = await _book();
        final h = _harness();
        await h.openReady(book);
        await h.drain();
        final key = h.currentPage!;
        final paginator = readerPaginatorOf(h.controller)!;
        h.controller.engineAttach(1, 1);
        await h.drain();
        expect(paginator.config.pageWidth, 448, reason: 'sem tamanho útil');
        expect(h.currentPage, key);
        expect(h.state.status, isA<ReaderReady>());
        h.controller.engineAttach(448, 40);
        await h.drain();
        expect(paginator.config.pageHeight, 624);
        h.controller.engineAttach(600, 800);
        await h.drain();
        expect(paginator.config.pageWidth, 600);
        expect(h.currentPage!.generation, key.generation + 1);
        expect(h.state.status, isA<ReaderReady>());
        // Margens que comem a página: também sem área útil.
        h.controller.layout = const GalleyLayout(margins: PageInsets.all(290));
        await h.drain();
        expect(paginator.config.pageWidth, 600);
        expect(paginator.config.margins.top, isNot(290));
        expect(h.state.status, isA<ReaderReady>());
      },
    );

    test('abrir com área 1×1: espera um tamanho útil, sem worker', () async {
      final book = await _book();
      final h = _harness();
      h.controller.engineAttach(1, 1);
      final open = h.controller.open(book);
      await open;
      for (var i = 0; i < 10; i++) {
        await h.settle();
        await h.driver.pump();
      }
      expect(h.state.status, isA<ReaderOpening>());
      expect(h.sources, isEmpty);
      h.controller.engineAttach(448, 624);
      await h.untilReady();
      expect(h.state.status, isA<ReaderReady>());
      expect(readerPaginatorOf(h.controller)!.config.pageWidth, 448);
    });

    test('mudar o tamanho durante um reconfigure mantém a posição', () async {
      final book = await _book();
      final h = _harness();
      final at = DocumentPosition(1, 0, 0, href: readerChapterPath(1));
      await h.openReady(book, at: at);
      await h.drain();
      h.controller.layout = const GalleyLayout(margins: PageInsets.all(40));
      await h.settle();
      await h.driver.pump();
      h.controller.engineAttach(600, 800);
      await h.settle();
      await h.driver.pump();
      h.controller.engineAttach(500, 700);
      await h.drain();
      expect(h.anchor, at);
      expect(h.showing(at), isTrue);
      expect(h.currentPage!.spine, 1);
      expect(readerPaginatorOf(h.controller)!.config.pageWidth, 500);
      expect(h.state.status, isA<ReaderReady>());
    });

    test('livro que o provedor não entrega → pronto, 1 página indisponível '
        'por capítulo', () async {
      final book = await _book();
      final h = _harness(wrap: _Unreadable.new);
      await h.openReady(book);
      await h.drain();
      expect(h.state.status, isA<ReaderReady>());
      expect(h.state.estimatedTotalPages, 3);
      expect(h.currentPage, const PageKey(0, 0, 0));
      expect(h.state.isFirstPage, isTrue);
      expect(h.state.isLastPage, isFalse);
      await h.run(h.controller.next);
      await h.run(h.controller.next);
      expect(h.currentPage, const PageKey(2, 0, 0));
      expect(h.state.isLastPage, isTrue);
    });

    test('livro sem conteúdo visível → pronto, vazio, nada a virar', () async {
      final book = await _book(body: (_) => '<div></div>');
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expect(h.state.status, isA<ReaderReady>());
      expect(h.state.estimatedTotalPages, 0);
      expect(h.state.isFirstPage && h.state.isLastPage, isTrue);
      expect(h.currentPage, isNull);
      await h.run(h.controller.next);
      expect(h.currentPage, isNull);
      await h.settle();
      expect(h.pageChanges, isEmpty);
      // O fundo vazio acompanha o tema.
      h.controller.preferences = const ReaderPreferences(
        theme: Preference(_dark),
      );
      await h.drain();
      expect(h.engine.paintContext.fallbackBackground, _dark.background);
    });

    test(
      'arquivo repetido no spine: open e goTo voltam ao item salvo',
      () async {
        final book = await _spineBook([0, 1, 0]);
        final h = _harness();
        await h.openReady(book);
        await h.run(() => h.controller.goToSpine(2));
        await h.run(h.controller.next);
        final saved = h.state.resumePosition!;
        expect(saved.spineIndex, 2);
        expect(saved.node + saved.offset, greaterThan(0));

        final again = _harness();
        await again.openReady(book, at: saved);
        await again.drain();
        expect(again.state.resumePosition, saved);
        expect(again.currentPage!.spine, 2);
        expect(again.state.page, h.state.page);

        await again.run(() => again.controller.goToSpine(0));
        await again.run(() => again.controller.goTo(saved));
        expect(again.state.resumePosition, saved);
        expect(again.currentPage!.spine, 2);
        expect(
          again.diagnostics(DiagnosticCodes.readerPositionMismatch),
          isEmpty,
        );
      },
    );

    for (final mode in ReadingMode.values) {
      test(
        '${mode.name}: spine vazio → pronto, vazio, sem erro solto',
        () async {
          final h = ControllerHarness(layout: GalleyLayout(mode: mode));
          addTearDown(h.close);
          void expectEmpty() {
            expect(h.state.status, isA<ReaderReady>());
            expect(h.state.page, isNull);
            expect(h.state.estimatedTotalPages, 0);
            expect(h.state.isFirstPage && h.state.isLastPage, isTrue);
            expect(h.state.isRepaginating, isFalse);
            expect(h.currentPage, isNull);
          }

          await h.openReady(
            await _spineBook([]),
            at: const DocumentPosition(2, 3, 1),
          );
          await h.drain();
          expectEmpty();
          // Mexer no leitor vazio também não solta erro.
          await h.run(h.controller.next);
          await h.run(h.controller.previous);
          await h.run(() => h.controller.goTo(const DocumentPosition(1, 0, 0)));
          h.controller.preferences = const ReaderPreferences(
            fontSize: Preference(2),
          );
          await h.drain();
          h.controller.engineAttach(600, 800);
          await h.drain();
          expectEmpty();
          expect(h.pageChanges, isEmpty);
          // O mesmo controller abre outro livro depois.
          await h.openReady(await _spineBook([0, 1]));
          await h.drain();
          expect(h.state.page, 1);
          expect(h.state.estimatedTotalPages, greaterThan(1));
        },
      );
    }

    test('capítulo de 0 páginas no meio: next atravessa', () async {
      final book = await _book(
        chapters: 3,
        body: (i) => i == 1 ? '<div></div>' : '<p>${wordsForLines(30)}</p>',
      );
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expect(readerPaginatorOf(h.controller)!.index.pageCountOf(1), 0);
      await h.run(h.controller.next);
      expect(h.currentPage, const PageKey(2, 0, 0));
      expect(h.state.isLastPage, isTrue);
      await h.run(h.controller.previous);
      expect(h.currentPage, const PageKey(0, 0, 0));
    });

    test(
      'nó além do capítulo → início do capítulo, 1 positionMismatch',
      () async {
        final book = await _book();
        final h = _harness();
        await h.openReady(
          book,
          at: DocumentPosition(1, 999999, 0, href: readerChapterPath(1)),
        );
        expect(h.anchor, const DocumentPosition(1, 0, 0));
        expect(h.state.position, h.visibleStart);
        expect(h.state.position!.href, readerChapterPath(1));
        expect(h.currentPage, const PageKey(1, 0, 0));
        expect(
          h.diagnostics(DiagnosticCodes.readerPositionMismatch),
          hasLength(1),
        );
      },
    );
  });

  group('isRepaginating', () {
    Future<void> slow(
      WidgetTester tester,
      Future<void> Function(ControllerHarness h) request, {
      Future<void> Function(ControllerHarness h)? prepare,
      bool gated = true,
    }) async {
      final book = (await tester.runAsync(
        () => _book(chapters: 4, lines: 100),
      ))!;
      final h = ControllerHarness(
        wrap: (inner) => _Gated(inner, 3, gate: gated),
      )..settler = tester.pump;
      // Pronto no início (os capítulos 0–2 carregam; o 3 fica preso).
      await h.openReady(book);
      await prepare?.call(h);
      expect(h.state.isRepaginating, isFalse);
      unawaited(request(h));
      await tester.pump(const Duration(milliseconds: 299));
      // O worker está preso: a fatia espera por ele (sem `await`, o relógio
      // falso não andaria).
      unawaited(h.driver.pump());
      await tester.pump();
      expect(h.state.isRepaginating, isFalse);
      await tester.pump(const Duration(milliseconds: 2));
      expect(h.state.isRepaginating, isTrue);
      (h.source as _Gated).gate = false;
      for (var i = 0; i < 2000 && h.state.isRepaginating; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        unawaited(h.driver.pump());
      }
      expect(h.state.isRepaginating, isFalse);
      expect(h.currentPage!.spine, 3);
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('goTo longe', (tester) async {
      await slow(
        tester,
        (h) => h.controller.goTo(
          DocumentPosition(3, 0, 0, href: readerChapterPath(3)),
        ),
      );
    });

    testWidgets('goToTocEntry', (tester) async {
      await slow(
        tester,
        (h) => h.controller.goToTocEntry(
          NavPoint(label: '', path: readerChapterPath(3)),
        ),
      );
    });

    testWidgets('next para um capítulo que ainda não chegou', (tester) async {
      /// Fatias sem esperar por elas (o worker preso seguraria o `await`).
      Future<void> until(ControllerHarness h, bool Function() test) async {
        for (var i = 0; i < 5000 && !test(); i++) {
          unawaited(h.driver.pump());
          await tester.pump(const Duration(milliseconds: 1));
        }
        expect(test(), isTrue);
      }

      await slow(
        tester,
        gated: false,
        prepare: (h) async {
          // O livro inteiro paginado com o capítulo 3 livre; a leitura volta
          // ao começo (o 3 sai da memória) e o 3 passa a demorar.
          await h.drain();
          await h.run(() => h.controller.goToSpine(0));
          (h.source as _Gated).gate = true;
          unawaited(h.controller.goToSpine(2));
          await until(h, () => h.currentPage == const PageKey(2, 0, 0));
          for (var i = 1; i < 4; i++) {
            unawaited(h.controller.next());
            await until(h, () => h.currentPage == PageKey(2, i, 0));
          }
        },
        (h) => h.controller.next(),
      );
    });
  });

  group('números publicados durante a repaginação', () {
    for (final mode in ReadingMode.values) {
      test('${mode.name}: com a página antiga na tela, o total é o dela, '
          'e o progresso, o da posição', () async {
        final h = ControllerHarness(layout: GalleyLayout(mode: mode));
        addTearDown(h.close);
        await h.openReady(await _book(chapters: 6, lines: 400));
        await h.run(() => h.controller.goToSpine(5));
        await h.run(h.controller.next);
        await h.run(h.controller.next);
        final before = h.state;
        expect(before.layoutComplete, isTrue);
        expect(before.page, greaterThan(before.estimatedTotalPages ~/ 2));

        for (final size in [0.5, 1.0]) {
          final old = h.state;
          final generation = h.currentPage!.generation;
          // Conferidos depois: o controller engole o erro de um ouvinte.
          final waiting = <ReaderState>[];
          final all = <ReaderState>[];
          final progress = <(double, double?)>[];
          void collect() {
            final s = h.state;
            // Na pausa do paginador não há conta a fazer: fica o de antes.
            if (!h.engine.session!.paused) {
              progress.add((s.progress, h.controller.progressOf(s.position!)));
            }
            all.add(h.state);
            if (h.currentPage!.generation == generation) waiting.add(h.state);
          }

          h.controller.addListener(collect);
          h.controller.preferences = ReaderPreferences(
            fontSize: Preference(size),
          );
          await h.drain();
          h.controller.removeListener(collect);
          for (final s in all) {
            expect(s.page, lessThanOrEqualTo(s.estimatedTotalPages));
          }
          expect(waiting, isNotEmpty, reason: 'fonte $size');
          for (final s in waiting) {
            expect(s.page, old.page);
            expect(s.estimatedTotalPages, old.estimatedTotalPages);
            expect(s.layoutComplete, isFalse);
            expect(s.pageIsEstimate, isTrue);
          }
          expect(progress, isNotEmpty);
          for (final (published, answer) in progress) {
            expect(published, answer);
          }
          // Com a página nova, os números são os da paginação nova.
          expect(h.currentPage!.generation, isNot(generation));
          expect(h.state.layoutComplete, isTrue);
          expect(h.state.pageIsEstimate, isFalse);
          expect(
            h.state.estimatedTotalPages,
            readerPaginatorOf(h.controller)!.index.length,
          );
          expect(h.state.estimatedTotalPages, isNot(old.estimatedTotalPages));
          expect(h.state.progress, h.controller.progressOf(h.state.position!));
        }
        // Ida e volta: os mesmos números do começo.
        expect(h.state.estimatedTotalPages, before.estimatedTotalPages);
      });
    }

    test('rolagem: rolar o texto antigo na espera leva o progresso junto, e o '
        'total fica', () async {
      final h = ControllerHarness(
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      addTearDown(h.close);
      await h.openReady(await _book(chapters: 6, lines: 400));
      await h.run(() => h.controller.goToSpine(5));
      final session = h.engine.session!;
      final total = h.state.estimatedTotalPages;
      final page = h.state.page;
      final strip = h.currentPage!;
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(0.5),
      );
      await h.until(
        () => !session.paused && session.generation != strip.generation,
      );
      expect(h.currentPage, strip, reason: 'a faixa antiga está na tela');
      final before = h.state.progress;

      session.followScroll(
        const DocumentPosition(1, 0, 0),
        PageKey(1, 0, strip.generation),
        PageChangeOrigin.gesture,
      );
      expect(h.currentPage, strip);
      expect(h.state.resumePosition, const DocumentPosition(1, 0, 0));
      expect(h.state.chapter!.spineIndex, 1);
      expect(h.state.progress, lessThan(before));
      expect(h.state.progress, h.controller.progressOf(h.state.position!));
      expect(h.state.estimatedTotalPages, total);
      expect(h.state.page, page);
    });

    test('sem a estimativa do livro, o progresso de antes fica até a página '
        'nova', () async {
      final stats = Completer<void>();
      final h = ControllerHarness(
        wrap: (inner) => ProbeChapterSource(inner)..holdStats = stats,
      );
      addTearDown(h.close);
      await h.openReady(
        await _book(chapters: 3, lines: 400),
        at: const DocumentPosition(1, 0, 0),
      );
      await h.run(h.controller.next);
      await h.run(h.controller.next);
      final old = h.state;
      final generation = h.currentPage!.generation;
      final waiting = <(double, double?)>[];
      h.controller.addListener(() {
        if (h.currentPage!.generation != generation) return;
        waiting.add((
          h.state.progress,
          h.controller.progressOf(h.state.position!),
        ));
      });
      h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(2),
      );
      await h.until(() => h.currentPage!.generation != generation);
      expect(waiting, isNotEmpty);
      for (final (published, answer) in waiting) {
        expect(answer, isNull, reason: 'sem estimativa não há resposta');
        expect(published, old.progress);
      }
      stats.complete();
      await h.drain();
      expect(h.state.progress, h.controller.progressOf(h.state.position!));
    });
  });

  group('#37: layoutComplete publicado', () {
    /// Capítulos curtos (3 parágrafos de uma linha): o último capítulo
    /// termina numa fatia sem página nova.
    String short(int spine) =>
        [for (var i = 0; i < 3; i++) '<p>p $spine $i</p>'].join();

    /// Confere o estado publicado de um livro paginado inteiro e que os
    /// estados publicados não se repetem.
    void expectComplete(ControllerHarness h) {
      final paginator = readerPaginatorOf(h.controller)!;
      expect(paginator.complete, isTrue);
      expect(h.state.layoutComplete, isTrue);
      expect(h.state.pageIsEstimate, isFalse);
      expect(h.state.estimatedTotalPages, paginator.index.length);
      for (var i = 1; i < h.states.length; i++) {
        expect(h.states[i], isNot(h.states[i - 1]), reason: 'estado $i');
      }
    }

    test('livro de capítulos curtos: completo depois de drenar, sem '
        'eventos de página a mais', () async {
      final book = await _book(body: short);
      final h = _harness();
      await h.openReady(book);
      final pages = h.pageChanges.length;
      final settles = h.settles.length;
      await h.drain();
      expectComplete(h);
      expect(
        h.states.where((s) => s.layoutComplete).first,
        h.states.last,
        reason: 'complete publicado uma vez',
      );
      expect(h.pageChanges, hasLength(pages));
      expect(h.settles, hasLength(settles));
      // Controle positivo: os eventos de página ainda chegam.
      await h.run(h.controller.next);
      expect(h.pageChanges, hasLength(pages + 1));
      expect(h.state.layoutComplete, isTrue);
    });

    test('livro de um capítulo curto', () async {
      final book = await _book(chapters: 1, body: short);
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expectComplete(h);
    });

    test('último capítulo longo', () async {
      final book = await _book(
        body: (s) => s == 2 ? '<p>${wordsForLines(100)}</p>' : short(s),
      );
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expectComplete(h);
      expect(readerPaginatorOf(h.controller)!.index.pageCountOf(2), 4);
    });

    test('reconfiguração (tamanho da fonte, da tela, modo): volta a false '
        'e depois true', () async {
      final book = await _book(body: short);
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expectComplete(h);
      for (final change in <void Function()>[
        () => h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(1.2),
        ),
        () => h.controller.engineAttach(400, 600),
        () =>
            h.controller.layout = const GalleyLayout(mode: ReadingMode.scroll),
      ]) {
        final from = h.states.length;
        change();
        await h.drain();
        final published = h.states.skip(from).map((s) => s.layoutComplete);
        expect(published, contains(false));
        expect(published.last, isTrue, reason: '$published');
        expectComplete(h);
      }
    });
  });

  group('#38: gesto durante a busca do fragmento do goToTocEntry', () {
    /// Capítulo 1 com `id="nota"` na segunda página.
    String body(int i) => i == 1
        ? '<p>${wordsForLines(60)}</p><p id="nota">nota aqui</p>'
              '<p>${wordsForLines(30)}</p>'
        : '<p>${wordsForLines(100)}</p>';

    /// Abre na página (0,0,0), pede `goToTocEntry(ch1#nota)`, roda [act]
    /// enquanto o `nodeOfId` está no worker e solta o worker.
    Future<ControllerHarness> race(
      FutureOr<void> Function(ControllerHarness h) act, {
      GalleyLayout layout = const GalleyLayout(),
    }) async {
      final book = await _book(body: body);
      late _GatedIds gated;
      final h = _harness(
        layout: layout,
        wrap: (inner) => gated = _GatedIds(inner),
      );
      await h.openReady(book);
      await h.drain();
      expect(h.currentPage, const PageKey(0, 0, 0));
      final toc = h.controller.goToTocEntry(
        NavPoint(label: '', path: readerChapterPath(1), fragment: 'nota'),
      );
      await h.settle();
      expect(gated.calls, 1, reason: 'a busca do fragmento está no worker');
      await act(h);
      await h.drain();
      gated.gate.complete();
      await h.run(() => toc);
      await h.drain();
      return h;
    }

    /// O salto do sumário aconteceu: a página que mostra `#nota`.
    Future<void> expectJumped(ControllerHarness h) async {
      final node = await h.source.nodeOfId(1, 'nota');
      final paginator = readerPaginatorOf(h.controller)!;
      expect(h.currentPage!.spine, 1);
      expect(h.globalPage, paginator.pageOf(DocumentPosition(1, node!, 0)));
    }

    for (final (name, act) in <(String, Future<void> Function(ReaderSession))>[
      ('virada por gesto', (s) => s.turn(1, PageChangeOrigin.gesture)),
      (
        'arrasto relatado e virada',
        (s) {
          s.reportInteraction(InteractionKind.drag);
          return s.turn(1, PageChangeOrigin.gesture);
        },
      ),
      (
        'virada de acessibilidade',
        (s) => s.turn(1, PageChangeOrigin.accessibility),
      ),
    ]) {
      test('$name: o gesto vence, o salto é largado', () async {
        final h = await race((h) {
          unawaited(act(h.engine.session!));
          return h.drain().then((_) {
            expect(h.currentPage, const PageKey(0, 1, 0), reason: 'virou');
          });
        });
        expect(h.currentPage, const PageKey(0, 1, 0));
      });
    }

    for (final kind in [InteractionKind.drag, InteractionKind.scroll]) {
      test('${kind.name} relatado sozinho também larga o salto', () async {
        final h = await race((h) => h.engine.session!.reportInteraction(kind));
        expect(h.currentPage, const PageKey(0, 0, 0));
      });
    }

    test('ativação de link ou nota por acessibilidade não cancela', () async {
      // Os nós de link da semântica e a nota relatam `accessibility` antes
      // de ativar: não é um movimento da leitura (como o `tap` do dedo).
      final h = await race(
        (h) =>
            h.engine.session!.reportInteraction(InteractionKind.accessibility),
      );
      expect(
        h.events.whereType<ReaderInteraction>().map((e) => e.kind),
        contains(InteractionKind.accessibility),
        reason: 'a interação foi relatada',
      );
      await expectJumped(h);
    });

    for (final origin in [
      PageChangeOrigin.gesture,
      PageChangeOrigin.accessibility,
    ]) {
      test(
        'modo rolagem: a rolagem do usuário vence (${origin.name})',
        () async {
          final h = await race((h) {
            final session = h.engine.session!;
            final paginator = readerPaginatorOf(h.controller)!;
            if (origin == PageChangeOrigin.accessibility) {
              // Como a vista de rolagem: relata e depois informa o topo.
              session.reportInteraction(InteractionKind.accessibility);
            }
            session.focusScroll(
              paginator.positionOf(1),
              [PageKey(0, 1, session.generation)],
              origin: origin,
              moved: true,
            );
          }, layout: const GalleyLayout(mode: ReadingMode.scroll));
          expect(h.currentPage!.spine, 0);
        },
      );
    }

    test('modo rolagem: um relayout (sem movimento do usuário) não '
        'cancela', () async {
      final h = await race((h) {
        final session = h.engine.session!;
        final paginator = readerPaginatorOf(h.controller)!;
        session.focusScroll(
          paginator.positionOf(0),
          [PageKey(0, 0, session.generation)],
          origin: PageChangeOrigin.program,
          moved: false,
        );
      }, layout: const GalleyLayout(mode: ReadingMode.scroll));
      expect(h.currentPage!.spine, 1);
    });

    test('sem gesto, o salto acontece', () async {
      final h = await race((_) {});
      await expectJumped(h);
    });

    for (final kind in [
      InteractionKind.tap,
      InteractionKind.select,
      InteractionKind.speech,
      InteractionKind.key,
    ]) {
      test('${kind.name} durante a busca não cancela o salto', () async {
        final h = await race((h) => h.engine.session!.reportInteraction(kind));
        expect(
          h.events.whereType<ReaderInteraction>().map((e) => e.kind),
          contains(kind),
          reason: 'a interação foi relatada',
        );
        await expectJumped(h);
      });
    }

    test('um gesto antes do pedido não cancela', () async {
      final book = await _book(body: body);
      final h = _harness(wrap: _GatedIds.new);
      await h.openReady(book);
      await h.drain();
      await h.run(() => h.engine.session!.turn(1, PageChangeOrigin.gesture));
      expect(h.currentPage, const PageKey(0, 1, 0));
      final gated = h.source as _GatedIds;
      final toc = h.controller.goToTocEntry(
        NavPoint(label: '', path: readerChapterPath(1), fragment: 'nota'),
      );
      await h.settle();
      gated.gate.complete();
      await h.run(() => toc);
      await expectJumped(h);
    });

    test('outra chamada da API durante a busca continua vencendo', () async {
      final h = await race((h) {
        unawaited(h.controller.goToSpine(2));
      });
      expect(h.currentPage!.spine, 2);
    });

    test('sem fragmento não espera o worker: vai ao início do item', () async {
      final book = await _book(body: body);
      final h = _harness(wrap: _GatedIds.new);
      await h.openReady(book);
      await h.drain();
      await h.run(() => h.engine.session!.turn(1, PageChangeOrigin.gesture));
      await h.run(
        () => h.controller.goToTocEntry(
          NavPoint(label: '', path: readerChapterPath(2)),
        ),
      );
      expect((h.source as _GatedIds).calls, 0);
      expect(h.currentPage, const PageKey(2, 0, 0));
    });
  });

  test('controller sem livro: navegar e dispose não lançam', () async {
    final c = GalleyController();
    expect(c.value, ReaderState.initial);
    await c.next();
    await c.previous();
    await c.goToSpine(3);
    c.preferences = const ReaderPreferences(fontSize: Preference(1.5));
    c.layout = const GalleyLayout(mode: ReadingMode.spread);
    expect(c.layout.mode, ReadingMode.spread);
    c.dispose();
  });

  test('layoutConfigOf leva modo, margens, espaço e reservas', () {
    const l = GalleyLayout(
      mode: ReadingMode.spread,
      margins: PageInsets.all(10),
      spreadGap: 20,
      fallbackFamilies: ['A'],
    );
    final c = layoutConfigOf(l, 820, 600);
    expect(c.mode, ReadingMode.spread);
    expect(c.pageWidth, 400);
    expect(c.margins, const PageInsets.all(10));
    expect(c.fonts.fallbackFamilies, ['A']);
    expect(
      l,
      const GalleyLayout(
        mode: ReadingMode.spread,
        margins: PageInsets.all(10),
        spreadGap: 20,
        fallbackFamilies: ['A'],
      ),
    );
    expect(layoutConfigOf(const GalleyLayout(), 0, double.nan).pageWidth, 1);
  });
}
