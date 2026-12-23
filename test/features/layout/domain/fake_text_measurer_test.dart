import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';

List<String> lineTexts(String text, MeasuredParagraph p) => [
  for (var i = 0; i < p.lineCount; i++)
    text.substring(p.lineAt(i).start, p.lineAt(i).end),
];

void main() {
  final measurer = FakeTextMeasurer();

  group('linhas', () {
    test('wordsForLines(3) dá 3 linhas de 50 caracteres', () {
      final p = measurer.layout(
        plainParagraph(wordsForLines(3)),
        kTestContentWidth,
      );
      expect(p.lineCount, 3);
      expect(p.height, 57.6);
      final l0 = p.lineAt(0);
      expect(l0.start, 0);
      expect(l0.end, 50);
      expect(l0.width, 392);
      expect(l0.baseline, 14.4);
      expect(l0.top, 0);
      expect(l0.height, 19.2);
      expect(l0.hardBreak, isFalse);
      expect(p.lineAt(1).top, 19.2);
      expect(p.lineAt(2).end, wordsForLines(3).length);
      expect(p.width, kTestContentWidth);
    });

    test('30 linhas somam exatamente a altura do conteúdo (576)', () {
      final p = measurer.layout(
        plainParagraph(wordsForLines(30)),
        kTestContentWidth,
      );
      expect(p.lineCount, 30);
      expect(p.height, kTestContentHeight);
    });

    test('quebra em U+00AD sem largura reservada', () {
      const text = 'aaaa\u00ADbbbb';
      final p = measurer.layout(plainParagraph(text), 40);
      expect(p.lineCount, 2);
      expect(p.lineAt(0).end, 5);
      expect(p.lineAt(0).width, 32);
      expect(p.lineAt(1).start, 5);
    });

    test('marcas de direção (U+200E, U+200F) não têm largura, como no '
        'medidor real', () {
      const text = 'aaaa-\u200E bb\u200F';
      final p = measurer.layout(plainParagraph(text), double.infinity);
      final plain = measurer.layout(plainParagraph('aaaa- bb'), 400);
      expect(p.lineAt(0).width, plain.lineAt(0).width);
      expect(p.boxesFor(5, 6).single.width, 0);
    });

    test('palavra maior que a largura quebra por caractere', () {
      final text = 'x' * 120;
      final p = measurer.layout(plainParagraph(text), 400);
      expect(lineTexts(text, p).map((l) => l.length), [50, 50, 20]);
    });

    test('espaço de elemento em linha: sozinho no trecho, avança só o '
        'letterSpacing; o do texto do livro não muda', () {
      TextStyleSpec spaced(double v) => TextStyleSpec(
        fontFamilies: kTestBodyStyle.fontFamilies,
        fontSize: kTestBodyStyle.fontSize,
        letterSpacing: v,
      );
      double width(List<TextRunSpec> runs) => measurer
          .layout(
            ParagraphSpec(
              text: 'aa\u2060\u2060b',
              runs: runs,
              direction: TextDirectionSpec.ltr,
              baseStyle: kTestBodyStyle,
            ),
            double.infinity,
          )
          .maxIntrinsicWidth;
      expect(width(const []), 40);
      expect(width([TextRunSpec(2, 4, spaced(5))]), 40 + 10);
      expect(
        width([TextRunSpec(2, 3, spaced(5)), TextRunSpec(3, 4, spaced(0))]),
        24 + 5,
      );
    });

    test('CJK quebra entre ideogramas, nunca antes de 。', () {
      const text = '漢字。漢';
      final p = measurer.layout(plainParagraph(text), 16);
      expect(text[p.lineAt(1).start], isNot('。'));
      expect(lineTexts(text, p), ['漢', '字。', '漢']);
    });

    test('\\n força quebra e marca hardBreak', () {
      const text = 'aa\nbb';
      final p = measurer.layout(plainParagraph(text), 400);
      expect(p.lineCount, 2);
      expect(p.lineAt(0).hardBreak, isTrue);
      expect(p.lineAt(0).end, 3);
      expect(p.lineAt(0).width, 16);
      expect(p.lineAt(1).hardBreak, isFalse);
    });

    test('texto vazio dá uma linha vazia com a altura do estilo', () {
      final p = measurer.layout(plainParagraph(''), 400);
      expect(p.lineCount, 1);
      expect(p.lineAt(0).start, 0);
      expect(p.lineAt(0).end, 0);
      expect(p.height, 19.2);
    });

    test('lineNumberAt', () {
      final p = measurer.layout(
        plainParagraph(wordsForLines(3)),
        kTestContentWidth,
      );
      expect(p.lineNumberAt(0), 0);
      expect(p.lineNumberAt(49), 0);
      expect(p.lineNumberAt(50), 1);
      expect(p.lineNumberAt(55), 1);
      expect(p.lineNumberAt(149), 2);
    });
  });

  group('placeholders', () {
    test('linha cresce com o placeholder', () {
      const text = '\uFFFCaaaa';
      final p = measurer.layout(
        plainParagraph(
          text,
          placeholders: const [
            PlaceholderSpec(
              width: 40,
              height: 60,
              baselineOffset: 60,
              kind: PlaceholderKind.image,
            ),
          ],
        ),
        400,
      );
      expect(p.lineAt(0).height, 60 + 4.8);
      expect(p.lineAt(0).baseline, 60);
      expect(p.lineAt(0).width, 40 + 32);
      expect(p.placeholderBoxes, [const LayoutRect(0, 0, 40, 60)]);
    });

    test('quebra dos dois lados de U+FFFC', () {
      const text = 'aaaa\uFFFCbbbb';
      final p = measurer.layout(
        plainParagraph(
          text,
          placeholders: const [
            PlaceholderSpec(
              width: 8,
              height: 8,
              baselineOffset: 8,
              kind: PlaceholderKind.inlineBlock,
            ),
          ],
        ),
        48,
      );
      expect(lineTexts(text, p), ['aaaa\uFFFC', 'bbbb']);
      final narrow = measurer.layout(
        plainParagraph(
          text,
          placeholders: const [
            PlaceholderSpec(
              width: 24,
              height: 8,
              baselineOffset: 8,
              kind: PlaceholderKind.inlineBlock,
            ),
          ],
        ),
        48,
      );
      expect(lineTexts(text, narrow), ['aaaa', '\uFFFC', 'bbbb']);
    });
  });

  group('espaçamento e alinhamento', () {
    test('letterSpacing e wordSpacing', () {
      const spaced = TextStyleSpec(
        fontFamilies: ['serif'],
        fontSize: 16,
        letterSpacing: 2,
      );
      final a = measurer.layout(
        plainParagraph('aaaaaaaaaa', style: spaced),
        1000,
      );
      expect(a.lineAt(0).width, 100);
      const words = TextStyleSpec(
        fontFamilies: ['serif'],
        fontSize: 16,
        wordSpacing: 5,
      );
      final base = measurer.layout(plainParagraph('a a a a a'), 1000);
      final w = measurer.layout(
        plainParagraph('a a a a a', style: words),
        1000,
      );
      expect(w.lineAt(0).width, base.lineAt(0).width + 20);
    });

    test('rtl só espelha left', () {
      final ltr = measurer.layout(plainParagraph('aaaa'), 400);
      final rtl = measurer.layout(
        plainParagraph('aaaa', direction: TextDirectionSpec.rtl),
        400,
      );
      expect(ltr.lineAt(0).left, 0);
      expect(rtl.lineAt(0).left, 400 - 32);
      expect(rtl.lineAt(0).width, 32);
    });

    test('center e right', () {
      final c = measurer.layout(
        plainParagraph('aaaa', align: TextAlignSpec.center),
        400,
      );
      expect(c.lineAt(0).left, (400 - 32) / 2);
      final r = measurer.layout(
        plainParagraph('aaaa', align: TextAlignSpec.right),
        400,
      );
      expect(r.lineAt(0).left, 400 - 32);
    });

    test('larguras intrínsecas', () {
      final p = measurer.layout(plainParagraph('aa aaaa'), 10);
      expect(p.minIntrinsicWidth, 32);
      expect(p.maxIntrinsicWidth, 56);
    });

    test('runs com tamanhos diferentes: linha usa a maior métrica', () {
      const big = TextStyleSpec(fontFamilies: ['serif'], fontSize: 32);
      final p = measurer.layout(
        ParagraphSpec(
          text: 'aabb',
          runs: const [
            TextRunSpec(0, 2, kTestBodyStyle),
            TextRunSpec(2, 4, big),
          ],
          direction: TextDirectionSpec.ltr,
          baseStyle: kTestBodyStyle,
        ),
        400,
      );
      expect(p.lineAt(0).width, 16 + 32);
      expect(p.lineAt(0).height, closeTo(38.4, 1e-9));
    });
  });

  group('contrato entre medidores', () {
    test('justify: largura natural, mesmas quebras e left de start', () {
      final text = wordsForLines(3);
      final start = measurer.layout(plainParagraph(text), kTestContentWidth);
      final just = measurer.layout(
        plainParagraph(text, align: TextAlignSpec.justify),
        kTestContentWidth,
      );
      expect(just.lineCount, start.lineCount);
      for (var i = 0; i < just.lineCount; i++) {
        expect(just.lineAt(i).start, start.lineAt(i).start);
        expect(just.lineAt(i).end, start.lineAt(i).end);
        expect(just.lineAt(i).width, start.lineAt(i).width);
        expect(just.lineAt(i).left, 0);
      }
      expect(just.lineAt(0).width, 392);
    });

    test('entrelinhamento distribuído por igual acima e abaixo', () {
      const tall = TextStyleSpec(
        fontFamilies: ['serif'],
        fontSize: 20,
        lineHeight: 2,
      );
      final p = measurer.layout(plainParagraph('aaaa', style: tall), 400);
      // lh 40, fonte 20 (ascent 16, descent 4): 10 de entrelinha de cada lado.
      expect(p.lineAt(0).height, 40);
      expect(p.lineAt(0).baseline, 26);
    });

    test('relayout dá o mesmo que um layout novo na mesma largura', () {
      final m = FakeTextMeasurer();
      final spec = plainParagraph(wordsForLines(3));
      final first = m.layout(spec, kTestContentWidth);
      final again = m.relayout(first, 200);
      final fresh = m.layout(spec, 200);
      expect(again.lineCount, fresh.lineCount);
      expect(again.height, fresh.height);
      expect(again.width, 200);
      for (var i = 0; i < fresh.lineCount; i++) {
        expect(again.lineAt(i).toString(), fresh.lineAt(i).toString());
      }
      expect(m.layoutCalls, 3);
      expect(m.relayoutCalls, 1);
    });

    test('usar previous depois do relayout dispara assert', () {
      final m = FakeTextMeasurer();
      final first = m.layout(plainParagraph('aaaa'), 400);
      m.relayout(first, 100);
      expect(() => first.lineCount, throwsA(isA<AssertionError>()));
      expect(() => first.lineAt(0), throwsA(isA<AssertionError>()));
      expect(() => m.relayout(first, 50), throwsA(isA<AssertionError>()));
    });
  });

  group('relógio e contadores', () {
    test('FakeClock avança microsPerChar × tamanho do texto', () {
      final clock = FakeClock();
      final m = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      m.layout(plainParagraph('a' * 500), 400);
      expect(clock.elapsedMicros, 500);
      expect(m.layoutCalls, 1);
      clock.advance(10);
      expect(clock.elapsedMicros, 510);
    });

    test('StopwatchClock não volta', () {
      final clock = StopwatchClock();
      final a = clock.elapsedMicros;
      expect(clock.elapsedMicros, greaterThanOrEqualTo(a));
    });
  });

  group('hash de layout', () {
    test(
      'estilos que só diferem em styleRef ou decoração têm o mesmo hash',
      () {
        const a = TextStyleSpec(fontFamilies: ['serif'], fontSize: 16);
        const b = TextStyleSpec(
          fontFamilies: ['serif'],
          fontSize: 16,
          styleRef: 7,
          decorationLines: 1,
          decorationStyle: 2,
        );
        expect(a.layoutHash, b.layoutHash);
        expect(a == b, isFalse);
      },
    );

    test('estilos com métricas diferentes têm hashes diferentes', () {
      const a = TextStyleSpec(fontFamilies: ['serif'], fontSize: 16);
      const b = TextStyleSpec(fontFamilies: ['serif'], fontSize: 17);
      const c = TextStyleSpec(fontFamilies: ['sans-serif'], fontSize: 16);
      const d = TextStyleSpec(
        fontFamilies: ['serif'],
        fontSize: 16,
        lineHeight: 1.2,
      );
      expect(
        {a.layoutHash, b.layoutHash, c.layoutHash, d.layoutHash}.length,
        4,
      );
    });

    test('ParagraphSpec: hash ignora o styleRef e depende do texto', () {
      const red = TextStyleSpec(
        fontFamilies: ['serif'],
        fontSize: 16,
        styleRef: 7,
      );
      expect(
        plainParagraph('abc').layoutHash,
        plainParagraph('abc', style: red).layoutHash,
      );
      expect(
        plainParagraph('abc').layoutHash,
        isNot(plainParagraph('abd').layoutHash),
      );
    });
  });

  test('códigos layout.*', () {
    expect(DiagnosticCodes.layoutUnsupported, 'layout.unsupported');
    expect(DiagnosticCodes.layoutImageUnreadable, 'layout.imageUnreadable');
    expect(
      DiagnosticCodes.layoutHyphenationUnavailable,
      'layout.hyphenationUnavailable',
    );
    expect(DiagnosticCodes.layoutOversizedContent, 'layout.oversizedContent');
    expect(DiagnosticCodes.layoutInternalError, 'layout.internalError');
    expect(DiagnosticCodes.layoutFontUnusable, 'layout.fontUnusable');
    expect(
      DiagnosticCodes.layoutChapterUnavailable,
      'layout.chapterUnavailable',
    );
  });

  group('bidi (falso)', () {
    // a b c ␠ ש ל ו ם ␠ d e f: 8 px cada; o trecho hebraico [4, 8) ocupa
    // x 32–64, da direita para a esquerda (ש em 56–64, ם em 32–40).
    const text = 'abc \u05E9\u05DC\u05D5\u05DD def';
    final bidi = FakeTextMeasurer(bidi: true);

    test('sem bidi nada muda: o hebraico segue a ordem lógica', () {
      final p = measurer.layout(plainParagraph(text), 400);
      expect(p.boxesFor(4, 5).single.left, 32);
      expect(p.offsetAt(33, 9), 4);
    });

    test('caixas na ordem visual', () {
      final p = bidi.layout(plainParagraph(text), 400);
      expect(p.boxesFor(4, 5).single.left, 56);
      expect(p.boxesFor(7, 8).single.left, 32);
      final a = p.boxesFor(4, 6).single;
      final b = p.boxesFor(6, 8).single;
      expect((a.left, a.width), (48.0, 16.0));
      expect((b.left, b.width), (32.0, 16.0));
      // Intervalo que atravessa as direções: uma caixa por faixa, da
      // esquerda para a direita.
      expect(
        [for (final r in p.boxesFor(2, 10)) (r.left, r.width)],
        [(16.0, 16.0), (32.0, 32.0), (64.0, 16.0)],
      );
      // A linha não muda.
      expect(p.lineAt(0).width, 96);
    });

    test('offsetAt segue a ordem visual', () {
      final p = bidi.layout(plainParagraph(text), 400);
      // Centro de ם (a caixa mais à esquerda do trecho): o fim lógico dele.
      expect(p.offsetAt(36, 9), 8);
      expect(p.offsetAt(38, 9), 7);
      expect(p.offsetAt(33, 9), 8);
      expect(p.offsetAt(62, 9), 4);
      expect(p.offsetAt(57, 9), 5);
      // Metade direita do espaço antes do trecho: depois do espaço.
      expect(p.offsetAt(30, 9), 4);
      expect(p.offsetAt(26, 9), 3);
      expect(p.offsetAt(66, 9), 8);
      expect(p.offsetAt(-5, 9), 0);
      expect(p.offsetAt(500, 9), text.length);
    });
  });

  group('wordBoundaryAt (falso)', () {
    const text = "p\u00E3o-de-l\u00F3, d'\u00E1gua 42x";
    late final MeasuredParagraph p = measurer.layout(plainParagraph(text), 400);

    test('letras e dígitos; apóstrofo entre letras', () {
      expect(p.wordBoundaryAt(8), (start: 7, end: 9));
      expect(p.wordBoundaryAt(7), (start: 7, end: 9));
      expect(p.wordBoundaryAt(0), (start: 0, end: 3));
      expect(p.wordBoundaryAt(13), (start: 11, end: 17));
      expect(p.wordBoundaryAt(12), (start: 11, end: 17));
      expect(p.wordBoundaryAt(19), (start: 18, end: 21));
    });

    test('fora de palavra: o caractere', () {
      expect(p.wordBoundaryAt(3), (start: 3, end: 4));
      expect(p.wordBoundaryAt(9), (start: 9, end: 10));
      expect(p.wordBoundaryAt(10), (start: 10, end: 11));
    });

    test("apóstrofo fora de letras não junta", () {
      final q = measurer.layout(plainParagraph("a' b 'c"), 400);
      expect(q.wordBoundaryAt(0), (start: 0, end: 1));
      expect(q.wordBoundaryAt(1), (start: 1, end: 2));
      expect(q.wordBoundaryAt(6), (start: 6, end: 7));
    });
  });
}
