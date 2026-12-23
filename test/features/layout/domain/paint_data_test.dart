// Dados de pintura do layout (SP6, Task 2): itens sem cor (N2), referência
// ao estilo computado, `alt` da imagem, parágrafo e deslocamento das
// posições, e as consultas de ponto/intervalo do parágrafo medido.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const ReaderPreferences _light = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFFFFFFF0, text: 0xFF101010, link: 0xFF0000AA),
  ),
);

const ReaderPreferences _dark = ReaderPreferences(
  theme: Preference(
    ReaderTheme(background: 0xFF000000, text: 0xFFEEEEEE, link: 0xFF88AAFF),
  ),
);

/// Capítulo variado: títulos, link, ênfase com cor, pseudo-elementos,
/// lista, tabela com bordas separadas e colapsadas, imagem e texto longo.
const String _css =
    'body{margin:0} p{margin:0 0 4px} h1{border-bottom:2px solid} '
    'p.n::before{content:"» ";color:#a00} p.f::first-line{color:gray} '
    'li{color:#0a0} .box{border:1px dashed #00f;padding:4px} '
    'table.c{border-collapse:collapse} td{border:1px solid #f00}';

final String _body =
    '<h1>Título</h1>'
    '<p class="n">um <a href="#x">link</a> e '
    '<em style="color:#f0f">ênfase</em> ${wordsForLines(3)}</p>'
    '<p class="f">${wordsForLines(2)}</p>'
    '<ul><li>a</li><li>b</li></ul>'
    '<div class="box"><p>${wordsForLines(2)}</p></div>'
    '<table><tr><td>c</td><td>d</td></tr></table>'
    '<table class="c"><tr><td>e</td><td style="border-color:#0f0">f</td>'
    '</tr></table>'
    '<p><img src="a.png" alt="Mapa"/></p>'
    '<p>${wordsForLines(30)}</p>';

/// Estilo do caractere [o] de [p].
TextStyleSpec _charStyle(MeasuredParagraph p, int o) {
  var style = p.spec.baseStyle;
  for (final r in p.spec.runs) {
    if (r.start <= o && o < r.end) style = r.style;
  }
  return style;
}

/// [a] (posto com os estilos de [ca]) e [b] (com os de [cb]) são iguais
/// item a item — geometria, textos, estilos de medição —, e as cores de
/// [a] relidas no tema de [b] (`remap`) são as de [b].
void _expectSamePages(
  List<PageContent> a,
  List<PageContent> b,
  TestChapter ca,
  TestChapter cb, {
  bool colors = true,
}) {
  final remap = ChapterColors.remap(
    ca.styled,
    cb.styled,
    tree: ca.document.tree,
  );
  final colorsB = ChapterColors.of(cb.styled, tree: cb.document.tree);
  expect(a.length, b.length);
  for (var i = 0; i < a.length; i++) {
    final pa = a[i];
    final pb = b[i];
    final where = 'página $i';
    expect(pa.clip, pb.clip, reason: where);
    expect(pa.start, pb.start, reason: where);
    expect(pa.styleEpoch, pb.styleEpoch, reason: where);
    expect(pa.paragraphs.length, pb.paragraphs.length, reason: where);
    for (var k = 0; k < pa.paragraphs.length; k++) {
      final ma = pa.paragraphs[k];
      final mb = pb.paragraphs[k];
      expect(ma.spec.text, mb.spec.text, reason: '$where, parágrafo $k');
      expect(ma.lineCount, mb.lineCount, reason: '$where, parágrafo $k');
      for (var l = 0; l < ma.lineCount; l++) {
        expect(
          ma.lineAt(l).toString(),
          mb.lineAt(l).toString(),
          reason: '$where, parágrafo $k, linha $l',
        );
      }
      for (var o = 0; o < ma.spec.text.length; o++) {
        final sa = _charStyle(ma, o);
        final sb = _charStyle(mb, o);
        final at = '$where, parágrafo $k, caractere $o';
        expect(sa.layoutHash, sb.layoutHash, reason: at);
        expect(sa.decorationLines, sb.decorationLines, reason: at);
        expect(sa.decorationStyle, sb.decorationStyle, reason: at);
        if (colors) {
          expect(
            remap.textColor(sa.styleRef),
            colorsB.textColor(sb.styleRef),
            reason: at,
          );
        }
      }
    }
    expect(pa.items.length, pb.items.length, reason: where);
    for (var k = 0; k < pa.items.length; k++) {
      final ia = pa.items[k];
      final ib = pb.items[k];
      final at = '$where, item $k';
      expect(ia.runtimeType, ib.runtimeType, reason: at);
      switch ((ia, ib)) {
        case (final TextLinesItem x, final TextLinesItem y):
          expect(x.toString(), y.toString(), reason: at);
        case (final ImageItem x, final ImageItem y):
          expect(
            (x.path, x.rect, x.objectFit, x.alt),
            (y.path, y.rect, y.objectFit, y.alt),
            reason: at,
          );
        case (final BoxDecorationItem x, final BoxDecorationItem y):
          expect(
            (x.rect, x.hasBackground, x.node),
            (y.rect, y.hasBackground, y.node),
            reason: at,
          );
          expect(x.radii, y.radii, reason: at);
          if (colors) {
            expect(
              remap.background(x.styleRef),
              colorsB.background(y.styleRef),
              reason: at,
            );
          }
          for (var s = 0; s < 4; s++) {
            expect(
              (x.sides[s].width, x.sides[s].style),
              (y.sides[s].width, y.sides[s].style),
              reason: '$at, lado $s',
            );
            if (colors) {
              expect(
                remap.borderColor(x.sides[s].styleRef, s),
                colorsB.borderColor(y.sides[s].styleRef, s),
                reason: '$at, lado $s',
              );
            }
          }
        case (final ListMarkerItem x, final ListMarkerItem y):
          expect((x.text, x.x, x.baseline), (y.text, y.x, y.baseline));
          expect(x.textStyle.layoutHash, y.textStyle.layoutHash, reason: at);
          if (colors) {
            expect(
              remap.textColor(x.textStyle.styleRef),
              colorsB.textColor(y.textStyle.styleRef),
              reason: at,
            );
          }
        default:
          fail('$at: tipo inesperado $ia');
      }
    }
    expect(pa.positions.length, pb.positions.length, reason: where);
    for (var k = 0; k < pa.positions.length; k++) {
      final x = pa.positions[k];
      final y = pb.positions[k];
      expect(
        (x.rect, x.node, x.start, x.end, x.paragraph, x.textStart),
        (y.rect, y.node, y.start, y.end, y.paragraph, y.textStart),
        reason: '$where, posição $k',
      );
    }
  }
}

void main() {
  group('N2: itens sem cor', () {
    test('tema claro e escuro dão PageContent iguais item a item', () {
      final light = chapter(_body, css: _css, prefs: _light);
      final dark = chapter(_body, css: _css, prefs: _dark);
      final a = paginate(light.document, light.styled);
      final b = paginate(dark.document, dark.styled);
      expect(a.pages.length, greaterThan(1));
      _expectSamePages(a.pages, b.pages, light, dark);
      expectConserved(conservationOf(light, a.pages, a.diagnostics));
      expectConserved(conservationOf(dark, b.pages, b.diagnostics));
    });

    // O tema dá fundo à raiz e ao `body` e apaga os das caixas: nada disso
    // pode mudar onde a página quebra (a borda da página cai em margens, e
    // um bloco com fundo as atravessa; um sem fundo, não).
    for (final (name, css) in [
      ('sem fundo', ''),
      ('fundo no body', 'body{background:#faebd7}'),
      (
        'fundo no html e no body',
        'html{background:#fff} body{background:#eee}',
      ),
      ('fundo nas caixas', '.f{background:#dde;padding:20px 0}'),
      ('fundo na tabela', 'table,tr,td{background:#dde}'),
    ]) {
      test('sem tema e com tema: as mesmas páginas ($name)', () {
        final body = [
          for (var i = 1; i < 24; i++)
            '<div class="f"><p>${wordsForLines(i % 7 + 1)}</p>'
                '<p>${wordsForLines(i % 3 + 1)}</p></div>'
                '<p>${wordsForLines(i % 5 + 1)}</p>'
                '<table><tr><td>a</td><td>b</td></tr></table>',
        ].join();
        final sheet = 'p{margin:0 0 37px} $css';
        final plain = chapter(body, css: sheet);
        final a = paginate(plain.document, plain.styled);
        expect(a.pages.length, greaterThan(5));
        for (final prefs in [_light, _dark]) {
          final themed = chapter(body, css: sheet, prefs: prefs);
          final b = paginate(themed.document, themed.styled);
          _expectSamePages(a.pages, b.pages, plain, themed);
          // E de volta: o fundo do livro reaparece sem repaginar.
          _expectSamePages(b.pages, a.pages, themed, plain);
          expectConserved(conservationOf(themed, b.pages, b.diagnostics));
        }
      });
    }

    // O fundo que o tema apaga: a margem entre os parágrafos da caixa cai no
    // pé da página, e a caixa a atravessa. Compara só o começo das páginas,
    // que é o que quem lê vê mudar.
    test('caixa com fundo do livro: o tema não muda onde a página começa', () {
      final body = [
        for (var i = 1; i < 24; i++)
          '<div class="f"><p>${wordsForLines(i % 7 + 1)}</p>'
              '<p>${wordsForLines(i % 5 + 1)}</p></div>',
      ].join();
      const css = 'p{margin:0 0 61px} .f{background:#dde}';
      List<Object> tops(TestChapter c) => [
        for (final page in paginate(c.document, c.styled).pages)
          (page.start, page.positions.first.rect.top),
      ];
      final plain = tops(chapter(body, css: css));
      expect(tops(chapter(body, css: css, prefs: _dark)), plain);
    });

    test('estilos que só diferem em cor: mesma geometria e linhas', () {
      const cssA =
          'body{margin:0;color:#111} p{margin:0 0 4px} em{color:#a00} '
          'td{border:1px solid #f00} .box{border:2px solid;background:#eee}';
      const cssB =
          'body{margin:0;color:#ddd} p{margin:0 0 4px} em{color:#0a0} '
          'td{border:1px solid #00f} .box{border:2px solid;background:#222}';
      final body =
          '<p>a <em>b</em> ${wordsForLines(4)}</p>'
          '<div class="box"><p>${wordsForLines(3)}</p></div>'
          '<table><tr><td>c</td></tr></table><p>${wordsForLines(30)}</p>';
      final ca = chapter(body, css: cssA);
      final cb = chapter(body, css: cssB);
      final a = paginate(ca.document, ca.styled).pages;
      final b = paginate(cb.document, cb.styled).pages;
      _expectSamePages(a, b, ca, cb);
    });

    test(
      'tabela colapsada: células #f00/#f00 × #f00/#00f, mesma geometria',
      () {
        const table =
            '<table style="border-collapse:collapse"><tr><td class="x">g</td>'
            '<td class="y">h</td></tr><tr><td class="x">i</td>'
            '<td class="y">j</td></tr></table>';
        final ca = chapter(
          table,
          css: 'body{margin:0} .x,.y{border:1px solid #f00}',
        );
        final cb = chapter(
          table,
          css: 'body{margin:0} .x{border:1px solid #f00} .y{border:1px solid #00f}',
        );
        // Em A as duas células têm o mesmo estilo (o interner as junta);
        // em B, não: a divisão dos trechos de borda é por caixa dona, não
        // por cor nem por estilo. As cores não se comparam por `remap` (B
        // não é A restilizado por um tema), e sim cada uma na sua paleta.
        final a = paginate(ca.document, ca.styled).pages;
        final b = paginate(cb.document, cb.styled).pages;
        _expectSamePages(a, b, ca, cb, colors: false);
        Set<int> sideColors(List<PageContent> pages, TestChapter c) {
          final colors = ChapterColors.of(c.styled, tree: c.document.tree);
          return {
            for (final d in pages.single.items.whereType<BoxDecorationItem>())
              for (var i = 0; i < 4; i++)
                if (d.sides[i].width > 0)
                  colors.borderColor(d.sides[i].styleRef, i),
          };
        }

        expect(sideColors(a, ca), {0xFFFF0000});
        expect(sideColors(b, cb), {0xFFFF0000, 0xFF0000FF});
      },
    );

    test(
      'sem tema → tema escuro: mesmos itens (os fundos do tema à parte)',
      () {
        const body =
            '<p>a <b style="color:#f00">b</b> c</p><ul><li>x</li></ul>';
        final plain = chapter(body);
        final dark = chapter(body, prefs: _dark);
        final a = paginate(plain.document, plain.styled).pages.single;
        final remap = ChapterColors.remap(
          plain.styled,
          dark.styled,
          tree: plain.document.tree,
        );
        final marker = a.items.whereType<ListMarkerItem>().single;
        expect(remap.textColor(marker.textStyle.styleRef), 0xFFEEEEEE);
        for (final r in a.paragraphs.first.spec.runs) {
          expect(remap.textColor(r.style.styleRef), 0xFFEEEEEE);
        }
      },
    );
  });

  group('imagem e posições', () {
    test('ImageItem.alt', () {
      final c = chapter('<img src="a.png" alt="Mapa" style="display:block"/>');
      final page = paginate(c.document, c.styled).pages.single;
      expect(page.items.whereType<ImageItem>().single.alt, 'Mapa');
      final span = page.positions.single;
      expect(span.paragraph, -1);
    });

    test('PositionSpan: parágrafo da página e deslocamento no texto dele', () {
      final c = chapter('<p>${wordsForLines(3)}</p>');
      final page = paginate(c.document, c.styled).pages.single;
      expect(page.positions, hasLength(3));
      for (var l = 0; l < 3; l++) {
        final s = page.positions[l];
        expect(s.paragraph, inInclusiveRange(0, page.paragraphs.length - 1));
        expect(s.textStart, 50 * l);
        final p = page.paragraphs[s.paragraph];
        expect(p.lineAt(p.lineNumberAt(s.textStart)).start, 50 * l);
      }
    });

    test(
      'com o recuo (placeholder) e vários nós: textStart no texto medido',
      () {
        final c = chapter(
          '<p style="text-indent:16px">aa <b>bb</b> ${wordsForLines(1)}</p>',
        );
        final page = paginate(c.document, c.styled).pages.single;
        for (final s in page.positions) {
          final p = page.paragraphs[s.paragraph];
          final text = c.document.tree.textOf(s.node);
          expect(
            p.spec.text.substring(s.textStart, s.textStart + s.end - s.start),
            text.substring(s.start, s.end),
          );
        }
      },
    );
  });

  group('MeasuredParagraph: offsetAt e boxesFor (falso)', () {
    final m = FakeTextMeasurer().layout(
      plainParagraph(wordsForLines(2)),
      kTestContentWidth,
    );

    test('spec', () {
      expect(m.spec.text, wordsForLines(2));
    });

    test('offsetAt pela grade', () {
      expect(m.offsetAt(9, 1), 1);
      expect(m.offsetAt(9, 20), 51);
      expect(m.offsetAt(-5, -5), 0);
      expect(m.offsetAt(3, 1), 0);
      expect(m.offsetAt(1e6, 1e6), m.spec.text.length);
    });

    test('boxesFor: uma caixa por linha', () {
      expect(m.boxesFor(0, 4), [const LayoutRect(0, 0, 32, 19.2)]);
      expect(m.boxesFor(48, 52), [
        const LayoutRect(384, 0, 16, 19.2),
        const LayoutRect(0, 19.2, 16, 19.2),
      ]);
      expect(m.boxesFor(3, 3), isEmpty);
    });
  });

  test('fuzz: linhas por página não mudam com o styleRef no ==', () {
    final rnd = math.Random(20261201);
    const colors = ['#a00', '#0a0', '#00a', '#aa0', '#0aa'];
    for (var round = 0; round < 25; round++) {
      final plain = StringBuffer();
      final colored = StringBuffer();
      final paragraphs = 1 + rnd.nextInt(6);
      for (var p = 0; p < paragraphs; p++) {
        plain.write('<p>');
        colored.write('<p>');
        final words = 5 + rnd.nextInt(200);
        for (var w = 0; w < words; w++) {
          final word = 'a' * (1 + rnd.nextInt(9));
          plain.write('$word ');
          if (rnd.nextInt(3) == 0) {
            final color = colors[rnd.nextInt(colors.length)];
            colored.write('<span style="color:$color">$word</span> ');
          } else {
            colored.write('$word ');
          }
        }
        plain.write('</p>');
        colored.write('</p>');
      }
      final a = chapter(plain.toString());
      final b = chapter(colored.toString());
      final pa = paginate(a.document, a.styled).pages;
      final pb = paginate(b.document, b.styled).pages;
      List<int> lines(List<PageContent> pages) => [
        for (final page in pages)
          page.items.whereType<TextLinesItem>().fold(
            0,
            (n, t) => n + t.lineCount,
          ),
      ];
      expect(lines(pb), lines(pa), reason: 'rodada $round');
    }
  });
}
