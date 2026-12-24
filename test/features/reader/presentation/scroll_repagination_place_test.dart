// Guardas da rolagem na repaginação (#113, #110): mudar a margem lateral
// mantém a primeira linha visível no topo descoberto (parágrafo longo, com os
// capítulos acima paginados ou estimados), o livro aberto no começo de um
// capítulo continua nele, a paginada fica na página da posição e, depois de
// várias mudanças seguidas, só a última é paginada por inteiro. Mede px,
// fatias e caracteres medidos; nada de tempo de parede.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';

/// A tela do aparelho da issue: 320 × 640 px a 1,5 px por dp (a altura em
/// dp).
const double _dpr = 1.5;
const double _h = 640 / _dpr;

/// A barra de status de um app edge-to-edge.
const double _inset = 16;

const String _css =
    'body{margin:0} p{margin:0 0 .7em;line-height:1.63} h1{margin:1.37em 0}';

GalleyLayout _layout(double side, {ReadingMode mode = ReadingMode.scroll}) =>
    GalleyLayout(
      mode: mode,
      margins: PageInsets(left: side, right: side, top: 24, bottom: 24),
    );

Widget _host(ControllerHarness h) => Directionality(
  textDirection: TextDirection.ltr,
  child: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(padding: const EdgeInsets.only(top: _inset)),
      child: GalleyReader(controller: h.controller),
    ),
  ),
);

/// Quadros e fatias até assentar. Com [urgent], só as fatias urgentes: os
/// capítulos longe da tela ficam estimados.
Future<void> _frames(
  WidgetTester tester,
  ControllerHarness h, {
  bool urgent = false,
  bool partial = false,
}) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (partial) {
      await h.driver.urgentUpTo(1);
    } else if (urgent) {
      await h.driver.urgentOnly();
      // As fatias urgentes só montam até a tela: o capítulo dela completa
      // aqui, e os outros ficam estimados.
      final paginator = readerPaginatorOf(h.controller)!;
      final spine = h.currentPage!.spine;
      while (!paginator.index.isComplete(spine)) {
        await paginator.stepChapter(spine);
      }
    } else {
      await h.drain();
    }
  }
  await tester.pump(const Duration(milliseconds: 16));
}

Future<EpubBook> _book(
  WidgetTester tester, {
  required int chapters,
  required String Function(int spine) body,
}) async => (await tester.runAsync(
  () => readerBook(chapters: chapters, css: _css, body: body),
))!;

Future<ControllerHarness> _open(
  WidgetTester tester,
  EpubBook book, {
  required double side,
  required int spine,
  bool urgent = false,
  bool partial = false,
  ReadingMode mode = ReadingMode.scroll,
}) async {
  tester.view
    ..physicalSize = const Size(320, 640)
    ..devicePixelRatio = _dpr;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(layout: _layout(side, mode: mode))
    ..settler = tester.pump;
  await tester.pumpWidget(_host(h));
  final opened = h.controller.open(book, at: DocumentPosition(spine, 0, 0));
  for (var i = 0; i < 5000 && h.state.status is! ReaderReady; i++) {
    await tester.pump();
    if (partial) {
      await h.driver.urgentUpTo(1);
    } else if (urgent) {
      await h.driver.urgentOnly();
    } else {
      await h.driver.pump();
    }
  }
  await opened;
  await _frames(tester, h, urgent: urgent, partial: partial);
  return h;
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

ScrollPosition _scroll(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position;

Future<void> _scrollBy(
  WidgetTester tester,
  ControllerHarness h,
  double delta, {
  bool urgent = false,
}) async {
  final p = _scroll(tester);
  p.jumpTo(p.pixels + delta);
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 300));
  await _frames(tester, h, urgent: urgent);
}

Future<void> _margin(
  WidgetTester tester,
  ControllerHarness h,
  double side, {
  bool urgent = false,
}) async {
  h.controller.layout = _layout(side);
  await _frames(tester, h, urgent: urgent);
}

/// A primeira linha com alguma parte abaixo do topo descoberto.
DocumentPosition _firstVisible(ControllerHarness h) {
  ({DocumentPosition position, double top})? best;
  for (final (key, rect) in h.engine.session!.viewGeometry) {
    final page = h.engine.pages!.snapshotOf(key)?.content;
    if (page == null) continue;
    for (final span in page.positions) {
      if (!spanShownOnPage(span, page)) continue;
      final top = rect.top + span.rect.top - _inset;
      if (top + span.rect.height <= 0.01) continue;
      if (best == null || top < best.top - 0.01) {
        best = (
          position: DocumentPosition(key.spine, span.node, span.start),
          top: top,
        );
      }
    }
    if (best != null) break;
  }
  return best!.position;
}

/// Onde a linha de [p] começa agora, em px do topo descoberto.
double _topOf(ControllerHarness h, DocumentPosition p) {
  final paginator = readerPaginatorOf(h.controller)!;
  final page = paginator.pageOf(p)!;
  final local = page - paginator.index.firstPageOfChapter(p.spineIndex);
  final (first, rect) = h.engine.session!.viewGeometry.first;
  var chapter = rect.top - first.local * _h;
  for (var c = first.spine; c < p.spineIndex; c++) {
    chapter += paginator.scrollExtentOf(c)!;
  }
  for (var c = p.spineIndex; c < first.spine; c++) {
    chapter -= paginator.scrollExtentOf(c)!;
  }
  final key = PageKey(p.spineIndex, local, h.engine.session!.generation);
  final content =
      h.engine.pages!.snapshotOf(key)?.content ?? paginator.pageIfReady(page)!;
  final rects = rectsForRange(
    content,
    p,
    DocumentPosition(p.spineIndex, p.node, p.offset + 1),
  );
  final boxes = rects.isNotEmpty
      ? rects
      : rectsForRange(
          content,
          p,
          DocumentPosition(p.spineIndex, p.node + 1, 0),
        );
  return chapter +
      local * _h +
      boxes.map((r) => r.top).reduce(math.min) -
      _inset;
}

void main() {
  group('#113: a margem não perde o lugar na rolagem', () {
    for (final (name, fraction) in [
      ('começo', 0.03),
      ('meio', 0.5),
      ('fim', 0.93),
    ]) {
      for (final urgent in [false, true]) {
        testWidgets('guarda: parágrafo longo, $name, capítulos acima '
            '${urgent ? 'estimados' : 'paginados'}', (tester) async {
          final book = await _book(
            tester,
            chapters: 6,
            body: (_) => '<p>${wordsForLines(80)}</p>',
          );
          final h = await _open(
            tester,
            book,
            side: 8,
            spine: 4,
            urgent: urgent,
          );
          final paginator = readerPaginatorOf(h.controller)!;
          if (urgent) {
            expect(paginator.scrollExtentOf(1), isNull, reason: 'estimado');
          }
          await _scrollBy(
            tester,
            h,
            paginator.scrollExtentOf(4)! * fraction + 7,
            urgent: urgent,
          );
          final line = _firstVisible(h);
          expect(line.spineIndex, 4);
          final resume = h.state.resumePosition;
          for (final side in [44.0, 8.0, 44.0, 8.0, 44.0, 8.0]) {
            await _margin(tester, h, side, urgent: urgent);
            expect(_topOf(h, line), closeTo(0, 0.5), reason: 'margem $side');
            expect(h.state.resumePosition, resume);
          }
          await _close(tester, h);
        });
      }
    }

    // O caso real do leitor: a troca chega com o capítulo pela metade.
    for (final name in ['margem', 'letra', 'tela']) {
      testWidgets('$name trocada com o capítulo montado pela metade: a linha '
          'fica no topo, também enquanto o resto termina', (tester) async {
        final book = await _book(
          tester,
          chapters: 4,
          body: (_) => '<p>${wordsForLines(9)}</p>' * 400,
        );
        final h = await _open(tester, book, side: 8, spine: 2, partial: true);
        final paginator = readerPaginatorOf(h.controller)!;
        bool complete() => paginator.index.isComplete(2);
        Future<void> tick({int background = 1}) async {
          await h.driver.urgentUpTo(1);
          await h.driver.backgroundOnly(slices: background);
          await tester.pump(const Duration(milliseconds: 16));
        }

        while (paginator.index.pageCountOf(2) < 14) {
          await tick();
        }
        final p = _scroll(tester);
        p.jumpTo(p.pixels + 5 * _h + 7);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 300));
        while (h.engine.pages!.snapshotOf(h.currentPage!) == null) {
          await tick(background: 0);
        }
        await tick(background: 0);
        final line = _firstVisible(h);
        final resume = h.state.resumePosition;
        for (var round = 0; round < 4; round++) {
          expect(complete(), isFalse, reason: 'controle: pela metade');
          final generation = h.engine.session!.generation;
          final even = round.isEven;
          switch (name) {
            case 'margem':
              h.controller.layout = _layout(even ? 44 : 8);
            case 'letra':
              h.controller.preferences = ReaderPreferences(
                fontSize: Preference(even ? 1.3 : 1.0),
              );
            case 'tela':
              tester.view.physicalSize = Size(even ? 400 : 320, 640);
          }
          bool changed() {
            final s = h.engine.session!;
            return s.generation != generation &&
                !s.hasPendingRequest &&
                s.currentPage!.generation == s.generation;
          }

          for (var i = 0; !changed(); i++) {
            if (i > 3000) fail('a troca não termina');
            await tick();
          }
          await tick();
          await tick();
          expect(_topOf(h, line), closeTo(0, 0.5), reason: 'troca $round');
          expect(h.state.resumePosition, resume, reason: 'troca $round');
        }
        expect(complete(), isFalse, reason: 'controle: pela metade');
        for (var i = 0; !complete(); i++) {
          if (i > 3000) fail('o capítulo não completa');
          await tick();
          expect(_topOf(h, line), closeTo(0, 0.5), reason: 'quadro $i');
        }
        await tick();
        await _frames(tester, h);
        expect(_topOf(h, line), closeTo(0, 0.5), reason: 'livro completo');
        expect(h.state.resumePosition, resume);
        await _close(tester, h);
      });
    }

    // O caso do aparelho na 0.2.3: o salto ao começo do capítulo parava
    // ~1e-12 px antes dele e a posição virava a última linha do anterior.
    // Consertado na 0.2.4.
    testWidgets('guarda: aberto no começo de cada capítulo, continua nele', (
      tester,
    ) async {
      final book = await _book(
        tester,
        chapters: 8,
        body: (i) => [
          '<h1>Capítulo</h1>',
          for (var k = 0; k < 13 + i * 3; k++)
            '<p>${wordsForLines(2 + k % 4)}</p>',
        ].join(),
      );
      for (final spine in [1, 2, 4, 6]) {
        for (final urgent in [false, true]) {
          final h = await _open(
            tester,
            book,
            side: 24,
            spine: spine,
            urgent: urgent,
          );
          for (final side in [8.0, 44.0, 8.0, 44.0]) {
            await _margin(tester, h, side, urgent: urgent);
            expect(
              h.state.resumePosition!.spineIndex,
              spine,
              reason: 'margem $side',
            );
            expect(h.currentPage!.spine, spine, reason: 'margem $side');
          }
          await _close(tester, h);
        }
      }
    });

    testWidgets('guarda: paginado, a página da posição e o resumePosition '
        'ficam', (tester) async {
      final book = await _book(
        tester,
        chapters: 3,
        body: (_) => '<p>${wordsForLines(80)}</p>',
      );
      const mode = ReadingMode.singlePage;
      final h = await _open(tester, book, side: 44, spine: 1, mode: mode);
      for (var i = 0; i < 3; i++) {
        await h.run(h.controller.next);
        await _frames(tester, h);
      }
      final resume = h.state.resumePosition!;
      for (final side in [8.0, 44.0, 8.0, 44.0]) {
        h.controller.layout = _layout(side, mode: mode);
        await _frames(tester, h);
        expect(h.showing(resume), isTrue, reason: 'margem $side');
        expect(h.state.resumePosition, resume);
      }
      await _close(tester, h);
    });
  });

  // A repaginação em curso é abandonada na fatia seguinte à mudança nova.
  testWidgets('#110: depois da última de 5 mudanças, o mesmo trabalho de uma '
      'só', (tester) async {
    final book = await _book(
      tester,
      chapters: 4,
      body: (_) =>
          [for (var k = 0; k < 150; k++) '<p>${wordsForLines(6)}</p>'].join(),
    );
    Future<({int slices, int measured, int before})> run(int changes) async {
      final h = await _open(tester, book, side: 8, spine: 2);
      // Fundo no capítulo: a troca monta até a posição, em várias fatias.
      await _scrollBy(tester, h, 18000);
      Future<void> tick() async {
        await tester.pump(const Duration(milliseconds: 16));
        await h.driver.pump();
      }

      final start = h.clock.elapsedMicros;
      for (var i = 1; i <= changes; i++) {
        h.controller.layout = _layout(8 + 36 * i / changes);
        // Um passo do slider por quadro.
        if (i < changes) await tick();
      }
      final last = h.clock.elapsedMicros;
      var slices = 0;
      bool done() {
        final session = h.engine.session!;
        return readerPaginatorOf(h.controller)!.config.margins.left == 44 &&
            session.currentPage!.generation == session.generation &&
            !session.hasPendingRequest &&
            !h.state.isRepaginating;
      }

      while (!done() && slices < 20000) {
        slices++;
        await tick();
      }
      expect(done(), isTrue);
      final measured = h.clock.elapsedMicros - last;
      await _close(tester, h);
      return (slices: slices, measured: measured, before: last - start);
    }

    final one = await run(1);
    final five = await run(5);
    expect(one.slices, greaterThan(5), reason: 'controle: várias fatias');
    expect(five.slices, one.slices);
    expect(five.measured, one.measured);
    // As 4 abandonadas gastaram no máximo uma fatia cada (4 ms por fatia).
    expect(five.before, lessThanOrEqualTo(4 * 4000));
  });
}
