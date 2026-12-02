// Geometria da página com o medidor real (SP7 §8.2b e §8.3): RTL e linha
// mista, onde a ordem visual não é a lógica, e a palavra sob o ponto pelo
// `getWordBoundary` do motor (CJK).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _base =
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0}';

const String _arabic =
    'ذهب الولد إلى المدرسة في الصباح الباكر وقرأ كتابا جميلا عن البحر '
    'والسفن والنجوم ثم عاد إلى البيت مع أصدقائه الكثيرين';

const String _mixed =
    'Hello שלום עולם world and '
    'more text בוקר טוב again';

/// Ida e volta de todo caractere visível da página: o centro da caixa dele
/// → a posição dele; as caixas da posição contêm o centro. Devolve quantos
/// caracteres conferiu.
int _roundTrip(PageContent page) {
  var checked = 0;
  for (final item in page.items.whereType<TextLinesItem>()) {
    final m = page.paragraphs[item.paragraph];
    final source = page.sourceOf(item.paragraph);
    if (source == null) continue;
    final text = m.spec.text;
    for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++) {
      final line = m.lineAt(l);
      for (var t = line.start; t < line.end; t++) {
        final u = text.codeUnitAt(t);
        if (u == 0x20 || u == 0x0A || u == 0xFFFC || u == 0xAD) continue;
        if (!source.map.fromDocument(t - source.delta)) continue;
        final boxes = m.boxesFor(t, t + 1);
        if (boxes.isEmpty) continue;
        final b = boxes.first;
        // Parte de um agrupamento (ligadura): sem caixa própria.
        if (b.width < 0.5) continue;
        final want = DocumentPosition(
          page.start.spineIndex,
          source.map.nodeAt(t - source.delta),
          source.map.nodeOffsetAt(t - source.delta),
        );
        final cx = b.left + b.width / 2 + item.dx;
        final cy = b.top + b.height / 2 + item.dy;
        expect(
          positionAtPoint(page, cx, cy),
          want,
          reason: 't $t (${text[t]}), caixa $b',
        );
        final rects = rectsForRange(
          page,
          want,
          DocumentPosition(want.spineIndex, want.node, want.offset + 1),
        );
        expect(
          rects.any(
            (q) =>
                q.left - 0.01 <= cx &&
                cx <= q.right + 0.01 &&
                q.top <= cy &&
                cy <= q.bottom,
          ),
          isTrue,
          reason: 't $t (${text[t]}): $rects',
        );
        checked++;
      }
    }
  }
  return checked;
}

int _textOf(DocumentTree tree, String text) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n) == text) n,
].single;

void main() {
  setUpAll(loadRealFonts);

  test('árabe em <p dir="rtl">: ida e volta ponto ↔ posição', () async {
    final c = chapter('<p dir="rtl">$_arabic</p>', css: _base);
    final page = (await realPages(c)).first;
    expect(_roundTrip(page), greaterThan(60));
  });

  test('linha mista en + he: ida e volta ponto ↔ posição', () async {
    final c = chapter(
      '<p>$_mixed</p><p>$_mixed $_mixed $_mixed</p>',
      css: _base,
    );
    final page = (await realPages(c)).first;
    expect(_roundTrip(page), greaterThan(150));
  });

  test('linha mista: rectsForRange da palavra hebraica fica entre as '
      'latinas', () async {
    final c = chapter('<p>$_mixed</p>', css: _base);
    final page = (await realPages(c)).first;
    final node = _textOf(c.document.tree, _mixed);
    DocumentPosition at(int o) => DocumentPosition(0, node, o);
    final hello = rectsForRange(page, at(0), at(5)).single;
    final he = rectsForRange(page, at(6), at(10));
    final world = rectsForRange(page, at(16), at(21)).single;
    expect(he, isNotEmpty);
    for (final r in he) {
      expect(r.left, greaterThanOrEqualTo(hello.right - 0.01));
      expect(r.right, lessThanOrEqualTo(world.left + 0.01));
    }
    // Ordem visual RTL: a 1ª letra (ש) à direita da última (ם).
    final first = rectsForRange(page, at(6), at(7)).single;
    final last = rectsForRange(page, at(9), at(10)).single;
    expect(first.left, greaterThan(last.left));
  });

  test(
    'wordRangeAtPoint em CJK: intervalo não vazio que contém o ponto',
    () async {
      const text = '漢字かな';
      final c = chapter('<p>$text</p>', css: _base);
      final page = (await realPages(c)).first;
      final node = _textOf(c.document.tree, text);
      final item = page.items.whereType<TextLinesItem>().single;
      final m = page.paragraphs[item.paragraph];
      for (var t = 0; t < text.length; t++) {
        final b = m.boxesFor(t, t + 1).first;
        final x = b.left + b.width / 2 + item.dx;
        final y = b.top + b.height / 2 + item.dy;
        final w = wordRangeAtPoint(page, x, y);
        expect(w, isNotNull, reason: 't $t');
        expect(w!.start, lessThan(w.end), reason: 't $t');
        expect(w.start.node, node);
        final here = positionAtPoint(page, x, y)!;
        expect(here, DocumentPosition(0, node, t));
        expect(w.start <= here && here < w.end, isTrue, reason: 't $t: $w');
      }
      // Margem → null.
      expect(wordRangeAtPoint(page, 3, 3), isNull);
    },
  );

  test('wordRangeAtPoint no árabe RTL: a palavra sob o ponto', () async {
    final c = chapter('<p dir="rtl">$_arabic</p>', css: _base);
    final page = (await realPages(c)).first;
    final node = _textOf(c.document.tree, _arabic);
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    // "الولد" (caracteres 4–8).
    final b = m.boxesFor(6, 7).first;
    final w = wordRangeAtPoint(
      page,
      b.left + b.width / 2 + item.dx,
      b.top + b.height / 2 + item.dy,
    );
    expect(w, (
      start: DocumentPosition(0, node, 4),
      end: DocumentPosition(0, node, 9),
    ));
  });
}
