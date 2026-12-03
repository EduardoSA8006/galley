// Ganchos do SP7 no controller (SP6 §8.11, Task 20): `positionAt` e
// `rectsFor` em coordenadas da área do `GalleyReader`, pela última geometria
// que as vistas registraram na sessão.
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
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
  GalleyLayout layout, {
  double width = _w,
}) async {
  tester.view
    ..physicalSize = Size(width, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = ControllerHarness(layout: layout)..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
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

  Future<(ControllerHarness, int)> openBr(
    WidgetTester tester,
    GalleyLayout layout,
  ) async {
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: 2,
        css: kRigCss,
        body: (i) => i == 0
            ? '<p>${wordsForLines(40)}</p><p>um<br/>dois</p>'
                  '<p>${wordsForLines(40)}</p>'
            : '<p>${wordsForLines(10)}</p>',
      ),
    ))!;
    final h = await _open(tester, book, layout);
    final tree = readerPaginatorOf(h.controller)!.treeOf(0)!;
    final br = [
      for (var n = 0; n < tree.nodeCount; n++)
        if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == 'br')
          n,
    ].single;
    return (h, br);
  }

  testWidgets('(br, 1) salvo antes da 7a: goTo normaliza para (br, 0) — a '
      'âncora publicada e a mesma página de goTo((br, 0))', (tester) async {
    final (h, br) = await openBr(tester, const GalleyLayout());
    await h.run(() => h.controller.goTo(DocumentPosition(0, br, 0)));
    final page = h.currentPage!;
    final position = h.state.position;
    expect(h.engine.session!.anchor, DocumentPosition(0, br, 0));
    await h.run(() => h.controller.goTo(const DocumentPosition(0, 0, 0)));
    expect(h.currentPage, isNot(page));

    await h.run(() => h.controller.goTo(DocumentPosition(0, br, 1)));
    expect(h.engine.session!.anchor, DocumentPosition(0, br, 0));
    expect(h.currentPage, page);
    expect(h.state.position, position);
    await _close(tester, h);
  });

  // ------------------------------------------------------------ Task 10

  Future<void> settle(WidgetTester tester, ControllerHarness h) async {
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();
  }

  ReaderSession sessionOf(ControllerHarness h) => h.engine.session!;

  testWidgets('lado a lado 896×624: intervalo da metade da esquerda à '
      'metade da direita → caixas nas duas páginas', (tester) async {
    const gap = 20.0;
    const width = 896.0;
    final h = await _open(
      tester,
      await _book(tester),
      const GalleyLayout(mode: ReadingMode.spread, spreadGap: gap),
      width: width,
    );
    final pages = sessionOf(h).visiblePages;
    expect(pages, hasLength(2));
    final left = pages.firstWhere((p) => p.rect.left < width / 2);
    final right = pages.firstWhere((p) => p.rect.left >= width / 2);
    final a = h.controller.positionAt(left.rect.center);
    final b = h.controller.positionAt(right.rect.center);
    expect(a, isNotNull);
    expect(b, isNotNull);
    final rects = h.controller.rectsFor(a!, b!);
    final onLeft = rects.where((r) => r.right <= width / 2).toList();
    final onRight = rects.where((r) => r.left >= width / 2).toList();
    expect(onLeft, isNotEmpty);
    expect(onRight, isNotEmpty);
    expect(onLeft.length + onRight.length, rects.length);
    for (final r in onRight) {
      expect(r.left, greaterThanOrEqualTo(width / 2 + gap));
    }
    await _close(tester, h);
  });

  testWidgets('rolagem: intervalo que cruza duas faixas do mesmo capítulo → '
      'caixas nas duas, top crescente', (tester) async {
    final h = await _open(
      tester,
      await _book(tester),
      const GalleyLayout(mode: ReadingMode.scroll),
    );
    // Um ponto em que duas faixas do mesmo capítulo estão na tela.
    late List<VisiblePage> pages;
    for (var y = 0.0; y < 20000; y += 97) {
      tester.state<ScrollableState>(find.byType(Scrollable)).position.jumpTo(y);
      await settle(tester, h);
      pages = sessionOf(h).visiblePages;
      if (pages.length >= 2 &&
          pages[0].key.spine == pages[1].key.spine &&
          pages[0].rect.height > 120 &&
          pages[1].rect.top < _h - 120) {
        break;
      }
    }
    expect(pages.length, greaterThanOrEqualTo(2));
    final top = pages[0];
    final bottom = pages[1];
    expect(top.key.spine, bottom.key.spine);
    final a = h.controller.positionAt(
      Offset(60, (top.rect.top.clamp(0, _h) + top.rect.bottom) / 2),
    );
    final b = h.controller.positionAt(
      Offset(60, (bottom.rect.top + bottom.rect.bottom.clamp(0, _h)) / 2),
    );
    expect(a, isNotNull);
    expect(b, isNotNull);
    final rects = h.controller.rectsFor(a!, b!);
    expect(rects.where((r) => r.center.dy < top.rect.bottom), isNotEmpty);
    expect(rects.where((r) => r.center.dy > bottom.rect.top), isNotEmpty);
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].top, greaterThanOrEqualTo(rects[i - 1].top));
    }
    await _close(tester, h);
  });

  testWidgets('visiblePages: end é o início da página seguinte; na última '
      'do capítulo, (spine, nodeCount, 0)', (tester) async {
    final h = await _open(tester, await _book(tester), const GalleyLayout());
    final session = sessionOf(h);
    final first = session.visiblePages.single;
    expect(first.key, h.currentPage);
    expect(first.rect, session.viewGeometry.single.$2);
    expect(first.start, _content(h, first.key).start);
    await h.run(h.controller.next);
    await settle(tester, h);
    final second = session.visiblePages.single;
    expect(second.key.local, first.key.local + 1);
    expect(first.end, second.start);

    // A última página do capítulo 0.
    await h.run(() => h.controller.goTo(const DocumentPosition(1, 0, 0)));
    await h.run(h.controller.previous);
    await settle(tester, h);
    final last = session.visiblePages.single;
    final paginator = readerPaginatorOf(h.controller)!;
    expect(last.key.spine, 0);
    expect(last.key.local, paginator.index.pageCountOf(0) - 1);
    expect(last.end, DocumentPosition(0, paginator.nodeCountOf(0)!, 0));
    await _close(tester, h);
  });

  testWidgets('wordAt: a palavra sob o ponto (wordRangeAtPoint da página)', (
    tester,
  ) async {
    final h = await _open(tester, await _book(tester), const GalleyLayout());
    final session = sessionOf(h);
    final page = session.visiblePages.single;
    final content = _content(h, page.key);
    // O primeiro ponto, numa grade, que cai numa palavra.
    ({DocumentPosition start, DocumentPosition end})? expected;
    var point = Offset.zero;
    for (var y = 5.0; expected == null && y < _h; y += 7) {
      for (var x = 5.0; expected == null && x < _w; x += 7) {
        point = Offset(x, y);
        final local = point - page.rect.topLeft;
        expected = wordRangeAtPoint(content, local.dx, local.dy);
      }
    }
    expect(expected, isNotNull);
    expect(session.wordAt(point), expected);
    expect(session.wordAt(const Offset(-5, 40)), isNull);
    await _close(tester, h);
  });

  testWidgets('geometria em cache: 50 positionAt → 1 construção; fonte '
      'maior → reconstrói', (tester) async {
    final h = await _open(tester, await _book(tester), const GalleyLayout());
    final session = sessionOf(h);
    final before = session.debugGeometryBuilds;
    for (var i = 0; i < 50; i++) {
      expect(h.controller.positionAt(Offset(40 + i.toDouble(), 60)), isNotNull);
    }
    expect(session.debugGeometryBuilds - before, 1);

    h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.4),
    );
    await settle(tester, h);
    await h.drain();
    await settle(tester, h);
    final mid = session.debugGeometryBuilds;
    expect(h.controller.positionAt(const Offset(40, 60)), isNotNull);
    expect(h.controller.positionAt(const Offset(41, 60)), isNotNull);
    expect(session.debugGeometryBuilds - mid, 1);
    await _close(tester, h);
  });

  testWidgets('desmontar o GalleyReader limpa a geometria: positionAt null, '
      'visiblePages vazio', (tester) async {
    for (final layout in const [
      GalleyLayout(),
      GalleyLayout(mode: ReadingMode.scroll),
    ]) {
      final h = await _open(tester, await _book(tester), layout);
      expect(h.controller.positionAt(const Offset(40, 60)), isNotNull);
      await tester.pumpWidget(const SizedBox());
      expect(h.engine.session, isNotNull, reason: 'o livro segue aberto');
      expect(h.controller.positionAt(const Offset(40, 60)), isNull);
      expect(sessionOf(h).visiblePages, isEmpty);
      expect(sessionOf(h).wordAt(const Offset(40, 60)), isNull);
      h.controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
