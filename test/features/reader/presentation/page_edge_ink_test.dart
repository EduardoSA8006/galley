// A tinta das letras nas bordas da página: com a entrelinha menor que a
// altura da fonte, a tinta passa da caixa da linha. No modo de páginas nada
// da linha de outra página aparece, e a primeira e a última linha saem
// inteiras (a sobra vai para a margem). Medidor real, fontes de
// `test/fixtures/fonts/`, pixels da página pintada.
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart';
import '../../../support/real_fonts.dart';

const String _base =
    'body{margin:0; font-family:"Serif"; font-size:18px; widows:1; orphans:1} '
    'p{margin:0}';

const ui.Rect _all = ui.Rect.fromLTWH(0, 0, 448, 624);

/// Linhas com descendentes e acento de maiúscula.
const String _line = 'gjpqy É Ã xgjpqy';

Future<Pixels> _pixels(
  PageContent page,
  TestChapter c, {
  bool continuous = false,
}) async {
  final image = await renderPage(page, colorsOf(c), continuous: continuous);
  addTearDown(image.dispose);
  return Pixels.of(image);
}

/// Primeira linha de base e última da página (coordenadas da página).
(double, double) _baselines(PageContent page) {
  var first = double.infinity;
  var last = double.negativeInfinity;
  for (final i in page.items.whereType<TextLinesItem>()) {
    final m = page.paragraphs[i.paragraph];
    final a = i.dy + m.lineAt(i.firstLine).baseline;
    final b = i.dy + m.lineAt(i.firstLine + i.lineCount - 1).baseline;
    if (a < first) first = a;
    if (b > last) last = b;
  }
  return (first, last);
}

/// Topo e fundo da tinta em [px].
(int, int) _inkRows(Pixels px, [ui.Rect area = _all]) {
  var top = 1 << 30;
  var bottom = -1;
  for (final (_, y) in px.inkIn(area, kPaintBackground)) {
    if (y < top) top = y;
    if (y + 1 > bottom) bottom = y + 1;
  }
  return (top, bottom);
}

void _expectSame(Pixels a, Pixels b, {String reason = ''}) {
  for (var y = 0; y < 624; y++) {
    for (var x = 0; x < 448; x++) {
      if (a.at(x, y) != b.at(x, y)) fail('$reason difere em ($x, $y)');
    }
  }
}

void main() {
  setUpAll(loadRealFonts);

  for (final (name, lh) in [
    ('1.0', 'line-height:1'),
    ('1.1', 'line-height:1.1'),
    ('1.2', 'line-height:1.2'),
    ('normal', ''),
  ]) {
    group('entrelinha $name', () {
      // As mesmas linhas num parágrafo só (`br`) e uma por parágrafo: neste
      // nada pode vazar, porque a linha de fora não está no parágrafo.
      Future<(TestChapter, List<PageContent>)> open(String body) async {
        final c = chapter(body, css: '$_base p{$lh}');
        return (c, await realPages(c));
      }

      final joined =
          '<p>${[for (var i = 0; i < 90; i++) _line].join('<br/>')}</p>';
      final apart = [for (var i = 0; i < 90; i++) '<p>$_line</p>'].join();

      test('a linha de outra página não aparece', () async {
        final (a, pages) = await open(joined);
        final (b, reference) = await open(apart);
        expect(pages.length, greaterThan(2));
        expect(pages.length, reference.length);
        for (var i = 0; i < pages.length; i++) {
          _expectSame(
            await _pixels(pages[i], a),
            await _pixels(reference[i], b),
          );
        }
      });

      test('a primeira e a última linha saem inteiras', () async {
        final (c, one) = await open('<p style="margin-top:100px">$_line</p>');
        final (baseline, _) = _baselines(one.single);
        final (top, bottom) = _inkRows(await _pixels(one.single, c));
        final above = baseline - top;
        final below = bottom - baseline;
        final (d, pages) = await open(joined);
        for (final page in pages) {
          final (first, last) = _baselines(page);
          final (t, b) = _inkRows(await _pixels(page, d));
          expect(first - t, closeTo(above, 1.01), reason: 'topo');
          expect(b - last, closeTo(below, 1.01), reason: 'fundo');
        }
      });
    });
  }

  test('float, célula, inline-block, lista e citação: nada de outra página, '
      'e o fundo não passa da área de conteúdo', () async {
    const css =
        '$_base p,li,td{line-height:1} .f{float:left; width:200px} '
        '.q{background:#ffeecc; padding:0 10px} '
        'table{border-spacing:0} td{padding:0} .i{display:inline-block} '
        'ol{margin:0; padding-left:40px; list-style-type:lower-alpha}';
    final br = [for (var i = 0; i < 70; i++) _line].join('<br/>');
    final ps = [for (var i = 0; i < 70; i++) '<p>$_line</p>'].join();
    for (final (open, close) in [
      ('<div class="f">', '</div>'),
      ('<table><tr><td>', '</td></tr></table>'),
      ('<div><span class="i">', '</span></div>'),
      ('<ol><li>', '</li></ol>'),
      ('<div class="q">', '</div>'),
    ]) {
      final a = chapter('$open<p>$br</p>$close', css: css);
      final b = chapter('$open$ps$close', css: css);
      final pages = await realPages(a);
      final reference = await realPages(b);
      expect(pages.length, greaterThan(1), reason: open);
      expect(pages.length, reference.length, reason: open);
      for (var i = 0; i < pages.length; i++) {
        final px = await _pixels(pages[i], a);
        _expectSame(
          px,
          await _pixels(reference[i], b),
          reason: '$open página $i',
        );
        if (open.contains('q')) {
          const bg = 0xFFFFEECC;
          expect(px.count(_all, bg), greaterThan(1000));
          expect(px.count(const ui.Rect.fromLTWH(0, 0, 448, 24), bg), 0);
          expect(px.count(const ui.Rect.fromLTWH(0, 600, 448, 24), bg), 0);
        }
      }
    }
  });

  test('marcador da última linha sai inteiro', () async {
    // 32 linhas de 18 px enchem a área; a última é o item "g.".
    final c = chapter(
      '${[for (var i = 0; i < 31; i++) '<p>x</p>'].join()}'
      '<ol start="7"><li>x</li></ol>',
      css:
          '$_base p,li{line-height:1} ol{margin:0; padding-left:40px; '
          'list-style-type:lower-alpha}',
    );
    final page = (await realPages(c)).single;
    final marker = page.items.whereType<ListMarkerItem>().single;
    final (_, bottom) = _inkRows(await _pixels(page, c));
    expect(marker.baseline, greaterThan(590));
    expect(bottom - marker.baseline, greaterThan(3.9), reason: 'cauda do g');
  });

  test('linha remontada pelo hífen: a linha de cima sai inteira no meio da '
      'página', () async {
    const word = 'gpqyj responsabilidade internacional gpqyj telecomunicações ';
    final c = chapter(
      '<p lang="pt">${word * 6}</p>',
      css:
          '$_base p{line-height:1; margin-right:197px; hyphens:auto; '
          'text-align:justify}',
    );
    final page = (await realPages(c)).first;
    var checked = 0;
    for (final item in page.items.whereType<TextLinesItem>()) {
      final m = page.paragraphs[item.paragraph];
      final last = item.firstLine + item.lineCount - 1;
      if (last + 1 >= m.lineCount) continue;
      final l = m.lineAt(last);
      final text = m.spec.text.substring(l.start, l.end);
      if (!text.contains('gpqyj')) continue;
      final alone = PageContent(
        paragraphs: page.paragraphs,
        items: [item],
        positions: const [],
        clip: page.clip,
        start: page.start,
      );
      final (_, bottom) = _inkRows(await _pixels(alone, c));
      expect(bottom - (item.dy + l.baseline), greaterThan(3.9), reason: text);
      checked++;
    }
    expect(checked, greaterThan(0));
  });

  test('rolagem: o texto continua inteiro na emenda das faixas', () async {
    // Margem de cima 24 + 30 linhas de 20 px = 624: a emenda cai entre duas
    // linhas, e a tinta das duas passa dela.
    final c = chapter(
      '<p>${[for (var i = 0; i < 90; i++) _line].join('<br/>')}</p>',
      css: '$_base p{line-height:20px; font-size:22px}',
    );
    final strips = await realPages(c, mode: ReadingMode.scroll);
    expect(strips.length, greaterThan(2));
    final a = await _pixels(strips[0], c, continuous: true);
    final b = await _pixels(strips[1], c, continuous: true);
    int at(int x, int y) => y < 624 ? a.at(x, y) : b.at(x, y - 624);
    // Cada período de 20 px é igual ao de uma linha do meio.
    for (var y = 624 - 30; y < 624 + 30; y++) {
      final same = 324 + (y - 624) % 20;
      for (var x = 0; x < 448; x++) {
        if (at(x, y) != a.at(x, same)) fail('emenda difere em ($x, $y)');
      }
    }
  });

  group('esconder as linhas de fora não move as da página', () {
    const pt =
        'O fígado e a difícil afluência — jogo, quórum, açaí; figo final do '
        'oficial que fugiu, com pressa, da praça. ';
    const ar = 'مرحبا بالعالم مرحبا بالعالم ';
    for (final (name, body) in [
      ('justificado', '<p style="text-align:justify">${pt * 60}</p>'),
      (
        'espaçado',
        '<p style="letter-spacing:1px; word-spacing:3px">${pt * 50}</p>',
      ),
      ('sublinhado', '<p><u>${pt * 30}</u> <s>${pt * 30}</s></p>'),
      ('palavra sem espaço', '<p>${'fiffigjpq' * 500}</p>'),
      ('árabe', '<p dir="rtl" lang="ar">${ar * 130}</p>'),
      (
        'árabe justificado',
        '<p dir="rtl" lang="ar" style="text-align:justify">${ar * 130}</p>',
      ),
    ]) {
      test(name, () async {
        final c = chapter(body, css: '$_base p{line-height:1.6}');
        final pages = await realPages(c);
        expect(pages.length, greaterThan(1));
        for (final page in pages.take(3)) {
          final hidden = await _pixels(page, c);
          // O parágrafo com todas as linhas à vista, só na área de conteúdo.
          final whole = await _pixels(page, c, continuous: true);
          _expectSame(hidden, whole, reason: name);
        }
      });
    }
  });

  test('sublinhado da linha de outra página não aparece', () async {
    final line = '<u>$_line</u>';
    final a = chapter(
      '<p>${[for (var i = 0; i < 70; i++) line].join('<br/>')}</p>',
      css: '$_base p{line-height:0.9}',
    );
    final b = chapter(
      [for (var i = 0; i < 70; i++) '<p>$line</p>'].join(),
      css: '$_base p{line-height:0.9}',
    );
    final pages = await realPages(a);
    final reference = await realPages(b);
    expect(pages.length, reference.length);
    for (var i = 0; i < pages.length; i++) {
      _expectSame(await _pixels(pages[i], a), await _pixels(reference[i], b));
    }
  });

  test(
    'anotação de ruby e capitular na borda saem como sem vizinhas',
    () async {
      const css =
          '$_base p{line-height:1} rt{font-size:9px} '
          '.d::first-letter{float:left; font-size:54px; line-height:0.8}';
      for (final line in [
        '<ruby>gjpq<rt>gjÉ</rt></ruby> gjpqy',
        '<span style="font-size:27px">g</span>jpqy<sup>gÉ</sup><sub>gj</sub>',
      ]) {
        final a = chapter(
          '<p class="d">$_line $_line $_line $_line $_line $_line</p>'
          '<p>${[for (var i = 0; i < 60; i++) line].join('<br/>')}</p>',
          css: css,
        );
        final b = chapter(
          '<p class="d">$_line $_line $_line $_line $_line $_line</p>'
          '${[for (var i = 0; i < 60; i++) '<p>$line</p>'].join()}',
          css: css,
        );
        final pages = await realPages(a);
        final reference = await realPages(b);
        expect(pages.length, greaterThan(1));
        expect(pages.length, reference.length);
        for (var i = 0; i < pages.length; i++) {
          _expectSame(
            await _pixels(pages[i], a),
            await _pixels(reference[i], b),
            reason: '$line página $i',
          );
        }
      }
    },
  );

  test('linha de altura zero na borda da área de conteúdo não some', () async {
    // A altura da linha arredonda para 0 no motor; as letras têm 30 px.
    const css = '$_base .z{font-size:30px; line-height:0.01}';
    final c = chapter('<p class="z">$_line</p>', css: css);
    final page = (await realPages(c)).first;
    final item = page.items.whereType<TextLinesItem>().single;
    final l = page.paragraphs[item.paragraph].lineAt(0);
    expect(l.height, 0);
    for (final edge in [page.clip.top, page.clip.bottom]) {
      final moved = PageContent(
        paragraphs: page.paragraphs,
        items: [TextLinesItem(item.paragraph, 0, 1, item.dx, edge - l.top)],
        positions: const [],
        clip: page.clip,
        start: page.start,
      );
      final (top, bottom) = _inkRows(await _pixels(moved, c));
      expect(bottom - top, greaterThan(20), reason: 'linha em $edge');
    }
    // Parágrafo de várias linhas de altura zero, partido por dois itens.
    final many = chapter('<p class="z">${'$_line ' * 6}</p>', css: css);
    final whole = (await realPages(many)).first;
    final lines = whole.items.whereType<TextLinesItem>().single;
    expect(lines.lineCount, greaterThan(2));
    final middle = PageContent(
      paragraphs: whole.paragraphs,
      items: [TextLinesItem(lines.paragraph, 1, 1, lines.dx, lines.dy)],
      positions: const [],
      clip: whole.clip,
      start: whole.start,
    );
    final (top, bottom) = _inkRows(await _pixels(middle, many));
    expect(bottom - top, greaterThan(20), reason: 'linha do meio');
  });

  test('erro na medida de um parágrafo não apaga o texto dos outros', () async {
    final c = chapter('<p>Um $_line</p><p>Dois $_line</p>', css: _base);
    final page = (await realPages(c)).single;
    final texts = page.items.whereType<TextLinesItem>().toList();
    expect(texts, hasLength(2));
    final broken = PageContent(
      paragraphs: [
        for (final (i, m) in page.paragraphs.indexed)
          i == texts.first.paragraph ? _BrokenLines(m) : m,
      ],
      items: page.items,
      positions: const [],
      clip: page.clip,
      start: page.start,
    );
    final paragraphs = buildAll(broken, colorsOf(c));
    addTearDown(paragraphs.dispose);
    final errors = <int>[];
    final image = await paintToImage(
      broken,
      paragraphs,
      colorsOf(c),
      onItemError: (_, i) => errors.add(i),
    );
    addTearDown(image.dispose);
    expect(errors, [page.items.indexOf(texts.first)]);
    final l = page.paragraphs[texts.last.paragraph].lineAt(0);
    final band = ui.Rect.fromLTWH(0, texts.last.dy + l.top, 448, l.height);
    expect((await Pixels.of(image)).inkIn(band, kPaintBackground), isNotEmpty);
  });
}

/// Parágrafo medido em que a consulta das linhas lança.
final class _BrokenLines implements MeasuredParagraph {
  _BrokenLines(this._inner);

  final MeasuredParagraph _inner;

  @override
  ParagraphSpec get spec => _inner.spec;

  @override
  double get width => _inner.width;

  @override
  int get lineCount => _inner.lineCount;

  @override
  LineInfo lineAt(int index) => throw StateError('medida perdida');

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('medida perdida');
}
