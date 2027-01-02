// Consultas de uma posição qualquer no controller (issue #39): `progressOf`
// e `chapterOf`. Nunca um palpite antes da estimativa, o `href` acima do
// índice, `null` sem livro, a mesma conta do `ReaderState.progress` e nenhum
// efeito colateral.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;
import '../../../support/worker_faults.dart';
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

/// Capítulos de 100 linhas: 4 páginas cada (30 linhas por página).
Future<EpubBook> _book({int chapters = 3, int lines = 100}) =>
    readerBook(chapters: chapters, linesPerChapter: lines, css: kRigCss);

/// O início do capítulo [spine], com o `href` dele.
DocumentPosition _start(int spine) =>
    DocumentPosition(spine, 0, 0, href: readerChapterPath(spine));

/// Leitor cujas estatísticas (a estimativa) só saem quando [stats] completa.
ControllerHarness _harness({
  ReadingMode mode = ReadingMode.singlePage,
  Completer<void>? stats,
  ProbeChapterSource Function(ChapterSource inner)? wrap,
}) {
  final h = ControllerHarness(
    layout: GalleyLayout(mode: mode),
    wrap: wrap ?? (inner) => ProbeChapterSource(inner)..holdStats = stats,
  );
  addTearDown(h.close);
  return h;
}

/// Sonda que não entrega os capítulos em [held] até [gate] completar.
ProbeChapterSource _holding(
  ChapterSource inner,
  Set<int> held,
  Completer<void> gate, {
  Completer<void>? stats,
}) {
  final probe = ProbeChapterSource(inner)..holdStats = stats;
  for (final spine in held) {
    probe.holdChapter[spine] = gate;
  }
  return probe;
}

BookPaginator _paginator(ControllerHarness h) =>
    readerPaginatorOf(h.controller)!;

/// As duas consultas não respondem.
void _expectNothing(ControllerHarness h, DocumentPosition p) {
  expect(h.controller.progressOf(p), isNull);
  expect(h.controller.chapterOf(p), isNull);
}

void main() {
  group('progressOf: nunca um palpite', () {
    test('antes da estimativa: null, também na posição na tela e em capítulo '
        'adiante; com ela, o valor, e o controller notificou', () async {
      final stats = Completer<void>();
      final book = await _book(chapters: 6);
      final h = _harness(stats: stats);
      await h.openReady(book);
      final paginator = _paginator(h);
      expect(paginator.complete, isFalse);
      expect(paginator.index.pageCountOf(0), greaterThan(0));
      // Sem a regra, a conta daria páginas feitas ÷ páginas feitas = 1.
      expect(h.controller.progressOf(_start(5)), isNull);
      expect(h.controller.progressOf(_start(1)), isNull);
      expect(h.controller.progressOf(h.state.position!), isNull);

      final answers = <double?>[];
      h.controller.addListener(
        () => answers.add(h.controller.progressOf(_start(5))),
      );
      stats.complete();
      for (var i = 0; i < 200 && answers.nonNulls.isEmpty; i++) {
        await h.settle();
      }
      expect(answers.nonNulls, isNotEmpty);
      expect(paginator.complete, isFalse);
      final progress = h.controller.progressOf(_start(5))!;
      expect(progress, closeTo(5 / 6, 0.1));
      expect(answers.last, progress);
    });

    test(
      'antes da estimativa, value.progress só conta o que está paginado: 0 '
      'no começo de um capítulo do meio e longe do certo dentro dele',
      () async {
        final stats = Completer<void>();
        final book = await _book(chapters: 6);
        final h = _harness(stats: stats);
        await h.openReady(book, at: _start(3));
        expect(h.state.progress, 0);
        expect(h.controller.progressOf(h.state.position!), isNull);
        // Duas páginas adiante, sem esperar o fundo paginar o livro todo.
        for (var page = 1; page <= 2; page++) {
          unawaited(h.controller.next());
          await h.until(() => h.currentPage?.local == page);
        }
        expect(_paginator(h).complete, isFalse, reason: 'o cenário');
        // O certo, visto abaixo, é 14 de 24.
        expect((h.state.progress - 14 / 24).abs(), greaterThan(0.1));
        expect(h.controller.progressOf(h.state.position!), isNull);

        stats.complete();
        await h.drain();
        expect(h.controller.progressOf(h.state.position!), h.state.progress);
        expect(h.state.progress, closeTo(14 / 24, 0.05));
      },
    );

    test('estimativa que não muda o estado (o capítulo já passou dela): um '
        'aviso, uma vez só', () async {
      final stats = Completer<void>();
      final book = await readerBook(
        chapters: 1,
        css: '$kRigCss p { break-before: page; }',
        body: (_) => '<p>${wordsForLines(12)}</p>' * 400,
      );
      final h = _harness(stats: stats);
      await h.openReady(book);
      final paginator = _paginator(h);
      // 400 páginas de 12 linhas; a estimativa junta as linhas: 160.
      await h.until(() => paginator.index.pageCountOf(0) > 200);
      for (var i = 0; i < 20; i++) {
        await h.settle();
      }
      expect(paginator.complete, isFalse);
      expect(h.controller.progressOf(_start(0)), isNull);

      final state = h.state;
      final from = h.states.length;
      stats.complete();
      for (var i = 0; i < 100; i++) {
        await h.settle();
      }
      expect(h.controller.progressOf(_start(0)), 0);
      expect(h.states.skip(from), [state]);

      // Depois dela, só os avisos de estado novo.
      await h.drain();
      expect(h.state.layoutComplete, isTrue);
      for (var i = from + 1; i < h.states.length; i++) {
        expect(h.states[i], isNot(h.states[i - 1]), reason: 'aviso $i');
      }
    });

    test('estimativa que muda o estado: nenhum aviso repetido', () async {
      final stats = Completer<void>();
      final h = _harness(stats: stats);
      await h.openReady(await _book(chapters: 6));
      final from = h.states.length;
      stats.complete();
      await h.drain();
      expect(h.states.length, greaterThan(from));
      for (var i = from; i < h.states.length; i++) {
        expect(h.states[i], isNot(h.states[i - 1]), reason: 'aviso $i');
      }
    });

    test('livro todo paginado sem estimativa: exato', () async {
      final stats = Completer<void>();
      final book = await _book();
      final h = _harness(stats: stats);
      await h.openReady(book);
      await h.drain();
      expect(h.state.layoutComplete, isTrue);
      expect(h.controller.progressOf(_start(0)), 0);
      expect(h.controller.progressOf(_start(1)), 4 / 12);
      expect(h.controller.progressOf(_start(2)), 8 / 12);
      stats.complete();
    });

    test('capítulo ainda não paginado: o começo dele, qualquer que seja a '
        'posição', () async {
      final gate = Completer<void>();
      final book = await _book(chapters: 4);
      final h = _harness(wrap: (inner) => _holding(inner, {2}, gate));
      await h.openReady(book);
      for (var i = 0; i < 50; i++) {
        await h.settle();
      }
      expect(_paginator(h).index.pageCountOf(2), 0);
      final start = h.controller.progressOf(_start(2))!;
      expect(start, inExclusiveRange(0, 1));
      expect(
        h.controller.progressOf(
          DocumentPosition(2, 5, 900, href: readerChapterPath(2)),
        ),
        start,
      );
      gate.complete();
    });

    test('repaginação: pela estimativa reescalada; sem estimativa, null até '
        'o livro estar todo paginado', () async {
      for (final estimated in [true, false]) {
        final stats = Completer<void>();
        if (estimated) stats.complete();
        final book = await _book(chapters: 6);
        final h = _harness(stats: stats);
        await h.openReady(book);
        await h.drain();
        final before = h.controller.progressOf(_start(5))!;
        expect(before, 20 / 24);

        final answers = <(bool, double?)>[];
        void ask() => answers.add((
          _paginator(h).complete,
          h.controller.progressOf(_start(5)),
        ));
        h.controller.addListener(ask);
        h.controller.engineAttach(448, 400);
        for (var i = 0; i < 400; i++) {
          await h.settle();
          ask();
          if (answers.any((a) => !a.$1) && h.state.layoutComplete) break;
          await h.driver.pump();
        }
        final during = [
          for (final (complete, p) in answers)
            if (!complete) p,
        ];
        expect(during, isNotEmpty, reason: 'estimativa: $estimated');
        expect(
          during,
          everyElement(estimated ? closeTo(5 / 6, 0.1) : isNull),
          reason: 'estimativa: $estimated',
        );
        await h.drain();
        expect(h.state.layoutComplete, isTrue);
        expect(h.controller.progressOf(_start(5)), closeTo(5 / 6, 0.05));
        if (!estimated) stats.complete();
      }
    });
  });

  group('progressOf: a conta do ReaderState.progress', () {
    for (final mode in [ReadingMode.singlePage, ReadingMode.spread]) {
      test('${mode.name}: progressOf(value.position) == value.progress em '
          'cada vista', () async {
        final book = await _book();
        final h = _harness(mode: mode);
        await h.openReady(book, width: mode == ReadingMode.spread ? 896 : 448);
        // Já com a estimativa e o livro por paginar, e depois completo.
        await h.until(() => h.controller.progressOf(_start(2)) != null);
        expect(h.controller.progressOf(h.state.position!), h.state.progress);
        await h.drain();
        var views = 0;
        while (true) {
          views++;
          expect(
            h.controller.progressOf(h.state.position!),
            h.state.progress,
            reason: 'vista $views',
          );
          expect(h.controller.chapterOf(h.state.position!), h.state.chapter);
          if (h.state.isLastPage) break;
          await h.run(h.controller.next);
        }
        expect(views, mode == ReadingMode.spread ? 6 : 12);
        expect(h.state.progress, lessThan(1));
      });
    }

    test('lado a lado: posição na 2ª página do par dá uma página a mais que '
        'o estado', () async {
      final book = await _book();
      final h = _harness(mode: ReadingMode.spread);
      await h.openReady(book, width: 896);
      await h.drain();
      final second = _paginator(h).positionOf(1);
      expect(h.state.progress, 0);
      expect(h.controller.progressOf(second), 1 / 12);
    });

    test(
      'rolagem: igual ao estado no topo de cada faixa e no meio dela',
      () async {
        final book = await _book();
        final h = _harness(mode: ReadingMode.scroll);
        await h.openReady(book);
        await h.drain();
        final session = h.engine.session!;
        final paginator = _paginator(h);
        expect(paginator.complete, isTrue);
        expect(h.controller.progressOf(h.state.position!), h.state.progress);
        for (var n = 0; n < paginator.index.length; n++) {
          final top = paginator.positionOf(n);
          final local = n - paginator.index.firstPageOfChapter(top.spineIndex);
          for (final p in [
            top,
            DocumentPosition(top.spineIndex, top.node, top.offset + 3),
          ]) {
            session.focusScroll(
              p,
              [PageKey(top.spineIndex, local, session.generation)],
              origin: PageChangeOrigin.gesture,
              moved: true,
            );
            await h.settle();
            expect(h.state.position, p);
            expect(
              h.controller.progressOf(h.state.position!),
              h.state.progress,
            );
            expect(h.controller.chapterOf(h.state.position!), h.state.chapter);
          }
        }
      },
    );

    test('nunca diminui ao avançar a posição; a última página fica abaixo '
        'de 1', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final paginator = _paginator(h);
      var last = -1.0;
      for (var n = 0; n < paginator.index.length; n++) {
        final p = paginator.positionOf(n);
        for (final offset in [0, 1, 40]) {
          final progress = h.controller.progressOf(
            DocumentPosition(p.spineIndex, p.node, p.offset + offset),
          )!;
          expect(progress, greaterThanOrEqualTo(last));
          last = progress;
        }
      }
      expect(last, 11 / 12);
    });

    test('abrindo no meio de um capítulo longo: o estado nunca diz 1 '
        'enquanto a paginação não chega lá', () async {
      final stats = Completer<void>();
      final book = await _book(chapters: 1, lines: 900);
      final h = _harness(stats: stats);
      await h.openReady(
        book,
        at: DocumentPosition(0, 1 << 20, 0, href: readerChapterPath(0)),
      );
      expect(h.states, isNotEmpty);
      for (final s in h.states) {
        expect(s.progress, lessThan(1), reason: '$s');
      }
      stats.complete();
    });

    for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
      test('${mode.name}: último capítulo vazio dá a última página, abaixo '
          'de 1, onde o goTo para', () async {
        final book = await readerBook(
          chapters: 4,
          css: kRigCss,
          body: (i) => i.isEven ? '<p>${wordsForLines(100)}</p>' : '',
        );
        final h = _harness(mode: mode);
        await h.openReady(book);
        await h.drain();
        expect(_paginator(h).index.length, 8);
        expect(_paginator(h).index.pageCountOf(3), 0);
        expect(h.controller.progressOf(_start(3)), 7 / 8);
        // Vazio no meio: o começo do capítulo seguinte.
        expect(h.controller.progressOf(_start(1)), 4 / 8);
        await h.run(() => h.controller.goTo(_start(3)));
        // Na rolagem, o progresso é o do topo visível: a última faixa não
        // chega a ele, porque o livro acaba.
        final scroll = mode == ReadingMode.scroll;
        expect(h.state.progress, (scroll ? 6 : 7) / 8);
        expect(h.controller.progressOf(h.state.position!), h.state.progress);
        expect(h.controller.progressOf(h.state.resumePosition!), 7 / 8);
      });
    }

    test('capítulo indisponível: o progresso do aviso', () async {
      final book = await _book(chapters: 4);
      final h = ControllerHarness(
        sourceFactory: (b, _, _) => FaultChapterSource.open(
          b,
          FaultPlan()..crashOn(1, times: 2),
          ManualSupervisorClock(),
        ),
      );
      addTearDown(h.close);
      await h.openReady(book);
      await h.drain();
      expect(_paginator(h).index.pageCountOf(1), 1);
      expect(h.state.layoutComplete, isTrue);
      expect(h.controller.progressOf(_start(1)), 4 / 13);
      expect(
        h.controller.progressOf(
          DocumentPosition(1, 7, 30, href: readerChapterPath(1)),
        ),
        4 / 13,
      );
      expect(h.controller.chapterOf(_start(1))!.spineIndex, 1);
    });
  });

  group('chapterOf', () {
    test(
      'capítulo adiante, antes da estimativa, com a entrada do sumário',
      () async {
        final stats = Completer<void>();
        final book = await readerTocBook(chapters: 4);
        final h = _harness(stats: stats);
        await h.openReady(book);
        final chapter = h.controller.chapterOf(_start(3))!;
        expect(chapter.spineIndex, 3);
        expect(chapter.item, same(book.spine.items[3]));
        expect(chapter.tocEntry!.label, 'Capítulo 4');
        expect(h.state.chapter!.spineIndex, 0);
        stats.complete();
      },
    );

    /// Cada arquivo tem `a` no alto e `b` 20 linhas abaixo.
    Future<EpubBook> anchors(int files) => tocBook(
      [
        for (var i = 0; i < files; i++)
          '<h2 id="a">A</h2><p>${wordsForLines(20)}</p>'
              '<h2 id="b">B</h2><p>${wordsForLines(100)}</p>',
      ],
      css: kRigCss,
      toc: [
        for (var i = 0; i < files; i++) ...[
          tocItem('$i.a', 'ch$i.xhtml#a'),
          tocItem('$i.b', 'ch$i.xhtml#b'),
        ],
      ].join(),
    );

    test('o capítulo do texto exato: no alto da página em que o seguinte '
        'começa, ainda o anterior', () async {
      final h = _harness();
      await h.openReady(await anchors(1));
      await h.drain();
      await h.run(h.controller.next);
      await h.run(h.controller.previous);
      final top = h.state.position!;
      // `a` e `b` começam nesta página.
      expect(h.state.chapter!.tocEntry!.label, '0.a');
      final b = (await h.source.nodeOfId(0, 'b'))!;
      String? at(int node) =>
          h.controller.chapterOf(DocumentPosition(0, node, 0))!.tocEntry?.label;
      expect(at(top.node), '0.a');
      expect(at(b - 1), '0.a');
      expect(at(b), '0.b');
    });

    for (final anchored in [false, true]) {
      test('nenhuma das duas navega, emite, notifica, diagnostica ou pede ao '
          'worker${anchored ? ' (livro de âncoras)' : ''}', () async {
        final book = await (anchored ? anchors(4) : _book(chapters: 4));
        final h = _harness();
        await h.openReady(book);
        await h.drain();
        final state = h.state;
        final page = h.currentPage;
        int count() =>
            h.states.length +
            h.events.length +
            h.sink.diagnostics.length +
            h.source.chapterCalls.length +
            h.source.focusCalls.length +
            h.source.statsCalls +
            h.source.searchCalls.length +
            h.source.colorsCalls.length +
            h.source.matchQuotesCalls.length;
        final before = count();
        for (final p in [
          _start(3),
          const DocumentPosition(2, 4, 10),
          const DocumentPosition(1, 0, 0, href: 'x.xhtml'),
          const DocumentPosition(99, 0, 0),
          const DocumentPosition(1, -1, -1),
        ]) {
          h.controller
            ..progressOf(p)
            ..chapterOf(p);
        }
        expect(h.driver.hasUrgent, isFalse);
        await h.drain();
        expect(count(), before);
        expect(h.state, same(state));
        expect(h.currentPage, page);
      });
    }
  });

  group('de que capítulo é a posição', () {
    test('o href vence o índice; href desconhecido e índice fora do livro '
        'dão null', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      final moved = DocumentPosition(0, 0, 0, href: readerChapterPath(2));
      expect(h.controller.chapterOf(moved)!.spineIndex, 2);
      expect(h.controller.progressOf(moved), 8 / 12);
      final far = DocumentPosition(99, 0, 0, href: readerChapterPath(1));
      expect(h.controller.chapterOf(far)!.spineIndex, 1);
      expect(h.controller.progressOf(far), 4 / 12);
      for (final p in const [
        DocumentPosition(1, 0, 0, href: 'OEBPS/outro.xhtml'),
        DocumentPosition(1, 0, 0, href: ''),
        DocumentPosition(3, 0, 0),
        DocumentPosition(-1, 0, 0),
      ]) {
        _expectNothing(h, p);
      }
      // Sem href, vale o índice.
      const plain = DocumentPosition(2, 0, 0);
      expect(h.controller.chapterOf(plain)!.spineIndex, 2);
      expect(h.controller.progressOf(plain), 8 / 12);
    });

    test('nó ou deslocamento negativo: o começo do capítulo, como em goTo; '
        'além do fim: a última página dele', () async {
      final book = await _book();
      final h = _harness();
      await h.openReady(book);
      await h.drain();
      expect(
        h.controller.progressOf(const DocumentPosition(1, -3, -8)),
        4 / 12,
      );
      expect(
        h.controller.progressOf(const DocumentPosition(1, 1 << 30, 0)),
        7 / 12,
      );
    });

    test(
      'mesmo arquivo duas vezes no spine: vale o índice que tem o href',
      () async {
        final book = await EpubBook.fromBytes(
          buildEpub({
            readerStylePath: kRigCss,
            for (var i = 0; i < 2; i++)
              readerChapterPath(i): readerChapter(
                '<p>${wordsForLines(100)}</p>',
              ),
            'OEBPS/content.opf': opf3(
              manifest:
                  '<item id="css" href="style.css" media-type="text/css"/>'
                  '<item id="c0" href="ch0.xhtml" '
                  'media-type="application/xhtml+xml"/>'
                  '<item id="c1" href="ch1.xhtml" '
                  'media-type="application/xhtml+xml"/>',
              spine:
                  '<itemref idref="c0"/><itemref idref="c1"/>'
                  '<itemref idref="c0"/>',
            ),
          }),
        );
        final h = _harness();
        await h.openReady(book);
        await h.drain();
        await h.run(() => h.controller.goToSpine(2));
        expect(h.state.position!.spineIndex, 2);
        expect(h.state.position!.href, readerChapterPath(0));
        expect(h.controller.chapterOf(h.state.position!), h.state.chapter);
        expect(h.controller.progressOf(h.state.position!), h.state.progress);
        expect(h.state.progress, 8 / 12);
      },
    );
  });

  group('sem livro aberto', () {
    test('sem livro, abrindo (sem e com tamanho), fechado por outro open e '
        'descartado: null, sem lançar', () async {
      final gate = Completer<void>();
      final stats = Completer<void>()..complete();
      final h = _harness(
        wrap: (inner) => _holding(inner, {0}, gate, stats: stats),
      );
      _expectNothing(h, _start(0));

      // Sem tamanho: a abertura espera.
      final first = await _book();
      await h.controller.open(first);
      expect(h.state.status, isA<ReaderOpening>());
      _expectNothing(h, _start(0));

      // O worker existe e a estimativa chegou, mas não há página na tela.
      h.controller.engineAttach(448, 624);
      for (var i = 0; i < 50; i++) {
        await h.settle();
      }
      expect(h.sources, hasLength(1));
      expect(h.state.status, isA<ReaderOpening>());
      _expectNothing(h, _start(1));

      gate.complete();
      await h.untilReady();
      await h.drain();
      expect(h.controller.chapterOf(_start(1)), isNotNull);
      expect(h.controller.progressOf(_start(1)), 4 / 12);

      // Outro livro abrindo: o anterior já não responde.
      final opening = h.controller.open(await _book(chapters: 2));
      _expectNothing(h, _start(1));
      await h.untilReady();
      await opening;
      await h.drain();
      expect(h.controller.progressOf(_start(1)), 4 / 8);
      expect(h.controller.chapterOf(_start(2)), isNull);

      h.controller.dispose();
      _expectNothing(h, _start(0));
    });

    test('ReaderFailed com a sessão criada e nenhuma página: null', () async {
      final gate = Completer<void>();
      final h = _harness(wrap: (inner) => _holding(inner, {0}, gate));
      h.controller.engineAttach(448, 624);
      unawaited(h.controller.open(await _book()));
      for (var i = 0; i < 50; i++) {
        await h.settle();
      }
      expect(h.state.status, isA<ReaderOpening>());
      await crashUntilFailed(h.inners.single, h.settle);
      for (var i = 0; i < 50; i++) {
        await h.settle();
      }
      expect(h.state.status, isA<ReaderFailed>());
      _expectNothing(h, _start(1));
      gate.complete();
    });

    test('ReaderFailed ao abrir: null', () async {
      final h = ControllerHarness(failSource: const NotAnEpubException('x'));
      addTearDown(h.close);
      await h.openReady(await _book());
      expect(h.state.status, isA<ReaderFailed>());
      _expectNothing(h, _start(0));
    });

    test(
      'ReaderFailed depois de pronto: segue respondendo, como o estado',
      () async {
        final h = _harness();
        await h.openReady(await _book());
        await h.drain();
        await h.run(h.controller.next);
        await crashUntilFailed(h.inners.single, h.settle);
        await h.drain();
        expect(h.state.status, isA<ReaderFailed>());
        expect(h.state.progress, 1 / 12);
        expect(h.controller.progressOf(h.state.position!), h.state.progress);
        expect(h.controller.progressOf(_start(2)), 8 / 12);
        expect(h.controller.chapterOf(_start(2))!.spineIndex, 2);
      },
    );
  });

  test(
    'preferências trocadas sem repaginar (tema): a resposta não muda',
    () async {
      final h = _harness();
      await h.openReady(await _book());
      await h.drain();
      h.controller.preferences = const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF000000,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      );
      for (var i = 0; i < 100; i++) {
        expect(h.controller.progressOf(_start(1)), 4 / 12);
        await h.settle();
        await h.driver.pump();
      }
    },
  );
}
