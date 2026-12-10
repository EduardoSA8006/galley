// Geometria de linha justificada com o medidor real (defeito 3 do motor):
// as caixas de `rectsForRange` e o ponto de `positionAtPoint` têm de bater
// com os glifos que a pintura põe — o parágrafo de pintura justificado, com
// o espaço extra entre as palavras —, não com a medida alinhada ao início.
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _base =
    'body{margin:0; font-family:"Serif"; font-size:18px} p{margin:0}';

const String _moby =
    'Call me Ishmael. Some years ago, never mind how long precisely, '
    'having little or no money in my purse, and nothing particular to '
    'interest me on shore, I thought I would sail about a little and see '
    'the watery part of the world.';

const String _arabic =
    'ذهب الولد إلى المدرسة في الصباح الباكر وقرأ كتابا جميلا عن البحر '
    'والسفن والنجوم ثم عاد إلى البيت مع أصدقائه الكثيرين';

const String _cjk =
    '吾輩は猫である。名前はまだ無い。東京の大学の先生は、今年の春に日本語の文字と漢字の'
    '本を出した。朝の電車で駅へ行き、夜は山と川を見て、何時に来るかを人に聞いた。';

/// Documento de [t] (offset no texto do parágrafo do item): o parágrafo
/// tem um nó de texto só.
DocumentPosition _docAt(PageContent page, TextLinesItem item, int t) {
  final s = page.positions.firstWhere(
    (s) => s.paragraph == item.paragraph && s.textStart >= 0 && s.start < s.end,
  );
  return DocumentPosition(0, s.node, s.start + t - s.textStart);
}

/// Por linha (centro arredondado), o intervalo horizontal coberto.
Map<int, (double, double)> _byLine(Iterable<LayoutRect> rects) {
  final out = <int, (double, double)>{};
  for (final r in rects) {
    if (r.width <= 0) continue;
    final k = (r.top + r.height / 2).round();
    final o = out[k];
    out[k] = o == null
        ? (r.left, r.right)
        : (o.$1 < r.left ? o.$1 : r.left, o.$2 > r.right ? o.$2 : r.right);
  }
  return out;
}

/// `rectsForRange` de `[from, to)` (texto do parágrafo do item) cobre, em
/// cada linha, o mesmo trecho horizontal que os glifos pintados.
void _matchesPainted(
  TestChapter c,
  PageContent page,
  TextLinesItem item,
  int from,
  int to,
) {
  final m = page.paragraphs[item.paragraph];
  final p = _painted(c, m);
  addTearDown(p.dispose);
  // Por linha, sem os espaços finais dela (fora da caixa da linha, que
  // limita as caixas da geometria desde antes).
  final text = m.spec.text;
  final want = _byLine([
    for (var l = 0; l < m.lineCount; l++)
      ...() {
        final line = m.lineAt(l);
        var end = line.end;
        while (end > line.start && text.codeUnitAt(end - 1) == 0x20) {
          end--;
        }
        final a = from > line.start ? from : line.start;
        final b = to < end ? to : end;
        return a < b ? _paintedBoxes(p, item, a, b) : const <LayoutRect>[];
      }(),
  ]);
  final got = _byLine(
    rectsForRange(page, _docAt(page, item, from), _docAt(page, item, to)),
  );
  final why = m.spec.text.substring(from, to);
  expect(got.keys.toSet(), want.keys.toSet(), reason: '$why: $got / $want');
  for (final k in want.keys) {
    expect(got[k]!.$1, closeTo(want[k]!.$1, 0.5), reason: '$why: início');
    expect(got[k]!.$2, closeTo(want[k]!.$2, 0.5), reason: '$why: fim');
  }
}

/// Ida e volta pelos glifos pintados: o centro da caixa pintada de cada
/// caractere visível → a posição dele (`positionAtPoint`), e as caixas da
/// posição (`rectsForRange`) contêm o centro. Devolve quantos conferiu.
int _paintedRoundTrip(TestChapter c, PageContent page) {
  var checked = 0;
  for (final item in page.items.whereType<TextLinesItem>()) {
    final m = page.paragraphs[item.paragraph];
    final source = page.sourceOf(item.paragraph);
    if (source == null) continue;
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final text = m.spec.text;
    for (var l = item.firstLine; l < item.firstLine + item.lineCount; l++) {
      final line = m.lineAt(l);
      for (var t = line.start; t < line.end; t++) {
        final u = text.codeUnitAt(t);
        if (u == 0x20 || u == 0x0A || u == 0xFFFC || u == 0xAD) continue;
        if (!source.map.fromDocument(t - source.delta)) continue;
        final boxes = p.getBoxesForRange(t, t + 1);
        if (boxes.isEmpty) continue;
        final b = boxes.first;
        if (b.right - b.left < 0.5) continue;
        final want = DocumentPosition(
          0,
          source.map.nodeAt(t - source.delta),
          source.map.nodeOffsetAt(t - source.delta),
        );
        final cx = (b.left + b.right) / 2 + item.dx;
        final cy = (b.top + b.bottom) / 2 + item.dy;
        expect(
          positionAtPoint(page, cx, cy),
          want,
          reason: 't $t (${text[t]}), pintada $b',
        );
        final rects = rectsForRange(
          page,
          want,
          DocumentPosition(0, want.node, want.offset + 1),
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

/// O parágrafo de pintura de [m] como o pintor monta ([justify]).
ui.Paragraph _painted(TestChapter c, MeasuredParagraph m, {bool? justify}) =>
    const FlutterPaintParagraphFactory().build(
      m.spec,
      m.width,
      colorsOf(c),
      justify:
          justify ??
          (m.spec.align == TextAlignSpec.justify && m.width.isFinite),
      fallbackText: kPaintText,
    );

/// O primeiro trecho de texto da linha [line] do parágrafo do item.
PositionSpan _spanOfLine(PageContent page, TextLinesItem item, int line) {
  final m = page.paragraphs[item.paragraph];
  return page.positions.firstWhere(
    (s) =>
        s.paragraph == item.paragraph &&
        s.textStart >= 0 &&
        s.start < s.end &&
        m.lineNumberAt(s.textStart) == line,
  );
}

/// Caixas, na página, de `[from, to)` no parágrafo de pintura [p] do item.
List<LayoutRect> _paintedBoxes(
  ui.Paragraph p,
  TextLinesItem item,
  int from,
  int to,
) => [
  for (final b in p.getBoxesForRange(from, to))
    LayoutRect(
      b.left + item.dx,
      b.top + item.dy,
      b.right - b.left,
      b.bottom - b.top,
    ),
];

/// [rects] cobre de [left] a [right] (tolerância de meio pixel).
void _covers(List<LayoutRect> rects, double left, double right, String why) {
  expect(rects, isNotEmpty, reason: why);
  final lo = rects.map((r) => r.left).reduce((a, b) => a < b ? a : b);
  final hi = rects.map((r) => r.right).reduce((a, b) => a > b ? a : b);
  expect(lo, closeTo(left, 0.5), reason: '$why: início $rects');
  expect(hi, closeTo(right, 0.5), reason: '$why: fim $rects');
}

void main() {
  setUpAll(loadRealFonts);

  test('justify LTR: o destaque de "Call me Ishmael" cobre até o "l" '
      'pintado (com o espaço extra da justificação)', () async {
    final c = chapter(
      '<p lang="en">$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    expect(m.lineCount, greaterThan(2));
    final s = _spanOfLine(page, item, 0);
    final t0 = s.textStart;
    expect(m.spec.text.substring(t0, t0 + 15), 'Call me Ishmael');
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final want = _paintedBoxes(p, item, t0, t0 + 15);
    final rects = rectsForRange(
      page,
      DocumentPosition(0, s.node, s.start),
      DocumentPosition(0, s.node, s.start + 15),
    );
    _covers(
      rects,
      want.first.left,
      want.map((r) => r.right).reduce((a, b) => a > b ? a : b),
      'Call me Ishmael',
    );
  });

  test('justify LTR: a última palavra da linha esticada é destacada até a '
      'borda direita pintada', () async {
    final c = chapter(
      '<p lang="en">$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    final line = m.lineAt(0);
    final s = _spanOfLine(page, item, 0);
    final text = m.spec.text;
    var end = line.end;
    while (end > line.start && text.codeUnitAt(end - 1) == 0x20) {
      end--;
    }
    final begin = text.lastIndexOf(' ', end - 1) + 1;
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final want = _paintedBoxes(p, item, begin, end);
    // A linha esticada encosta na borda do conteúdo (24 + 400).
    expect(want.last.right, closeTo(424, 0.5));
    final rects = rectsForRange(
      page,
      DocumentPosition(0, s.node, s.start + begin - s.textStart),
      DocumentPosition(0, s.node, s.start + end - s.textStart),
    );
    _covers(
      rects,
      want.first.left,
      want.last.right,
      text.substring(begin, end),
    );
  });

  test('justify LTR: ida e volta ponto ↔ posição pelos glifos pintados '
      '(toque no fim de palavra da linha esticada)', () async {
    final c = chapter(
      '<p lang="en">$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    expect(_paintedRoundTrip(c, page), greaterThan(150));
  });

  test('justify LTR: a palavra sob o ponto pintado e a seleção dela '
      '(wordRangeAtPoint + rectsForRange)', () async {
    final c = chapter(
      '<p lang="en">$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    final p = _painted(c, m);
    addTearDown(p.dispose);
    // O "l" final de "Ishmael" (offset 14), onde a pintura o põe.
    final b = p.getBoxesForRange(14, 15).first;
    final w = wordRangeAtPoint(
      page,
      (b.left + b.right) / 2 + item.dx,
      (b.top + b.bottom) / 2 + item.dy,
    );
    expect(w, (start: _docAt(page, item, 8), end: _docAt(page, item, 15)));
    _matchesPainted(c, page, item, 8, 15);
  });

  test('justify RTL (árabe): o destaque de palavras numa linha esticada '
      'bate com os glifos pintados', () async {
    final c = chapter(
      '<p dir="rtl">$_arabic</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    expect(m.lineCount, greaterThan(1));
    final line = m.lineAt(0);
    // "الولد إلى" (meio da linha) e a última palavra lógica da linha (a
    // da esquerda, que a justificação leva até a borda).
    _matchesPainted(c, page, item, 4, 13);
    var end = line.end;
    while (end > line.start && m.spec.text.codeUnitAt(end - 1) == 0x20) {
      end--;
    }
    final begin = m.spec.text.lastIndexOf(' ', end - 1) + 1;
    _matchesPainted(c, page, item, begin, end);
    expect(_paintedRoundTrip(c, page), greaterThan(60));
  });

  test('justify CJK: destaque e ida e volta pelos glifos pintados', () async {
    final c = chapter(
      '<p lang="ja">$_cjk</p>',
      css: '$_base p{font-family:"CJKF"; text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    expect(m.lineCount, greaterThan(2));
    _matchesPainted(c, page, item, 2, m.lineAt(0).end - 1);
    expect(_paintedRoundTrip(c, page), greaterThan(60));
  });

  // ---------------------------------------------------- regressão vizinha

  test('regressão: destaque cruzando linhas de um parágrafo justificado '
      '(cada linha bate com a pintura, a última sem esticar)', () async {
    final c = chapter(
      '<p lang="en">$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    final last = m.lineAt(m.lineCount - 1);
    // Da linha 0 até o meio da última.
    _matchesPainted(c, page, item, 8, last.start + 6);
  });

  test('regressão: destaque na última linha do parágrafo justificado (não '
      'esticada) termina no fim natural da palavra', () async {
    final c = chapter(
      '<p lang="en">$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    final last = m.lineAt(m.lineCount - 1);
    final text = m.spec.text;
    final end = text.length - 1; // sem o ponto final
    final begin = text.lastIndexOf(' ', end - 1) + 1;
    expect(begin, greaterThan(last.start));
    _matchesPainted(c, page, item, begin, end);
    final rects = rectsForRange(
      page,
      _docAt(page, item, begin),
      _docAt(page, item, end),
    );
    // A última linha fica no comprimento natural: longe da borda.
    expect(rects.single.right, lessThan(424 - 20));
  });

  test('regressão: destaque em parágrafo alinhado ao início (sem '
      'justificação) segue a medida', () async {
    final c = chapter('<p lang="en">$_moby</p>', css: _base);
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    expect(m.spec.align, isNot(TextAlignSpec.justify));
    _matchesPainted(c, page, item, 0, 15);
    _matchesPainted(c, page, item, 8, m.lineAt(1).end - 2);
    expect(_paintedRoundTrip(c, page), greaterThan(150));
  });

  test('regressão: linha que termina em <br> num parágrafo justificado não '
      'estica, e as seguintes esticam', () async {
    final c = chapter(
      '<p lang="en">Call me Ishmael.<br/>$_moby</p>',
      css: '$_base p{text-align:justify}',
    );
    final page = (await realPages(c)).first;
    expect(_paintedRoundTrip(c, page), greaterThan(150));
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    expect(m.lineAt(0).hardBreak, isTrue);
    _matchesPainted(c, page, item, 0, 15);
    final rects = rectsForRange(
      page,
      _docAt(page, item, 0),
      _docAt(page, item, 15),
    );
    expect(rects.single.right, lessThan(424 - 100));
  });

  // ------------------------------------------- medidor (FlutterTextMeasurer)

  group('FlutterMeasuredParagraph de um justify', () {
    const width = 300.0;
    final text = pseudoWords(60);

    List<(double, double)> boxes(List<LayoutRect> r) => [
      for (final b in r) (b.left, b.right),
    ];

    test('boxesFor/offsetAt seguem o justificado da pintura; lineAt segue '
        'natural (contrato das larguras)', () {
      final spec = realParagraph(text, align: TextAlignSpec.justify);
      final m = const FlutterTextMeasurer().layout(spec, width);
      addTearDown(m.dispose);
      final start = const FlutterTextMeasurer().layout(
        realParagraph(text),
        width,
      );
      addTearDown(start.dispose);
      final j = buildParagraph(spec, ui.TextAlign.justify)
        ..layout(const ui.ParagraphConstraints(width: width));
      addTearDown(j.dispose);
      expect(m.lineCount, greaterThan(3));
      for (var i = 0; i < m.lineCount; i++) {
        final l = m.lineAt(i);
        // Largura natural, igual à de um `start`.
        expect(l.width, closeTo(start.lineAt(i).width, 1e-6));
        expect(l.width, lessThan(width - 0.5), reason: 'linha $i');
        final mine = m.boxesFor(l.start, l.end);
        final painted = [
          for (final b in j.getBoxesForRange(l.start, l.end)) (b.left, b.right),
        ];
        expect(boxes(mine), painted, reason: 'linha $i');
      }
      // O último caractere da 1ª linha (sem os espaços finais) fica na
      // borda; o ponto logo antes da borda cai nele.
      final l0 = m.lineAt(0);
      var end = l0.end;
      while (text.codeUnitAt(end - 1) == 0x20) {
        end--;
      }
      expect(m.boxesFor(end - 1, end).single.right, closeTo(width, 0.5));
      expect(m.offsetAt(width - 0.5, l0.top + 1), end);
      expect(start.offsetAt(width - 0.5, l0.top + 1), l0.end);
    });

    test(
      'regressão: start, left e largura infinita não mudam de geometria',
      () {
        for (final align in [TextAlignSpec.start, TextAlignSpec.left]) {
          final spec = realParagraph(text, align: align);
          final m = const FlutterTextMeasurer().layout(spec, width);
          addTearDown(m.dispose);
          final e = buildParagraph(spec, effectiveAlign(spec, width))
            ..layout(const ui.ParagraphConstraints(width: width));
          addTearDown(e.dispose);
          expect(boxes(m.boxesFor(0, text.length)), [
            for (final b in e.getBoxesForRange(0, text.length))
              (b.left, b.right),
          ]);
        }
        final spec = realParagraph(text, align: TextAlignSpec.justify);
        final inf = const FlutterTextMeasurer().layout(spec, double.infinity);
        addTearDown(inf.dispose);
        expect(inf.lineCount, 1);
        final b = inf.boxesFor(0, text.length);
        expect(b.last.right, closeTo(inf.lineAt(0).width, 0.5));
      },
    );

    test('regressão: relayout depois de uma consulta usa a largura nova; '
        'dispose depois da consulta não falha', () {
      final spec = realParagraph(text, align: TextAlignSpec.justify);
      const measurer = FlutterTextMeasurer();
      final a = measurer.layout(spec, width);
      expect(a.boxesFor(0, 5), isNotEmpty);
      final b = measurer.relayout(a, 200);
      addTearDown(b.dispose);
      final j = buildParagraph(spec, ui.TextAlign.justify)
        ..layout(const ui.ParagraphConstraints(width: 200));
      addTearDown(j.dispose);
      final l = b.lineAt(0);
      expect(boxes(b.boxesFor(l.start, l.end)), [
        for (final r in j.getBoxesForRange(l.start, l.end)) (r.left, r.right),
      ]);
      final c = measurer.layout(spec, width);
      expect(c.boxesFor(0, 5), isNotEmpty);
      c.dispose();
      c.dispose();
    });
  });
}
