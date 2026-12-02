// Paleta do capítulo (SP6, Task 2): a cor sai dos itens de pintura e vem
// da `ChapterColors`, por índice de estilo (N1); `remap` dá as cores de
// outro tema no espaço de índices do layout.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/selector.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const ReaderTheme _lightTheme = ReaderTheme(
  background: 0xFFFFFFF0,
  text: 0xFF101010,
  link: 0xFF0000AA,
);

const ReaderTheme _darkTheme = ReaderTheme(
  background: 0xFF000000,
  text: 0xFFEEEEEE,
  link: 0xFF88AAFF,
);

const ReaderPreferences _light = ReaderPreferences(
  theme: Preference(_lightTheme),
);

const ReaderPreferences _dark = ReaderPreferences(
  theme: Preference(_darkTheme),
);

/// Páginas de [c] com o medidor falso.
List<PageContent> _pages(TestChapter c) => paginate(c.document, c.styled).pages;

/// O estilo do trecho que contém a primeira ocorrência de [text] nos
/// parágrafos de [page] (o do trecho, ou o base).
TextStyleSpec _styleOf(PageContent page, String text, {int from = 0}) {
  for (final p in page.paragraphs) {
    final at = p.spec.text.indexOf(text, from);
    if (at < 0) continue;
    for (final r in p.spec.runs) {
      if (r.start <= at && at < r.end) return r.style;
    }
    return p.spec.baseStyle;
  }
  throw StateError('"$text" não está na página');
}

/// Estilos dos caracteres pintados na linha [line] de [page] (um só nó de
/// texto: a posição [line] da página; a linha remontada do
/// `::first-line` é outro parágrafo medido).
List<TextStyleSpec> _lineStyles(PageContent page, int line) {
  final span = page.positions[line];
  final p = page.paragraphs[span.paragraph];
  final out = <TextStyleSpec>[];
  final from = span.textStart;
  for (var o = from; o < from + span.end - span.start; o++) {
    if (p.spec.text.codeUnitAt(o) == 0x20) continue;
    var style = p.spec.baseStyle;
    for (final r in p.spec.runs) {
      if (r.start <= o && o < r.end) style = r.style;
    }
    out.add(style);
  }
  return out;
}

void main() {
  group('ChapterColors.of', () {
    test('cor do texto pelo styleRef do trecho', () {
      final c = chapter(
        '<p style="color:#f00">a<em style="color:#00f">b</em></p>',
      );
      final page = _pages(c).single;
      final colors = ChapterColors.of(c.styled, tree: c.document.tree);
      expect(colors.textColor(_styleOf(page, 'a').styleRef), 0xFFFF0000);
      expect(colors.textColor(_styleOf(page, 'b').styleRef), 0xFF0000FF);
    });

    test('styleRef −1 ou fora da tabela: preto e transparente', () {
      final c = chapter('<p>a</p>');
      final colors = ChapterColors.of(c.styled, tree: c.document.tree);
      for (final ref in [-1, 1 << 20]) {
        expect(colors.textColor(ref), 0xFF000000);
        expect(colors.decorationColor(ref), 0xFF000000);
        expect(colors.background(ref), isNull);
        expect(colors.borderColor(ref, 0), 0xFF000000);
      }
    });

    test('borda com currentcolor resolvida pela cor do elemento', () {
      final c = chapter('<div style="color:blue;border:1px solid">x</div>');
      final deco = _pages(c).single.items.whereType<BoxDecorationItem>().single;
      final colors = ChapterColors.of(c.styled, tree: c.document.tree);
      for (var i = 0; i < 4; i++) {
        expect(deco.sides[i].width, 1);
        expect(colors.borderColor(deco.sides[i].styleRef, i), 0xFF0000FF);
      }
      expect(deco.hasBackground, isFalse);
      expect(colors.background(deco.styleRef), isNull);
    });

    test(
      'fundo pelo styleRef da caixa; decoração pelo text-decoration-color',
      () {
        final c = chapter(
          '<div style="background-color:#0f0"><p style="text-decoration:'
          'underline;text-decoration-color:#f0f">x</p></div>',
        );
        final page = _pages(c).single;
        final deco = page.items.whereType<BoxDecorationItem>().single;
        final colors = ChapterColors.of(c.styled, tree: c.document.tree);
        expect(deco.hasBackground, isTrue);
        expect(colors.background(deco.styleRef), 0xFF00FF00);
        expect(
          colors.decorationColor(_styleOf(page, 'x').styleRef),
          0xFFFF00FF,
        );
      },
    );

    test('borda colapsada com a cor da célula: styleRef da célula', () {
      final c = chapter(
        '<table style="border-collapse:collapse"><tr>'
        '<td style="border:3px solid #f00">a</td><td>b</td></tr></table>',
      );
      final colors = ChapterColors.of(c.styled, tree: c.document.tree);
      final cellStyle = c.styled.elementStyles[_firstNamed(c, 'td')];
      final page = _pages(c).single;
      final sides = [
        for (final d in page.items.whereType<BoxDecorationItem>())
          for (var i = 0; i < 4; i++)
            if (d.sides[i].width == 3) (d.sides[i], i),
      ];
      expect(sides, isNotEmpty);
      for (final (side, i) in sides) {
        expect(side.styleRef, cellStyle);
        expect(colors.borderColor(side.styleRef, i), 0xFFFF0000);
      }
    });

    test('fundo da página: o do html, senão o do body; o do tema vence', () {
      final html = chapterSource(
        '<html xmlns="http://www.w3.org/1999/xhtml" '
        'style="background-color:#123456"><body><p>a</p></body></html>',
      );
      expect(
        ChapterColors.of(html.styled, tree: html.document.tree).pageBackground,
        0xFF123456,
      );
      final body = chapter('<p>a</p>', css: 'body{background-color:#abcdef}');
      expect(
        ChapterColors.of(body.styled, tree: body.document.tree).pageBackground,
        0xFFABCDEF,
      );
      final themed = chapter('<p>a</p>', prefs: _dark);
      expect(
        ChapterColors.of(
          themed.styled,
          tree: themed.document.tree,
        ).pageBackground,
        0xFF000000,
      );
      final none = chapter('<p>a</p>');
      expect(
        ChapterColors.of(none.styled, tree: none.document.tree).pageBackground,
        isNull,
      );
    });
  });

  group('N1: pseudo-elementos e marcadores, nos dois temas', () {
    test('::before com a cor dele', () {
      const css = 'body{margin:0} p{margin:0} p::before{content:"«";color:red}';
      final plain = chapter('<p>texto</p>', css: css);
      final plainPage = _pages(plain).single;
      expect(
        ChapterColors.of(
          plain.styled,
          tree: plain.document.tree,
        ).textColor(_styleOf(plainPage, '«').styleRef),
        0xFFFF0000,
      );
      final light = chapter('<p>texto</p>', css: css, prefs: _light);
      final dark = chapter('<p>texto</p>', css: css, prefs: _dark);
      final ref = _styleOf(_pages(light).single, '«').styleRef;
      final element = _firstNamed(light, 'p');
      final pseudo = light.styled.pseudoStyleOf(element, PseudoElement.before)!;
      expect(ref, pseudo);
      expect(
        ChapterColors.of(
          light.styled,
          tree: light.document.tree,
        ).textColor(ref),
        _colorOf(light, pseudo),
      );
      final darkPseudo = dark.styled.pseudoStyleOf(
        element,
        PseudoElement.before,
      )!;
      expect(
        ChapterColors.remap(
          light.styled,
          dark.styled,
          tree: light.document.tree,
        ).textColor(ref),
        _colorOf(dark, darkPseudo),
      );
      expect(
        ChapterColors.remap(
          light.styled,
          dark.styled,
          tree: light.document.tree,
        ).textColor(ref),
        _darkTheme.text,
      );
    });

    test('::first-line: linha 0 com a cor dele, linha 1 com a do p', () {
      const css =
          'body{margin:0} p{margin:0;color:#00f} p::first-line{color:gray}';
      final body = '<p>${wordsForLines(2)}</p>';
      final plain = chapter(body, css: css);
      final page = _pages(plain).single;
      final colors = ChapterColors.of(plain.styled, tree: plain.document.tree);
      for (final s in _lineStyles(page, 0)) {
        expect(colors.textColor(s.styleRef), 0xFF808080);
      }
      for (final s in _lineStyles(page, 1)) {
        expect(colors.textColor(s.styleRef), 0xFF0000FF);
      }
      final light = chapter(body, css: css, prefs: _light);
      final dark = chapter(body, css: css, prefs: _dark);
      final lightPage = _pages(light).single;
      final remap = ChapterColors.remap(
        light.styled,
        dark.styled,
        tree: light.document.tree,
      );
      final p = _firstNamed(light, 'p');
      final firstLine = light.styled.pseudoStyleOf(p, PseudoElement.firstLine)!;
      for (final s in _lineStyles(lightPage, 0)) {
        expect(s.styleRef, firstLine);
        expect(
          remap.textColor(s.styleRef),
          _colorOf(
            dark,
            dark.styled.pseudoStyleOf(p, PseudoElement.firstLine)!,
          ),
        );
      }
      for (final s in _lineStyles(lightPage, 1)) {
        expect(s.styleRef, light.styled.elementStyles[p]);
        expect(remap.textColor(s.styleRef), _darkTheme.text);
      }
    });

    test('marcador de lista com a cor do li', () {
      const css = 'body{margin:0} li{color:#f00}';
      const body = '<ul><li>item</li></ul>';
      final plain = chapter(body, css: css);
      final marker = _pages(plain).single.items
          .whereType<ListMarkerItem>()
          .single;
      expect(marker.textStyle.styleRef, marker.style);
      expect(
        ChapterColors.of(
          plain.styled,
          tree: plain.document.tree,
        ).textColor(marker.textStyle.styleRef),
        0xFFFF0000,
      );
      final light = chapter(body, css: css, prefs: _light);
      final dark = chapter(body, css: css, prefs: _dark);
      final lightMarker = _pages(light).single.items
          .whereType<ListMarkerItem>()
          .single;
      expect(lightMarker.textStyle.styleRef, lightMarker.style);
      expect(
        ChapterColors.of(
          light.styled,
          tree: light.document.tree,
        ).textColor(lightMarker.style),
        _lightTheme.text,
      );
      expect(
        ChapterColors.remap(
          light.styled,
          dark.styled,
          tree: light.document.tree,
        ).textColor(lightMarker.style),
        _darkTheme.text,
      );
    });
  });

  group('remap', () {
    test('remap(a, b) == remapFrom(StyleRepresentatives.of(a), b)', () {
      const css =
          'body{margin:0} p::before{content:"»";color:#0a0} '
          'p::first-line{font-weight:bold} li{color:#f00} '
          'td{border:1px solid #00f}';
      const body =
          '<p>um <a href="#x">link</a> e <em style="color:#f0f">ênfase</em>'
          '</p><ul><li>a</li></ul><table><tr><td>c</td></tr></table>';
      for (final (a, b) in [
        (ReaderPreferences.none, _dark),
        (_light, _dark),
        (_dark, _light),
        (_dark, ReaderPreferences.none),
      ]) {
        final x = chapter(body, css: css, prefs: a);
        final y = chapter(body, css: css, prefs: b).styled;
        final tree = x.document.tree;
        expect(
          ChapterColors.remap(x.styled, y, tree: tree),
          ChapterColors.remapFrom(
            StyleRepresentatives.of(x.styled, tree: tree),
            y,
          ),
        );
      }
    });

    test('remap(s, s) == of(s) para estilos com representante', () {
      const body = '<p style="color:#123">a<b style="color:#456">b</b></p>';
      final c = chapter(body, prefs: _light);
      final tree = c.document.tree;
      expect(
        ChapterColors.remap(c.styled, c.styled, tree: tree),
        ChapterColors.of(c.styled, tree: tree),
      );
    });

    test('tema que funde estilos: a cor nova pelo representante', () {
      // Sem tema, p e em têm cores (estilos) diferentes; no escuro, o tema
      // dá a mesma cor aos dois e o interner pode fundi-los.
      const body = '<p style="color:#f00">a<em style="color:#00f">b</em></p>';
      final plain = chapter(body);
      final dark = styledChapter(body, prefs: _dark);
      final page = _pages(plain).single;
      final remap = ChapterColors.remap(
        plain.styled,
        dark,
        tree: plain.document.tree,
      );
      expect(remap.textColor(_styleOf(page, 'a').styleRef), _darkTheme.text);
      expect(remap.textColor(_styleOf(page, 'b').styleRef), _darkTheme.text);
    });

    test('link e span de valores iguais: índices diferentes, cor de link '
        'só no link', () {
      const css =
          'body{margin:0} p{margin:0} a{color:inherit;text-decoration:none}';
      const body = '<p><a href="#x">l</a> <span>s</span></p>';
      for (final prefs in [ReaderPreferences.none, _light]) {
        final c = chapter(body, css: css, prefs: prefs);
        final a = _firstNamed(c, 'a');
        final span = _firstNamed(c, 'span');
        final es = c.styled.elementStyles;
        expect(es[a], isNot(es[span]));
        final dark = chapter(body, css: css, prefs: _dark).styled;
        final tree = c.document.tree;
        final remap = ChapterColors.remap(c.styled, dark, tree: tree);
        final from = ChapterColors.remapFrom(
          StyleRepresentatives.of(c.styled, tree: tree),
          dark,
        );
        for (final colors in [remap, from]) {
          expect(colors.textColor(es[a]), _darkTheme.link);
          expect(colors.textColor(es[span]), _darkTheme.text);
        }
      }
    });

    test('cores da editora diferentes não dividem índice com tema: '
        'tema → sem tema e sem tema → tema', () {
      const body =
          '<p><span style="color:red">r</span> <span style="color:blue">b'
          '<em>e</em></span> <span style="color:red">r2</span></p>';
      final light = chapter(body, prefs: _light);
      final plain = chapter(body);
      final spans = [
        for (var n = 0; n < light.document.tree.nodeCount; n++)
          if (light.styled.elementStyles[n] >= 0 &&
              light.document.tree.localNameOf(n) == 'span')
            n,
      ];
      final em = _firstNamed(light, 'em');
      final es = light.styled.elementStyles;
      expect(es[spans[0]], isNot(es[spans[1]]));
      expect(es[spans[0]], es[spans[2]]);
      expect(es[em], isNot(es[spans[1]]));
      final tree = light.document.tree;
      // Página posta com o tema claro, repintada sem tema.
      final toPlain = ChapterColors.remap(
        light.styled,
        plain.styled,
        tree: tree,
      );
      final fromReps = ChapterColors.remapFrom(
        StyleRepresentatives.of(light.styled, tree: tree),
        plain.styled,
      );
      for (final colors in [toPlain, fromReps]) {
        expect(colors.textColor(es[spans[0]]), 0xFFFF0000);
        expect(colors.textColor(es[spans[1]]), 0xFF0000FF);
        expect(colors.textColor(es[spans[2]]), 0xFFFF0000);
        expect(colors.textColor(es[em]), 0xFF0000FF);
      }
      // O inverso: posta sem tema, repintada com o tema.
      final pes = plain.styled.elementStyles;
      final toLight = ChapterColors.remap(
        plain.styled,
        light.styled,
        tree: tree,
      );
      for (final n in [...spans, em]) {
        expect(toLight.textColor(pes[n]), _lightTheme.text);
      }
      // E a página posta com tema tem a mesma geometria da sem tema.
      final a = paginate(light.document, light.styled).pages;
      final b = paginate(plain.document, plain.styled).pages;
      expect(a.length, b.length);
      for (var i = 0; i < a.length; i++) {
        expect(
          [for (final s in a[i].positions) s.rect],
          [for (final s in b[i].positions) s.rect],
        );
      }
    });

    test('StyleRepresentatives: o primeiro nó em pré-ordem de cada estilo', () {
      final c = chapter('<p>a</p><p>b</p><div>c</div>');
      final reps = StyleRepresentatives.of(c.styled, tree: c.document.tree);
      expect(reps.length, c.styled.styles.length);
      final es = c.styled.elementStyles;
      for (var i = 0; i < reps.length; i++) {
        final node = reps.nodeOf(i);
        if (reps.pseudoOf(i) != null) continue;
        if (node < 0) continue;
        expect(es[node], i);
        for (var n = 0; n < node; n++) {
          expect(es[n], isNot(i));
        }
      }
    });
  });
}

/// O primeiro elemento [name] de [c] em ordem de documento.
int _firstNamed(TestChapter c, String name) {
  final tree = c.document.tree;
  for (var n = 0; n < tree.nodeCount; n++) {
    if (c.styled.elementStyles[n] >= 0 && tree.localNameOf(n) == name) {
      return n;
    }
  }
  throw StateError('sem <$name>');
}

/// A `color` calculada do estilo [style] de [c].
int _colorOf(TestChapter c, int style) =>
    (c.styled.styles[style][PropertyId.color] as CssColor).argb;
