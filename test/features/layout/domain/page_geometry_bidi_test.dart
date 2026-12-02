// Geometria da página com texto bidi (SP7 §8.2b) e palavra sob o ponto
// (§8.3), pelo medidor falso: o modo `bidi` dispõe as faixas hebraicas da
// direita para a esquerda; o trecho de cada ponto sai do deslocamento
// lógico do medidor, nunca da posição horizontal.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/layout_fixture.dart';

const double _margin = 24;
const int _spine = 1;

/// Páginas de [body] com o medidor falso ([bidi] liga o modo bidi), área
/// de conteúdo 400 × 576 com a origem em (24, 24).
({List<PageContent> pages, TestChapter chapter}) _layout(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  bool bidi = true,
}) {
  final c = chapter(body, css: css);
  final boxes = c.boxes();
  final flow = FlowLayouter(
    boxes,
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(bidi: bidi),
      fonts: const FontContext(),
      imageSizes: {
        for (final p in boxes.imagePaths) p: const ImageSize(120, 80),
      },
      viewportWidth: 448,
      viewportHeight: 624,
      sink: const NullDiagnosticSink(),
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

/// Centro vertical da linha [l] (19,2 px) na página.
double _lineY(int l) => _margin + 19.2 * l + 9.6;

DocumentPosition _at(int node, int offset) =>
    DocumentPosition(_spine, node, offset);

int _textOf(DocumentTree tree, String text) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n) == text) n,
].single;

int _element(DocumentTree tree, String name) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == name) n,
].first;

const String _shalom = 'שלום';

void main() {
  group('bidi (medidor falso)', () {
    // `abc שלום def`: 8 px por caractere; שלום ocupa x 32–64 do conteúdo,
    // ש à direita (56–64) e ם à esquerda (32–40).
    test('o centro da caixa visual mais à esquerda de שלום', () {
      final r = _layout('<p>abc $_shalom def</p>');
      final page = r.pages.single;
      final node = _textOf(r.chapter.document.tree, 'abc $_shalom def');
      final item = page.items.whereType<TextLinesItem>().single;
      final m = page.paragraphs[item.paragraph];
      final boxes = m.boxesFor(4, 8);
      expect(boxes, hasLength(1));
      final leftmost = m.boxesFor(7, 8).single;
      expect(leftmost.left, boxes.single.left);
      final cx = leftmost.left + leftmost.width / 2;
      final cy = leftmost.top + leftmost.height / 2;
      // O medidor dá a borda lógica mais próxima: o fim de ם.
      expect(m.offsetAt(cx, cy), 8);
      // A posição é a do caractere sob o ponto: ם.
      expect(positionAtPoint(page, cx + item.dx, cy + item.dy), _at(node, 7));
      // E a de ש, na ponta direita.
      final shin = m.boxesFor(4, 5).single;
      expect(
        positionAtPoint(page, shin.left + 1 + item.dx, cy + item.dy),
        _at(node, 4),
      );
    });

    test('rectsForRange de [4, 6) fica à direita de [6, 8)', () {
      final r = _layout('<p>abc $_shalom def</p>');
      final page = r.pages.single;
      final node = _textOf(r.chapter.document.tree, 'abc $_shalom def');
      final a = rectsForRange(page, _at(node, 4), _at(node, 6));
      final b = rectsForRange(page, _at(node, 6), _at(node, 8));
      expect(a, hasLength(1));
      expect(b, hasLength(1));
      expect(a.single.left, greaterThanOrEqualTo(b.single.right - 1e-6));
      expect(a.single.left, closeTo(_margin + 48, 1e-6));
      expect(b.single.left, closeTo(_margin + 32, 1e-6));
    });

    test('trecho escolhido pelo deslocamento lógico: hebraico em <b> no '
        'meio da linha', () {
      final r = _layout('<p>abc <b>$_shalom</b> def</p>');
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final he = _textOf(tree, _shalom);
      final after = _textOf(tree, ' def');
      final item = page.items.whereType<TextLinesItem>().single;
      final m = page.paragraphs[item.paragraph];
      final y = _lineY(0);
      for (var k = 0; k < 4; k++) {
        final box = m.boxesFor(4 + k, 5 + k).single;
        expect(
          positionAtPoint(page, item.dx + box.left + box.width / 2, y),
          _at(he, k),
          reason: 'caractere $k',
        );
      }
      expect(positionAtPoint(page, item.dx + 66, y), _at(after, 0));
    });

    test('propriedade: todo caractere visível — centro → a posição dele, '
        'e as caixas dele contêm o centro', () {
      final words = [
        for (var i = 0; i < 60; i++) i % 3 == 0 ? '$_shalomעולם' : 'palavra$i',
      ].join(' ');
      final r = _layout('<p>$words</p><p dir="rtl">$words</p>');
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
            final want = _at(
              source.map.nodeAt(t - source.delta),
              source.map.nodeOffsetAt(t - source.delta),
            );
            final b = m.boxesFor(t, t + 1).single;
            final cx = b.left + b.width / 2 + item.dx;
            final cy = b.top + b.height / 2 + item.dy;
            expect(positionAtPoint(page, cx, cy), want, reason: 't $t');
            final rects = rectsForRange(
              page,
              want,
              _at(want.node, want.offset + 1),
            );
            expect(
              rects.any(
                (q) =>
                    q.left <= cx &&
                    cx <= q.right &&
                    q.top <= cy &&
                    cy <= q.bottom,
              ),
              isTrue,
              reason: 't $t: $rects',
            );
            checked++;
          }
        }
      }
      expect(checked, greaterThan(500));
    });
  });

  group('wordRangeAtPoint (medidor falso)', () {
    const text = "pão-de-ló, d'água";

    test('toque em ó dá ló; d\'água sai inteiro', () {
      final r = _layout('<p>$text</p>', bidi: false);
      final page = r.pages.single;
      final node = _textOf(r.chapter.document.tree, text);
      final y = _lineY(0);
      // ó: caractere 8, x 64–72.
      expect(wordRangeAtPoint(page, _margin + 68, y), (
        start: _at(node, 7),
        end: _at(node, 9),
      ));
      // á: caractere 13, x 104–112.
      expect(wordRangeAtPoint(page, _margin + 106, y), (
        start: _at(node, 11),
        end: _at(node, 17),
      ));
      // O apóstrofo (12) também.
      expect(wordRangeAtPoint(page, _margin + 98, y), (
        start: _at(node, 11),
        end: _at(node, 17),
      ));
    });

    test('margem → null; espaço → null', () {
      final r = _layout('<p>$text</p>', bidi: false);
      final page = r.pages.single;
      expect(wordRangeAtPoint(page, 5, 5), isNull);
      expect(wordRangeAtPoint(page, _margin + 300, _lineY(20)), isNull);
      // O espaço (10, x 80–88).
      expect(wordRangeAtPoint(page, _margin + 84, _lineY(0)), isNull);
    });

    test('palavra entre nós: só a parte do nó tocado é um nó, mas a '
        'palavra atravessa', () {
      final r = _layout('<p>abc pa<b>lav</b>ra fim</p>', bidi: false);
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final first = _textOf(tree, 'abc pa');
      final last = _textOf(tree, 'ra fim');
      // "lav": caracteres 6–8 do parágrafo, x 48–72.
      expect(wordRangeAtPoint(page, _margin + 52, _lineY(0)), (
        start: _at(first, 4),
        end: _at(last, 2),
      ));
    });

    test('palavra hebraica no modo bidi', () {
      final r = _layout('<p>abc $_shalom def</p>');
      final page = r.pages.single;
      final node = _textOf(r.chapter.document.tree, 'abc $_shalom def');
      expect(wordRangeAtPoint(page, _margin + 34, _lineY(0)), (
        start: _at(node, 4),
        end: _at(node, 8),
      ));
    });

    test('imagem em linha → (img, 0) até o fim dela', () {
      final r = _layout('<p>ab <img src="a.png"/> cd</p>', bidi: false);
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final img = _element(tree, 'img');
      final box = page.items.whereType<ImageItem>().single.rect;
      final range = wordRangeAtPoint(
        page,
        box.left + box.width / 2,
        box.top + box.height / 2,
      );
      expect(range, (start: _at(img, 0), end: _at(_textOf(tree, ' cd'), 0)));
    });

    test('imagem em bloco → (img, 0) até o nó seguinte', () {
      final r = _layout('<img src="a.png" style="display:block"/>');
      final page = r.pages.single;
      final img = _element(r.chapter.document.tree, 'img');
      expect(wordRangeAtPoint(page, _margin + 10, _margin + 10), (
        start: _at(img, 0),
        end: _at(img + 1, 0),
      ));
    });

    test('ruby: a base dá a palavra dela; a anotação, o ruby inteiro', () {
      final r = _layout('<p><ruby>漢字<rt>かんじ</rt></ruby>の</p>', bidi: false);
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final ruby = _element(tree, 'ruby');
      final base = _textOf(tree, '漢字');
      final after = _textOf(tree, 'の');
      ({DocumentPosition start, DocumentPosition end})? onChar(String text) {
        final k = [
          for (var i = 0; i < page.paragraphs.length; i++)
            if (page.paragraphs[i].spec.text == text) i,
        ].single;
        final m = page.paragraphs[k];
        final item = page.items.whereType<TextLinesItem>().firstWhere(
          (i) => i.paragraph == k,
        );
        final b = m.boxesFor(1, 2).single;
        return wordRangeAtPoint(
          page,
          item.dx + b.left + b.width / 2,
          item.dy + b.top + b.height / 2,
        );
      }

      expect(onChar('漢字'), (start: _at(base, 0), end: _at(base, 2)));
      // A anotação não tem trechos: vale o U+FFFC do ruby, que é o elemento.
      expect(onChar('かんじ'), (start: _at(ruby, 0), end: _at(after, 0)));
    });

    test('svg em bloco com filho → (svg, 0) até o nó depois da subárvore '
        '(não o <image> filho)', () {
      const svg =
          '<svg xmlns="http://www.w3.org/2000/svg" '
          'xmlns:xlink="http://www.w3.org/1999/xlink" '
          'style="display:block" width="120" height="80" '
          'viewBox="0 0 120 80">'
          '<image width="120" height="80" xlink:href="capa.jpg"/></svg>';
      final r = _layout('$svg<p>depois</p>');
      final page = r.pages.single;
      final tree = r.chapter.document.tree;
      final svgNode = _element(tree, 'svg');
      final image = _element(tree, 'image');
      final p = _element(tree, 'p');
      expect(image, svgNode + 1);
      final range = wordRangeAtPoint(page, _margin + 10, _margin + 10);
      expect(range, (start: _at(svgNode, 0), end: _at(p, 0)));
      // O mesmo fim que um svg em linha (sourceEndAt do U+FFFC).
      final inline = _layout('<p>ab $svg cd</p>');
      final ipage = inline.pages.single;
      final itree = inline.chapter.document.tree;
      final isvg = _element(itree, 'svg');
      final box = ipage.positions.firstWhere((s) => s.node == isvg).rect;
      expect(
        wordRangeAtPoint(
          ipage,
          box.left + box.width / 2,
          box.top + box.height / 2,
        ),
        (start: _at(isvg, 0), end: _at(_textOf(itree, ' cd'), 0)),
      );
    });

    test('sem trechos → null', () {
      final r = _layout('<p></p>');
      for (final page in r.pages) {
        expect(wordRangeAtPoint(page, _margin + 1, _margin + 1), isNull);
      }
    });

    test('LayoutRect da palavra: rectsForRange cobre o ponto', () {
      final r = _layout('<p>$text</p>', bidi: false);
      final page = r.pages.single;
      final w = wordRangeAtPoint(page, _margin + 68, _lineY(0))!;
      final rects = rectsForRange(page, w.start, w.end);
      expect(rects, [
        LayoutRect(_margin + 56, _margin, 16, rects.single.height),
      ]);
    });
  });
}
