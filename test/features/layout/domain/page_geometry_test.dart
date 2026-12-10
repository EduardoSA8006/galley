// Geometria da página (SP6, Task 9): posição sob um ponto e caixas de um
// intervalo, em coordenadas da página (margens 24), pelo `SourceMap` de cada
// parágrafo (SP7 §8.2a: U+00AD do livro, `ß` → `SS`, `br`, ruby).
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
    // Há parágrafos medidos com hífen suave inserido (a conversão para o
    // nó precisa pulá-lo).
    final hyphenated = page.paragraphs.where(
      (m) => m.spec.text.contains('\u00AD'),
    );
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

  group('pelo SourceMap (SP7 §8.2a)', () {
    test('hyphens:manual: o U+00AD do livro é do nó — centro do "o" → '
        '(nó, 6); (nó, 0)–(nó, 6) cobre "extra" e o U+00AD', () {
      final r = _layout(
        '<p>extra­ordinário</p>',
        css: 'body{margin:0} p{margin:0; hyphens:manual}',
      );
      final page = r.pages.single;
      final node = _textNode(page);
      expect(r.chapter.document.tree.textOf(node), 'extra­ordinário');
      final o = _charCenter(page, _paragraphWith(page, node), 6);
      expect(
        positionAtPoint(page, o.x, o.y),
        DocumentPosition(_spine, node, 6),
      );
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, node, 0),
        DocumentPosition(_spine, node, 6),
      );
      expect(rects, hasLength(1));
      expect(rects.single.left, closeTo(_margin, 1e-6));
      // Até o "o" (o U+00AD não tem largura no medidor falso).
      expect(rects.single.right, closeTo(o.box.left, 1e-6));
      expect(rects.single.width, closeTo(40, 1e-6));
    });

    test('hyphens:manual partido no U+00AD do livro: o "-" vale o U+00AD '
        '(nó, 5) e (nó, 0)–(nó, 6) cobre "extra-"', () {
      final r = _layout(
        '<p>extra­ordinário</p>',
        css: 'body{margin:0} p{margin:0; width:64px; hyphens:manual}',
      );
      final page = r.pages.single;
      final node = _textNode(page);
      // A linha remontada "extra-".
      final i = [
        for (var k = 0; k < page.paragraphs.length; k++)
          if (page.paragraphs[k].spec.text == 'extra-') k,
      ].single;
      expect(page.sourceOf(i)!.hyphen, isTrue);
      final dash = _charCenter(page, i, 5);
      expect(
        positionAtPoint(page, dash.x, dash.y),
        DocumentPosition(_spine, node, 5),
      );
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, node, 0),
        DocumentPosition(_spine, node, 6),
      );
      expect(rects, hasLength(1));
      expect(rects.single.left, closeTo(_margin, 1e-6));
      expect(rects.single.width, closeTo(48, 1e-6));
    });

    test('text-transform:uppercase com "straße": o segundo S → (nó, 4); '
        '(nó, 4)–(nó, 5) cobre os dois S; (nó, 0)–(nó, 4) nenhum', () {
      final r = _layout(
        '<p>straße</p>',
        css: 'body{margin:0} p{margin:0; text-transform:uppercase}',
      );
      final page = r.pages.single;
      final node = _textNode(page);
      final i = _paragraphWith(page, node);
      expect(page.paragraphs[i].spec.text, 'STRASSE');
      final second = _charCenter(page, i, 5);
      expect(
        positionAtPoint(page, second.x, second.y),
        DocumentPosition(_spine, node, 4),
      );
      final first = _charCenter(page, i, 4);
      expect(
        positionAtPoint(page, first.x, first.y),
        DocumentPosition(_spine, node, 4),
      );
      final ss = rectsForRange(
        page,
        DocumentPosition(_spine, node, 4),
        DocumentPosition(_spine, node, 5),
      );
      expect(ss, hasLength(1));
      expect(ss.single.left, closeTo(_margin + 32, 1e-6));
      expect(ss.single.width, closeTo(16, 1e-6));
      final before = rectsForRange(
        page,
        DocumentPosition(_spine, node, 0),
        DocumentPosition(_spine, node, 4),
      );
      expect(before, hasLength(1));
      expect(before.single.left, closeTo(_margin, 1e-6));
      expect(before.single.right, closeTo(_margin + 32, 1e-6));
    });

    test('<p>um<br/>dois</p>: nenhum ponto dá (br, k ≠ 0); o início de '
        '"dois" → (nóDeDois, 0); sourceEndAt do br = (nóDeDois, 0)', () {
      final r = _layout('<p>um<br/>dois</p>');
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final br = _element(tree, 'br');
      final dois = _textOf(tree, 'dois');
      for (var y = page.clip.top; y < page.clip.top + 60; y += 3) {
        for (var x = 0.0; x < 448; x += 4) {
          final p = positionAtPoint(page, x, y)!;
          if (p.node == br) {
            expect(p.offset, 0, reason: 'ponto ($x, $y) → $p');
          }
        }
      }
      final d = _charCenter(page, _paragraphWith(page, dois), -1, node: dois);
      expect(
        positionAtPoint(page, d.x, d.y),
        DocumentPosition(_spine, dois, 0),
      );
      final source = page.sourceOf(_paragraphWith(page, dois))!;
      final at = source.map.offsetOf(br, 0);
      expect(source.map.nodeAt(at), br);
      expect(source.map.sourceEndAt(at), (node: dois, offset: 0));
      // (br, k ≠ 0) vale (br, 0).
      expect(source.map.offsetOf(br, 1), at);
      // O intervalo do br inteiro: a caixa dele (vazia no medidor falso) e
      // nada de "dois".
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, br, 0),
        DocumentPosition(_spine, dois, 0),
      );
      for (final rect in rects) {
        expect(rect.top, lessThan(_margin + 19.2), reason: '$rect');
      }
    });

    test('normalizeElementOffset: elemento com deslocamento ≠ 0 → '
        '(elemento, 0); texto além do fim é limitado; o href segue', () {
      final r = _layout('<p>um<br/>dois</p>');
      final tree = r.chapter.document.tree;
      final br = _element(tree, 'br');
      final dois = _textOf(tree, 'dois');
      expect(
        normalizeElementOffset(
          DocumentPosition(0, br, 1, href: 'a.xhtml'),
          tree,
        ),
        DocumentPosition(0, br, 0),
      );
      expect(
        normalizeElementOffset(
          DocumentPosition(0, br, 1, href: 'a.xhtml'),
          tree,
        ).href,
        'a.xhtml',
      );
      final same = DocumentPosition(0, dois, 2);
      expect(identical(normalizeElementOffset(same, tree), same), isTrue);
      expect(
        normalizeElementOffset(DocumentPosition(0, dois, 9), tree),
        DocumentPosition(0, dois, 4),
      );
      final far = DocumentPosition(0, tree.nodeCount + 3, 7);
      expect(identical(normalizeElementOffset(far, tree), far), isTrue);
    });

    test('ruby: o centro de 字 → o nó de 字; as caixas de 漢 não cobrem o '
        'rt', () {
      final r = _layout('<p><ruby>漢<rt>かん</rt></ruby>字</p>');
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final kan = _textOf(tree, '漢');
      final ji = _textOf(tree, '字');
      final c = _charCenter(page, _paragraphWith(page, ji), -1, node: ji);
      expect(positionAtPoint(page, c.x, c.y), DocumentPosition(_spine, ji, 0));
      // A anotação: o parágrafo sem mapa.
      final annotation = [
        for (var k = 0; k < page.paragraphs.length; k++)
          if (page.sourceOf(k) == null) k,
      ].single;
      expect(page.paragraphs[annotation].spec.text, 'かん');
      final item = page.items.whereType<TextLinesItem>().firstWhere(
        (i) => i.paragraph == annotation,
      );
      final rt = page.paragraphs[annotation];
      final rtBottom = item.dy + rt.height;
      final rects = rectsForRange(
        page,
        DocumentPosition(_spine, kan, 0),
        DocumentPosition(_spine, kan, 1),
      );
      expect(rects, isNotEmpty);
      for (final rect in rects) {
        expect(
          rect.top,
          greaterThanOrEqualTo(rtBottom - 1e-6),
          reason: '$rect',
        );
      }
    });

    test('propriedade: todo caractere visível do documento — centro → a '
        'posição dele, e as caixas dele contêm o centro', () {
      final r = _layout(
        '<p lang="pt">${wordsForLines(3)}</p>'
        '<p lang="pt">${wordsForLines(3)}</p>'
        '<p lang="pt">${wordsForLines(3)}</p>',
        css: 'body{margin:0} p{margin:0; hyphens:auto}',
        hyphenate: true,
      );
      final page = r.pages.single;
      var checked = 0;
      for (final item in page.items.whereType<TextLinesItem>()) {
        final m = page.paragraphs[item.paragraph];
        final source = page.sourceOf(item.paragraph)!;
        for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++) {
          final line = m.lineAt(l);
          for (var t = line.start; t < line.end; t++) {
            final u = m.spec.text.codeUnitAt(t);
            if (u == 0x20 || u == 0xFFFC || u == 0xAD) continue;
            if (!source.map.fromDocument(t - source.delta)) continue;
            final want = DocumentPosition(
              _spine,
              source.map.nodeAt(t - source.delta),
              source.map.nodeOffsetAt(t - source.delta),
            );
            final c = _charCenter(page, item.paragraph, t);
            expect(positionAtPoint(page, c.x, c.y), want, reason: 't $t');
            final rects = rectsForRange(
              page,
              want,
              DocumentPosition(_spine, want.node, want.offset + 1),
            );
            expect(
              rects.any(
                (b) =>
                    b.left <= c.x &&
                    c.x <= b.right &&
                    b.top <= c.y &&
                    c.y <= b.bottom,
              ),
              isTrue,
              reason: 't $t: $rects',
            );
            checked++;
          }
        }
      }
      expect(checked, greaterThan(300));
    });

    test('hyphens:auto: o "-" inserido vale o caractere seguinte do '
        'documento', () {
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
      final node = _textNode(page);
      var checked = 0;
      for (var i = 0; i < page.paragraphs.length; i++) {
        final source = page.sourceOf(i);
        if (source == null || !source.hyphen) continue;
        final text = page.paragraphs[i].spec.text;
        final dash = text.length - 1;
        expect(text[dash], '-');
        // Inserido: não vem do documento.
        expect(source.map.fromDocument(dash - source.delta), isFalse);
        final before = source.map.nodeOffsetAt(dash - 1 - source.delta);
        final c = _charCenter(page, i, dash);
        expect(
          positionAtPoint(page, c.x, c.y),
          DocumentPosition(_spine, node, before + 1),
          reason: 'linha "$text"',
        );
        checked++;
      }
      expect(checked, greaterThan(3));
    });
  });

  group('linha remontada com marca de direção (defeito 1, fix round 1)', () {
    // Parágrafos cuja linha partida em U+00AD (do livro) é remontada com
    // `-` + marca: RTL com palavra latina; LTR justificado com palavra
    // árabe. Uma palavra partida só (um U+00AD).
    const cases = [
      (
        'rtl com hífen',
        '<p dir="rtl">אבג דהו זחט extra\u00ADordinário כלמ נסע פצק</p>',
        'p{margin:0; hyphens:manual}',
      ),
      (
        'ltr com justify',
        '<p>aaa bbb ccc مرحبا\u00ADبالعالم ddd eee fff ggg</p>',
        'p{margin:0; hyphens:manual; text-align:justify}',
      ),
    ];

    /// Para cada largura, cada parágrafo de [body] cuja linha remontada
    /// termina numa marca: o índice, o texto medido, o mapa e a linha.
    void eachMarked(
      String body,
      String css,
      void Function(
        PageContent page,
        int i,
        String text,
        ParagraphSource source,
        double y,
        int width,
      )
      visit,
    ) {
      var seen = 0;
      for (var w = 60; w <= 240; w += 2) {
        final r = _layout(
          body,
          css: 'body{margin:0} ${css.replaceFirst('}', '; width:${w}px}')}',
        );
        for (final page in r.pages) {
          for (var i = 0; i < page.paragraphs.length; i++) {
            final text = page.paragraphs[i].spec.text;
            if (!isDirectionMark(text.codeUnitAt(text.length - 1))) continue;
            final source = page.sourceOf(i)!;
            final c = _charCenter(page, i, 0);
            visit(page, i, text, source, c.y, w);
            seen++;
          }
        }
      }
      expect(seen, greaterThan(0), reason: 'nenhuma linha com marca');
    }

    for (final (name, body, css) in cases) {
      test('$name: tocar além do fim lógico da linha dá o fim dela (o '
          'caractere que continua a palavra), não um dentro da seguinte', () {
        eachMarked(body, css, (page, i, text, source, y, w) {
          // O último caractere fora a marca: o `-` (no lugar do U+00AD) ou,
          // numa linha refeita do justify, o último do conteúdo.
          final dash = insertedHyphenIndex(text);
          final shy = source.map.nodeOffsetAt(dash - source.delta);
          final node = source.map.nodeAt(dash - source.delta);
          // Além do fim lógico: do lado do `-`.
          final p = positionAtPoint(page, _endX(page, i, dash), y);
          expect(
            p,
            DocumentPosition(_spine, node, shy + 1),
            reason: 'largura $w, "$text"',
          );
        });
      });

      test('$name: seleção arrastada até além do fim da linha não pinta a '
          'linha seguinte', () {
        eachMarked(body, css, (page, i, text, source, y, w) {
          final endX = _endX(page, i, insertedHyphenIndex(text));
          final start = positionAtPoint(page, 4000 - endX, y)!;
          final end = positionAtPoint(page, endX, y)!;
          final rects = rectsForRange(page, start, end);
          expect(rects, isNotEmpty, reason: 'largura $w');
          for (final b in rects) {
            expect(
              b.top <= y && y <= b.bottom,
              isTrue,
              reason: 'largura $w, "$text": $b fora da linha (y $y)',
            );
          }
        });
      });

      test('$name: rectsFor da última posição da linha (a letra antes do '
          'U+00AD) fica na linha, colada ao "-"', () {
        eachMarked(body, css, (page, i, text, source, y, w) {
          final dash = insertedHyphenIndex(text);
          if (text[dash] != '-') return;
          final node = source.map.nodeAt(dash - 1 - source.delta);
          final at = source.map.nodeOffsetAt(dash - 1 - source.delta);
          final rects = rectsForRange(
            page,
            DocumentPosition(_spine, node, at),
            DocumentPosition(_spine, node, at + 1),
          );
          expect(rects, hasLength(1), reason: 'largura $w');
          final letter = rects.single;
          final hyphen = _charCenter(page, i, dash).box;
          expect(letter.top <= y && y <= letter.bottom, isTrue);
          // O `-` encosta na letra, do lado dele.
          final gap = _endX(page, i, dash) > 0
              ? hyphen.left - letter.right
              : letter.left - hyphen.right;
          expect(gap.abs(), lessThan(1e-6), reason: 'largura $w, "$text"');
        });
      });

      test('$name: wordRangeAtPoint na metade antes do U+00AD não passa do '
          'fim da linha', () {
        eachMarked(body, css, (page, i, text, source, y, w) {
          final dash = insertedHyphenIndex(text);
          if (text[dash] != '-') return;
          final c = _charCenter(page, i, dash - 1);
          final word = wordRangeAtPoint(page, c.x, c.y)!;
          final shy = DocumentPosition(
            _spine,
            source.map.nodeAt(dash - source.delta),
            source.map.nodeOffsetAt(dash - source.delta),
          );
          expect(word.end <= shy, isTrue, reason: 'largura $w: ${word.end}');
          expect(word.start < word.end, isTrue);
        });
      });

      test('$name: DocumentPosition ida e volta em cada caractere do livro '
          'da linha', () {
        eachMarked(body, css, (page, i, text, source, y, w) {
          final dash = insertedHyphenIndex(text);
          for (var t = 0; t < dash; t++) {
            final o = t - source.delta;
            if (!source.map.fromDocument(o)) continue;
            if (text.codeUnitAt(t) == 0x20) continue;
            final pos = DocumentPosition(
              _spine,
              source.map.nodeAt(o),
              source.map.nodeOffsetAt(o),
            );
            final c = _charCenter(page, i, t);
            expect(
              positionAtPoint(page, c.x, c.y),
              pos,
              reason: 'largura $w, t $t, "$text"',
            );
            final next = DocumentPosition(_spine, pos.node, pos.offset + 1);
            final rects = rectsForRange(page, pos, next);
            expect(
              rects.any(
                (b) =>
                    b.left <= c.x &&
                    c.x <= b.right &&
                    b.top <= c.y &&
                    c.y <= b.bottom,
              ),
              isTrue,
              reason: 'largura $w, t $t: $rects',
            );
          }
        });
      });
    }
  });
}

/// Um x (da página) além do fim lógico da linha remontada do parágrafo
/// [paragraph]: do lado do `-` [dash] em relação ao 1º caractere — 5000 à
/// direita, −1000 à esquerda.
double _endX(PageContent page, int paragraph, int dash) =>
    _charCenter(page, paragraph, dash).x > _charCenter(page, paragraph, 0).x
    ? 5000
    : -1000;

/// O primeiro elemento [name] da árvore.
int _element(DocumentTree tree, String name) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == name) n,
].first;

/// O nó de texto [text].
int _textOf(DocumentTree tree, String text) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n) == text) n,
].single;

/// O primeiro parágrafo da página cujo mapa tem o nó [node].
int _paragraphWith(PageContent page, int node) {
  for (var i = 0; i < page.paragraphs.length; i++) {
    final source = page.sourceOf(i);
    if (source == null) continue;
    final text = page.paragraphs[i].spec.text;
    final t = source.map.offsetOf(node, 0) + source.delta;
    if (t >= 0 &&
        t < text.length &&
        source.map.nodeAt(t - source.delta) == node) {
      return i;
    }
  }
  fail('nenhum parágrafo com o nó $node');
}

/// O centro, em coordenadas da página, do caractere [t] do parágrafo
/// [paragraph] (com [node], o do primeiro caractere dele no parágrafo), e
/// a caixa dele.
({double x, double y, LayoutRect box}) _charCenter(
  PageContent page,
  int paragraph,
  int t, {
  int? node,
}) {
  final m = page.paragraphs[paragraph];
  if (node != null) {
    final source = page.sourceOf(paragraph)!;
    t = source.map.offsetOf(node, 0) + source.delta;
  }
  final line = m.lineNumberAt(t);
  final item = page.items.whereType<TextLinesItem>().firstWhere(
    (i) =>
        i.paragraph == paragraph &&
        i.firstLine <= line &&
        line < i.firstLine + i.lineCount,
  );
  final b = m.boxesFor(t, t + 1).first;
  final box = LayoutRect(b.left + item.dx, b.top + item.dy, b.width, b.height);
  return (x: box.left + box.width / 2, y: box.top + box.height / 2, box: box);
}
