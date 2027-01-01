// A linha de uma posição numa faixa da rolagem e a posição no topo visível
// (#88): as contas que a vista e a sessão dividem.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/scroll_landing.dart';
import 'package:galley/src/features/reader/domain/scroll_line.dart';

import '../../../support/layout_fixture.dart';

const int _spine = 2;

({List<PageContent> pages, DocumentTree tree}) _layout(String body) {
  final c = chapter(body, css: 'body{margin:0} p,h2{margin:0}');
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: const {},
      viewportWidth: 448,
      viewportHeight: 624,
      sink: const NullDiagnosticSink(),
    ),
    spineIndex: _spine,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: kTestContentHeight,
    originLeft: 24,
    originTop: 24,
  );
  final pages = <PageContent>[];
  for (var guard = 0; guard < 1000; guard++) {
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return (pages: pages, tree: c.document.tree);
}

DocumentPosition _at(int node, int offset) =>
    DocumentPosition(_spine, node, offset);

void main() {
  test('caractere no meio de um parágrafo: a caixa dele', () {
    final page = _layout('<p>${wordsForLines(5)}</p>').pages.single;
    final p = _at(page.start.node, 120);
    final rects = scrollLineRects(page, p);
    expect(rects, rectsForRange(page, p, _at(p.node, 121)));
    expect(rects, hasLength(1));
    final line = scrollLineOf(page, p)!;
    expect(line.top, rects.single.top);
    expect(line.height, closeTo(rects.single.height, 1e-9));
  });

  test('fim de nó: a primeira linha do resto, não o resto inteiro', () {
    final r = _layout('<p>${wordsForLines(1)}</p><p>${wordsForLines(4)}</p>');
    final page = r.pages.single;
    final second = page.positions.last.node;
    final element = [
      for (var n = 0; n < r.tree.nodeCount; n++)
        if (r.tree.kindOf(n) == NodeKind.element &&
            r.tree.localNameOf(n) == 'p')
          n,
    ].last;
    // O elemento não tem caixa: a linha é a do texto dele.
    expect(
      scrollLineOf(page, _at(element, 0)),
      scrollLineOf(page, _at(second, 0)),
    );
    // O fim do último nó não tem resto.
    expect(scrollLineRects(page, _at(second, 1 << 20)), isEmpty);
    expect(scrollLineOf(page, _at(second, 1 << 20)), isNull);
  });

  test('<h2> com texto: a linha do título', () {
    final r = _layout('<p>${wordsForLines(2)}</p><h2>Título</h2><p>fim</p>');
    final page = r.pages.single;
    final h2 = [
      for (var n = 0; n < r.tree.nodeCount; n++)
        if (r.tree.kindOf(n) == NodeKind.element &&
            r.tree.localNameOf(n) == 'h2')
          n,
    ].single;
    final text = page.positions.firstWhere((s) => s.node > h2).node;
    expect(
      scrollLineOf(page, _at(h2, 0))!.top,
      page.positions.firstWhere((s) => s.node == text).rect.top,
    );
  });

  test('posição de uma página anterior: vazia; com lead, a primeira linha', () {
    final pages = _layout('<p>${wordsForLines(60)}</p>').pages;
    expect(pages.length, greaterThan(1), reason: 'o cenário');
    final page = pages[1];
    final before = _at(page.start.node, 10);
    expect(before < page.start, isTrue);
    expect(scrollLineRects(page, before), isEmpty);
    final lead = scrollLineOf(page, before, lead: true)!;
    expect(lead.top, scrollLineOf(page, page.start)!.top);
  });

  test('leadsStrip: só antes do conteúdo, no capítulo e na faixa dela', () {
    final page = _layout('<p>${wordsForLines(3)}</p>').pages.single;
    final before = _at(0, 0);
    expect(before < page.start, isTrue, reason: 'o cenário');
    expect(leadsStrip(page, before, shownHere: true), isTrue);
    expect(leadsStrip(page, before, shownHere: false), isFalse);
    expect(leadsStrip(page, page.start, shownHere: true), isFalse);
    expect(
      leadsStrip(page, DocumentPosition(1, 0, 0), shownHere: true),
      isFalse,
    );
  });

  test('topo: devolve keep na linha do topo; uma linha abaixo, não', () {
    final page = _layout('<p>${wordsForLines(5)}</p>').pages.single;
    final node = page.start.node;
    final keep = _at(node, 120);
    final line = scrollLineOf(page, keep)!;
    expect(scrollTopPosition(page, line.top, keep: keep), keep);
    final below = scrollTopPosition(page, line.top + line.height, keep: keep)!;
    expect(below > keep, isTrue);
    // Sem keep, o começo da linha.
    final start = scrollTopPosition(page, line.top)!;
    expect(start < keep, isTrue);
    expect(scrollLineOf(page, start)!.top, line.top);
  });

  test('topo na margem de cima da faixa: keep antes do conteúdo fica', () {
    final page = _layout('<p>${wordsForLines(5)}</p>').pages.single;
    final keep = _at(0, 0);
    expect(scrollTopPosition(page, 0, keep: keep, shownHere: true), keep);
    expect(
      scrollTopPosition(page, 0, keep: keep),
      isNot(keep),
      reason: 'mostrada em outra faixa',
    );
  });

  test('pouso onde a linha estava: não sobe além do começo do capítulo', () {
    final page = _layout('<p>${wordsForLines(5)}</p>').pages.single;
    final p = _at(page.start.node, 0);
    final line = scrollLineOf(page, p)!;
    double land(double top, double chapterTop) => scrollTargetLanding(
      page,
      p,
      ScrollInsets(top: 10),
      shownHere: true,
      place: LinePlace.held(
        HeldLine(top: top, height: line.height, image: false),
      ),
      viewport: 624,
      chapterTop: chapterTop,
    );
    expect(land(line.top + 30, -624), -30 - 10);
    expect(land(line.top + 30, 0), -10);
    expect(land(line.top - 5, 0), 5 - 10);
  });

  group('pouso sem conteúdo depois do alvo', () {
    double land(PageContent page, DocumentPosition p, {double alignment = 0}) =>
        scrollTargetLanding(
          page,
          p,
          ScrollInsets(top: 10),
          shownHere: true,
          place: LinePlace.aligned(alignment),
          viewport: 624,
          chapterTop: -10000,
        );

    test('<a id> vazio no fim do capítulo: a última linha', () {
      final r = _layout('<p>${wordsForLines(6)}</p><p><a id="fim"></a></p>');
      final page = r.pages.single;
      final anchor = _at(r.tree.elementById('fim')!, 0);
      final last = page.positions.last.rect;
      expect(scrollLineOf(page, anchor), isNull, reason: 'o cenário');
      expect(last.top, greaterThan(page.positions.first.rect.top));
      expect(land(page, anchor), closeTo(last.top - 10, 1e-9));
      expect(
        land(page, anchor, alignment: 1),
        closeTo(last.bottom - 624, 1e-9),
      );
      // O fim do capítulo, também.
      expect(
        land(page, _at(r.tree.nodeCount, 0)),
        closeTo(last.top - 10, 1e-9),
      );
    });

    test('capítulo que acaba numa tabela: a última linha dela', () {
      final r = _layout(
        '<p>${wordsForLines(3)}</p><table><tr><td>a</td><td>b</td></tr>'
        '<tr><td>c</td><td>d</td></tr></table><a id="fim"></a>',
      );
      final page = r.pages.single;
      final c = page.positions.firstWhere(
        (s) => r.tree.textOf(s.node).startsWith('c'),
      );
      expect(
        land(page, _at(r.tree.elementById('fim')!, 0)),
        closeTo(c.rect.top - 10, 1e-9),
      );
    });

    test('com conteúdo depois, ou de outro capítulo: o topo da faixa', () {
      final r = _layout('<p>${wordsForLines(3)}</p><p>${wordsForLines(3)}</p>');
      final page = r.pages.single;
      // O fim do primeiro parágrafo não tem linha, mas não é o fim de tudo.
      final end = _at(page.start.node, 1 << 20);
      expect(scrollLineOf(page, end), isNull, reason: 'o cenário');
      expect(land(page, end), -10);
      expect(land(page, const DocumentPosition(_spine + 1, 0, 0)), -10);
    });
  });

  test('topo no começo do livro: a linha acima do recuo fica', () {
    final page = _layout('<p>${wordsForLines(5)}</p>').pages.single;
    final keep = _at(page.start.node, 0);
    final y = scrollLineOf(page, keep)!.top + 60;
    expect(scrollTopPosition(page, y, keep: keep), isNot(keep));
    expect(scrollTopPosition(page, y, keep: keep, atBookStart: true), keep);
  });
}
