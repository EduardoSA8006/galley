// Ruby (furigana) em linha CJK justificada com o medidor real (defeito 2 do
// motor): a base e a anotação de cada ruby têm de ficar centradas no espaço
// que a pintura reserva para ele — o placeholder do parágrafo de pintura
// justificado, com o espaço extra entre os ideogramas —, sem cobrir os
// caracteres vizinhos pintados.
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
import '../../../support/memory_probe.dart' show pngHeader;
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _base =
    'body{margin:0; font-family:"CJKF"; font-size:18px} p{margin:0}';

const String _justify = '$_base p{text-align:justify}';

/// Parágrafo CJK com rubies no meio das linhas (bases distintas: o teste as
/// acha pelo texto). Na largura de 400 px, dá várias linhas esticadas.
const String _rubyText =
    '吾輩は猫である。<ruby>名前<rt>なまえ</rt></ruby>はまだ無い。'
    '<ruby>東京<rt>とうきょう</rt></ruby>の<ruby>大学<rt>だいがく</rt></ruby>の'
    '<ruby>先生<rt>せんせい</rt></ruby>は、今年の春に日本語の文字と漢字の'
    '本を出した。朝の<ruby>電車<rt>でんしゃ</rt></ruby>で駅へ行き、夜は山と'
    '川を見て、何時に来るかを人に聞いた。吾輩は猫である。名前はまだ無い。'
    '東京の大学の先生は、今年の春に日本語の文字と漢字の本を出した。';

/// Um ruby pintado: a base e a anotação (itens de texto próprios) e o
/// placeholder dele ([placeholder], no offset [at]) no parágrafo de [owner].
typedef _Ruby = ({
  String base,
  TextLinesItem baseItem,
  TextLinesItem annotationItem,
  TextLinesItem owner,
  int placeholder,
  int at,
});

/// O parágrafo de pintura de [m] como o pintor monta.
ui.Paragraph _painted(TestChapter c, MeasuredParagraph m) =>
    const FlutterPaintParagraphFactory().build(
      m.spec,
      m.width,
      colorsOf(c),
      justify: m.spec.align == TextAlignSpec.justify && m.width.isFinite,
      fallbackText: kPaintText,
    );

/// Offsets dos U+FFFC de [text]: o do placeholder `i` é o `i`-ésimo.
List<int> _objects(String text) => [
  for (var i = 0; i < text.length; i++)
    if (text.codeUnitAt(i) == 0xFFFC) i,
];

/// Os rubies da página: cada placeholder `ruby` dos parágrafos que os têm,
/// com a base e a anotação (os outros itens de texto, na ordem em que o
/// layout os entrega: anotação, base).
List<_Ruby> _rubies(PageContent page) {
  final items = page.items.whereType<TextLinesItem>().toList();
  bool hasRuby(TextLinesItem it) => page
      .paragraphs[it.paragraph]
      .spec
      .placeholders
      .any((p) => p.kind == PlaceholderKind.ruby);
  final slots = <(TextLinesItem, int, int)>[];
  for (final owner in items.where(hasRuby)) {
    final m = page.paragraphs[owner.paragraph];
    final objects = _objects(m.spec.text);
    final specs = m.spec.placeholders;
    for (var i = 0; i < specs.length && i < objects.length; i++) {
      if (specs[i].kind != PlaceholderKind.ruby) continue;
      final line = m.lineNumberAt(objects[i]);
      if (line < owner.firstLine || line >= owner.firstLine + owner.lineCount) {
        continue;
      }
      slots.add((owner, i, objects[i]));
    }
  }
  final extras = [
    for (final it in items)
      if (!hasRuby(it)) it,
  ];
  expect(extras.length, 2 * slots.length, reason: 'anotação + base por ruby');
  return [
    for (var k = 0; k < slots.length; k++)
      (
        base: page.paragraphs[extras[2 * k + 1].paragraph].spec.text,
        baseItem: extras[2 * k + 1],
        annotationItem: extras[2 * k],
        owner: slots[k].$1,
        placeholder: slots[k].$2,
        at: slots[k].$3,
      ),
  ];
}

/// Centro horizontal de um item de uma linha só (largura natural).
double _center(PageContent page, TextLinesItem item) =>
    item.dx + page.paragraphs[item.paragraph].maxIntrinsicWidth / 2;

/// Confere cada ruby de [page] contra a pintura: base e anotação centradas
/// no placeholder pintado ([placement]) e/ou a base sem cobrir os vizinhos
/// pintados ([overlap]). Devolve quantos rubies conferiu.
int _checkAgainstPainting(
  TestChapter c,
  PageContent page, {
  bool placement = true,
  bool overlap = true,
}) {
  final rubies = _rubies(page);
  for (final r in rubies) {
    final m = page.paragraphs[r.owner.paragraph];
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final box = p.getBoxesForPlaceholders()[r.placeholder];
    final want = r.owner.dx + (box.left + box.right) / 2;
    if (placement) {
      expect(
        _center(page, r.baseItem),
        closeTo(want, 0.5),
        reason: '${r.base}: base fora do placeholder pintado',
      );
      expect(
        _center(page, r.annotationItem),
        closeTo(want, 0.5),
        reason: '${r.base}: anotação fora do placeholder pintado',
      );
    }
    if (!overlap) continue;
    // A base pintada não invade os caracteres vizinhos pintados (o
    // sintoma: も sobre 薄).
    final bw = page.paragraphs[r.baseItem.paragraph].maxIntrinsicWidth;
    final bl = r.baseItem.dx;
    final br = bl + bw;
    final at = r.at;
    for (final n in [at - 1, at + 1]) {
      if (n < 0 || n >= m.spec.text.length) continue;
      if (m.spec.text.codeUnitAt(n) == 0xFFFC) continue;
      if (m.lineNumberAt(n) != m.lineNumberAt(at)) continue;
      for (final b in p.getBoxesForRange(n, n + 1)) {
        final l = r.owner.dx + b.left;
        final rr = r.owner.dx + b.right;
        expect(
          br <= l + 0.5 || bl >= rr - 0.5,
          isTrue,
          reason:
              '${r.base} [$bl, $br] sobre "${m.spec.text[n]}" pintado '
              '[$l, $rr]',
        );
      }
    }
  }
  return rubies.length;
}

/// O trecho de posição do texto da base [r] (o mapa do SP7 para a base).
PositionSpan _baseSpan(PageContent page, _Ruby r) => page.positions.firstWhere(
  (s) => s.paragraph == r.baseItem.paragraph && s.start < s.end,
);

/// A pintura estica a linha de [m] que contém o placeholder de [r]?
bool _onStretchedLine(MeasuredParagraph m, _Ruby r) {
  final line = m.lineNumberAt(r.at);
  return line < m.lineCount - 1 && !m.lineAt(line).hardBreak;
}

/// [_rubyText] sem os rubies (só as bases, no texto corrido).
final String _plainText = _rubyText
    .replaceAll(RegExp('<rt>[^<]*</rt>'), '')
    .replaceAll(RegExp('</?ruby>'), '');

void main() {
  setUpAll(loadRealFonts);

  test('justify CJK: base e anotação do ruby ficam centradas no placeholder '
      'pintado', () async {
    final c = chapter('<p lang="ja">$_rubyText</p>', css: _justify);
    final page = (await realPages(c)).first;
    final main = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[main.paragraph];
    expect(m.lineCount, greaterThan(2));
    final rubies = _rubies(page);
    expect(rubies.length, 5);
    expect(rubies.where((r) => _onStretchedLine(m, r)).length, 5);
    expect(_checkAgainstPainting(c, page, overlap: false), 5);
  });

  test('justify CJK: a base do ruby não cobre os ideogramas vizinhos '
      'pintados', () async {
    final c = chapter('<p lang="ja">$_rubyText</p>', css: _justify);
    final page = (await realPages(c)).first;
    expect(_checkAgainstPainting(c, page, placement: false), 5);
  });

  test('justify CJK: seleção e toque sobre a base do ruby seguem a base '
      'pintada', () async {
    final c = chapter('<p lang="ja">$_rubyText</p>', css: _justify);
    final page = (await realPages(c)).first;
    final rubies = _rubies(page);
    expect(rubies, hasLength(5));
    for (final r in rubies) {
      final s = _baseSpan(page, r);
      final rects = rectsForRange(
        page,
        DocumentPosition(0, s.node, s.start),
        DocumentPosition(0, s.node, s.end),
      );
      expect(rects, isNotEmpty, reason: r.base);
      final bw = page.paragraphs[r.baseItem.paragraph].maxIntrinsicWidth;
      final lo = rects.map((q) => q.left).reduce((a, b) => a < b ? a : b);
      final hi = rects.map((q) => q.right).reduce((a, b) => a > b ? a : b);
      final m = page.paragraphs[r.owner.paragraph];
      final p = _painted(c, m);
      addTearDown(p.dispose);
      final box = p.getBoxesForPlaceholders()[r.placeholder];
      final center = r.owner.dx + (box.left + box.right) / 2;
      expect(lo, closeTo(center - bw / 2, 0.5), reason: '${r.base}: início');
      expect(hi, closeTo(center + bw / 2, 0.5), reason: '${r.base}: fim');
      // Toque no centro do 1º ideograma da base pintada → ele.
      final first = rects.first;
      expect(
        positionAtPoint(
          page,
          center - bw / 2 + bw / (2 * r.base.length),
          first.top + first.height / 2,
        ),
        DocumentPosition(0, s.node, s.start),
        reason: r.base,
      );
    }
  });

  // ---------------------------------------------------- regressão vizinha

  test('regressão: ruby em parágrafo alinhado ao início (sem justificação) '
      'segue no placeholder medido', () async {
    final c = chapter('<p lang="ja">$_rubyText</p>', css: _base);
    final page = (await realPages(c)).first;
    final main = page.items.whereType<TextLinesItem>().first;
    expect(
      page.paragraphs[main.paragraph].spec.align,
      isNot(TextAlignSpec.justify),
    );
    expect(_checkAgainstPainting(c, page), 5);
  });

  test('regressão: ruby na última linha do parágrafo justificado (não '
      'esticada) fica no placeholder natural', () async {
    final c = chapter(
      '<p lang="ja">$_rubyText夜は<ruby>記憶<rt>きおく</rt></ruby>した。</p>',
      css: _justify,
    );
    final page = (await realPages(c)).first;
    final main = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[main.paragraph];
    final rubies = _rubies(page);
    expect(rubies.length, 6);
    expect(m.lineNumberAt(rubies.last.at), m.lineCount - 1);
    expect(_onStretchedLine(m, rubies.last), isFalse);
    expect(_checkAgainstPainting(c, page), 6);
  });

  test('regressão: ruby com anotação mais larga que a base em linha '
      'justificada', () async {
    final c = chapter(
      '<p lang="ja">吾輩は猫である。名前は<ruby>無<rt>なかったのである</rt></ruby>'
      'まだ無い。$_rubyText</p>',
      css: _justify,
    );
    final page = (await realPages(c)).first;
    final rubies = _rubies(page);
    final long = rubies.firstWhere((r) => r.base == '無');
    final m = page.paragraphs[long.owner.paragraph];
    expect(_onStretchedLine(m, long), isTrue);
    expect(
      page.paragraphs[long.annotationItem.paragraph].maxIntrinsicWidth,
      greaterThan(
        2 * page.paragraphs[long.baseItem.paragraph].maxIntrinsicWidth,
      ),
    );
    expect(_checkAgainstPainting(c, page), rubies.length);
  });

  test('regressão: CJK justificado sem ruby (com recuo): o texto segue a '
      'pintura e não ganha itens extras', () async {
    final c = chapter(
      '<p lang="ja">$_plainText</p>',
      css: '$_justify p{text-indent:1em}',
    );
    final page = (await realPages(c)).first;
    final items = page.items.whereType<TextLinesItem>().toList();
    expect(items, hasLength(1));
    final item = items.single;
    final m = page.paragraphs[item.paragraph];
    expect(m.spec.placeholders.map((p) => p.kind), [PlaceholderKind.indent]);
    expect(m.lineCount, greaterThan(2));
    final p = _painted(c, m);
    addTearDown(p.dispose);
    // O último ideograma de cada linha esticada: o toque nele (onde a
    // pintura o põe, na borda) dá ele, e a caixa dele o contém.
    for (var l = 0; l < m.lineCount - 1; l++) {
      final t = m.lineAt(l).end - 1;
      final b = p.getBoxesForRange(t, t + 1).single;
      final x = (b.left + b.right) / 2 + item.dx;
      final y = (b.top + b.bottom) / 2 + item.dy;
      final pos = positionAtPoint(page, x, y)!;
      final rects = rectsForRange(
        page,
        pos,
        DocumentPosition(0, pos.node, pos.offset + 1),
      );
      expect(
        rects.any((q) => q.left - 0.01 <= x && x <= q.right + 0.01),
        isTrue,
        reason: 'linha $l, "${m.spec.text[t]}": $rects',
      );
    }
  });

  test('regressão: latino justificado com inline-block — a caixa fica no '
      'placeholder pintado (o mesmo caminho do ruby) e o texto segue a '
      'pintura', () async {
    const block =
        '<span style="display:inline-block;width:20px;height:10px;'
        'background-color:#f00"></span>';
    final c = chapter(
      '<p lang="en">Call me Ishmael. Some $block years ago, never mind how '
      'long precisely, having little or no money in my purse, and nothing '
      'particular to interest me on shore.</p>',
      css:
          'body{margin:0; font-family:"Serif"; font-size:18px} '
          'p{margin:0; text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().single;
    final m = page.paragraphs[item.paragraph];
    final at = _objects(m.spec.text).single;
    expect(m.lineNumberAt(at), lessThan(m.lineCount - 1));
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final box = p.getBoxesForPlaceholders().single;
    final deco = page.items.whereType<BoxDecorationItem>().single;
    expect(deco.rect.left, closeTo(item.dx + box.left, 0.5));
    expect(deco.rect.width, closeTo(20, 0.01));
    // As palavras em volta seguem onde a pintura as põe.
    for (final t in [at - 2, at + 2]) {
      final b = p.getBoxesForRange(t, t + 1).single;
      final x = (b.left + b.right) / 2 + item.dx;
      final y = (b.top + b.bottom) / 2 + item.dy;
      final pos = positionAtPoint(page, x, y)!;
      final rects = rectsForRange(
        page,
        pos,
        DocumentPosition(0, pos.node, pos.offset + 1),
      );
      expect(
        rects.any((q) => q.left - 0.01 <= x && x <= q.right + 0.01),
        isTrue,
        reason: '"${m.spec.text[t]}": $rects',
      );
    }
  });

  // --------------------------------------------- RTL, sup e imagem em linha

  test('regressão: árabe (RTL) justificado com inline-block — a caixa fica '
      'no placeholder pintado', () async {
    const block =
        '<span style="display:inline-block;width:20px;height:10px;'
        'background-color:#f00"></span>';
    final c = chapter(
      '<p dir="rtl">ذهب الولد إلى $block المدرسة في الصباح الباكر وقرأ '
      'كتابا جميلا عن البحر والسفن والنجوم ثم عاد إلى البيت مع أصدقائه '
      'الكثيرين</p>',
      css:
          'body{margin:0; font-family:"ArabicF"; font-size:18px} '
          'p{margin:0; text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().single;
    final m = page.paragraphs[item.paragraph];
    final at = _objects(m.spec.text).single;
    expect(m.lineNumberAt(at), lessThan(m.lineCount - 1));
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final box = p.getBoxesForPlaceholders().single;
    final deco = page.items.whereType<BoxDecorationItem>().single;
    expect(deco.rect.left, closeTo(item.dx + box.left, 0.5));
  });

  test('regressão: <sup> (vertical-align) em linha justificada fica no '
      'placeholder pintado, e a seleção dele também', () async {
    final c = chapter(
      '<p lang="en">Call me Ishmael. Some years<sup>12</sup> ago, never '
      'mind how long precisely, having little or no money in my purse, and '
      'nothing particular to interest me on shore.</p>',
      css:
          'body{margin:0; font-family:"Serif"; font-size:18px} '
          'p{margin:0; text-align:justify}',
    );
    final page = (await realPages(c)).first;
    final items = page.items.whereType<TextLinesItem>().toList();
    final owner = items.first;
    final m = page.paragraphs[owner.paragraph];
    expect(m.spec.placeholders.single.kind, PlaceholderKind.verticalAlign);
    final at = _objects(m.spec.text).single;
    expect(m.lineNumberAt(at), lessThan(m.lineCount - 1));
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final box = p.getBoxesForPlaceholders().single;
    final sup = items.firstWhere(
      (it) => page.paragraphs[it.paragraph].spec.text == '12',
    );
    expect(sup.dx, closeTo(owner.dx + box.left, 0.5));
    final s = page.positions.firstWhere(
      (s) => s.paragraph == sup.paragraph && s.start < s.end,
    );
    final rects = rectsForRange(
      page,
      DocumentPosition(0, s.node, s.start),
      DocumentPosition(0, s.node, s.end),
    );
    expect(rects.first.left, closeTo(owner.dx + box.left, 0.5));
  });

  test('regressão: imagem em linha justificada fica no placeholder '
      'pintado', () async {
    final c = chapter(
      '<p lang="en">Call me Ishmael. Some <img src="../images/a.png" '
      'style="width:16px;height:12px"/> years ago, never mind how long '
      'precisely, having little or no money in my purse, and nothing '
      'particular to interest me on shore.</p>',
      css:
          'body{margin:0; font-family:"Serif"; font-size:18px} '
          'p{margin:0; text-align:justify}',
    );
    final page = (await realPages(
      c,
      resources: {'OEBPS/images/a.png': pngHeader(16, 12)},
    )).first;
    final item = page.items.whereType<TextLinesItem>().single;
    final m = page.paragraphs[item.paragraph];
    final at = _objects(m.spec.text).single;
    expect(m.spec.placeholders.single.kind, PlaceholderKind.image);
    expect(m.lineNumberAt(at), lessThan(m.lineCount - 1));
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final box = p.getBoxesForPlaceholders().single;
    final img = page.items.whereType<ImageItem>().single;
    expect(img.rect.left, closeTo(item.dx + box.left, 0.5));
  });

  // ------------------------------- paintedPlaceholderBoxes (medidor real)

  test('paintedPlaceholderBoxes num justify: as caixas do parágrafo '
      'pintado (esticado); placeholderBoxes fica na medida', () async {
    final c = chapter('<p lang="ja">$_rubyText</p>', css: _justify);
    final page = (await realPages(c)).first;
    final owner = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[owner.paragraph];
    final p = _painted(c, m);
    addTearDown(p.dispose);
    final want = p.getBoxesForPlaceholders();
    final got = m.paintedPlaceholderBoxes;
    expect(got, hasLength(want.length));
    var moved = 0;
    for (var i = 0; i < want.length; i++) {
      expect(got[i].left, closeTo(want[i].left, 1e-6), reason: 'caixa $i');
      expect(got[i].width, closeTo(want[i].right - want[i].left, 1e-6));
      if ((got[i].left - m.placeholderBoxes[i].left).abs() > 0.5) moved++;
    }
    expect(moved, greaterThan(0), reason: 'alguma linha com ruby esticada');
  });

  test('mergePaintedPlaceholderBoxes: sem caixa pintada, cai na da medida', () {
    const m = [LayoutRect(1, 2, 3, 4), LayoutRect(10, 2, 3, 4)];
    const p = [LayoutRect(5, 6, 3, 4)];
    final got = mergePaintedPlaceholderBoxes(p, m);
    expect(got, [p[0], m[1]]);
    expect(mergePaintedPlaceholderBoxes(const [], m), m);
    expect(() => got.add(m[0]), throwsUnsupportedError);
  });

  test('regressão: paintedPlaceholderBoxes fora do justify são as de '
      'placeholderBoxes, sem montar o parágrafo justificado', () async {
    final c = chapter('<p lang="ja">$_rubyText</p>', css: _base);
    final page = (await realPages(c)).first;
    final owner = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[owner.paragraph];
    final before = FlutterMeasuredParagraph.justifiedBuilds;
    expect(m.paintedPlaceholderBoxes, same(m.placeholderBoxes));
    expect(FlutterMeasuredParagraph.justifiedBuilds - before, 0);
  });

  // ------------------------------------------------- custo na paginação

  test('custo: parágrafos justificados com recuo e sem outros placeholders '
      'não montam o parágrafo justificado na paginação', () async {
    final c = chapter(
      '<p lang="en">${'Call me Ishmael. Some years ago, never mind how '
              'long precisely, having little or no money in my purse. ' * 3}</p>'
      '<p lang="ja">$_plainText</p>',
      css:
          'body{margin:0; font-family:"Serif","CJKF"; font-size:18px} '
          'p{margin:0; text-indent:1em; text-align:justify}',
    );
    final before = FlutterMeasuredParagraph.justifiedBuilds;
    final page = (await realPages(c)).first;
    expect(FlutterMeasuredParagraph.justifiedBuilds - before, 0);
    // Os dois têm o recuo como placeholder e linhas esticadas.
    final items = page.items.whereType<TextLinesItem>().toList();
    expect(items, hasLength(2));
    for (final it in items) {
      final m = page.paragraphs[it.paragraph];
      expect(m.spec.placeholders.map((p) => p.kind), [PlaceholderKind.indent]);
      expect(m.lineCount, greaterThan(1));
    }
  });

  test('custo: o espaço lateral de elemento em linha, da direita para a '
      'esquerda, também não', () async {
    final c = chapter(
      '<p>${'שלום לכולם וברוכים הבאים אל <i>הספר</i> הזה. ' * 12}</p>',
      css:
          'body{margin:0; font-family:"Serif","ArabicF"; font-size:18px} '
          'p{margin:0; direction:rtl; text-align:justify} i{padding:0 9px}',
    );
    final before = FlutterMeasuredParagraph.justifiedBuilds;
    final page = (await realPages(c)).first;
    expect(FlutterMeasuredParagraph.justifiedBuilds - before, 0);
    final item = page.items.whereType<TextLinesItem>().first;
    final m = page.paragraphs[item.paragraph];
    expect(m.lineCount, greaterThan(2));
    expect(m.spec.placeholders.map((p) => p.kind).toSet(), {
      PlaceholderKind.spaceStart,
      PlaceholderKind.spaceEnd,
    });
  });

  test('custo: só o parágrafo com ruby em linha esticada monta o '
      'justificado na paginação (uma vez)', () async {
    final c = chapter(
      '<p lang="ja">$_plainText</p><p lang="ja">$_rubyText</p>'
      '<p lang="ja">$_plainText</p>',
      css: '$_justify p{text-indent:1em}',
    );
    final before = FlutterMeasuredParagraph.justifiedBuilds;
    await realPages(c);
    expect(FlutterMeasuredParagraph.justifiedBuilds - before, 1);
  });
}
