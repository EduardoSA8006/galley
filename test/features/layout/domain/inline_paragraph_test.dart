import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart';

/// Caixas de conteúdo em linha de [c], em ordem de documento (iterativo).
List<InlineContentBox> inlineBoxes(TestChapter c) {
  final out = <InlineContentBox>[];
  final stack = <LayoutBox>[c.boxes().root];
  while (stack.isNotEmpty) {
    final box = stack.removeLast();
    final kids = <LayoutBox>[];
    switch (box) {
      case InlineContentBox():
        out.add(box);
      case BlockBox(:final children):
        kids.addAll(children);
      case FloatBox(:final content):
        kids.add(content);
      case TableBox(:final rows):
        kids.addAll(rows);
      case TableRowBox(:final cells):
        kids.addAll(cells);
      case ImageBox():
        break;
    }
    stack.addAll(kids.reversed);
  }
  return out;
}

/// Parágrafo de layout do [index]-ésimo conteúdo em linha de [body].
InlineParagraph paragraphOf(
  String body, {
  String css = 'body{margin:0} p{margin:0}',
  ReaderPreferences prefs = ReaderPreferences.none,
  FontContext fonts = const FontContext(),
  String? bookLanguage,
  HyphenationContext? hyphenation,
  DiagnosticSink sink = const NullDiagnosticSink(),
  int index = 0,
  AtomicSize? atomicSize,
  double viewportWidth = 448,
}) {
  final c = chapter(body, css: css, prefs: prefs);
  return buildInlineParagraph(
    inlineBoxes(c)[index],
    c.styled,
    c.document.tree,
    containingWidth: kTestContentWidth,
    viewportWidth: viewportWidth,
    viewportHeight: 624,
    fonts: fonts,
    measurer: FakeTextMeasurer(),
    bookLanguage: bookLanguage,
    hyphenation:
        hyphenation ?? HyphenationContext(HyphenationCatalog.forLanguage),
    sink: sink,
    atomicSize: atomicSize,
  );
}

void main() {
  group('recuo da primeira linha', () {
    test('text-indent:2em → U+FFFC no início, 46 unidades na 1ª linha', () {
      final p = paragraphOf(
        '<p style="text-indent:2em">${wordsForLines(1)}</p>',
      );
      expect(p.spec.text.codeUnitAt(0), 0xFFFC);
      expect(p.spec.placeholders, hasLength(1));
      final ph = p.spec.placeholders.single;
      expect(ph.kind, PlaceholderKind.indent);
      expect(ph.width, 32);
      expect(ph.height, 0);
      expect(ph.baselineOffset, 0);
      expect(p.indent, 0);
      final m = FakeTextMeasurer().layout(p.spec, kTestContentWidth);
      expect(m.lineAt(0).end, 46);
      expect(m.lineCount, 2);
    });

    test('negativo → placeholder de largura 0 e indent negativo', () {
      final p = paragraphOf('<p style="text-indent:-10px">aaaa</p>');
      expect(p.spec.text, '￼aaaa');
      expect(p.spec.placeholders.single.width, 0);
      expect(p.indent, -10);
    });

    test('vw sobre a página e calc(1em + 5vw)', () {
      final vw = paragraphOf(
        '<p style="text-indent:10vw">aaaa</p>',
        viewportWidth: 600,
      );
      expect(vw.spec.placeholders.single.width, closeTo(60, 1e-9));
      final calc = paragraphOf(
        '<p style="text-indent:calc(1em + 5vw)">aaaa</p>',
        viewportWidth: 600,
      );
      expect(calc.spec.placeholders.single.width, closeTo(46, 1e-9));
    });

    test('percentual sobre a largura do contêiner', () {
      final p = paragraphOf('<p style="text-indent:10%">aaaa</p>');
      expect(p.spec.placeholders.single.width, closeTo(40, 1e-9));
    });

    test('só na primeira caixa do bloco', () {
      final p = paragraphOf(
        '<div style="text-indent:2em"><p>x</p>aaaa</div>',
        index: 1,
      );
      expect(p.spec.text, 'aaaa');
      expect(p.spec.placeholders, isEmpty);
    });
  });

  group('white-space', () {
    test('normal colapsa e apara', () {
      final p = paragraphOf('<p>  a \n  b  </p>');
      expect(p.spec.text, 'a b');
    });

    test('colapso entre trechos: espaço depois de espaço some', () {
      final p = paragraphOf('<p>a <i> b</i> c</p>');
      expect(p.spec.text, 'a b c');
    });

    test('pre mantém espaços (como U+00A0) e quebra no LF', () {
      final p = paragraphOf('<pre>a\n  b</pre>');
      expect(p.spec.text, 'a\n  b');
      expect(p.spec.text.replaceAll(' ', ' '), 'a\n  b');
      final m = FakeTextMeasurer().layout(p.spec, kTestContentWidth);
      expect(m.lineCount, 2);
    });

    test('pre-wrap mantém espaços comuns', () {
      final p = paragraphOf('<p style="white-space:pre-wrap">a\n  b</p>');
      expect(p.spec.text, 'a\n  b');
    });

    test('pre-line colapsa espaço e mantém LF', () {
      final p = paragraphOf('<p style="white-space:pre-line">a  \n  b</p>');
      expect(p.spec.text, 'a\nb');
    });

    test('nowrap colapsa e troca espaço por U+00A0', () {
      final p = paragraphOf('<p style="white-space:nowrap">a   b</p>');
      expect(p.spec.text, 'a b');
    });

    test('quebra forçada no fim do bloco não abre linha vazia', () {
      final m = FakeTextMeasurer();
      final br = paragraphOf('<p>a<br/></p>');
      expect(br.spec.text, 'a');
      expect(m.layout(br.spec, kTestContentWidth).lineCount, 1);
      final pre = paragraphOf('<pre>x\n</pre>');
      expect(pre.spec.text, 'x');
      expect(m.layout(pre.spec, kTestContentWidth).lineCount, 1);
      final two = paragraphOf('<p>a<br/><br/></p>');
      expect(two.spec.text, 'a\n');
      expect(m.layout(two.spec, kTestContentWidth).lineCount, 2);
      // O mapa de origem continua coerente sem o \n tirado.
      expect(br.source.nodeOffsetAt(0), 0);
      expect(br.source.offsetOf(br.source.nodeAt(0), 1), 1);
    });

    test('<br> vira \\n sem os espaços em volta', () {
      final p = paragraphOf('<p>a <br/> b</p>');
      expect(p.spec.text, 'a\nb');
    });
  });

  group('vertical-align', () {
    test('sup: placeholder com a largura e a base do trecho', () {
      final p = paragraphOf('<p>x<sup>2</sup></p>');
      expect(p.spec.text, 'x￼');
      final va = p.spec.placeholders
          .where((ph) => ph.kind == PlaceholderKind.verticalAlign)
          .toList();
      expect(va, hasLength(1));
      expect(va.single.width, closeTo(6.6667, 0.001));
      expect(va.single.baselineOffset, closeTo(17.3333, 0.001));
      expect(va.single.height, closeTo(16, 0.001));
      expect(p.shifted, hasLength(1));
      expect(p.shifted[va.single.ref].text, '2');
    });

    test('sub: ascent − fs/5', () {
      final p = paragraphOf('<p>x<sub>2</sub></p>');
      final ph = p.spec.placeholders.single;
      // ascent do trecho (13,33 px, lh normal 16) = 12; 12 − 16/5 = 8,8.
      expect(ph.baselineOffset, closeTo(8.8, 0.001));
    });

    test('comprimento: ascent + valor', () {
      final p = paragraphOf(
        '<p>x<span style="vertical-align:4px">y</span></p>',
      );
      final ph = p.spec.placeholders.single;
      // 16 px: ascent = 12,8 + 1,6 = 14,4.
      expect(ph.baselineOffset, closeTo(18.4, 0.001));
    });

    test('middle vale como baseline (sem placeholder)', () {
      final p = paragraphOf(
        '<p>x<span style="vertical-align:middle">y</span></p>',
      );
      expect(p.spec.text, 'xy');
      expect(p.spec.placeholders, isEmpty);
    });
  });

  group('ruby', () {
    test('placeholder com base e anotação', () {
      final p = paragraphOf(
        '<p><ruby>漢<rt>かん</rt></ruby></p>',
        css: 'body{margin:0} p{margin:0} rt{font-size:50%}',
      );
      expect(p.spec.text, '￼');
      final ph = p.spec.placeholders.single;
      expect(ph.kind, PlaceholderKind.ruby);
      expect(ph.width, closeTo(8, 1e-6));
      expect(ph.height, closeTo(28.8, 1e-6));
      expect(ph.baselineOffset, closeTo(24.0, 1e-6));
      expect(p.rubies, hasLength(1));
      expect(p.rubyTexts[ph.ref].base.text, '漢');
      expect(p.rubyTexts[ph.ref].annotation.text, 'かん');
    });
  });

  group('caixas atômicas', () {
    test('tamanho vindo do chamador; ausente → 0×0', () {
      const body = '<p>a<span style="display:inline-block">b</span>c</p>';
      final none = paragraphOf(body);
      expect(none.spec.text, 'a￼c');
      expect(none.spec.placeholders.single.kind, PlaceholderKind.inlineBlock);
      expect(none.spec.placeholders.single.width, 0);
      expect(none.atomics, hasLength(1));

      final sized = paragraphOf(
        body,
        atomicSize: (_) => (width: 30, height: 20, baseline: 15),
      );
      final ph = sized.spec.placeholders.single;
      expect(ph.width, 30);
      expect(ph.height, 20);
      expect(ph.baselineOffset, 15);
      expect(ph.ref, 0);
    });
  });

  group('hifenização', () {
    test('auto com lang pt: U+00AD nos pontos do padrão; SourceMap', () {
      final p = paragraphOf(
        '<p lang="pt" style="hyphens:auto">extraordinariamente</p>',
      );
      final pt = HyphenationCatalog.forLanguage('pt')!;
      const word = 'extraordinariamente';
      final points = pt.breakpoints(word);
      expect(points, contains(14));
      expect(p.spec.text, insertSoftHyphens(word, pt));
      expect(p.spec.text.replaceAll('­', ''), word);
      expect('­'.allMatches(p.spec.text).length, points.length);
      final m = p.spec.text.indexOf('men');
      expect(p.source.nodeOffsetAt(m), 14);
      // O U+00AD antes do "m" é ignorado: vale o caractere seguinte.
      expect(p.source.nodeOffsetAt(m - 1), 14);
      expect(p.source.offsetOf(p.source.nodeAt(m), 14), m);
    });

    test('hyphens:none remove os U+00AD do texto', () {
      final p = paragraphOf('<p style="hyphens:none">a­b</p>');
      expect(p.spec.text, 'ab');
    });

    test('hyphens:manual mantém os U+00AD do autor', () {
      final p = paragraphOf('<p>a­b</p>');
      expect(p.spec.text, 'a­b');
    });

    test('idioma sem padrões: 1 diagnóstico por idioma no livro', () {
      final sink = CollectingDiagnosticSink();
      final hyph = HyphenationContext(HyphenationCatalog.forLanguage);
      const body =
          '<p lang="it" style="hyphens:auto">straordinariamente</p>'
          '<p lang="it" style="hyphens:auto">straordinariamente</p>';
      for (var i = 0; i < 2; i++) {
        final p = paragraphOf(body, index: i, sink: sink, hyphenation: hyph);
        expect(p.spec.text, isNot(contains('­')));
      }
      expect(
        sink.diagnostics
            .where(
              (d) => d.code == DiagnosticCodes.layoutHyphenationUnavailable,
            )
            .length,
        1,
      );
    });

    test('sem lang e sem idioma do livro: nada', () {
      final sink = CollectingDiagnosticSink();
      final p = paragraphOf(
        '<p style="hyphens:auto">extraordinariamente</p>',
        sink: sink,
      );
      expect(p.spec.text, 'extraordinariamente');
      expect(sink.diagnostics, isEmpty);
    });

    test('sem lang: vale o idioma do livro', () {
      final p = paragraphOf(
        '<p style="hyphens:auto">extraordinariamente</p>',
        bookLanguage: 'pt-BR',
      );
      expect(p.spec.text, contains('­'));
      expect(p.spec.baseStyle.locale, 'pt-BR');
    });
  });

  group('fontes', () {
    test('famílias do livro + genérica mapeada no SP4 + fallback', () {
      final c = chapter(
        '<p>a</p>',
        css:
            '@font-face{font-family:"Body";src:url(body.otf)} '
            'body{margin:0} p{margin:0;font-family:"Body",serif}',
        prefs: const ReaderPreferences(genericFamilies: {'serif': 'Literata'}),
      );
      final internal = c.styled.fontFaces.single.internalFamily;
      expect(internal, endsWith('-body'));
      final p = buildInlineParagraph(
        inlineBoxes(c).single,
        c.styled,
        c.document.tree,
        containingWidth: kTestContentWidth,
        viewportWidth: 448,
        viewportHeight: 624,
        fonts: const FontContext(fallbackFamilies: ['Noto Sans']),
        measurer: FakeTextMeasurer(),
        sink: const NullDiagnosticSink(),
      );
      expect(p.spec.runs.single.style.fontFamilies, [
        internal,
        'Literata',
        'Noto Sans',
      ]);
    });

    test('genérica sem mapa fica pelo nome', () {
      const fonts = FontContext(fallbackFamilies: ['Noto Sans']);
      final p = paragraphOf('<p>a</p>', fonts: fonts);
      expect(p.spec.baseStyle.fontFamilies, ['serif', 'Noto Sans']);
    });
  });

  group('estilo dos trechos', () {
    test('text-transform: uppercase', () {
      final p = paragraphOf('<p style="text-transform:uppercase">ação</p>');
      expect(p.spec.text, 'AÇÃO');
    });

    test('capitalize por palavra, atravessando trechos', () {
      final p = paragraphOf(
        '<p style="text-transform:capitalize">um <i>dois</i>três</p>',
      );
      expect(p.spec.text, 'Um Doistrês');
    });

    test('dir="rtl" no p → direção rtl', () {
      final p = paragraphOf('<p dir="rtl">abc</p>');
      expect(p.spec.direction, TextDirectionSpec.rtl);
    });

    test('text-align e trechos com estilo', () {
      final p = paragraphOf(
        '<p style="text-align:justify;letter-spacing:1px">a<b>b</b>'
        '<i style="font-size:20px">c</i></p>',
      );
      expect(p.spec.align, TextAlignSpec.justify);
      final runs = p.spec.runs;
      expect(runs, hasLength(3));
      expect(runs[0].style.fontWeight, 400);
      expect(runs[1].style.fontWeight, 700);
      expect(runs[2].style.italic, isTrue);
      expect(runs[2].style.fontSize, 20);
      expect(runs[0].style.letterSpacing, 1);
      expect((runs[0].start, runs[0].end), (0, 1));
      expect((runs[2].start, runs[2].end), (2, 3));
    });

    test('match-parent toma o alinhamento do pai', () {
      final p = paragraphOf(
        '<div style="text-align:center"><p style="text-align:match-parent">'
        'a</p></div>',
      );
      expect(p.spec.align, TextAlignSpec.center);
    });

    test('::first-line da primeira caixa do bloco', () {
      final p = paragraphOf(
        '<p>abc</p>',
        css: 'body{margin:0} p{margin:0} p::first-line{font-size:20px}',
      );
      expect(p.firstLineStyle?.fontSize, 20);
    });
  });

  group('SourceMap', () {
    test('par substituto com text-transform: mapeamento linear', () {
      final p = paragraphOf(
        '<p style="text-transform:uppercase">a\u{1F600}b</p>',
      );
      expect(p.spec.text, 'A\u{1F600}B');
      expect(p.source.nodeOffsetAt(2), 2);
      expect(p.source.nodeOffsetAt(3), 3);
      expect(p.source.offsetOf(p.source.nodeAt(0), 3), 3);
    });

    test('próximo ponto visível: âncora vazia, nó oculto, espaço', () {
      final c = chapter(
        '<p>um <a id="x"></a>dois<span style="display:none">zz</span>'
        ' três  quatro</p>',
      );
      final p = buildInlineParagraph(
        inlineBoxes(c).single,
        c.styled,
        c.document.tree,
        containingWidth: kTestContentWidth,
        viewportWidth: 448,
        viewportHeight: 624,
        fonts: const FontContext(),
        measurer: FakeTextMeasurer(),
        sink: const NullDiagnosticSink(),
      );
      expect(p.spec.text, 'um dois três quatro');
      final tree = c.document.tree;
      final anchor = tree.elementById('x')!;
      expect(p.source.offsetOf(anchor, 0), 3); // "d" de "dois"
      final span = tree.nextSiblingOf(tree.nextSiblingOf(anchor));
      expect(tree.localNameOf(span), 'span');
      expect(p.source.offsetOf(span, 0), 7); // o espaço depois de "dois"
      expect(p.source.offsetOf(tree.firstChildOf(span), 1), 7);
      final last = tree.nextSiblingOf(span);
      // " três  quatro": o 2º espaço (deslocamento 6) foi colapsado.
      expect(p.source.offsetOf(last, 6), 13); // "q"
      expect(p.source.offsetOf(last, 100), p.spec.text.length);
    });

    test('U+FFFC do sup vale o elemento; dentro dele cai no U+FFFC', () {
      final c = chapter('<p>a<sup>12</sup>b</p>');
      final p = buildInlineParagraph(
        inlineBoxes(c).single,
        c.styled,
        c.document.tree,
        containingWidth: kTestContentWidth,
        viewportWidth: 448,
        viewportHeight: 624,
        fonts: const FontContext(),
        measurer: FakeTextMeasurer(),
        sink: const NullDiagnosticSink(),
      );
      expect(p.spec.text, 'a\uFFFCb');
      final tree = c.document.tree;
      final sup = p.source.nodeAt(1);
      expect(tree.localNameOf(sup), 'sup');
      final inner = tree.firstChildOf(sup);
      expect(p.source.offsetOf(inner, 1), 1);
      expect(p.source.offsetOf(p.source.nodeAt(2), 0), 2);
    });

    test('ida e volta com espaço colapsado e texto gerado', () {
      final c = chapter(
        '<p>ab  <i>cd</i></p>',
        css: 'body{margin:0} p{margin:0} i::before{content:"[x]"}',
      );
      final p = buildInlineParagraph(
        inlineBoxes(c).single,
        c.styled,
        c.document.tree,
        containingWidth: kTestContentWidth,
        viewportWidth: 448,
        viewportHeight: 624,
        fonts: const FontContext(),
        measurer: FakeTextMeasurer(),
        sink: const NullDiagnosticSink(),
      );
      expect(p.spec.text, 'ab [x]cd');
      final tree = c.document.tree;
      final first = p.source.nodeAt(0);
      expect(tree.textOf(first), 'ab  ');
      expect(p.source.nodeOffsetAt(1), 1);
      expect(p.source.nodeOffsetAt(2), 2);
      // O texto gerado vale como o caractere seguinte ("c").
      final second = p.source.nodeAt(6);
      expect(tree.textOf(second), 'cd');
      expect(p.source.nodeAt(3), second);
      expect(p.source.nodeOffsetAt(3), 0);
      expect(p.source.offsetOf(second, 1), 7);
      // Espaço colapsado (o segundo) cai no próximo ponto visível ("c";
      // o texto gerado não vem do documento).
      expect(p.source.offsetOf(first, 3), 6);
    });
  });
}
