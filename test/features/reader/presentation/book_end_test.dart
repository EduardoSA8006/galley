// `BookEndReached`: uma vez por livro, com o leitor em repouso no fim exato
// (o último capítulo completo e, na rolagem, o fim do conteúdo na tela).
// Nos dois modos, com a vista de verdade; os casos de 0 eventos têm um
// controle positivo no mesmo cenário.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/reader_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';
const Size _screen = Size(320, 480);

/// Capítulos com [lines] linhas cada (0: capítulo sem conteúdo).
Future<EpubBook> _book(WidgetTester tester, List<int> lines) async =>
    (await tester.runAsync(
      () => readerBook(
        chapters: lines.length,
        css: _css,
        body: (i) => lines[i] == 0 ? '' : '<p>${wordsForLines(lines[i])}</p>',
      ),
    ))!;

ControllerHarness _harness(ReadingMode mode) => ControllerHarness(
  layout: GalleyLayout(
    mode: mode,
    margins: const PageInsets(left: 16, top: 16, right: 16, bottom: 16),
  ),
);

Future<void> _frames(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 500));
    await h.drain();
  }
  await tester.pump(const Duration(milliseconds: 500));
}

/// Abre [book] no leitor e assenta.
Future<void> _open(
  WidgetTester tester,
  ControllerHarness h,
  EpubBook book, {
  DocumentPosition? at,
}) async {
  tester.view
    ..physicalSize = _screen
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  h.settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: GalleyReader(controller: h.controller),
    ),
  );
  await _reopen(tester, h, book, at: at);
}

/// Abre [book] no leitor já montado.
Future<void> _reopen(
  WidgetTester tester,
  ControllerHarness h,
  EpubBook book, {
  DocumentPosition? at,
}) async {
  var done = false;
  final opened = h.controller.open(book, at: at).then((_) => done = true);
  for (var i = 0; i < 5000 && !done; i++) {
    await tester.pump();
    await h.driver.pump();
  }
  await opened;
  await _frames(tester, h);
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

List<BookEndReached> _ends(ControllerHarness h) =>
    h.events.whereType<BookEndReached>().toList();

/// Uma virada (ou rolagem de quase uma tela) por gesto.
Future<void> _forward(WidgetTester tester, ControllerHarness h) async {
  if (h.controller.layout.mode == ReadingMode.scroll) {
    await tester.drag(find.byType(Scrollable), const Offset(0, -400));
  } else {
    await tester.fling(find.byType(GalleyReader), const Offset(-200, 0), 1000);
  }
  await _frames(tester, h);
}

Future<void> _back(WidgetTester tester, ControllerHarness h) async {
  if (h.controller.layout.mode == ReadingMode.scroll) {
    await tester.drag(find.byType(Scrollable), const Offset(0, 400));
  } else {
    await tester.fling(find.byType(GalleyReader), const Offset(200, 0), 1000);
  }
  await _frames(tester, h);
}

ScrollPosition _scroll(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position;

/// Vai para o fim por gestos.
Future<void> _toEnd(WidgetTester tester, ControllerHarness h) async {
  for (var i = 0; i < 40; i++) {
    final done = h.controller.layout.mode == ReadingMode.scroll
        ? _scroll(tester).pixels >= _scroll(tester).maxScrollExtent - 0.5
        : h.state.isLastPage;
    if (done) return;
    await _forward(tester, h);
  }
  fail('não chegou ao fim: ${h.state}');
}

void main() {
  for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
    group(mode.name, () {
      testWidgets('chegar por gesto: 1 evento, origem gesture, depois do '
          'PageChanged; chegar de novo não repete', (tester) async {
        final h = _harness(mode);
        await _open(tester, h, await _book(tester, [60, 60]));
        expect(_ends(h), isEmpty);
        await _toEnd(tester, h);
        expect(_ends(h).single.origin, PageChangeOrigin.gesture);
        final at = h.events.indexWhere((e) => e is BookEndReached);
        expect(
          h.events.take(at).whereType<PageChanged>().length,
          greaterThan(1),
        );
        await _back(tester, h);
        await _back(tester, h);
        await _toEnd(tester, h);
        expect(_ends(h), hasLength(1));
        await _close(tester, h);
      });

      testWidgets('fonte menor que leva ao fim: sai, sem gesto', (
        tester,
      ) async {
        final h = _harness(mode);
        await _open(tester, h, await _book(tester, [40]));
        // Penúltima tela: o fim ainda não aparece.
        await _forward(tester, h);
        expect(_ends(h), isEmpty);
        h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(0.5),
        );
        await _frames(tester, h);
        expect(_ends(h), hasLength(1));
        await _close(tester, h);
      });

      testWidgets('reabrir no fim: restore, sem movimento', (tester) async {
        final h = _harness(mode);
        // Um último capítulo menor que a tela: na rolagem, a posição salva
        // nele já mostra o fim.
        await _open(
          tester,
          h,
          await _book(tester, [60, 3]),
          at: DocumentPosition(1, 0, 0),
        );
        expect(_ends(h).single.origin, PageChangeOrigin.restore);
        await _close(tester, h);
      });

      testWidgets('livro de uma tela: 1 evento na abertura; outro livro no '
          'mesmo controller emite de novo; livro vazio não emite', (
        tester,
      ) async {
        final h = _harness(mode);
        await _open(tester, h, await _book(tester, [3]));
        expect(_ends(h).single.origin, PageChangeOrigin.program);
        await _reopen(tester, h, await _book(tester, [0]));
        expect(h.state.status, isA<ReaderReady>());
        expect(_ends(h), hasLength(1));
        // Nem um item no spine.
        await _reopen(tester, h, await _book(tester, []));
        expect(h.state.status, isA<ReaderReady>());
        expect(_ends(h), hasLength(1));
        await _reopen(tester, h, await _book(tester, [4]));
        expect(_ends(h), hasLength(2));
        await _close(tester, h);
      });

      testWidgets('salto do app para o fim: origem program', (tester) async {
        final h = _harness(mode);
        await _open(tester, h, await _book(tester, [60, 3]));
        expect(_ends(h), isEmpty);
        unawaited(h.controller.goToSpine(1));
        await _frames(tester, h);
        expect(_ends(h).single.origin, PageChangeOrigin.program);
        await _close(tester, h);
      });
    });
  }

  testWidgets('arraste até a última página e de volta: nenhum', (tester) async {
    final h = _harness(ReadingMode.singlePage);
    await _open(tester, h, await _book(tester, [30]));
    while (h.state.pagesLeftInChapter! > 1) {
      await _forward(tester, h);
    }
    final drag = await tester.startGesture(const Offset(300, 240));
    await drag.moveBy(const Offset(-40, 0));
    await drag.moveBy(const Offset(-220, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await drag.moveBy(const Offset(240, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await drag.up();
    await _frames(tester, h);
    expect(h.state.isLastPage, isFalse);
    expect(_ends(h), isEmpty);
    // Controle: a virada completa emite.
    await _forward(tester, h);
    expect(_ends(h), hasLength(1));
    await _close(tester, h);
  });

  testWidgets('rolagem com o topo na última faixa e o fim fora da tela: '
      'nenhum até o fim aparecer', (tester) async {
    final h = _harness(ReadingMode.scroll);
    await _open(tester, h, await _book(tester, [60]));
    final p = _scroll(tester);
    // A última faixa (mais baixa que a tela) já aparece embaixo, e o fim
    // dela ainda não.
    p.jumpTo(p.maxScrollExtent - 100);
    await _frames(tester, h);
    expect(h.state.isLastPage, isTrue, reason: 'o cenário');
    expect(_ends(h), isEmpty);
    p.jumpTo(p.maxScrollExtent - 5);
    await _frames(tester, h);
    expect(_ends(h), isEmpty);
    await _close(tester, h);
  });

  testWidgets('poucos px até o fim, sem mudar a linha do topo: gesture', (
    tester,
  ) async {
    final book = await _book(tester, [60]);
    // A linha do topo com a rolagem no fim, medida num leitor à parte.
    final probe = _harness(ReadingMode.scroll);
    await _open(tester, probe, book);
    _scroll(tester).jumpTo(_scroll(tester).maxScrollExtent);
    await _frames(tester, probe);
    final top = probe.state.position!;
    await _close(tester, probe);

    final h = _harness(ReadingMode.scroll);
    await _open(tester, h, book, at: top);
    final p = _scroll(tester);
    expect(
      p.maxScrollExtent - p.pixels,
      greaterThan(1),
      reason: 'o cenário: o fim ainda fora da tela',
    );
    expect(_ends(h), isEmpty);
    final turns = h.pageChanges.length;
    p.jumpTo(p.maxScrollExtent);
    await _frames(tester, h);
    expect(h.pageChanges, hasLength(turns));
    expect(h.state.position, top, reason: 'o cenário: a mesma linha no topo');
    expect(_ends(h).single.origin, PageChangeOrigin.gesture);
    await _close(tester, h);
  });

  testWidgets('rolagem: só em repouso, depois do PositionSettled; passar pelo '
      'fim e voltar não conta', (tester) async {
    final h = _harness(ReadingMode.scroll);
    await _open(tester, h, await _book(tester, [60]));
    final p = _scroll(tester);
    Future<void> step() async {
      await tester.pump(const Duration(milliseconds: 16));
      await h.driver.pump();
      await tester.pump(const Duration(milliseconds: 16));
    }

    p.jumpTo(p.maxScrollExtent);
    await step();
    await step();
    p.jumpTo(p.maxScrollExtent - 600);
    await _frames(tester, h);
    expect(_ends(h), isEmpty);

    p.jumpTo(p.maxScrollExtent);
    await step();
    await step();
    expect(_ends(h), isEmpty, reason: 'a pausa do repouso não acabou');
    await _frames(tester, h);
    expect(_ends(h), hasLength(1));
    final end = h.events.indexWhere((e) => e is BookEndReached);
    final settled = h.events.lastIndexWhere((e) => e is PositionSettled);
    expect(settled, isNonNegative);
    expect(end, greaterThan(settled));
    await _close(tester, h);
  });

  testWidgets('paginada: nada no meio da animação de next(); depois do '
      'PositionSettled', (tester) async {
    final h = _harness(ReadingMode.singlePage);
    await _open(tester, h, await _book(tester, [25]));
    expect(h.state.pagesLeftInChapter, 1, reason: 'o cenário: duas páginas');
    unawaited(h.controller.next());
    await h.drain();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(h.state.isLastPage, isTrue);
    expect(_ends(h), isEmpty, reason: 'a virada anima');
    await _frames(tester, h);
    expect(_ends(h).single.origin, PageChangeOrigin.program);
    final end = h.events.indexWhere((e) => e is BookEndReached);
    expect(
      end,
      greaterThan(h.events.lastIndexWhere((e) => e is PositionSettled)),
    );
    await _close(tester, h);
  });

  testWidgets('duas páginas: o par completo no fim emite, uma vez', (
    tester,
  ) async {
    final h = _harness(ReadingMode.spread);
    await _open(tester, h, await _book(tester, [80]));
    final pages = h.state.estimatedTotalPages;
    expect(pages, greaterThan(2));
    expect(pages.isEven, isTrue, reason: 'o cenário: o último par completo');
    expect(_ends(h), isEmpty);
    for (var i = 0; i < pages && !h.state.isLastPage; i++) {
      await _forward(tester, h);
    }
    expect(h.engine.session!.currentView.right, isNotNull);
    expect(_ends(h), hasLength(1));
    await _close(tester, h);
  });

  testWidgets('o fim é o do último item do spine, linear="no" incluído', (
    tester,
  ) async {
    final book = (await tester.runAsync(
      () => EpubBook.fromBytes(
        buildEpub({
          for (var i = 0; i < 2; i++)
            readerChapterPath(i): readerChapter('<p>parte $i</p>'),
          'OEBPS/content.opf': opf3(
            manifest:
                '<item id="c0" href="ch0.xhtml" '
                'media-type="application/xhtml+xml"/>'
                '<item id="c1" href="ch1.xhtml" '
                'media-type="application/xhtml+xml"/>',
            spine: '<itemref idref="c0"/><itemref idref="c1" linear="no"/>',
          ),
        }),
      ),
    ))!;
    final h = _harness(ReadingMode.singlePage);
    await _open(tester, h, book);
    expect(h.state.isLastPage, isFalse);
    expect(_ends(h), isEmpty);
    await _forward(tester, h);
    expect(_ends(h), hasLength(1));
    await _close(tester, h);
  });

  testWidgets('progress é o do começo da página: no fim não chega a 1', (
    tester,
  ) async {
    for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
      final h = _harness(mode);
      await _open(tester, h, await _book(tester, [60]));
      await _toEnd(tester, h);
      expect(_ends(h), hasLength(1));
      expect(h.state.progress, lessThan(1));
      expect(h.controller.progressOf(h.state.position!), h.state.progress);
      await _close(tester, h);
    }
  });

  for (final unmount in [false, true]) {
    testWidgets('capítulo seguinte vazio que completa com a vista parada '
        '(desmontada: $unmount)', (tester) async {
      final hold = Completer<void>();
      final h = ControllerHarness(
        layout: const GalleyLayout(
          mode: ReadingMode.singlePage,
          margins: PageInsets(left: 16, top: 16, right: 16, bottom: 16),
        ),
        wrap: (inner) => ProbeChapterSource(inner)..holdChapter[1] = hold,
      );
      tester.view
        ..physicalSize = _screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      h.settler = tester.pump;
      final book = (await tester.runAsync(
        () => readerBook(
          chapters: 2,
          css: _css,
          body: (i) => i == 0 ? '<p>${wordsForLines(12)}</p>' * 10 : '',
        ),
      ))!;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GalleyReader(controller: h.controller),
        ),
      );
      unawaited(h.controller.open(book));
      // Só fatias urgentes: a ociosa pediria o capítulo preso cedo demais.
      Future<void> go(int n) async {
        for (var i = 0; i < n; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          unawaited(h.driver.urgentUpTo(1));
        }
      }

      await go(60);
      final paginator = readerPaginatorOf(h.controller)!;
      // Até a última página estar na janela (2 à frente), sem mirar nela.
      for (var i = 0; i < 12 && paginator.index.length < 8; i++) {
        unawaited(h.controller.next());
        await go(20);
      }
      unawaited(h.controller.goTo(paginator.positionOf(7)));
      await go(40);
      expect(h.state.page, 8, reason: 'o cenário');
      expect(h.state.isLastPage, isFalse);
      expect(_ends(h), isEmpty);
      if (unmount) await tester.pumpWidget(const SizedBox());
      hold.complete();
      await _frames(tester, h);
      expect(h.state.isLastPage, isTrue);
      expect(_ends(h), hasLength(unmount ? 0 : 1));
      await _close(tester, h);
    });
  }

  testWidgets('fala que rola até o fim na mesma faixa: origem speech', (
    tester,
  ) async {
    final h = _harness(ReadingMode.scroll);
    await _open(
      tester,
      h,
      await _book(tester, [24]),
      at: DocumentPosition(0, 0, 0),
    );
    expect(_ends(h), isEmpty);
    final next = readerPaginatorOf(h.controller)!.positionOf(1);
    final target = DocumentPosition(0, next.node, next.offset - 20);
    unawaited(h.engine.session!.request(target, PageChangeOrigin.speech));
    await _frames(tester, h);
    expect(_ends(h).single.origin, PageChangeOrigin.speech);
    await _close(tester, h);
  });

  testWidgets('goTo com o dedo na tela e 1 px depois: PositionSettled segue '
      'program', (tester) async {
    final h = _harness(ReadingMode.scroll);
    await _open(tester, h, await _book(tester, [60, 60, 60]));
    final g = await tester.startGesture(const Offset(160, 300));
    await g.moveBy(const Offset(0, -20));
    await g.moveBy(const Offset(0, -20));
    await tester.pump();
    unawaited(h.controller.goToSpine(1));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await h.driver.pump();
    }
    await g.moveBy(const Offset(0, -1));
    await tester.pump(const Duration(milliseconds: 16));
    await g.up();
    await _frames(tester, h);
    expect(h.settles.single.origin, PageChangeOrigin.program);
    await _close(tester, h);
  });

  testWidgets('rolagem: dedo parado no fim não emite; voltar com ele, também '
      'não; soltar no fim emite', (tester) async {
    final h = _harness(ReadingMode.scroll);
    await _open(tester, h, await _book(tester, [30]));
    final p = _scroll(tester);
    final drag = await tester.startGesture(const Offset(160, 440));
    await drag.moveBy(const Offset(0, -20));
    await drag.moveBy(const Offset(0, -390));
    await _frames(tester, h);
    expect(p.pixels, closeTo(p.maxScrollExtent, 0.5), reason: 'o cenário');
    expect(_ends(h), isEmpty, reason: 'o dedo ainda está na tela');
    await drag.moveBy(const Offset(0, 300));
    await _frames(tester, h);
    await drag.up();
    await _frames(tester, h);
    expect(_ends(h), isEmpty);
    await _toEnd(tester, h);
    expect(_ends(h), hasLength(1));
    await _close(tester, h);
  });
}
