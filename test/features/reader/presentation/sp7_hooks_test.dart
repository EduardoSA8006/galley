// Ganchos do SP7 no controller (SP6 §8.11, Task 20): `positionAt` e
// `rectsFor` em coordenadas da área do `GalleyReader`, pela última geometria
// que as vistas registraram na sessão.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;

Future<EpubBook> _book(WidgetTester tester, {int lines = 100}) async =>
    (await tester.runAsync(
      () => readerBook(chapters: 3, linesPerChapter: lines, css: kRigCss),
    ))!;

Future<ControllerHarness> _open(
  WidgetTester tester,
  EpubBook book,
  GalleyLayout layout,
) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(layout: layout)..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _w,
          height: _h,
          child: GalleyReader(controller: h.controller),
        ),
      ),
    ),
  );
  await h.openReady(book);
  for (var i = 0; i < 4; i++) {
    await tester.pump();
    await h.drain();
  }
  await tester.pump();
  expect(h.state.status, isA<ReaderReady>());
  return h;
}

PageContent _content(ControllerHarness h, PageKey key) {
  final c = h.engine.pages!.snapshotOf(key)?.content;
  expect(c, isNotNull, reason: 'página $key sem conteúdo');
  return c!;
}

Future<void> _close(WidgetTester tester, ControllerHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.controller.dispose();
  await tester.pump(const Duration(seconds: 1));
}

DocumentPosition _next(DocumentPosition p) =>
    DocumentPosition(p.spineIndex, p.node, p.offset + 1);

void main() {
  testWidgets('página única: positionAt = positionAtPoint do conteúdo; fora '
      'da área → null', (tester) async {
    final h = await _open(tester, await _book(tester), const GalleyLayout());
    final page = _content(h, h.currentPage!);
    final expected = positionAtPoint(page, 33, 25);
    expect(expected, isNotNull);
    expect(h.controller.positionAt(const Offset(33, 25)), expected);
    expect(h.controller.positionAt(const Offset(-5, 25)), isNull);
    expect(h.controller.positionAt(const Offset(_w + 1, 25)), isNull);
    expect(h.controller.positionAt(const Offset(33, _h + 1)), isNull);

    final p = page.start;
    final rects = h.controller.rectsFor(p, _next(p));
    expect(rects, isNotEmpty);
    expect(rects, [
      for (final r in rectsForRange(page, p, _next(p)))
        Rect.fromLTWH(r.left, r.top, r.width, r.height),
    ]);
    await _close(tester, h);
  });

  testWidgets('lado a lado: página da direita, deslocamento e vão → null', (
    tester,
  ) async {
    const gap = 20.0;
    const pw = (_w - gap) / 2;
    final h = await _open(
      tester,
      await _book(tester, lines: 30),
      const GalleyLayout(mode: ReadingMode.spread, spreadGap: gap),
    );
    final geo = {for (final (k, r) in h.engine.session!.viewGeometry) k: r};
    expect(geo.length, 2);
    final right = geo.entries.firstWhere((e) => e.value.left > 0);
    final page = _content(h, right.key);

    const local = Offset(33, 25);
    final expected = positionAtPoint(page, local.dx, local.dy);
    expect(expected, isNotNull);
    expect(
      h.controller.positionAt(local + const Offset(pw + gap, 0)),
      expected,
    );

    // Entre as páginas.
    expect(h.controller.positionAt(const Offset(pw + gap / 2, 25)), isNull);

    // rectsFor vem deslocado por pageWidth + spreadGap.
    final p = page.start;
    final rects = h.controller.rectsFor(p, _next(p));
    expect(rects, isNotEmpty);
    final raw = rectsForRange(page, p, _next(p)).first;
    expect(
      rects.first,
      Rect.fromLTWH(raw.left + pw + gap, raw.top, raw.width, raw.height),
    );
    await _close(tester, h);
  });

  testWidgets('rolagem: ponto a 300 px do topo após rolar 1.000 px', (
    tester,
  ) async {
    final h = await _open(
      tester,
      await _book(tester),
      const GalleyLayout(mode: ReadingMode.scroll),
    );
    tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position
        .jumpTo(1000);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();

    const point = Offset(40, 300);
    final geo = h.engine.session!.viewGeometry;
    final hit = geo.where((e) => e.$2.contains(point)).toList();
    expect(hit, hasLength(1), reason: 'uma faixa cobre o ponto');
    final (key, rect) = hit.single;
    final page = _content(h, key);
    final local = point - rect.topLeft;
    final expected = positionAtPoint(page, local.dx, local.dy);
    expect(expected, isNotNull);
    expect(h.controller.positionAt(point), expected);

    final rects = h.controller.rectsFor(expected!, _next(expected));
    expect(rects, isNotEmpty);
    expect(rects.any((r) => r.inflate(1).contains(point)), isTrue);
    await _close(tester, h);
  });

  testWidgets('intervalo fora das visíveis → []; livro fechado e '
      'descartado não lançam', (tester) async {
    final h = await _open(tester, await _book(tester), const GalleyLayout());
    const far = DocumentPosition(2, 5, 0);
    expect(h.controller.rectsFor(far, _next(_next(far))), isEmpty);
    await _close(tester, h);
    expect(h.controller.positionAt(const Offset(10, 10)), isNull);
    expect(
      h.controller.rectsFor(
        const DocumentPosition(0, 0, 0),
        const DocumentPosition(0, 0, 5),
      ),
      isEmpty,
    );

    final closed = ControllerHarness();
    expect(closed.controller.positionAt(Offset.zero), isNull);
    expect(
      closed.controller.rectsFor(
        const DocumentPosition(0, 0, 0),
        const DocumentPosition(0, 0, 5),
      ),
      isEmpty,
    );
    closed.controller.dispose();
  });
}
