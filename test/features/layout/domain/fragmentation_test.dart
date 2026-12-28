import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/fragmentation.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';
const double _h = kTestContentHeight;

final class _Run {
  _Run(this.pages, this.sink, this.chapter, {this.work = 0});

  /// Trabalho determinístico do layout (`FlowLayouter.workUnits`).
  final int work;

  final List<PageContent> pages;
  final CollectingDiagnosticSink sink;
  final TestChapter chapter;

  /// Linhas de texto de cada página.
  List<int> get lines => [
    for (final p in pages)
      p.items.whereType<TextLinesItem>().fold(0, (s, i) => s + i.lineCount),
  ];

  int count(String code) =>
      sink.diagnostics.where((d) => d.code == code).length;

  /// Texto do nó de [span].
  String textOf(PositionSpan span) =>
      chapter.document.tree.textOf(span.node).substring(span.start, span.end);
}

_Run _layout(
  String body, {
  String css = _css,
  Map<String, ImageSize?> sizes = const {},
  double height = _h,
  int chunkChars = 6000,
}) {
  final c = chapter(body, css: css);
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: sizes,
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      chunkChars: chunkChars,
    ),
    spineIndex: 3,
    contentWidth: kTestContentWidth,
    fragmentainerHeight: height,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(100000), reason: 'o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return _Run(pages, sink, c, work: flow.workUnits);
}

/// Topo da primeira linha do [i]-ésimo item de texto de [page].
double _lineTop(PageContent page, [int i = 0]) {
  final item = page.items.whereType<TextLinesItem>().elementAt(i);
  return item.dy + page.paragraphs[item.paragraph].lineAt(item.firstLine).top;
}

BreakCandidate _c(double y, [int penalty = 0]) =>
    BreakCandidate(y, BreakClass.betweenLines, penalty);

void main() {
  group('chooseBreak', () {
    test('o último candidato sem penalidade que cabe', () {
      final r = chooseBreak([
        _c(100),
        _c(200, BreakCandidate.widows),
        _c(300, BreakCandidate.keepHeading),
      ], 350);
      expect(r.y, 100);
    });

    test('órfãs/viúvas relaxam antes do título', () {
      final r = chooseBreak([
        _c(200, BreakCandidate.widows),
        _c(300, BreakCandidate.keepHeading),
      ], 350);
      expect(r.y, 200);
    });

    test('ordem: título → avoid-before/after → avoid-inside', () {
      expect(
        chooseBreak([
          _c(100, BreakCandidate.avoidInside),
          _c(200, BreakCandidate.avoidAfter),
          _c(300, BreakCandidate.avoidInside),
        ], 350).y,
        200,
      );
      expect(
        chooseBreak([
          _c(100, BreakCandidate.avoidBefore),
          _c(200, BreakCandidate.keepHeading),
          _c(300, BreakCandidate.avoidInside),
        ], 350).y,
        200,
      );
    });

    test('sem nenhum que caiba, aceita o primeiro (uma linha)', () {
      final r = chooseBreak([_c(400), _c(500)], 350);
      expect(r.y, 400);
    });

    test('limite com folga de 0,01', () {
      expect(chooseBreak([_c(100), _c(350.005)], 350).y, 350.005);
    });

    test('quebra forçada dentro do limite vence', () {
      final r = chooseBreak([
        _c(100),
        const BreakCandidate(150, BreakClass.forced, 0),
        _c(300),
      ], 350);
      expect(r.y, 150);
    });
  });

  group('órfãs, viúvas e título', () {
    test('viúvas: 27 + 4 linhas → 29 e 2', () {
      final r = _layout(
        '<p>${wordsForLines(27)}</p><p>${wordsForLines(4)}</p>',
      );
      expect(r.lines, [29, 2]);
      expect(_lineTop(r.pages[1]), closeTo(0, 1e-6));
    });

    test('órfãs: 29 + 5 linhas → o parágrafo inteiro na página 2', () {
      final r = _layout(
        '<p>${wordsForLines(29)}</p><p>${wordsForLines(5)}</p>',
      );
      expect(r.lines, [29, 5]);
    });

    test('orphans: 1; widows: 1 → 29 + 1 na página 1', () {
      final r = _layout(
        '<p>${wordsForLines(29)}</p><p>${wordsForLines(5)}</p>',
        css: '$_css p{orphans:1;widows:1}',
      );
      expect(r.lines, [30, 4]);
    });

    test('título nunca sozinho no pé: h2 vai para a página 2', () {
      final r = _layout(
        '<p>${wordsForLines(29)}</p>'
        '<h2 style="margin:0;font-size:16px">t</h2>'
        '<p>${wordsForLines(3)}</p>',
      );
      expect(r.lines, [29, 4]);
      expect(r.textOf(r.pages[1].positions.first), 't');
      expect(r.pages[1].positions.first.rect.top, closeTo(0, 1e-6));
    });

    test('break-after: avoid também leva o bloco junto', () {
      final r = _layout(
        '<p>${wordsForLines(29)}</p>'
        '<p style="break-after:avoid">x</p>'
        '<p>${wordsForLines(3)}</p>',
      );
      expect(r.lines, [29, 4]);
    });

    test('título com as órfãs do bloco seguinte', () {
      // h2 cabe e a primeira linha do p também, mas a segunda não: o
      // título vai junto com as 2 primeiras linhas.
      final r = _layout(
        '<p>${wordsForLines(28)}</p>'
        '<h2 style="margin:0;font-size:16px">t</h2>'
        '<p>${wordsForLines(3)}</p>',
      );
      expect(r.lines, [28, 4]);
    });
  });

  group('imagens', () {
    test('imagem que não cabe vai inteira para o topo da página 2', () {
      final r = _layout(
        '<p>${wordsForLines(20)}</p>'
        '<img style="display:block" src="a.png"/>',
        sizes: const {'OEBPS/text/a.png': ImageSize(400, 300)},
      );
      expect(r.pages, hasLength(2));
      expect(r.pages[0].items.whereType<ImageItem>(), isEmpty);
      final image = r.pages[1].items.whereType<ImageItem>().single;
      expect(image.rect, const LayoutRect(0, 0, 400, 300));
    });

    test('imagem maior que a página é reduzida a uma página', () {
      final r = _layout(
        '<img style="display:block" src="a.png"/>',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 1600)},
      );
      final image = r.pages.single.items.whereType<ImageItem>().single;
      expect(image.rect.width, 288);
      expect(image.rect.height, 576);
    });

    test('Carry T8: imagem de página inteira no início do capítulo com '
        'margem do body não é cortada', () {
      final r = _layout(
        '<img style="display:block" src="a.png"/>',
        css: 'body{margin:8px}',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 1600)},
      );
      final image = r.pages.single.items.whereType<ImageItem>().single;
      expect(image.rect.top, closeTo(8, 1e-6));
      expect(image.rect.top + image.rect.height, lessThanOrEqualTo(_h + 1e-6));
    });

    test('Carry T8: imagem em linha de página inteira (<p><img/></p>) '
        'cabe na página com a margem', () {
      final r = _layout(
        '<p><img src="a.png"/></p><p>depois</p>',
        css: 'body{margin:8px} p{margin:16px 0}',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 1600)},
      );
      final image = r.pages.first.items.whereType<ImageItem>().single;
      expect(image.rect.top + image.rect.height, lessThanOrEqualTo(_h + 1e-6));
      final line = r.pages.first.positions.first.rect;
      expect(line.top + line.height, lessThanOrEqualTo(_h + 1e-6));
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 0);
    });
  });

  group('break-*', () {
    test('break-before: page depois de 1 linha → nova página', () {
      final r = _layout('<p>a</p><p style="break-before:page">b</p>');
      expect(r.lines, [1, 1]);
    });

    test('page-break-after: always → nova página', () {
      final r = _layout('<p style="page-break-after:always">a</p><p>b</p>');
      expect(r.lines, [1, 1]);
    });

    test('left/right/recto/verso valem como page, sem página em branco', () {
      for (final v in ['left', 'right', 'recto', 'verso', 'always']) {
        final r = _layout('<p>a</p><p style="break-before:$v">b</p>');
        expect(r.lines, [1, 1], reason: v);
      }
    });

    test('quebra forçada no começo do capítulo não gera página vazia', () {
      final r = _layout('<p style="break-before:page">a</p>');
      expect(r.lines, [1]);
    });

    test('break-after no último bloco não gera página vazia', () {
      final r = _layout('<p>a</p><p style="break-after:page">b</p>');
      expect(r.lines, [2]);
    });

    test('break-inside: avoid de 5 linhas com 3 livres vai inteiro', () {
      final r = _layout(
        '<p>${wordsForLines(27)}</p>'
        '<div style="break-inside:avoid">${wordsForLines(5)}</div>',
      );
      expect(r.lines, [27, 5]);
    });

    test('page-break-inside: avoid idem', () {
      final r = _layout(
        '<p>${wordsForLines(27)}</p>'
        '<div style="page-break-inside:avoid">${wordsForLines(5)}</div>',
      );
      expect(r.lines, [27, 5]);
    });

    test('break-before: avoid leva o bloco anterior junto', () {
      final r = _layout(
        '<p>${wordsForLines(29)}</p>'
        '<p>x</p>'
        '<p style="break-before:avoid;orphans:1;widows:1">'
        '${wordsForLines(3)}</p>',
      );
      expect(r.lines, [29, 4]);
    });
  });

  group('margens', () {
    test('margem no topo depois de quebra não forçada é truncada', () {
      final r = _layout(
        '<p>${wordsForLines(30)}</p><p class="m">x</p>',
        css: '$_css p.m{margin-top:40px}',
      );
      expect(r.lines, [30, 1]);
      expect(_lineTop(r.pages[1]), closeTo(0, 1e-6));
    });

    test('margem depois de break-before: page é mantida', () {
      final r = _layout(
        '<p>a</p><p class="m" style="break-before:page">x</p>',
        css: '$_css p.m{margin-top:40px}',
      );
      expect(r.lines, [1, 1]);
      expect(_lineTop(r.pages[1]), closeTo(40, 1e-6));
    });
  });

  group('Task 20 (wide): caixa decorada vazia no pé da página', () {
    // Achado do `wide` no corpus: um <hr> (2 px de borda, sem conteúdo)
    // cuja borda de cima começava a menos de 2 px do pé ficava partido — a
    // borda de cima além do recorte e só a de baixo na página seguinte (ou,
    // numa página sem conteúdo, a de cima cortada com oversizedContent).
    const hrCss = '$_css hr{width:33%;margin:2em auto}';

    test('título seguido de <hr> perto do pé não fica sozinho', () {
      // Fix round 1 (minor a): o candidato do <hr> consumia o keep do
      // título; título + <hr> ficavam no pé e o parágrafo ia inteiro para
      // a seguinte.
      for (var sp = 470; sp <= 530; sp += 5) {
        final r = _layout(
          '<div style="height:${sp}px"></div><p>a</p><h2>T</h2><hr/>'
          '<p>${wordsForLines(5)}</p>',
          css: hrCss,
        );
        for (final (i, p) in r.pages.indexed) {
          final texts = [for (final s in p.positions) r.textOf(s)];
          if (!texts.contains('T')) continue;
          expect(
            texts.indexOf('T'),
            lessThan(texts.length - 1),
            reason: 'espaçador $sp: título sozinho no pé da página $i',
          );
        }
      }
    });

    test('Fix round 1 (I-1): o corte não passa do pé com pintura entre '
        'o pé e ele; a linha que não cabe abaixo da borda vai inteira para '
        'a seguinte', () {
      for (final h in const [20.0, 24.0, 30.0]) {
        final r = _layout(
          '<div style="border:1px solid;padding:4px;margin:10px 0;'
          'background-color:#eee"><div style="border:2px solid;'
          'margin-top:19px"><p>aa</p><p>bb</p></div></div>',
          height: h,
        );
        for (final (i, p) in r.pages.indexed) {
          for (final item in p.items) {
            if (item is TextLinesItem) {
              final top = _lineTop(
                p,
                p.items.whereType<TextLinesItem>().toList().indexOf(item),
              );
              final line = p.paragraphs[item.paragraph].lineAt(item.firstLine);
              expect(top, greaterThanOrEqualTo(-1e-6), reason: 'h=$h p$i');
              expect(
                top + line.height,
                lessThanOrEqualTo(h + 1e-6),
                reason: 'h=$h p$i: linha passa do pé',
              );
            }
            if (item is BoxDecorationItem && item.sides[2].width == 0) {
              // Fatia que continua na página seguinte: não passa do pé.
              expect(
                item.rect.bottom,
                lessThanOrEqualTo(h + 1e-6),
                reason: 'h=$h p$i: fundo/borda além do pé',
              );
            }
          }
        }
        expect(r.count(DiagnosticCodes.layoutOversizedContent), 0);
      }
    });

    for (final (label, body, h) in const [
      (
        'padding-top:1e9px',
        '<div style="background-color:#ccc;padding-top:1e9px"><p>x</p>'
            '</div><p>y</p>',
        576.0,
      ),
      (
        'border-width:1e6px numa página de 1 px',
        '<div style="border:1e6px solid"><p>x</p></div><p>y</p>',
        1.0,
      ),
      (
        'height:1e9px',
        '<div style="background-color:#ccc;height:1e9px"><p>x</p></div>'
            '<p>y</p>',
        576.0,
      ),
    ]) {
      test('Fix round 2 (N2): $label — no máximo 64 páginas só de '
          'borda/padding, o texto não some e o corte é relatado', () {
        final r = _layout(body, height: h);
        expect(r.pages.length, lessThanOrEqualTo(2 * 64 + 8));
        final texts = {
          for (final p in r.pages)
            for (final s in p.positions)
              if (s.end > s.start) r.textOf(s),
        };
        expect(texts, containsAll(['x', 'y']));
        expect(r.count(DiagnosticCodes.layoutOversizedContent), greaterThan(0));
      });
    }

    for (final before in const ['<p>a</p>', '']) {
      final label = before.isEmpty ? 'página sem conteúdo' : 'depois de texto';
      test('vai inteiro para a página seguinte ($label)', () {
        // A borda de cima do <hr> começa de 0,1 a 2,9 px antes do pé.
        final spacer = before.isEmpty ? 0.0 : 19.0;
        for (var tenths = 1; tenths < 30; tenths++) {
          final top = _h - tenths / 10;
          final h = (top - 32 - spacer).toStringAsFixed(1);
          final r = _layout(
            '$before<div style="height:${h}px"></div><hr/><p>x</p>',
            css: hrCss,
          );
          final items = [
            for (final (i, p) in r.pages.indexed)
              for (final item in p.items.whereType<BoxDecorationItem>())
                (i, item),
          ];
          final where = 'borda de cima a ${tenths / 10} px do pé';
          expect(items, hasLength(1), reason: where);
          final (page, item) = items.single;
          expect(item.rect.height, closeTo(2, 1e-6), reason: where);
          expect(item.sides.every((s) => s.width == 1), isTrue, reason: where);
          expect(
            item.rect.bottom,
            lessThanOrEqualTo(r.pages[page].clip.bottom + 1e-6),
            reason: where,
          );
          expect(
            r.count(DiagnosticCodes.layoutOversizedContent),
            0,
            reason: where,
          );
        }
      });
    }
  });

  test('parágrafo de 100 linhas: 30, 30, 30, 10, sem buraco nem repetição; '
      'clip na área de conteúdo', () {
    final r = _layout('<p>${wordsForLines(100)}</p>');
    expect(r.lines, [30, 30, 30, 10]);
    // Carry T8: o parágrafo é medido em pedaços; a cobertura vale por
    // pedaço (firstLine é do pedaço), sem buraco nem repetição.
    final next = <MeasuredParagraph, int>{};
    final dyOf = <MeasuredParagraph, double>{};
    var total = 0;
    for (var i = 0; i < r.pages.length; i++) {
      final page = r.pages[i];
      for (final it in page.items.whereType<TextLinesItem>()) {
        final piece = page.paragraphs[it.paragraph];
        expect(it.firstLine, next[piece] ?? 0);
        next[piece] = it.firstLine + it.lineCount;
        total += it.lineCount;
        // O pedaço que atravessa o corte: dy da página seguinte = dy − 576.
        final before = dyOf[piece];
        if (before != null) expect(it.dy, closeTo(before - 576, 1e-6));
        dyOf[piece] = it.dy;
      }
    }
    expect(total, 100);
    final spans = [for (final p in r.pages) ...p.positions];
    expect(spans, hasLength(100));
    for (var i = 1; i < spans.length; i++) {
      expect(spans[i].start, spans[i - 1].end);
    }
    expect(_lineTop(r.pages[1]), closeTo(0, 1e-6));
    for (final p in r.pages) {
      expect(p.clip, const LayoutRect(0, 0, 400, 576));
    }
  });

  test('Carry T8: parágrafo em vários pedaços — cada pedaço começa no '
      'topo da página 2 e a cobertura não repete', () {
    final r = _layout('<p>${wordsForLines(100)}</p>', chunkChars: 700);
    expect(r.lines, [30, 30, 30, 10]);
    expect(_lineTop(r.pages[1]), closeTo(0, 1e-6));
    final spans = [for (final p in r.pages) ...p.positions];
    expect(spans, hasLength(100));
    for (var i = 1; i < spans.length; i++) {
      expect(spans[i].start, spans[i - 1].end);
    }
  });

  group('Revisões 1 e 2', () {
    test('URL em nowrap em 100 parágrafos: termina, ≥ 1 linha por '
        'página', () {
      final url = 'http://${'x' * 293}';
      final r = _layout(
        [for (var i = 0; i < 100; i++) '<p style="white-space:nowrap">$url</p>']
            .join(),
      );
      expect(r.lines.every((n) => n >= 1), isTrue);
      // A URL de 2400 px quebra em 6 linhas na página de 400 (Task 21b, I2:
      // nada passa da largura da página).
      expect(r.lines.fold(0, (a, b) => a + b), 600);
    });

    test('break-inside: avoid de 40 linhas → cortado 30 + 10 com '
        'oversizedContent', () {
      final r = _layout(
        '<div style="break-inside:avoid">${wordsForLines(40)}</div>',
      );
      expect(r.lines, [30, 10]);
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 1);
    });

    test('linha de 2.000 px: uma página com ela, clip na borda, a próxima '
        'continua', () {
      final r = _layout('<p>a</p><p style="font-size:2000px">b</p><p>c</p>');
      expect(r.lines, [1, 1, 1]);
      expect(r.pages[1].clip, const LayoutRect(0, 0, 400, 576));
      expect(r.textOf(r.pages[1].positions.single), 'b');
      expect(r.pages[1].positions.single.rect.top, closeTo(0, 1e-6));
      expect(r.textOf(r.pages[2].positions.single), 'c');
      expect(r.pages[2].positions.single.rect.top, closeTo(0, 1e-6));
      // Mais alta e mais larga que a página (o "b" tem 1000 px): os dois
      // cortes são relatados (Task 21b, rodada 6).
      expect(r.count(DiagnosticCodes.layoutOversizedContent), 2);
    });
  });

  group('tabelas', () {
    const tcss =
        '$_css table{border-spacing:0;border-collapse:separate} '
        'td{padding:0}';

    String rows(int n, [String cell = 'x']) =>
        [for (var i = 0; i < n; i++) '<tr><td>$cell$i</td></tr>'].join();

    test('tabela partida entre linhas, sem cortar nem repetir', () {
      final r = _layout(
        '<p>${wordsForLines(20)}</p><table>${rows(25)}</table>',
        css: tcss,
      );
      expect(r.lines, [30, 15]);
      final cells = [
        for (final p in r.pages)
          for (final s in p.positions)
            if (r.textOf(s).startsWith('x')) r.textOf(s),
      ];
      expect(cells, [for (var i = 0; i < 25; i++) 'x$i']);
      for (final p in r.pages) {
        for (final s in p.positions) {
          expect(s.rect.top + s.rect.height, lessThanOrEqualTo(_h + 1e-6));
        }
      }
      expect(_lineTop(r.pages[1]), closeTo(0, 1e-6));
    });

    test('título antes da tabela não fica sozinho', () {
      final r = _layout(
        '<p>${wordsForLines(29)}</p>'
        '<h2 style="margin:0;font-size:16px">t</h2><table>${rows(3)}</table>',
        css: tcss,
      );
      expect(r.lines, [29, 4]);
    });

    test('bordas da tabela por fragmento: topo no primeiro, base no '
        'último', () {
      final r = _layout(
        '<p>${wordsForLines(20)}</p>'
        '<table style="border:2px solid">${rows(25)}</table>',
        css: tcss,
      );
      BoxDecorationItem frame(int page) => r.pages[page].items
          .whereType<BoxDecorationItem>()
          .firstWhere((d) => d.sides[1].width == 2);
      expect(frame(0).sides[0].width, 2);
      expect(frame(0).sides[2].width, 0);
      expect(frame(1).sides[0].width, 0);
      expect(frame(1).sides[2].width, 2);
    });

    test('linha vazia com height enorme termina em poucas páginas', () {
      final r = _layout(
        '<table><tr style="height:100000000px"><td></td></tr></table>'
        '<p>fim</p>',
        css: tcss,
      );
      expect(r.pages.length, lessThanOrEqualTo(66));
      expect(r.count(DiagnosticCodes.layoutOversizedContent), greaterThan(0));
      expect(r.textOf(r.pages.last.positions.last), 'fim');
    });
  });

  group('Carry T10: TableFragmenter', () {
    TableFragmenter fragmenter(
      String body, {
      String css = '',
      double Function(TableCellBox)? height,
    }) {
      final c = chapter(body, css: 'body{margin:0} $css');
      final table = _firstTable(c);
      final styles = TableStyles(
        c.styled,
        viewportWidth: 448,
        viewportHeight: 624,
      );
      final g = layoutTable(
        table,
        400,
        styles: styles,
        measure: (_) => (min: 0, max: 0),
        cellHeight: (cell, _) => height?.call(cell) ?? 0,
        captionHeight: (_, _) => 20,
      );
      return TableFragmenter(
        g,
        cellLines: (_) => const [],
        fragmentainerHeight: 576,
      );
    }

    test('next(0, atTop: false) com linha inicial de altura 0 → vazio', () {
      // A primeira linha tem altura 0; a segunda, 20.
      final f = fragmenter(
        '<table style="border-spacing:0"><tr><td></td></tr>'
        '<tr><td>a</td></tr></table>',
        css: 'td{padding:0}',
        height: (cell) => cell.children.isEmpty ? 0 : 20,
      );
      final r = f.next(0, atTop: false);
      expect(r.isEmpty, isTrue);
      expect(f.next(576, atTop: true).isEmpty, isFalse);
    });

    test('legenda de topo com next(0, atTop: false) → vazio', () {
      final f = fragmenter(
        '<table><caption>c</caption><tr><td>a</td></tr></table>',
      );
      expect(f.next(0, atTop: false).isEmpty, isTrue);
    });

    test('legenda nunca sozinha no pé', () {
      final c = chapter(
        '<table style="border-spacing:0"><caption>c</caption>'
        '<tr><td>a</td></tr></table>',
        css: 'body{margin:0} td{padding:0}',
      );
      final g = layoutTable(
        _firstTable(c),
        400,
        styles: TableStyles(c.styled, viewportWidth: 448, viewportHeight: 624),
        measure: (_) => (min: 0, max: 0),
        cellHeight: (_, _) => 100,
        captionHeight: (_, _) => 20,
      );
      final f = TableFragmenter(
        g,
        cellLines: (_) => const [(0, 100)],
        fragmentainerHeight: 576,
      );
      // Cabe a legenda (20) mas não a linha (100): nada sai aqui.
      expect(f.next(50, atTop: false).isEmpty, isTrue);
      final r = f.next(576, atTop: true);
      expect(r.captionTop, 0);
      expect(r.parts.single.lineCount, 1);
    });
  });

  group('Fix round 1', () {
    const tall = {
      'OEBPS/text/t.png': ImageSize(800, 1600),
      'OEBPS/text/i.png': ImageSize(30, 20),
    };

    /// Nenhuma página vazia nem só com fundos/bordas.
    void noBlankPages(_Run r) {
      for (var i = 0; i < r.pages.length; i++) {
        final p = r.pages[i];
        final real =
            p.positions.isNotEmpty ||
            p.items.any((e) => e is! BoxDecorationItem);
        expect(real, isTrue, reason: 'página $i sem conteúdo');
      }
    }

    /// Nenhuma imagem cortada pela página.
    void noCutImages(_Run r, double h) {
      for (final p in r.pages) {
        for (final im in p.items.whereType<ImageItem>()) {
          expect(im.rect.top, greaterThanOrEqualTo(-0.01));
          expect(im.rect.bottom, lessThanOrEqualTo(h + 0.01));
        }
      }
    }

    test('I1: div com padding e imagem de página inteira → 2 páginas, '
        'imagem reduzida (Carry T8)', () {
      final r = _layout(
        '<p>texto</p><div style="padding:10px">'
        '<img style="display:block" src="t.png"/></div>',
        sizes: tall,
      );
      expect(r.pages, hasLength(2));
      noBlankPages(r);
      noCutImages(r, _h);
      final image = r.pages[1].items.whereType<ImageItem>().single;
      expect(image.rect.top, closeTo(10, 1e-6));
      expect(image.rect.bottom, closeTo(_h, 1e-6));
    });

    test('I1: com borda em cima idem', () {
      final r = _layout(
        '<p>texto</p><div style="border-top:4px solid;padding-top:6px">'
        '<img style="display:block" src="t.png"/></div>',
        sizes: tall,
      );
      expect(r.pages, hasLength(2));
      noBlankPages(r);
      noCutImages(r, _h);
    });

    for (final h in const [20.0, 100.0]) {
      test('I1: imagens em linha em páginas de ${h.toInt()} px não são '
          'cortadas nem deixam página em branco', () {
        final r = _layout(
          '<p>texto</p><div style="padding:6px">'
          '<p><img src="i.png"/> aaaa</p></div>'
          '<div style="padding:6px"><p><img src="t.png"/></p></div>'
          '<p>fim</p>',
          sizes: tall,
          height: h,
        );
        noBlankPages(r);
        noCutImages(r, h);
        expect(r.textOf(r.pages.last.positions.last), 'fim');
      });
    }

    final atom = 'aaaa bbbb cccc ' * 1000;
    for (final (name, body) in [
      (
        'tabela aninhada',
        '<p>antes</p><table><tr><td><table><tr><td>$atom</td></tr></table>'
            '</td></tr></table><p>depois</p>',
      ),
      (
        'inline-block na célula',
        '<table><tr><td><span style="display:inline-block">$atom</span>'
            '</td></tr></table><p>depois</p>',
      ),
    ]) {
      test('I2: átomo maior que a página numa célula ($name): sem página '
          'só com bordas', () {
        final r = _layout(body, css: '$_css td{border:1px solid;padding:3px}');
        noBlankPages(r);
        // A tabela aninhada (#127) e o `inline-block` (#133) continuam nas
        // páginas seguintes.
        final words = [
          for (final page in r.pages)
            for (final p in page.positions)
              if (p.end > p.start &&
                  r.chapter.document.tree.kindOf(p.node) == NodeKind.text)
                ...r.textOf(p).trim().split(' '),
        ];
        expect(words.where((w) => w == 'cccc'), hasLength(1000));
        expect(r.pages.length, greaterThan(3));
        expect(r.pages.last.positions.map(r.textOf), contains('depois'));
      });
    }

    test('tabela abaixo do padding numa página vazia, 1ª linha não cabe no '
        'resto: termina sem perder texto nem página só com bordas', () {
      final r = _layout(
        '<div style="padding:8px"><table style="border-spacing:0">'
        '<tr><td>aaaa</td></tr><tr><td>bbbb</td></tr></table></div>',
        css: '$_css td{padding:0;border:0}',
        height: 20,
      );
      noBlankPages(r);
      final texts = [
        for (final p in r.pages)
          for (final s in p.positions) r.textOf(s),
      ];
      expect(texts, ['aaaa', 'bbbb']);
      expect(r.pages.length, lessThanOrEqualTo(3));
    });

    for (final side in ['top', 'bottom']) {
      test('legenda ($side) mais alta que a página corre partida entre as '
          'linhas, sem recorte', () {
        final r = _layout(
          '<p>antes</p><table style="width:60px;caption-side:$side">'
          '<caption>${'aaaa ' * 20}</caption><tr><td>x</td></tr></table>'
          '<p>depois</p>',
          height: 100,
        );
        noBlankPages(r);
        var words = 0;
        for (final p in r.pages) {
          for (final s in p.positions) {
            expect(s.rect.top, greaterThanOrEqualTo(-0.01));
            expect(s.rect.bottom, lessThanOrEqualTo(100.01));
            if (r.textOf(s).trim() == 'aaaa') words++;
          }
        }
        expect(words, 20);
        expect(r.pages.last.positions.map(r.textOf), contains('depois'));
      });
    }

    group('Fix round 2', () {
      List<BoxDecorationItem> decos(_Run r, int page) =>
          r.pages[page].items.whereType<BoxDecorationItem>().toList();

      test('tabela de células vazias sozinha na página aparece', () {
        final r = _layout(
          '<p>a</p><table style="break-before:page;border:1px solid black">'
          '<tr><td style="height:50px;border:1px solid black"></td>'
          '<td style="border:1px solid black"></td></tr></table>'
          '<p style="break-before:page">b</p>',
        );
        expect(r.pages, hasLength(3));
        expect(r.pages[1].positions.where((p) => p.end > p.start), isEmpty);
        expect(decos(r, 1), hasLength(3));
        expect(decos(r, 1).first.sides[0].width, 1);
      });

      test('<hr> sozinho na página aparece', () {
        final r = _layout(
          '<p>a</p><hr style="break-before:page"/>'
          '<p style="break-before:page">b</p>',
        );
        expect(r.pages, hasLength(3));
        expect(decos(r, 1), isNotEmpty);
      });

      test('div decorada vazia sozinha na página aparece', () {
        final r = _layout(
          '<p>a</p><div style="break-before:page;height:50px;'
          'background-color:red"></div><p style="break-before:page">b</p>',
        );
        expect(r.pages, hasLength(3));
        expect(decos(r, 1).single.rect, const LayoutRect(0, 0, 400, 50));
      });

      test('bloco de fundo sem borda que começa no topo e cujo conteúdo '
          'não cabe abaixo do padding: a página sem texto mostra o fundo '
          '(Task 21b, I1: fatia visível é conteúdo)', () {
        final r = _layout(
          '<p style="break-after:page">a</p>'
          '<div style="padding:5px;background-color:#eee">'
          '<p>linha</p></div>',
          height: 20,
        );
        for (final p in r.pages) {
          if (p.positions.any((s) => s.end > s.start)) continue;
          expect(
            p.items.whereType<BoxDecorationItem>().any(
              (d) => d.hasBackground && d.rect.height > 0,
            ),
            isTrue,
          );
        }
        expect(
          r.pages.expand((p) => p.positions).map(r.textOf),
          contains('linha'),
        );
      });

      test('com borda de cima, o começo do bloco fica', () {
        final r = _layout(
          '<p style="break-after:page">a</p>'
          '<div style="padding:5px;border-top:2px solid">'
          '<p>linha</p></div>',
          height: 20,
        );
        final tops = [
          for (final p in r.pages)
            ...p.items.whereType<BoxDecorationItem>().where(
              (d) => d.sides[0].width > 0,
            ),
        ];
        expect(tops, hasLength(1));
      });

      test('Minor 1: cauda parcial de uma célula alta não some', () {
        final r = _layout(
          '<p>a</p><table style="border:1px solid black"><tr>'
          '<td style="height:1500px;border:1px solid black"></td></tr>'
          '</table><p>b</p>',
        );
        final last = r.pages.last;
        final b = last.positions.singleWhere((p) => r.textOf(p) == 'b');
        // A cauda (com a borda de baixo) vem antes de b na mesma página.
        expect(b.rect.top, greaterThan(100));
        final bottoms = last.items.whereType<BoxDecorationItem>().where(
          (d) => d.sides[2].width > 0,
        );
        expect(bottoms, isNotEmpty);
        for (final d in bottoms) {
          expect(d.rect.bottom, lessThanOrEqualTo(b.rect.top + 0.01));
        }
      });
    });

    test('M1: margem do primeiro bloco maior que a página não gera página '
        'vazia', () {
      final r = _layout('<p style="margin-top:1000px">x</p><p>y</p>');
      expect(r.pages, hasLength(1));
      noBlankPages(r);
      final r2 = _layout('<p>a</p><p style="margin-top:3000px">x</p>');
      noBlankPages(r2);
      expect(r2.lines, [1, 1]);
    });

    test('M3: célula gigante em tempo linear (como num div)', () {
      int ms(String body) {
        var best = 1 << 30;
        for (var k = 0; k < 2; k++) {
          final sw = Stopwatch()..start();
          _layout(body);
          if (sw.elapsedMilliseconds < best) best = sw.elapsedMilliseconds;
        }
        return best;
      }

      final cell = List.filled(12000, '<p>aaaa bbbb cccc</p>').join();
      final table = ms('<table><tr><td>$cell</td></tr></table>');
      final div = ms('<div>$cell</div>');
      // Antes: 12× o div (quadrático); linear fica na mesma ordem.
      expect(
        table,
        lessThan(4 * div + 300),
        reason: 'tabela $table ms, div $div ms',
      );
    });
  });

  group('Task 17 (fuzz de estilos extremos)', () {
    test('float adiado muito abaixo do fim do fluxo (margem de 1e9 px) '
        'não corta página vazia a página: termina na hora', () {
      final r = _layout(
        '<div style="margin-top:1e9px"><div style="float:left;width:10px;'
        'height:5px;background:red"></div></div>',
        height: 1,
      );
      // O contador de trabalho pega o laço; um `Timeout` não reprova código
      // síncrono.
      expect(r.work, lessThan(10000));
      // O float (5 px numa página de 1 px) sai em fatias, sem páginas
      // vazias antes dele.
      final withFloat = r.pages
          .where((p) => p.items.whereType<BoxDecorationItem>().isNotEmpty)
          .length;
      expect(withFloat, greaterThan(0));
      expect(r.pages.length, lessThanOrEqualTo(6));
    });

    test('tabela partida com conteúdo de célula 1e10 px abaixo não '
        'percorre as páginas vazias uma a uma (o vão não ocupa espaço)', () {
      final r = _layout(
        '<table><tr><td><p style="margin-top:1e10px">x</p></td>'
        '<td>y</td></tr></table><p>depois</p>',
        height: 40,
      );
      // O contador de trabalho pega o laço; um `Timeout` não reprova código
      // síncrono.
      expect(r.work, lessThan(10000));
      final texts = [for (final p in r.pages) ...p.positions.map(r.textOf)]
          .join(' ');
      for (final t in ['x', 'y', 'depois']) {
        expect(texts, contains(t));
      }
      expect(r.pages.length, lessThanOrEqualTo(4));
    });

    test('float cortado com margem de cima maior que a página: a '
        'continuação não se acumula (a linha sai uma vez)', () {
      // ul com fonte de 10000 px: margem de 1em = 10000 px acima do
      // conteúdo (de fonte minúscula).
      final r = _layout(
        '<ul style="font-size:10000px;float:left">'
        '<li style="font-size:1e-9px">paralelepípedo o e</li></ul>',
      );
      var painted = 0;
      for (final p in r.pages) {
        for (final t in p.items.whereType<TextLinesItem>()) {
          final m = p.paragraphs[t.paragraph];
          for (var i = t.firstLine; i < t.firstLine + t.lineCount; i++) {
            final y = t.dy + m.lineAt(i).top;
            if (y >= p.clip.top && y < p.clip.bottom) painted++;
          }
        }
        expect(
          p.items.whereType<TextLinesItem>().length,
          lessThanOrEqualTo(1),
          reason: 'continuações do float acumuladas na página',
        );
      }
      expect(painted, 1);
    });

    test('float com margem de cima além do teto de 64 páginas: a margem '
        'é reduzida e o conteúdo aparece', () {
      final r = _layout(
        '<div style="float:left;margin-top:1e6px">'
        '<p>paralelepípedo</p></div>',
        height: 100,
      );
      final shown = [
        for (final p in r.pages)
          for (final s in p.positions)
            if (s.rect.top >= p.clip.top - 0.01 &&
                s.rect.bottom <= p.clip.bottom + 0.01)
              r.textOf(s),
      ];
      expect(shown, contains('paralelepípedo'));
    });

    test('célula com padding de 1e9 px numa página de 1 px: a sobra '
        'invisível depois do conteúdo não é percorrida página a página', () {
      final r = _layout(
        '<table><tr><td style="padding:1e9px">a</td></tr></table>'
        '<p>depois</p>',
        height: 1,
      );
      // Antes: 1e9 cortes de páginas invisíveis (~45 s); o contador de
      // trabalho (cortes e iterações do fragmentador) pega o laço.
      expect(r.work, lessThan(10000));
      final texts = [for (final p in r.pages) ...p.positions.map(r.textOf)]
          .join(' ');
      expect(texts, contains('depois'));
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('float alto sem nada visível não gera páginas em branco', () {
      final r = _layout(
        '<p>antes</p><div style="float:left;width:10px;height:5000px">'
        '</div><p>depois</p>',
      );
      for (var i = 0; i < r.pages.length; i++) {
        final p = r.pages[i];
        expect(
          p.items.isNotEmpty || p.positions.isNotEmpty,
          isTrue,
          reason: 'página $i em branco',
        );
      }
    });
  });
}

TableBox _firstTable(TestChapter c) {
  final stack = [c.boxes().root];
  while (stack.isNotEmpty) {
    final b = stack.removeLast();
    switch (b) {
      case TableBox():
        return b;
      case BlockBox(:final children):
        stack.addAll(children.reversed);
      case FloatBox(:final content):
        stack.add(content);
      default:
        break;
    }
  }
  throw StateError('sem tabela');
}
