// Spec SP6 §8.14.4: `reconfigure` e `page(n)` fatiados pelo orçamento do
// quadro e páginas retidas por dono (Task 11).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';

const LayoutConfig _config = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

const String _css16 = 'body{margin:0} p{margin:0}';
const String _css24 = 'body{margin:0} p{margin:0;font-size:24px}';

/// Capítulo de [paragraphs] parágrafos de [lines] linhas (em 16 px).
TestChapter _chapter(int paragraphs, int lines, {String css = _css16}) =>
    chapter(
      List.filled(paragraphs, '<p>${wordsForLines(lines)}</p>').join(),
      css: css,
    );

/// Livro: capítulos e um provedor que registra os pedidos.
final class _Book {
  _Book(this.chapters);

  final List<TestChapter> chapters;
  final List<int> calls = [];
  final List<int> summaryCalls = [];

  /// Se dado, o provedor espera por ele (depois de registrar o pedido).
  Completer<void>? gate;

  Future<ChapterInput> provide(int spine) async {
    calls.add(spine);
    await gate?.future;
    final c = chapters[spine];
    return ChapterInput(document: c.document, styled: c.styled);
  }

  Future<ChapterSummary> summarize(int spine) async {
    summaryCalls.add(spine);
    final c = chapters[spine];
    return ChapterSummary.of(
      ChapterInput(document: c.document, styled: c.styled),
    );
  }
}

/// Medidor com relógio (1 µs por caractere) que acompanha os parágrafos
/// vivos e lança `StateError` no uso depois do descarte.
final class _Tracking implements TextMeasurer {
  _Tracking(this.clock)
    : inner = FakeTextMeasurer(clock: clock, microsPerChar: 1);

  final FakeClock clock;
  final FakeTextMeasurer inner;
  int live = 0;
  int disposed = 0;

  int get layoutCalls => inner.layoutCalls;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    live++;
    return _Tracked(this, inner.layout(spec, width));
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    final p = previous as _Tracked;
    p.check();
    p.gone = true;
    return _Tracked(this, inner.relayout(p.inner, width));
  }
}

final class _Tracked implements MeasuredParagraph {
  _Tracked(this.owner, this.inner);

  final _Tracking owner;
  final MeasuredParagraph inner;
  bool gone = false;

  void check() {
    if (gone) throw StateError('parágrafo usado depois do descarte');
  }

  @override
  ParagraphSpec get spec => (this..check()).inner.spec;
  @override
  int offsetAt(double x, double y) => (this..check()).inner.offsetAt(x, y);
  @override
  List<LayoutRect> boxesFor(int start, int end) =>
      (this..check()).inner.boxesFor(start, end);
  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      (this..check()).inner.wordBoundaryAt(offset);
  @override
  double get width => (this..check()).inner.width;
  @override
  double get height => (this..check()).inner.height;
  @override
  int get lineCount => (this..check()).inner.lineCount;
  @override
  LineInfo lineAt(int index) => (this..check()).inner.lineAt(index);
  @override
  int lineNumberAt(int offset) => (this..check()).inner.lineNumberAt(offset);
  @override
  List<LayoutRect> get placeholderBoxes =>
      (this..check()).inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes =>
      (this..check()).inner.paintedPlaceholderBoxes;
  @override
  double get minIntrinsicWidth => (this..check()).inner.minIntrinsicWidth;
  @override
  double get maxIntrinsicWidth => (this..check()).inner.maxIntrinsicWidth;

  @override
  void dispose() {
    check();
    gone = true;
    owner
      ..live -= 1
      ..disposed += 1;
  }
}

BookPaginator _paginator(
  _Book book,
  TextMeasurer measurer,
  FakeClock clock, {
  bool summaries = false,
  Completer<void> Function()? imageGate,
}) => BookPaginator(
  chapterCount: book.chapters.length,
  provider: book.provide,
  measurer: measurer,
  config: _config,
  resources: (_) async => null,
  imageSizes: (paths, resources) async {
    await imageGate?.call().future;
    return resolveImageSizes(paths, resources);
  },
  clock: clock,
  summaries: summaries ? book.summarize : null,
);

Future<void> _finish(
  BookPaginator p, {
  DocumentPosition target = const DocumentPosition(0, 0, 0),
}) async {
  for (var i = 0; i < 100000; i++) {
    if (await p.step(target: target, budgetMicros: 1 << 30) ==
        LayoutStep.complete) {
      return;
    }
  }
  fail('a paginação não termina');
}

/// Primeiro nó de texto do corpo do capítulo [c].
int _firstText(TestChapter c) {
  final t = c.document.tree;
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) == NodeKind.text && t.textOf(n).contains('aaaa')) {
      return n;
    }
  }
  fail('sem texto');
}

/// Nó de texto do [k]-ésimo parágrafo do capítulo [c].
int _textOf(TestChapter c, int k) {
  final t = c.document.tree;
  var seen = 0;
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) != NodeKind.text || !t.textOf(n).contains('aaaa')) {
      continue;
    }
    if (seen++ == k) return n;
  }
  fail('sem o parágrafo $k');
}

bool _shows(PageContent page, DocumentPosition pos) {
  for (final s in page.positions) {
    if (s.node != pos.node) continue;
    if (!(s.rect.bottom > page.clip.top + 0.01 &&
        s.rect.top < page.clip.bottom - 0.01)) {
      continue;
    }
    if (pos.offset >= s.start && pos.offset < s.end) return true;
  }
  return false;
}

List<(int, int, double, double)> _textItems(PageContent page) => [
  for (final i in page.items.whereType<TextLinesItem>())
    (i.firstLine, i.lineCount, i.dx, i.dy),
];

/// Toca em tudo de [page] que o render usa (lança `StateError` se algum
/// parágrafo foi descartado).
void _touch(PageContent page) {
  for (final p in page.paragraphs) {
    p.spec;
    for (var l = 0; l < p.lineCount; l++) {
      p.lineAt(l);
    }
    p.boxesFor(0, p.spec.text.length);
  }
}

/// Quadros de 4.000 µs até a página de [target] estar pronta, como o
/// agendador: `step` enquanto a página não se sabe (ou a janela não está
/// pronta); depois, `preparePage` (página já no índice, fora da memória).
/// Cada quadro fica no orçamento; [frame] roda antes de cada um. Devolve a
/// página.
Future<PageContent> _stepTo(
  BookPaginator p,
  FakeClock clock,
  DocumentPosition target, {
  void Function()? frame,
}) async {
  var ready = LayoutStep.progressed;
  for (var i = 0; i < 100000; i++) {
    frame?.call();
    final n = p.pageOf(target);
    if (n != null) {
      final page = p.pageIfReady(n);
      if (page != null) return page;
    }
    final before = clock.elapsedMicros;
    if (n == null || ready == LayoutStep.progressed) {
      ready = await p.step(target: target, budgetMicros: 4000);
    } else {
      final page = await p.preparePage(n);
      if (page != null) return page;
    }
    expect(clock.elapsedMicros - before, lessThanOrEqualTo(4000));
  }
  fail('a página do alvo não sai');
}

void main() {
  group('reconfigure fatiado', () {
    test('não mede; os passos seguintes (≤ 4.000 µs) fazem a página de '
        'keep, que a mostra', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(1, 300)];
      final big = [for (var i = 0; i < 5; i++) _chapter(1, 300, css: _css24)];
      final book = _Book(chapters);
      final p = _paginator(book, m, clock);
      await _finish(p);
      final node = _firstText(chapters[2]);
      final keep = DocumentPosition(2, node, 150 * 50 + 7);
      final calls = m.layoutCalls;
      await p.reconfigure(provider: _Book(big).provide, keep: keep);
      expect(m.layoutCalls, calls, reason: 'reconfigure não mede');
      expect(p.pageOf(keep), isNull);
      final page = await _stepTo(p, clock, keep);
      expect(_shows(page, keep), isTrue);
      expect(p.budgetOverruns, 0);
    });

    test('a página retida antes do reconfigure fica usável até a nova '
        'existir; trocá-la pela nova descarta a antiga', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(30, 10)];
      final big = [for (var i = 0; i < 5; i++) _chapter(30, 10, css: _css24)];
      final p = _paginator(_Book(chapters), m, clock);
      final keep = DocumentPosition(3, _textOf(chapters[3], 12), 20);
      final old = await _stepTo(p, clock, keep);
      final owner = Object();
      p.retain(owner, old);
      await p.reconfigure(provider: _Book(big).provide, keep: keep);
      final now = await _stepTo(p, clock, keep, frame: () => _touch(old));
      expect(_shows(now, keep), isTrue);
      p.retain(owner, now);
      _touch(now);
      expect(() => _touch(old), throwsStateError);
    });

    test('com resumos: reconfigure com provedor novo pede resumos (não '
        'capítulos) antes do de keep', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(1, 300)];
      final book = _Book(chapters);
      final p = _paginator(book, m, clock, summaries: true);
      await _finish(p);
      final fresh = _Book(chapters);
      const keep = DocumentPosition(4, 0, 0);
      await p.reconfigure(
        provider: fresh.provide,
        summaries: fresh.summarize,
        keep: keep,
      );
      expect(fresh.calls, isEmpty);
      expect(book.summaryCalls, isEmpty);
      // Exatamente os capítulos até o de keep, cada um uma vez.
      expect(fresh.summaryCalls, [0, 1, 2, 3, 4]);
      // Do cache: a página de keep já se sabe.
      expect(p.pageOf(keep), 40);
    });

    test('com resumos e cache vazio: reconfigure pede só o resumo do '
        'capítulo de keep (nada a restaurar antes dele)', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(1, 300)];
      final book = _Book(chapters);
      final p = _paginator(book, m, clock, summaries: true);
      final fresh = _Book(chapters);
      const keep = DocumentPosition(4, 0, 0);
      await p.reconfigure(
        provider: fresh.provide,
        summaries: fresh.summarize,
        keep: keep,
      );
      expect(fresh.calls, isEmpty);
      // Os capítulos 0..3 nunca foram paginados: o cache deles está vazio,
      // e um resumo (parse + cascata no worker) não restauraria nada.
      expect(fresh.summaryCalls, [4]);
      const wide = LayoutConfig(viewportWidth: 600, viewportHeight: 800);
      await p.reconfigure(config: wide, keep: keep);
      expect(fresh.summaryCalls, [4]);
      final page = await _stepTo(p, clock, keep);
      expect(page.start.spineIndex, 4);
    });

    test('provedor novo sem resumos novos: os antigos são descartados e o '
        'layout do estilo antigo não volta do cache', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(1, 300)];
      final big = _Book([
        for (var i = 0; i < 5; i++) _chapter(1, 300, css: _css24),
      ]);
      final book = _Book(chapters);
      final p = _paginator(book, m, clock, summaries: true);
      await _finish(p);
      const keep = DocumentPosition(4, 0, 0);
      await p.reconfigure(provider: big.provide, keep: keep);
      expect(book.summaryCalls, isEmpty);
      expect(big.calls, [0, 1, 2, 3, 4]);
      for (var c = 0; c < 5; c++) {
        expect(p.index.isStarted(c), isFalse, reason: 'capítulo $c');
      }
      expect(p.pageOf(keep), isNull);
    });

    test('três reconfigure seguidos sem esperar: vale o último; sem '
        'exceção nem vazamento', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(30, 10)];
      final big = [for (var i = 0; i < 5; i++) _chapter(30, 10, css: _css24)];
      final p = _paginator(_Book(chapters), m, clock);
      final keep = DocumentPosition(1, _textOf(chapters[1], 20), 0);
      await _stepTo(p, clock, keep);
      const wide = LayoutConfig(viewportWidth: 600, viewportHeight: 800);
      final pending = [
        p.reconfigure(provider: _Book(big).provide, keep: keep),
        p.reconfigure(config: wide, keep: keep),
        p.reconfigure(provider: _Book(chapters).provide, keep: keep),
        p.step(target: keep),
      ];
      await Future.wait(pending);
      expect(p.config, wide);
      final page = await _stepTo(p, clock, keep);
      expect(_shows(page, keep), isTrue);
      // Tudo solto: um reconfigure descarta o que a janela guarda.
      await p.reconfigure(keep: keep);
      expect(m.live, 0);
    });
  });

  group('preparePage', () {
    test('reconfigure pedido enquanto o job espera o provedor: null', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 3; i++) _chapter(30, 10)];
      final book = _Book(chapters);
      final p = _paginator(book, m, clock);
      await _finish(p);
      final n = p.index.firstPageOfChapter(2) + 1;
      book.gate = Completer<void>();
      final calls = book.calls.length;
      final got = p.preparePage(n, budgetMicros: 1 << 30);
      while (book.calls.length == calls) {
        await Future<void>.delayed(Duration.zero);
      }
      // O job está dentro do `_prepare`.
      final re = p.reconfigure(keep: const DocumentPosition(0, 0, 0));
      book.gate!.complete();
      expect(await got, isNull);
      await re;
    });

    // O refazer usa os tamanhos do primeiro layout e só pede a imagem de um
    // capítulo que voltou do cache sem ela: a ilegível é esquecida na
    // repaginação.
    for (final (how, fails) in [('a resposta', false), ('a falha', true)]) {
      for (final close in [false, true]) {
        test(
          '${close ? 'paginador descartado' : 'reconfigure pedido'} enquanto '
          'o job espera os recursos do refazer, antes d$how: '
          '${close ? 'nada vaza' : 'null'}',
          () async {
            final clock = FakeClock();
            final m = _Tracking(clock);
            final chapters = [
              for (var i = 0; i < 3; i++)
                chapter(
                  '<img src="a$i.png" alt="Mapa"/>'
                  '${'<p>${wordsForLines(10)}</p>' * 30}',
                  css: _css16,
                ),
            ];
            Completer<void>? gate;
            var asked = 0;
            final p = _paginator(
              _Book(chapters),
              m,
              clock,
              imageGate: () {
                asked++;
                return gate ?? (Completer<void>()..complete());
              },
            );
            const keep = DocumentPosition(0, 0, 0);
            await _finish(p);
            expect(asked, 3, reason: 'controle: um pedido por capítulo');
            final n = p.index.firstPageOfChapter(2) + 1;
            // Refazer no mesmo layout não pede nada.
            expect(await p.preparePage(n, budgetMicros: 1 << 30), isNotNull);
            expect(asked, 3);
            await p.reconfigure(keep: keep);
            expect(p.complete, isTrue, reason: 'controle: tudo do cache');
            gate = Completer<void>();
            final got = p.preparePage(n, budgetMicros: 1 << 30);
            await pumpEventQueue();
            // O job está dentro do `_replay` (`_ensureResources`).
            expect(asked, 4, reason: 'controle: o pedido está em voo');
            Future<void>? re;
            if (close) {
              p.dispose();
            } else {
              re = p.reconfigure(keep: keep);
            }
            if (fails) {
              gate.completeError(const CorruptArchiveException('disco'));
            } else {
              gate.complete();
            }
            final page = await got;
            if (!close) expect(page, isNull);
            await re;
            await pumpEventQueue();
            expect(asked, 4, reason: 'sem repetição');
            expect(m.live, 0);
          },
        );
      }
    }

    test('página 200 fora da janela em fatias ≤ 4.000 µs: as mesmas linhas '
        'que page(200) num paginador gêmeo', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(130, 10)];
      final p = _paginator(_Book(chapters), m, clock);
      await _finish(p);
      expect(p.index.length, greaterThan(200));
      expect(p.pageIfReady(200), isNull);
      PageContent? got;
      var slices = 0;
      while (got == null) {
        final before = clock.elapsedMicros;
        got = await p.preparePage(200);
        slices++;
        expect(clock.elapsedMicros - before, lessThanOrEqualTo(4000));
        expect(slices, lessThan(10000));
      }
      expect(slices, greaterThan(2));
      expect(identical(p.pageIfReady(200), got), isTrue);
      final twinClock = FakeClock();
      final twin = _paginator(
        _Book(chapters),
        FakeTextMeasurer(clock: twinClock),
        twinClock,
      );
      await _finish(twin);
      final expected = await twin.page(200);
      expect(_textItems(got), _textItems(expected));
      expect(got.start, expected.start);
    });

    test('body com margem (Task 16b): refazer o capítulo da página 200 '
        'em fatias ≤ orçamento + uma unidade, as mesmas linhas', () async {
      const css = 'body{margin:1em} p{margin:0}';
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [
        for (var i = 0; i < 5; i++) _chapter(130, 10, css: css),
      ];
      // Uma unidade: o maior parágrafo (todos iguais).
      final unit = wordsForLines(10).length;
      final p = _paginator(_Book(chapters), m, clock);
      await _finish(p);
      expect(p.index.length, greaterThan(200));
      expect(p.pageIfReady(200), isNull);
      PageContent? got;
      var slices = 0;
      while (got == null) {
        final before = clock.elapsedMicros;
        got = await p.preparePage(200);
        slices++;
        expect(clock.elapsedMicros - before, lessThanOrEqualTo(4000 + unit));
        expect(slices, lessThan(10000));
      }
      final twinClock = FakeClock();
      final twin = _paginator(
        _Book(chapters),
        FakeTextMeasurer(clock: twinClock),
        twinClock,
      );
      await _finish(twin);
      final expected = await twin.page(200);
      expect(_textItems(got), _textItems(expected));
      expect(got.start, expected.start);
    });

    test(
      'pedido antes de um reconfigure: null (vale o último pedido)',
      () async {
        final clock = FakeClock();
        final m = _Tracking(clock);
        final chapters = [for (var i = 0; i < 3; i++) _chapter(30, 10)];
        final p = _paginator(_Book(chapters), m, clock);
        await _finish(p);
        final stale = p.preparePage(5, budgetMicros: 1 << 30);
        final re = p.reconfigure(keep: const DocumentPosition(0, 0, 0));
        expect(await stale, isNull);
        await re;
        // Depois do reconfigure, página fora do índice: null, sem exceção.
        expect(await p.preparePage(1 << 20), isNull);
        expect(p.pageIfReady(1 << 20), isNull);
      },
    );

    test('50 passos e pedidos sem esperar, alvo longe no meio da '
        'repaginação: sem exceção, vale o último alvo', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(30, 10)];
      final big = [for (var i = 0; i < 5; i++) _chapter(30, 10, css: _css24)];
      final p = _paginator(_Book(chapters), m, clock);
      final start = DocumentPosition(0, _textOf(chapters[0], 0), 0);
      await _stepTo(p, clock, start);
      final pending = <Future<Object?>>[];
      for (var i = 0; i < 50; i++) {
        final t = DocumentPosition(0, _textOf(chapters[0], i % 30), 0);
        pending
          ..add(p.step(target: t))
          ..add(p.preparePage(i));
        if (i == 20) {
          pending.add(p.reconfigure(provider: _Book(big).provide, keep: t));
        }
      }
      final far = DocumentPosition(4, _textOf(chapters[4], 25), 3);
      pending.add(p.step(target: far));
      await Future.wait(pending);
      final page = await _stepTo(p, clock, far);
      expect(_shows(page, far), isTrue);
      await p.reconfigure(keep: far);
      expect(m.live, 0);
    });
  });

  group('dispose (Task 25)', () {
    test('com layout em andamento e páginas na janela: descarta os '
        'parágrafos medidos, menos os da página presa até soltá-la', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 4; i++) _chapter(30, 10)];
      final p = _paginator(_Book(chapters), m, clock);
      final mid = DocumentPosition(1, _textOf(chapters[1], 15), 0);
      final page = await _stepTo(p, clock, mid);
      final owner = Object();
      p.retain(owner, page);
      // Mais um passo pequeno: o capítulo seguinte em andamento.
      await p.step(target: mid, budgetMicros: 2000);
      expect(m.live, greaterThan(page.paragraphs.length));
      p.dispose();
      await pumpEventQueue();
      expect(m.live, page.paragraphs.toSet().length);
      _touch(page);
      p.retain(owner, null);
      expect(m.live, 0);
      p.dispose();
    });

    test('dispose durante um passo que espera o capítulo: o que o passo '
        'mede depois também é descartado; passos depois não guardam '
        'nada', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 3; i++) _chapter(30, 10)];
      final book = _Book(chapters)..gate = Completer<void>();
      final p = _paginator(book, m, clock);
      final pending = p.step(
        target: const DocumentPosition(0, 0, 0),
        budgetMicros: 1 << 30,
      );
      await pumpEventQueue();
      p.dispose();
      book.gate!.complete();
      await pending;
      await pumpEventQueue();
      expect(m.live, 0);
      await p.step(target: const DocumentPosition(1, 0, 0));
      await pumpEventQueue();
      expect(m.live, 0);
    });
  });

  group('retain', () {
    test('6 páginas retidas sobrevivem a 50 passos e a um reconfigure; '
        'soltas, o próximo passo as descarta', () async {
      final clock = FakeClock();
      final m = _Tracking(clock);
      final chapters = [for (var i = 0; i < 5; i++) _chapter(30, 10)];
      final p = _paginator(_Book(chapters), m, clock);
      await _finish(p);
      final owners = [for (var i = 0; i < 6; i++) Object()];
      final pages = <PageContent>[];
      for (var i = 0; i < 6; i++) {
        final page = await p.page(i * 7);
        p.retain(owners[i], page);
        pages.add(page);
      }
      final far = DocumentPosition(4, _textOf(chapters[4], 29), 0);
      for (var i = 0; i < 50; i++) {
        await p.step(target: far);
      }
      await p.reconfigure(
        config: const LayoutConfig(viewportWidth: 500, viewportHeight: 700),
        keep: far,
      );
      pages.forEach(_touch);
      final before = m.disposed;
      for (final o in owners) {
        p.retain(o, null);
      }
      await p.step(target: far);
      expect(m.disposed, greaterThan(before));
      for (final page in pages) {
        expect(() => _touch(page), throwsStateError);
      }
    });
  });

  group('folga do orçamento', () {
    test('100 blocos de 500 caracteres, orçamento 4.000: sem estouro e '
        'cada passo ≤ 3.600 µs (90%)', () async {
      expect(kBudgetSafetyFraction, 0.9);
      final clock = FakeClock();
      final m = _Tracking(clock);
      final body = List.filled(
        100,
        '<p>${List.filled(100, 'aaaa').join(' ')}</p>',
      ).join();
      final p = _paginator(_Book([chapter(body)]), m, clock);
      while (true) {
        final before = clock.elapsedMicros;
        final r = await p.step(target: const DocumentPosition(0, 0, 0));
        expect(clock.elapsedMicros - before, lessThanOrEqualTo(3600));
        if (r == LayoutStep.complete) break;
      }
      expect(p.budgetOverruns, 0);
    });

    // Task 16b: com margem positiva no `body`, abrir o capítulo pede a
    // largura mínima do conteúdo dele ([FlowLayouter] `_keepInside`): medida
    // um parágrafo por unidade, não o capítulo inteiro numa fatia.
    for (final (name, css) in [
      ('body{margin:1em}', 'body{margin:1em} p{margin:0}'),
      ('div{margin:1em} envolvendo tudo', 'body{margin:0} div{margin:1em}'),
    ]) {
      test('$name, 30 parágrafos de 500 caracteres: cada passo ≤ '
          'orçamento + uma unidade, sem estouro', () async {
        final clock = FakeClock();
        final m = _Tracking(clock);
        final paragraphs = List.filled(
          30,
          '<p>${List.filled(100, 'aaaa').join(' ')}</p>',
        ).join();
        final body = css.startsWith('body{margin:0} div')
            ? '<div>$paragraphs</div>'
            : paragraphs;
        final p = _paginator(_Book([chapter(body, css: css)]), m, clock);
        var worst = 0;
        while (true) {
          final before = clock.elapsedMicros;
          final r = await p.step(target: const DocumentPosition(0, 0, 0));
          final dt = clock.elapsedMicros - before;
          if (dt > worst) worst = dt;
          if (r == LayoutStep.complete) break;
        }
        // Orçamento (4.000) mais uma unidade (um parágrafo de ~500).
        expect(worst, lessThanOrEqualTo(4000 + 500));
        expect(p.budgetOverruns, 0);
      });
    }
  });
}
