// O espaço lateral de elemento em linha (`padding`, `margin`) no motor de
// texto real: o mecanismo depende de como ele trata U+2060 e U+2061 com
// `letterSpacing` (quebra, avanço no começo da linha, palavra, altura).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/blank_lines.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/real_fonts.dart';

const String _css =
    'body{margin:0;font-family:Serif,ArabicF,CJKF;font-size:16px} p{margin:0}';

InlineParagraph _paragraph(String body) => paragraphOf(body, css: _css);

MeasuredParagraph _measure(InlineParagraph p, [double width = 1e4]) {
  final m = const FlutterTextMeasurer().layout(p.spec, width);
  addTearDown(m.dispose);
  return m;
}

/// Caixa do primeiro [text] do parágrafo.
LayoutRect _box(InlineParagraph p, MeasuredParagraph m, String text) {
  final at = p.spec.text.indexOf(text);
  return m.boxesFor(at, at + 1).first;
}

void main() {
  setUpAll(loadRealFonts);

  test('avanço exato no começo, no meio e no fim da linha', () {
    for (final align in ['left', 'justify']) {
      final style = 'text-align:$align';
      final first = _paragraph(
        '<p style="$style"><i style="padding-left:40px">x</i>y</p>',
      );
      expect(
        _box(first, _measure(first), 'x').left,
        closeTo(40, 0.01),
        reason: align,
      );
    }
    final plain = _paragraph('<p>ab<i>x</i>yz</p>');
    final p = _paragraph('<p>ab<i style="padding:0 30px 0 10px">x</i>yz</p>');
    final a = _measure(plain);
    final b = _measure(p);
    expect(_box(p, b, 'x').left, closeTo(_box(plain, a, 'x').left + 10, 0.05));
    expect(_box(p, b, 'y').left, closeTo(_box(plain, a, 'y').left + 40, 0.05));
    expect(b.maxIntrinsicWidth, closeTo(a.maxIntrinsicWidth + 40, 0.05));
    expect(b.height, a.height);
  });

  test('numa linha seguinte o texto começa depois do espaço', () {
    final p = _paragraph(
      '<p>aaaa aaaa <i style="padding-left:24px">xbbb</i> bb</p>',
    );
    final m = _measure(p, 110);
    final x = p.spec.text.indexOf('x');
    expect(m.lineNumberAt(x), 1);
    expect(m.lineNumberAt(x - 1), 1);
    expect(m.boxesFor(x, x + 1).first.left, closeTo(24, 0.05));
  });

  test('não abre quebra no meio da palavra, que segue inteira', () {
    final p = _paragraph(
      '<p>aaaa ef<i style="padding:0 8px">gh</i>ij kkkk</p>',
    );
    final m = _measure(p, 90);
    final e = p.spec.text.indexOf('e');
    final j = p.spec.text.indexOf('j');
    expect(m.lineNumberAt(e), 1);
    expect(m.lineNumberAt(j), 1);
    final word = m.wordBoundaryAt(e + 1);
    expect(word.start, e);
    expect(word.end, j + 1);
  });

  test('palavras coladas que não cabem na linha: nada passa da borda', () {
    final p = _paragraph(
      '<p><span style="padding-left:8em">"Witness</span>'
      '<span style="padding-left:12em">"Witness me.</span><br/>'
      '<span style="padding-right:85%">VIII.</span> <a>CASSEL</a></p>',
    );
    for (final width in [180.0, 200.0, 240.0, 276.0]) {
      final laid = layoutParagraph(
        p,
        measurer: const FlutterTextMeasurer(),
        slots: (_, _) => LineSlot(0, width),
        overflow: (_) => (hyphenator: null),
      );
      addTearDown(laid.dispose);
      for (final line in laid.lines) {
        final piece = laid.pieces[line.remountedPiece ?? line.piece];
        final from = line.remountedPiece == null
            ? piece.lineAt(line.lineInPiece).start - line.sourceStart
            : -line.sourceStart;
        for (var i = line.sourceStart; i < line.sourceEnd; i++) {
          if (!p.source.fromDocument(i) || p.spec.text[i].trim().isEmpty) {
            continue;
          }
          final box = piece.boxesFor(i + from, i + 1 + from).single;
          final shift =
              line.left -
              (line.remountedPiece == null
                  ? piece.lineAt(line.lineInPiece).left
                  : 0);
          expect(
            box.left + box.width + shift,
            lessThanOrEqualTo(width + 0.05),
            reason: '$width ${p.spec.text[i]} em $i',
          );
        }
      }
      final cassel = p.spec.text.indexOf('CASSEL');
      expect(
        laid.lines.where((l) => l.sourceStart == cassel).single.width,
        lessThan(100),
      );
    }
  });

  // O motor ignora o `letterSpacing` na escrita cursiva, e o lado do espaço
  // segue a direção do elemento, não a do texto dele.
  test('árabe e parágrafo da direita para a esquerda: largura e lado', () {
    LayoutRect of(InlineParagraph p, MeasuredParagraph m, String text) =>
        _box(p, m, text);
    for (final (direction, before, inner, first, last) in [
      ('rtl', 'سلام ', 'كتب', 'ك', 'ب'),
      ('rtl', 'سلام ', 'abc', 'c', 'a'),
      ('ltr', 'abc ', 'كتب', 'ك', 'ب'),
    ]) {
      InlineParagraph build(String style) => _paragraph(
        '<p style="direction:$direction;text-align:left">$before'
        '<span style="$style">$inner</span> ${direction == 'rtl' ? 'من' : 'z'}'
        '</p>',
      );
      final plain = build('');
      final a = _measure(plain, 300);
      final width = a.maxIntrinsicWidth;
      for (final side in ['left', 'right']) {
        final p = build('padding-$side:30px');
        final b = _measure(p, 300);
        final reason = '$direction $inner $side';
        expect(b.maxIntrinsicWidth, closeTo(width + 30, 0.1), reason: reason);
        expect(b.height, a.height, reason: reason);
        // Alinhado à esquerda: o que está à direita do espaço anda 30 px.
        final moved = side == 'left' ? 30 : 0;
        for (final c in [first, last]) {
          expect(
            of(p, b, c).left,
            closeTo(of(plain, a, c).left + moved, 0.1),
            reason: '$reason $c',
          );
        }
      }
    }
  });

  test('com um espaço pendurado a linha não é esticada', () {
    // O motor não quebra antes do `;`: a linha tem um espaço em branco.
    double width(String style) {
      final laid = layoutParagraph(
        _paragraph(
          '<p style="text-align:justify"><i style="$style">mot ;</i> '
          'dddddddddd ee</p>',
        ),
        measurer: const FlutterTextMeasurer(),
        slots: (_, _) => const LineSlot(0, 100),
        overflow: (_) => (hyphenator: null),
      );
      addTearDown(laid.dispose);
      expect(laid.lines.first.remountedPiece, isNotNull);
      return laid.lines.first.width;
    }

    final p = _paragraph('<p><i>mot ;</i></p>');
    expect(
      width('padding-right:80px'),
      closeTo(_measure(p).maxIntrinsicWidth, 0.1),
    );
  });

  test('justificado: espaço pendurado antes de <br/> ou no fim do parágrafo '
      'não estica a linha', () {
    const ltr =
        '<a style="padding-right:90%"><b style="padding-right:1em">'
        'Chapter One</b></a>';
    const rtl = '<i style="padding-left:150px">דהו זחט</i>';
    for (final (dir, body, line, width) in [
      ('ltr', '$ltr<br/>x', 0, 276.0),
      ('ltr', ltr, 0, 276.0),
      ('ltr', 'aaaa aaaa aaaa aaaa $ltr', 1, 200.0),
      ('rtl', '$rtl<br/>א', 0, 170.0),
      ('rtl', 'אבג $rtl', 0, 200.0),
    ]) {
      double of(String align) {
        final laid = layoutParagraph(
          paragraphOf(
            '<p style="direction:$dir;text-align:$align">$body</p>',
            css: _css,
            containingWidth: width,
          ),
          measurer: const FlutterTextMeasurer(),
          slots: (_, _) => LineSlot(0, width),
          overflow: (_) => (hyphenator: null),
        );
        addTearDown(laid.dispose);
        return laid.lines[line].width;
      }

      expect(of('justify'), closeTo(of('start'), 0.1), reason: '$dir $body');
      expect(of('justify'), lessThan(150), reason: '$dir $body');
    }
  });

  test('sem espaço em linha, a palavra que não cabe depois do recuo vai '
      'inteira para a linha seguinte, como antes', () {
    for (final (dir, word, rest) in [
      ('ltr', 'aaaaaa', 'bb'),
      ('rtl', 'אבגדהו', 'אב'),
    ]) {
      for (final (body, lines) in [
        ('<i>$word</i> <b>$rest</b>', ['', '$word ', rest]),
        // A última palavra do parágrafo, sem espaço em branco depois.
        ('<i>$word</i>', ['', word]),
      ]) {
        final p = paragraphOf(
          '<p style="direction:$dir;text-indent:28px">$body</p>',
          css: _css,
          containingWidth: 60,
        );
        for (final measurer in [
          const FlutterTextMeasurer(),
          FakeTextMeasurer(),
        ]) {
          expect(laidTexts(p, measurer, 60), lines, reason: '$dir $body');
        }
      }
    }
  });

  group('linha vazia', () {
    List<String> lines(String body, double width) => laidTexts(
      paragraphOf(body, css: _css, containingWidth: width),
      const FlutterTextMeasurer(),
      width,
    );

    test('fins aninhados e recuo com espaço, como no navegador', () {
      expect(
        lines(
          '<p><a style="padding-right:1em"><span style="padding-right:90%">'
          'Chapter</span></a></p>',
          276,
        ),
        ['Chapter'],
      );
      expect(
        lines(
          '<p style="text-indent:1.5em"><span style="padding-right:85%">'
          'VIII.</span> <a>CASSEL</a></p>',
          276,
        ),
        ['VIII. ', 'CASSEL'],
      );
    });

    for (final rtl in [false, true]) {
      test('sorteados, ${rtl ? 'rtl' : 'ltr'}: nenhuma a mais', () {
        for (var seed = 0; seed < 600; seed++) {
          final width = 80 + 20 * (seed % 12);
          String body(bool spaced) =>
              spacedBody(seed, spaced: spaced, rtl: rtl, width: width);
          final spaced = lines(body(true), width.toDouble());
          final plain = lines(body(false), width.toDouble());
          expect(spaced.join().trim(), plain.join().trim());
          expect(
            blankLines(spaced),
            lessThanOrEqualTo(blankLines(plain)),
            reason: '$seed $width\n${body(true)}\n$spaced',
          );
        }
      });
    }
  });
}
