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
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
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

  for (final mode in [ReadingMode.singlePage, ReadingMode.scroll]) {
    testWidgets('${mode.name}: arrastando, a vista não está em repouso', (
      tester,
    ) async {
      final h = _harness(mode);
      await _open(tester, h, await _book(tester, [60]));
      final session = h.engine.session!;
      expect(session.debugAtRest, isTrue);
      final drag = await tester.startGesture(const Offset(200, 240));
      final delta = mode == ReadingMode.scroll
          ? const Offset(0, -40)
          : const Offset(-40, 0);
      await drag.moveBy(delta);
      await drag.moveBy(delta);
      await tester.pump();
      expect(session.debugAtRest, isFalse);
      await drag.up();
      await _frames(tester, h);
      expect(session.debugAtRest, isTrue);
      await _close(tester, h);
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
    // Poucos px, sem mudar a linha do topo: o gesto ainda é a origem.
    p.jumpTo(p.maxScrollExtent);
    await _frames(tester, h);
    expect(_ends(h).single.origin, PageChangeOrigin.gesture);
    await _close(tester, h);
  });
}
