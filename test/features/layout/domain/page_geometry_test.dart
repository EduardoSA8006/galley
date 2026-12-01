// Geometria da página (SP6, Task 9): posição sob um ponto e caixas de um
// intervalo, em coordenadas da página (margens 24), e o mapeamento texto do
// parágrafo ↔ texto do nó (reusado pela acessibilidade, A12(b)).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/layout_fixture.dart';

const double _margin = 24;
const int _spine = 2;

/// Páginas de [body] com o medidor falso, área de conteúdo 400 × 576 com a
/// origem em (24, 24) — os itens já saem em coordenadas da página.
({List<PageContent> pages, TestChapter chapter}) _layout(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  bool hyphenate = false,
}) {
  final c = chapter(body, css: css);
  final boxes = c.boxes();
  final flow = FlowLayouter(
    boxes,
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: {
        for (final p in boxes.imagePaths) p: const ImageSize(120, 80),
      },
      viewportWidth: 448,
      viewportHeight: 624,
      sink: const NullDiagnosticSink(),
      bookLanguage: hyphenate ? 'pt' : null,
      hyphenation: hyphenate
          ? HyphenationContext(HyphenationCatalog.forLanguage)
          : null,
    ),
    spineIndex: _spine,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: kTestContentHeight,
    originLeft: _margin,
    originTop: _margin,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(100000), reason: 'o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return (pages: pages, chapter: c);
}

/// O nó de texto do parágrafo da página [page] (o do primeiro trecho).
int _textNode(PageContent page) => page.positions.first.node;

/// Linha `y` (centro vertical) da linha [l] de 19,2 px na página.
double _lineY(int l) => _margin + 19.2 * l + 9.6;

void main() {
  group('mapeamento texto do parágrafo ↔ texto do nó', () {
    // "a" + U+00AD inserido + "bc" + U+FFFC + "d": nó "abcd" a partir de 7.
    const text = 'xx a\u00ADbc\uFFFCd';
    const textStart = 3; // o "a"

    test('nodeOffsetForTextOffset pula U+00AD e U+FFFC', () {
      expect(nodeOffsetForTextOffset(text, textStart, 7, 3), 7);
      expect(nodeOffsetForTextOffset(text, textStart, 7, 4), 8);
      expect(nodeOffsetForTextOffset(text, textStart, 7, 5), 8);
      expect(nodeOffsetForTextOffset(text, textStart, 7, 6), 9);
      expect(nodeOffsetForTextOffset(text, textStart, 7, 7), 10);
      expect(nodeOffsetForTextOffset(text, textStart, 7, 8), 10);
      expect(nodeOffsetForTextOffset(text, textStart, 7, 9), 11);
      // Antes do início do trecho: o início.
      expect(nodeOffsetForTextOffset(text, textStart, 7, 0), 7);
    });

    test('textOffsetForNodeOffset é a inversa nos caracteres do nó', () {
      expect(textOffsetForNodeOffset(text, textStart, 7, 7), 3);
      expect(textOffsetForNodeOffset(text, textStart, 7, 8), 5);
      expect(textOffsetForNodeOffset(text, textStart, 7, 9), 6);
      expect(textOffsetForNodeOffset(text, textStart, 7, 10), 8);
      // O fim (logo depois do último caractere do nó).
      expect(textOffsetForNodeOffset(text, textStart, 7, 11), 9);
      for (var o = 7; o <= 11; o++) {
        final t = textOffsetForNodeOffset(text, textStart, 7, o);
        expect(nodeOffsetForTextOffset(text, textStart, 7, t), o);
      }
    });

    test('isInsertedText: só U+00AD e U+FFFC', () {
      expect(isInsertedText(0xAD), isTrue);
      expect(isInsertedText(0xFFFC), isTrue);
      expect(isInsertedText(0x61), isFalse);
      expect(isInsertedText(0x20), isFalse);
    });
  });

  group('positionAtPoint', () {
    test('ponto na 2ª palavra da linha 1 → deslocamento 55 no nó', () {
      final r = _layout('<p>${wordsForLines(3)}</p>');
      final page = r.pages.single;
      final node = _textNode(r.pages.first);
      // 2ª palavra da linha 1: caracteres 55–58, x 40–72 no conteúdo;
      // dentro do 1º caractere dela.
      final p = positionAtPoint(page, _margin + 42, _lineY(1))!;
      expect(p.spineIndex, _spine);
      expect(p.node, node);
      expect(p.offset, closeTo(55, 1));
    });

    test('à esquerda da margem na linha 2 → início da linha (100)', () {
      final r = _layout('<p>${wordsForLines(3)}</p>');
      final p = positionAtPoint(r.pages.single, 2, _lineY(2))!;
      expect(p, DocumentPosition(_spine, _textNode(r.pages.first), 100));
    });

    test('abaixo do texto → fim da última linha', () {
      final r = _layout('<p>${wordsForLines(3)}</p>');
      final p = positionAtPoint(r.pages.single, _margin + 399, 500)!;
      expect(p, DocumentPosition(_spine, _textNode(r.pages.first), 149));
    });

    test('imagem: ponto dentro → (nó do img, 0)', () {
      final r = _layout(
        '<p>${wordsForLines(1)}</p><img src="a.png" style="display:block"/>',
      );
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final img = [
        for (var n = 0; n < tree.nodeCount; n++)
          if (tree.kindOf(n) == NodeKind.element &&
              tree.localNameOf(n) == 'img')
            n,
      ].single;
      // A imagem (120 × 80) logo abaixo da linha.
      final p = positionAtPoint(page, _margin + 60, _margin + 19.2 + 40)!;
      expect(p, DocumentPosition(_spine, img, 0));
    });

    test('página sem trechos → null', () {
      final page = PageContent(
        paragraphs: const [],
        items: const [],
        positions: const [],
        clip: const LayoutRect(24, 24, 400, 576),
        start: const DocumentPosition(0, 0, 0),
      );
      expect(positionAtPoint(page, 50, 50), isNull);
    });
  });

  group('rectsForRange', () {
    test('(nó, 10)–(nó, 60): fim da linha 0 e começo da linha 1', () {
      final r = _layout('<p>${wordsForLines(3)}</p>');
      final node = _textNode(r.pages.first);
      final rects = rectsForRange(
        r.pages.single,
        DocumentPosition(_spine, node, 10),
        DocumentPosition(_spine, node, 60),
      );
      expect(rects, hasLength(2));
      expect(rects[0].left, closeTo(_margin + 80, 1e-6));
      expect(rects[0].right, closeTo(_margin + 392, 1e-6));
      expect(rects[0].top, closeTo(_margin, 1e-6));
      expect(rects[1].left, closeTo(_margin, 1e-6));
      expect(rects[1].right, closeTo(_margin + 80, 1e-6));
      expect(rects[1].top, closeTo(_margin + 19.2, 1e-6));
    });

    test('trecho inteiro → a caixa dele; fora da página → vazio', () {
      final r = _layout('<p>${wordsForLines(3)}</p>');
      final page = r.pages.single;
      final node = _textNode(r.pages.first);
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, node, 0),
        DocumentPosition(_spine, node, 150),
      );
      expect(rects, hasLength(page.positions.length));
      for (var i = 0; i < rects.length; i++) {
        final want = page.positions[i].rect;
        expect(rects[i].left, closeTo(want.left, 1e-6));
        expect(rects[i].right, closeTo(want.right, 1e-6));
        expect(rects[i].top, closeTo(want.top, 1e-6));
        expect(rects[i].height, closeTo(want.height, 1e-6));
      }
      expect(
        rectsForRange(
          page,
          DocumentPosition(_spine + 1, node, 0),
          DocumentPosition(_spine + 1, node, 10),
        ),
        isEmpty,
      );
    });

    test('imagem dentro do intervalo → a caixa dela', () {
      final r = _layout('<img src="a.png" style="display:block"/>');
      final page = r.pages.single;
      final span = page.positions.single;
      expect(
        rectsForRange(
          page,
          DocumentPosition(_spine, span.node, 0),
          DocumentPosition(_spine, span.node + 1, 0),
        ),
        [span.rect],
      );
    });
  });

  group('espaço colapsado (Fix 1)', () {
    test('tocar no "c" de <p>aaaa\\n      bbbb cccc</p> → (nó, 16)', () {
      final r = _layout('<p>aaaa\n      bbbb cccc</p>');
      final page = r.pages.single;
      final node = _textNode(page);
      // Texto medido "aaaa bbbb cccc": o "c" é o caractere 10 (x 80–88).
      final p = positionAtPoint(page, _margin + 82, _lineY(0))!;
      expect(p, DocumentPosition(_spine, node, 16));
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, node, 16),
        DocumentPosition(_spine, node, 17),
      );
      expect(rects, hasLength(1));
      expect(rects.single.left, closeTo(_margin + 80, 1e-6));
      expect(rects.single.width, closeTo(8, 1e-6));
    });

    test('nó partido na linha: intervalo de um <em> não pinta a linha '
        'inteira', () {
      final r = _layout('<p>aa <em>bb</em> cc</p>');
      final page = r.pages.single;
      final em = page.positions[1];
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, em.node, em.start),
        DocumentPosition(_spine, em.node, em.end),
      );
      expect(rects, hasLength(1));
      expect(rects.single.left, closeTo(_margin + 24, 1e-6));
      expect(rects.single.width, closeTo(16, 1e-6));
    });

    test('parágrafo indentado: ida e volta posição → ponto → posição em '
        'todo deslocamento visível', () {
      final source = StringBuffer('\n    ');
      for (var i = 0; i < 40; i++) {
        source.write(i.isEven ? 'palavra$i \n\t   ' : 'curta  \n  ');
      }
      final r = _layout('<p>$source</p><p>\n  fim\n</p>');
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      var checked = 0;
      final nodes = {for (final s in page.positions) s.node};
      for (final node in nodes) {
        final text = tree.textOf(node);
        for (var o = 0; o < text.length; o++) {
          final c = text.codeUnitAt(o);
          if (c == 0x20 || c == 0x0A || c == 0x09) continue;
          final rects = rectsForRange(
            page,
            DocumentPosition(_spine, node, o),
            DocumentPosition(_spine, node, o + 1),
          );
          expect(rects, hasLength(1), reason: 'nó $node, offset $o');
          final box = rects.single;
          expect(box.width, closeTo(8, 1e-6), reason: 'offset $o');
          final back = positionAtPoint(
            page,
            box.left + box.width / 4,
            box.top + box.height / 2,
          );
          expect(back, DocumentPosition(_spine, node, o), reason: 'offset $o');
          checked++;
        }
      }
      expect(checked, greaterThan(200));
    });
  });

  group('trechos fora do recorte (Fix round 1)', () {
    test('spanShownOnPage: linha na borda conta nas duas páginas; acima ou '
        'abaixo do recorte, não', () {
      PageContent page(double top) => PageContent(
        paragraphs: const [],
        items: const [],
        positions: const [],
        clip: LayoutRect(24, top, 400, 576),
        start: const DocumentPosition(0, 0, 0),
      );
      const straddling = PositionSpan(LayoutRect(24, 590, 100, 19.2), 1, 0, 4);
      expect(spanShownOnPage(straddling, page(24)), isTrue);
      expect(spanShownOnPage(straddling, page(600)), isTrue);
      const above = PositionSpan(LayoutRect(24, 0, 100, 19.2), 1, 0, 4);
      expect(spanShownOnPage(above, page(24)), isFalse);
      const below = PositionSpan(LayoutRect(24, 600, 100, 19.2), 1, 0, 4);
      expect(spanShownOnPage(below, page(24)), isFalse);
    });

    test('float cortado: caixas só dentro do recorte e posições só de '
        'trechos mostrados', () {
      final words = List.filled(600, 'aaaa').join(' ');
      final r = _layout(
        '<div style="float:left;width:150px">$words</div>'
        '<p>${wordsForLines(300)}</p>',
      );
      final tree = r.chapter.document.tree;
      var hidden = 0;
      for (final page in r.pages) {
        final shown = [
          for (final s in page.positions)
            if (spanShownOnPage(s, page)) s,
        ];
        hidden += page.positions.length - shown.length;
        final rects = rectsForRange(
          page,
          DocumentPosition(_spine, 0, 0),
          DocumentPosition(_spine, tree.nodeCount, 0),
        );
        for (final rect in rects) {
          expect(rect.bottom, greaterThan(page.clip.top), reason: '$rect');
          expect(rect.top, lessThan(page.clip.bottom), reason: '$rect');
        }
        for (var y = page.clip.top; y < page.clip.bottom; y += 37) {
          for (var x = page.clip.left; x < page.clip.right; x += 53) {
            final p = positionAtPoint(page, x, y)!;
            expect(
              shown.any(
                (s) =>
                    s.node == p.node &&
                    s.start <= p.offset &&
                    p.offset <= s.end,
              ),
              isTrue,
              reason: 'ponto ($x, $y) → $p, que a página não mostra',
            );
          }
        }
      }
      expect(hidden, greaterThan(0), reason: 'nenhum trecho escondido');
    });

    test('parágrafo partido entre páginas: origem pelo TextLinesItem da '
        'página 2', () {
      final r = _layout('<p>${wordsForLines(40)}</p>');
      expect(r.pages, hasLength(2));
      final page = r.pages[1];
      final item = page.items.whereType<TextLinesItem>().single;
      // O parágrafo (ou o pedaço dele) começa antes da página: a origem do
      // item fica acima do recorte.
      expect(item.firstLine, greaterThan(0));
      expect(item.dy, lessThan(page.clip.top));
      expect(page.positions.first.start, 1500);
      final node = _textNode(page);
      // Linha 30 do parágrafo = linha 0 da página 2: começa em 1500.
      final p = positionAtPoint(page, _margin + 42, _lineY(0))!;
      expect(p, DocumentPosition(_spine, node, 1505));
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, node, 1505),
        DocumentPosition(_spine, node, 1509),
      );
      expect(rects, hasLength(1));
      expect(rects.single.left, closeTo(_margin + 40, 1e-6));
      expect(rects.single.width, closeTo(32, 1e-6));
      expect(rects.single.top, closeTo(_margin, 1e-6));
      // Nada da página 1 na página 2.
      expect(
        rectsForRange(
          page,
          DocumentPosition(_spine, node, 0),
          DocumentPosition(_spine, node, 1499),
        ),
        isEmpty,
      );
    });
  });

  test('hyphens:auto (pt): ida e volta ponto ↔ caixas no mesmo '
      'deslocamento do nó', () {
    final words = List.generate(
      300,
      (i) => i.isEven ? 'extraordinariamente' : 'de',
    ).join(' ');
    final r = _layout(
      '<p lang="pt">$words</p>',
      css: 'body{margin:0} p{margin:0; hyphens:auto}',
      hyphenate: true,
    );
    final page = r.pages.first;
    final node = _textNode(r.pages.first);
    final tree = r.chapter.document.tree;
    final nodeText = tree.textOf(node);
    // Há trechos com hífen suave inserido no meio (a conversão para o nó
    // precisa pulá-lo).
    final hyphenated = page.positions.where((s) {
      final t = page.paragraphs[s.paragraph].spec.text;
      final end = textOffsetForNodeOffset(t, s.textStart, s.start, s.end);
      return t.substring(s.textStart, end).contains('\u00AD');
    });
    expect(hyphenated.length, greaterThan(3), reason: 'sem hífen inserido');
    var checked = 0;
    for (final s in page.positions) {
      for (var o = s.start; o < s.end; o++) {
        if (nodeText.codeUnitAt(o) == 0x20) continue;
        final rects = rectsForRange(
          page,
          DocumentPosition(_spine, node, o),
          DocumentPosition(_spine, node, o + 1),
        );
        expect(rects, hasLength(1), reason: 'offset $o');
        final box = rects.single;
        expect(box.width, closeTo(8, 1e-6), reason: 'offset $o');
        final back = positionAtPoint(
          page,
          box.left + box.width / 4,
          box.top + box.height / 2,
        );
        expect(back, DocumentPosition(_spine, node, o), reason: 'offset $o');
        checked++;
      }
    }
    expect(checked, greaterThan(500));
  });
}
