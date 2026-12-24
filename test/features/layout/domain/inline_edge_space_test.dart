// `padding` e `margin` laterais de elemento em linha: o espaço entra no começo
// e no fim do elemento, sem virar caractere no que a API expõe.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';

import '../../../support/blank_lines.dart';
import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0} td,table{padding:0;border:0}';

/// Largura do parágrafo sem quebra (medidor falso: 8 px por letra em 16 px).
double _width(InlineParagraph p) =>
    FakeTextMeasurer().layout(p.spec, double.infinity).maxIntrinsicWidth;

double _widthOf(String body, {String css = _css}) =>
    _width(paragraphOf(body, css: css));

/// O texto do parágrafo sem o que o layout insere.
String _visible(InlineParagraph p) => [
  for (var i = 0; i < p.spec.text.length; i++)
    if (p.source.fromDocument(i)) p.spec.text[i],
].join();

/// Abscissa da borda esquerda do caractere do documento número [k].
double _x(InlineParagraph p, int k) {
  final m = FakeTextMeasurer().layout(p.spec, double.infinity);
  var seen = 0;
  for (var i = 0; i < p.spec.text.length; i++) {
    if (!p.source.fromDocument(i)) continue;
    if (seen++ == k) return m.boxesFor(i, i + 1).single.left;
  }
  throw StateError('sem o caractere $k');
}

List<PageContent> _pages(
  String body, {
  String css = _css,
  DiagnosticSink sink = const NullDiagnosticSink(),
}) {
  final c = chapter(body, css: css);
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: const {},
      viewportWidth: kTestContentWidth,
      viewportHeight: kTestContentHeight,
      sink: sink,
    ),
    spineIndex: 0,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: kTestContentHeight,
  );
  final pages = <PageContent>[];
  for (var guard = 0; guard < 10000; guard++) {
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) return pages;
  }
  throw StateError('o fluxo não termina');
}

/// O nó de texto [text] do documento.
int _textNode(DocumentTree tree, String text) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n) == text) n,
].single;

void main() {
  group('largura', () {
    test('padding-right separa o elemento do que vem depois', () {
      final p = paragraphOf(
        '<p>aa<span style="padding-right:30px">bb</span>cc</p>',
        css: _css,
      );
      expect(_width(p), 48 + 30);
      expect(_x(p, 3), 24);
      expect(_x(p, 4), 32 + 30);
      expect(_visible(p), 'aabbcc');
    });

    test('padding-left, dos dois lados, em a, code e span', () {
      for (final tag in ['a', 'code', 'span']) {
        final p = paragraphOf(
          '<p>aa<$tag style="padding:0 5px 0 7px;font-size:16px">bb</$tag>cc'
          '</p>',
          css: _css,
        );
        expect(_x(p, 2), 16 + 7, reason: tag);
        expect(_x(p, 4), 32 + 12, reason: tag);
      }
    });

    test('margin lateral pelo mesmo caminho; negativa não aproxima', () {
      expect(
        _widthOf('<p>aa<i style="margin:0 5px 0 7px">bb</i>cc</p>'),
        48 + 12,
      );
      expect(_widthOf('<p>aa<i style="margin-left:-5px">bb</i>cc</p>'), 48);
      expect(
        _widthOf(
          '<p>aa<i style="margin-left:-5px;padding-left:8px">bb</i>cc</p>',
        ),
        48 + 3,
      );
    });

    test('em é o da letra do próprio elemento', () {
      expect(
        _widthOf(
          '<p>aa<span style="font-size:32px;padding-left:1em">b</span></p>',
        ),
        16 + 16 + 32,
      );
    });

    test('% é da largura do contêiner', () {
      expect(
        _widthOf('<p>aa<span style="padding-left:10%">bb</span></p>'),
        32 + kTestContentWidth / 10,
      );
    });

    test('padding negativo é inválido', () {
      expect(
        _widthOf('<p>aa<span style="padding-left:-9px">bb</span></p>'),
        32,
      );
    });

    test('padding negativo por calc vale 0, e a margin fica', () {
      expect(
        _widthOf(
          '<p>a<i style="padding-left:calc(10% - 90px);margin-left:20px">b'
          '</i></p>',
        ),
        16 + 20,
      );
    });

    test('a decoração do espaço é a de fora do elemento', () {
      List<int> lines(String body) {
        final p = paragraphOf(body, css: _css);
        return [
          for (var i = 0; i < p.spec.text.length; i++)
            if (p.spec.text.codeUnitAt(i) == kInlineSpace)
              p.spec.runs
                  .singleWhere((r) => r.start <= i && i < r.end)
                  .style
                  .decorationLines,
        ];
      }

      const pad = 'padding:0 10px';
      expect(
        lines('<p>a<a style="text-decoration:underline;$pad">b</a>c</p>'),
        [0, 0],
      );
      final outer = lines(
        '<p style="text-decoration:underline">a<i style="$pad">b</i>c</p>',
      );
      expect(outer, [isNonZero, isNonZero]);
    });

    test('aninhados somam; vazio ocupa o próprio espaço', () {
      expect(
        _widthOf(
          '<p>a<b style="padding:0 3px"><i style="padding:0 4px">b</i></b>c'
          '</p>',
        ),
        24 + 14,
      );
      expect(
        _widthOf('<p>a<span style="padding:0 3px 0 4px"></span>b</p>'),
        16 + 7,
      );
      expect(
        _widthOf('<p><span style="padding-right:6px"></span>b</p>'),
        8 + 6,
      );
    });

    test('sup, ruby e ::after levam o seu', () {
      const plain = '<p>a<sup>b</sup>c</p>';
      expect(
        _widthOf(plain, css: '$_css sup{padding:0 3px 0 4px}'),
        closeTo(_widthOf(plain) + 7, 1e-6),
      );
      const ruby = '<p>a<ruby>bb<rt>x</rt></ruby>c</p>';
      expect(
        _widthOf(ruby, css: '$_css ruby{padding-left:9px}'),
        closeTo(_widthOf(ruby) + 9, 1e-6),
      );
      const after = '<p>a<i>b</i>c</p>';
      expect(
        _widthOf(after, css: '$_css i::after{content:"*";padding-left:9px}'),
        24 + 8 + 9,
      );
    });

    test('::first-line com letter-spacing não apaga o espaço', () {
      final p = paragraphOf(
        '<p>aa<b style="padding-left:20px">bb</b></p>',
        css: '$_css p::first-line{letter-spacing:1px}',
      );
      final l = layoutParagraph(
        p,
        measurer: FakeTextMeasurer(),
        slots: (_, _) => const LineSlot(0, 400),
      );
      addTearDown(l.dispose);
      expect(l.lines.single.width, 32 + 4 + 20);
    });

    test('li com marcador dentro não repete o padding do item', () {
      const li = '<ul><li>aa</li></ul>';
      const css = '$_css ul{margin:0;padding:0} li{list-style:inside}';
      final a = _pages(li, css: css).single.positions.first.rect.width;
      final b = _pages(
        li,
        css: '$css li{padding-right:20px}',
      ).single.positions.first.rect.width;
      expect(b, a);
    });
  });

  group('direita para a esquerda', () {
    test('o começo do elemento usa o lado direito', () {
      final p = paragraphOf(
        '<p dir="rtl" style="direction:rtl">אב<span '
        'style="padding-right:30px">גד</span></p>',
        css: _css,
      );
      // O espaço vem antes do 3º caractere na ordem do texto.
      final at = p.spec.text.indexOf('ג');
      expect(p.source.fromDocument(at - 1), isFalse);
      expect(_width(p), 32 + 30);
      expect(p.source.fromDocument(p.spec.text.length - 1), isTrue);
    });
  });

  group('sem espaço em linha nada muda', () {
    test('o parágrafo é o mesmo, caractere a caractere', () {
      const body = '<p>aa <b>bb</b> <i>c</i><sup>1</sup></p>';
      final p = paragraphOf(body, css: _css);
      expect(p.spec.text, 'aa bb c￼');
      final zero = paragraphOf(body, css: '$_css b,i,sup{padding:0;margin:0}');
      expect(zero.spec.text, p.spec.text);
      expect(zero.spec.runs.length, p.spec.runs.length);
    });

    test('a árvore de caixas só ganha segmentos onde há espaço', () {
      int spaces(String body) {
        var count = 0;
        void visit(LayoutBox box) {
          if (box is InlineContentBox) {
            count += box.segments.whereType<InlineSpace>().length;
          }
          if (box is BlockBox) box.children.forEach(visit);
        }

        visit(chapter(body, css: '*{padding:0;margin:0}').boxes().root);
        return count;
      }

      expect(spaces('<p>a <i>b</i> <a href="x">c</a> <b><i>d</i></b></p>'), 0);
      expect(spaces('<p>a <i style="padding-left:1px">b</i> c</p>'), 2);
      // Partido por um bloco: um começo e um fim.
      expect(
        spaces('<div><i style="margin:0 1px">b<div>c</div>d</i></div>'),
        2,
      );
    });

    test('padding do bloco e do inline-block não entra no texto', () {
      final p = paragraphOf(
        '<p style="padding:0 20px">a<span style="display:inline-block;'
        'padding:0 9px">b</span></p>',
        css: _css,
      );
      expect(p.spec.text, 'a￼');
    });
  });

  group('espaço em branco e quebras', () {
    test('o colapso não muda', () {
      const pad = 'style="padding:0 5px"';
      for (final (body, text) in [
        ('<p>a <i $pad> b</i> c</p>', 'a b c'),
        ('<p>a<i $pad> b </i> c</p>', 'a b c'),
        ('<p> <i $pad> a </i> </p>', 'a'),
        ('<p>a<i $pad> </i>b</p>', 'a b'),
        ('<p>a <i $pad></i> b</p>', 'a b'),
        ('<p>a<i $pad>b<br/></i></p>', 'ab'),
        ('<p>a<br/><i $pad>b</i></p>', 'a\nb'),
      ]) {
        expect(_visible(paragraphOf(body, css: _css)), text, reason: body);
      }
    });

    test('br no fim do elemento não abre linha vazia', () {
      final p = paragraphOf(
        '<p>a<i style="padding-right:5px">b<br/></i></p>',
        css: _css,
      );
      expect(FakeTextMeasurer().layout(p.spec, 400).lineCount, 1);
    });

    test('o espaço não cria quebra no meio da palavra', () {
      // "aaaa bbbb": bbbb com espaço no meio não cabe com aaaa → desce inteira.
      final p = paragraphOf(
        '<p>aaaa bb<i style="padding:0 6px">bb</i>b</p>',
        css: _css,
      );
      final m = FakeTextMeasurer().layout(p.spec, 80);
      expect(m.lineCount, 2);
      expect(p.spec.text.substring(m.lineAt(1).start), startsWith('bb'));
      expect(m.minIntrinsicWidth, 40 + 12);
    });

    test('a quebra antes do elemento leva o espaço junto', () {
      final p = paragraphOf(
        '<p>aaaa <i style="padding-left:16px">bbbb</i></p>',
        css: _css,
      );
      final m = FakeTextMeasurer().layout(p.spec, 70);
      expect(m.lineCount, 2);
      expect(m.lineAt(0).width, 32);
      expect(m.lineAt(1).width, 32 + 16);
    });

    test('o espaço final interno sai do lado de fora', () {
      final p = paragraphOf(
        '<p><i style="padding-right:6px">aaaa </i>bbbb</p>',
        css: _css,
      );
      final m = FakeTextMeasurer().layout(p.spec, 60);
      expect(m.lineCount, 2);
      expect(m.lineAt(0).width, 32 + 6);
    });

    test('slice: só na primeira e na última linha', () {
      final p = paragraphOf(
        '<p><i style="padding:0 16px">${wordsForLines(3)}</i></p>',
        css: _css,
      );
      final l = layoutParagraph(
        p,
        measurer: FakeTextMeasurer(),
        slots: (_, _) => const LineSlot(0, kTestContentWidth),
      );
      addTearDown(l.dispose);
      final inserted = [
        for (final line in l.lines)
          [
            for (var i = line.sourceStart; i < line.sourceEnd; i++)
              if (!p.source.fromDocument(i)) i,
          ].length,
      ];
      expect(inserted.first, greaterThan(0));
      expect(inserted.last, greaterThan(0));
      expect(inserted.sublist(1, inserted.length - 1), everyElement(0));
    });

    test('elemento partido por um bloco: começo e fim uma vez só', () {
      const body = '<div><i>aa<b style="display:block">bb</b>cc</i></div>';
      final plain = _pages(body).single;
      final padded = _pages(body, css: '$_css i{padding:0 9px 0 7px}').single;
      List<double> widths(PageContent page) => [
        for (final s in page.positions) s.rect.width,
      ];
      expect(widths(plain), [16, 16, 16]);
      expect(widths(padded), [16 + 7, 16, 16 + 9]);
    });
  });

  group('larguras da coluna', () {
    test('a célula abre espaço para o padding do span', () {
      String table(String style) =>
          '<table><tr><td>aa<span style="$style">bb</span></td><td>cc</td>'
          '</tr></table>';
      double second(String style) =>
          _pages(table(style))
              .expand((p) => p.positions)
              .map((s) => s.rect.left)
              .reduce((a, b) => a > b ? a : b);
      expect(second('padding-right:30px'), second('') + 30);
    });
  });

  // Sem espaço em branco entre os elementos, a palavra que não cabe na linha
  // é partida pelo motor onde ela acaba: nunca dentro do espaço.
  group('palavra maior que a linha', () {
    List<String> lines(String body, double width) =>
        laidTexts(paragraphOf(body, css: _css), FakeTextMeasurer(), width);

    test('parte antes do espaço do começo, onde quer que a linha acabe', () {
      const body = '<p>aaaa<i style="padding-left:40px">bbbbbb</i></p>';
      // 32 px de texto, 40 de espaço e 48 de texto.
      for (final width in [33.0, 60.0, 72.0, 80.0, 100.0, 119.0]) {
        expect(lines(body, width).first, 'aaaa', reason: '$width');
      }
      expect(lines(body, 100), ['aaaa', 'bbbbbb']);
      expect(lines(body, 120), ['aaaabbbbbb']);
    });

    test('o espaço do fim que não cabe fica na linha do elemento', () {
      const body = '<p><i style="padding-right:60px">aaaa</i> bb cc</p>';
      for (final width in [40.0, 64.0, 90.0]) {
        expect(lines(body, width).first, startsWith('aaaa'), reason: '$width');
        expect(lines(body, width)[1], startsWith('bb'), reason: '$width');
      }
    });

    test('a quebra forçada depois dele não abre linha vazia', () {
      expect(
        lines('<p><i style="padding-right:60px">aaaa</i><br/>bb</p>', 64),
        ['aaaa\n', 'bb'],
      );
    });
  });

  group('linha vazia', () {
    List<String> lines(String body, double width) => laidTexts(
      paragraphOf(body, css: _css, containingWidth: width),
      FakeTextMeasurer(),
      width,
    );
    const end = 'style="padding-right:60px"';

    test('os espaços de fim aninhados ficam todos pendurados', () {
      const nested = '<b $end><i $end><a $end>aaaa</a></i></b>';
      for (final width in [40.0, 64.0, 90.0, 100.0, 150.0]) {
        expect(lines('<p>$nested</p>', width), ['aaaa'], reason: '$width');
        expect(lines('<p>$nested bb cc</p>', width), [
          'aaaa ',
          'bb cc',
        ], reason: '$width');
        expect(lines('<p>$nested<br/>bb</p>', width), ['aaaa\n', 'bb']);
        // Um elemento vazio depois dele, no fim da linha.
        expect(lines('<p>$nested<i $end></i></p>', width), ['aaaa']);
        expect(lines('<p>$nested<i $end></i><br/>bb</p>', width).length, 2);
      }
    });

    test('a primeira linha não fica só com o recuo', () {
      for (final (dir, side, word) in [
        ('ltr', 'right', 'aaaa'),
        ('rtl', 'left', 'אבגד'),
      ]) {
        final body =
            '<p style="direction:$dir;text-indent:20px">'
            '<i style="padding-$side:85%">$word</i> <b>cc</b></p>';
        for (final width in [60.0, 100.0, 276.0]) {
          expect(lines(body, width), ['$word ', 'cc'], reason: '$dir $width');
        }
      }
      // Recuo, espaço do começo e palavra: juntos não cabem.
      expect(
        blankLines(
          lines(
            '<p style="text-indent:20px"><i style="padding-left:30px">'
            'aaaa</i> bb</p>',
            70,
          ),
        ),
        0,
      );
    });

    test('sem lugar nem para uma letra, a linha não é refeita', () {
      // Recuo de 56 numa coluna de 60: sobram 4 px.
      for (final word in ['a', 'aaaa', 'a-a']) {
        final laid = layoutParagraph(
          paragraphOf(
            '<p style="text-indent:56px"><i style="padding-right:20px">$word'
            '</i> bb</p>',
            css: _css,
            containingWidth: 60,
          ),
          measurer: FakeTextMeasurer(),
          slots: (_, _) => const LineSlot(0, 60),
          overflow: (_) => (hyphenator: null),
        );
        addTearDown(laid.dispose);
        for (final line in laid.lines) {
          expect(line.width, lessThanOrEqualTo(60), reason: word);
        }
      }
    });

    for (final rtl in [false, true]) {
      test('sorteados, ${rtl ? 'rtl' : 'ltr'}: nenhuma a mais', () {
        for (var seed = 0; seed < 3000; seed++) {
          final width = 60 + 20 * (seed % 12);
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

  // Pensado para página larga: vale 0, e não uma parte dele.
  group('espaço do começo maior que meia coluna', () {
    const half = kTestContentWidth / 2;

    test('é descartado inteiro; até meia coluna vale o pedido', () {
      double at(String style) =>
          _x(paragraphOf('<p><i style="$style">bb</i> cc</p>', css: _css), 0);
      expect(at('padding-left:${half}px'), half);
      expect(at('margin-left:50%'), half);
      expect(at('padding-left:${half + 1}px'), 0);
      expect(at('margin-left:51%'), 0);
      expect(at('margin-left:${half}px;padding-left:1px'), 0);
    });

    test('os aninhados contam somados, e são descartados juntos', () {
      double at(int px) => _x(
        paragraphOf(
          '<p><b style="padding-left:${half - 10}px">'
          '<i style="margin-left:${px}px">bb</i></b> cc</p>',
          css: _css,
        ),
        0,
      );
      expect(at(10), half);
      expect(at(11), 0);
    });

    test('o do fim não muda', () {
      expect(
        _widthOf('<p><i style="padding-right:70%">bb</i>cc</p>'),
        closeTo(32 + 0.7 * kTestContentWidth, 1e-6),
      );
    });

    test('da direita para a esquerda, o mesmo', () {
      double at(double px) => _widthOf(
        '<p dir="rtl" style="direction:rtl">'
        '<i style="padding-right:${px}px">bb</i></p>',
      );
      expect(at(half), 16 + half);
      expect(at(half + 1), 16);
    });

    test('numa célula estreita, a medida é a coluna da página', () {
      // A célula cabe o espaço e uma letra: ele passa da metade dela.
      final pages = _pages(
        '<table><tr><td><i style="padding-left:60px">b</i></td><td>c</td>'
        '</tr></table>',
      );
      final b = pages.single.positions.firstWhere((s) => s.end > s.start);
      expect(b.rect.width, greaterThanOrEqualTo(60));
    });

    /// Onde fica cada `a` de [body] numa coluna de [width] px.
    List<double> starts(String body, double width) {
      final c = chapter(body, css: _css);
      final out = <double>[];
      for (final page in paginate(c.document, c.styled, width: width).pages) {
        for (final item in page.items.whereType<TextLinesItem>()) {
          final paragraph = page.paragraphs[item.paragraph];
          final text = fakeParagraphText(paragraph)!;
          for (var k = 0; k < item.lineCount; k++) {
            final line = paragraph.lineAt(item.firstLine + k);
            for (var i = line.start; i < line.end; i++) {
              if (text[i] != 'a') continue;
              out.add(item.dx + paragraph.boxesFor(i, i + 1).single.left);
            }
          }
        }
      }
      return out;
    }

    String verses(List<int> ems) => [
      for (final em in ems) '<span style="margin-left:${em}em">ab</span><br/>',
    ].join();

    test('uma linha que passa derruba os do parágrafo inteiro', () {
      final stanza = '<p>${verses([23, 24, 23, 24])}</p>';
      // Meia coluna: 138, 368 (23em) e 384 px (24em).
      expect(starts(stanza, 276).toSet(), {0});
      expect(starts(stanza, 736).toSet(), {0});
      expect(starts(stanza, 768).toSet(), {23 * 16, 24 * 16});
      // Em qualquer ordem, também em `sup` e em ruby.
      for (final last in [
        verses([24]),
        'ab <sup>${verses([40])}</sup>',
        '<ruby>${verses([24])}<rt>cd</rt></ruby>',
      ]) {
        expect(starts('<p>${verses([2, 23])}$last</p>', 736).first, 0);
      }
    });

    test('átomos, ruby e `sup` do parágrafo descartado não se repetem', () {
      final p = paragraphOf(
        '<p><i style="padding-left:2em">ab</i> <img src="x.png" alt="x"/> '
        '<ruby>ab<rt>cd</rt></ruby> <sup>ab</sup> '
        '<i style="padding-left:${half + 1}px">ab</i></p>',
        css: _css,
      );
      expect(_x(p, 0), 0);
      expect(p.atomics.length, lessThanOrEqualTo(1));
      expect([p.rubies.length, p.rubyTexts.length], [1, 1]);
      expect([p.shifted.length, p.shiftedSources.length], [1, 1]);
      expect(
        p.spec.placeholders,
        hasLength(p.atomics.length + p.rubies.length + p.shifted.length),
      );
    });

    test('um parágrafo descartado não afeta o vizinho', () {
      final body =
          '<p>${verses([2])}</p><p>${verses([2, 24])}</p>'
          '<p>${verses([23])}</p>';
      expect(starts(body, 736), [32, 0, 0, 23 * 16]);
    });

    test('numa célula, a coluna medida é a das linhas montadas', () {
      final x = '<td>${verses([2, 6])}</td><td>cd</td>';
      final kept = starts('<table><tr>$x</tr></table>', 736);
      expect(kept[1] - kept[0], 4 * 16);
      // Não cabe 6em na célula: caem os dois, e o texto não passa dela.
      final tight =
          '<table style="width:100px;table-layout:fixed"><tr>$x</tr></table>';
      final dropped = starts(tight, 736);
      expect(dropped, [kept.first - 32, kept.first - 32]);
      // Acima de meia coluna da página, a célula é medida já sem o espaço.
      final wide = '<td>${verses([2, 24])}</td><td>cd</td>';
      final plain = '<td>${verses([0, 0])}</td><td>cd</td>';
      expect(
        starts('<table><tr>$wide</tr></table>', 736),
        starts('<table><tr>$plain</tr></table>', 736),
      );
    });

    test('registra o diagnóstico só quando descarta', () {
      int reports(String style) {
        final sink = CollectingDiagnosticSink();
        _pages('<p><i style="$style">bb</i> cc</p>', sink: sink);
        return sink.diagnostics.length;
      }

      expect(reports('padding-left:50%'), 0);
      expect(reports('padding-left:51%'), 1);
    });
  });

  group('valores enormes', () {
    test('limitados pela coluna, e tudo aparece', () {
      for (final v in ['1e9px', '500%', '99999em']) {
        final p = paragraphOf(
          '<p>aa <i style="padding:0 $v">bb</i> cc</p>',
          css: _css,
        );
        expect(_width(p), lessThanOrEqualTo(64 + 1.5 * kTestContentWidth));
      }
      final pages = _pages(
        '<p>${'<i style="padding:0 1e9px">' * 70}bb${'</i>' * 70} cc</p>',
      );
      expect(pages, hasLength(1));
      for (final s in pages.single.positions) {
        expect(s.rect.right, lessThanOrEqualTo(kTestContentWidth + 1e-6));
      }
      expect(
        _pages(
          '<table><tr><td><i style="padding:0 1e9px">bb</i></td>'
          '<td>cc</td></tr></table>',
        ),
        hasLength(1),
      );
    });
  });

  group('posições', () {
    const plain = '<p>aaa <i>bbb</i><a href="#x">ccc</a> ddd</p>';
    const css = '$_css i{padding:0 20px 0 10px} a{padding-left:12px}';

    test('cada caractere volta para o próprio nó e deslocamento', () {
      final a = paragraphOf(plain, css: _css);
      final b = paragraphOf(plain, css: css);
      List<(int, int)> origin(InlineParagraph p) => [
        for (var i = 0; i < p.spec.text.length; i++)
          if (p.source.fromDocument(i))
            (p.source.nodeAt(i), p.source.nodeOffsetAt(i)),
      ];
      expect(origin(b), origin(a));
      for (final (node, offset) in origin(b)) {
        final at = b.source.offsetOf(node, offset);
        expect(b.source.fromDocument(at), isTrue);
        expect(
          (b.source.nodeAt(at), b.source.nodeOffsetAt(at)),
          (node, offset),
        );
      }
    });

    test('ponto, palavra e caixas de um intervalo', () {
      final c = chapter(plain, css: css);
      final page = _pages(plain, css: css).single;
      final bbb = _textNode(c.document.tree, 'bbb');
      final ccc = _textNode(c.document.tree, 'ccc');
      // aaa␣ = 32 px, padding 10: bbb em 42..66, padding 20 + 12, ccc em 98.
      final rects = rectsForRange(
        page,
        DocumentPosition(0, bbb, 0),
        DocumentPosition(0, bbb, 3),
      );
      expect(rects.first.left, 42);
      expect(rects.last.right, 66);
      expect(positionAtPoint(page, 98 + 9, 9), DocumentPosition(0, ccc, 1));
      final word = wordRangeAtPoint(page, 45, 9)!;
      expect(word.start, DocumentPosition(0, bbb, 0));
      expect(word.end.node, bbb);
      expect(word.end.offset, 3);
    });

    test('o U+2060 e o U+2061 do próprio livro continuam na leitura', () {
      final read = semanticsText(
        pageSemanticsParts(
          _pages('<p>f\u2061x <i style="padding-left:20px">a\u2060b</i></p>')
              .single,
        ),
      );
      expect(read, contains('f\u2061x a\u2060b'));
    });

    test('a leitura não ganha caractere nem espaço', () {
      String read(String css) =>
          semanticsText(pageSemanticsParts(_pages(plain, css: css).single));
      expect(read(css), read(_css));
      expect(read(css), contains('bbbccc'));
    });
  });
}
