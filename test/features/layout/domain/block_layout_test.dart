import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/time_guard.dart';

const String _css = 'body{margin:0} p{margin:0}';

/// Resultado de um layout completo: as páginas e os diagnósticos.
final class _Run {
  _Run(this.pages, this.sink, this.chapter);

  final List<PageContent> pages;
  final CollectingDiagnosticSink sink;
  final TestChapter chapter;

  PageContent get page {
    expect(pages, hasLength(1));
    return pages.single;
  }

  List<T> items<T extends PaintItem>([int page = 0]) =>
      pages[page].items.whereType<T>().toList();

  int count(String code) =>
      sink.diagnostics.where((d) => d.code == code).length;
}

_Run _layout(
  String body, {
  String css = _css,
  Map<String, ImageSize?> sizes = const {},
  double width = kTestContentWidth,
  double height = double.infinity,
  TextMeasurer? measurer,
  FakeClock? clock,
  int? budget,
  int chunkChars = 6000,
  bool hyphenate = false,
  void Function(FlowStep step)? onStep,
}) {
  final c = chapter(body, css: css);
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: measurer ?? FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: sizes,
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      clock: clock,
      chunkChars: chunkChars,
      bookLanguage: hyphenate ? 'en' : null,
      hyphenation: hyphenate
          ? HyphenationContext(HyphenationCatalog.forLanguage)
          : null,
    ),
    spineIndex: 3,
    contentWidth: width,
    fragmentainerHeight: height,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    expect(guard, lessThan(100000), reason: 'o fluxo não termina');
    final step = flow.step(budgetMicros: budget);
    onStep?.call(step);
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  expect(flow.done, isTrue);
  return _Run(pages, sink, c);
}

/// Topo (em coordenadas da página) da primeira linha do [i]-ésimo item de
/// texto.
double _lineTop(PageContent page, int i) {
  final item = page.items.whereType<TextLinesItem>().elementAt(i);
  return item.dy + page.paragraphs[item.paragraph].lineAt(item.firstLine).top;
}

void main() {
  group('colapso de margens', () {
    test('irmãos adjacentes: positivas → a maior', () {
      final r = _layout(
        '<div style="margin-bottom:20px">a</div>'
        '<p style="margin-top:30px">b</p>',
      );
      expect(_lineTop(r.page, 1), closeTo(19.2 + 30, 1e-6));
    });

    test('irmãos adjacentes: mistas → soma', () {
      final r = _layout(
        '<div style="margin-bottom:20px">a</div>'
        '<p style="margin-top:-10px">b</p>',
      );
      expect(_lineTop(r.page, 1), closeTo(19.2 + 10, 1e-6));
    });

    test('negativas → a mais negativa', () {
      final r = _layout(
        '<div style="margin-bottom:-4px">a</div>'
        '<p style="margin-top:-10px">b</p>',
      );
      expect(_lineTop(r.page, 1), closeTo(19.2 - 10, 1e-6));
    });

    test('pai e primeiro filho', () {
      final r = _layout(
        '<div style="margin-top:10px"><p style="margin-top:25px">x</p></div>',
      );
      expect(_lineTop(r.page, 0), closeTo(25, 1e-6));
    });

    test('bloco vazio colapsa através', () {
      final r = _layout(
        '<div style="margin:10px 0"></div><p style="margin-top:5px">x</p>',
      );
      expect(_lineTop(r.page, 0), closeTo(10, 1e-6));
    });

    test('padding separa pai e filho', () {
      final r = _layout(
        '<div style="padding-top:1px;margin-top:10px">'
        '<p style="margin-top:25px">x</p></div>',
      );
      expect(_lineTop(r.page, 0), closeTo(36, 1e-6));
    });

    test('pai e último filho; o fundo do pai acaba no conteúdo', () {
      final r = _layout(
        '<div style="background-color:red">'
        '<p style="margin-bottom:30px">a</p></div>'
        '<p style="margin-top:10px">b</p>',
      );
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.height, closeTo(19.2, 1e-6));
      expect(_lineTop(r.page, 1), closeTo(19.2 + 30, 1e-6));
    });

    test('flow-root não colapsa com os filhos', () {
      final r = _layout(
        '<div style="display:flow-root;margin-top:10px">'
        '<p style="margin-top:25px">x</p></div>',
      );
      expect(_lineTop(r.page, 0), closeTo(35, 1e-6));
    });

    test('height vale como mínimo e não corta', () {
      final r = _layout(
        '<div style="height:100px;background-color:red">a</div>'
        '<div style="height:10px;background-color:red">'
        '${wordsForLines(2)}</div><p>b</p>',
      );
      final boxes = r.items<BoxDecorationItem>();
      expect(boxes[0].rect.height, 100);
      expect(boxes[1].rect.height, closeTo(38.4, 1e-6));
      expect(_lineTop(r.page, 2), closeTo(100 + 38.4, 1e-6));
    });
  });

  group('larguras', () {
    test('width % e margens auto centralizam', () {
      final r = _layout(
        '<p style="width:50%;margin:0 auto">${wordsForLines(1)}</p>',
      );
      final item = r.items<TextLinesItem>().single;
      expect(item.dx, 100);
      expect(r.page.paragraphs[item.paragraph].width, 200);
    });

    test('largura auto desconta margens, bordas e padding', () {
      final r = _layout(
        '<div style="margin:0 10px;border:2px solid;padding:0 8px">'
        '${wordsForLines(1)}</div>',
      );
      final item = r.items<TextLinesItem>().single;
      expect(item.dx, 20);
      expect(r.page.paragraphs[item.paragraph].width, 400 - 20 - 4 - 16);
      final box = r.items<BoxDecorationItem>().single;
      expect(box.rect.left, 10);
      expect(box.rect.width, 380);
    });

    test('box-sizing e max-width', () {
      final r = _layout(
        '<div style="width:200px;padding:0 10px;box-sizing:border-box;'
        'background-color:red">a</div>'
        '<div style="max-width:100px;background-color:red">b</div>',
      );
      final boxes = r.items<BoxDecorationItem>();
      expect(boxes[0].rect.width, 200);
      expect(boxes[1].rect.width, 100);
    });
  });

  group('listas', () {
    test('marcador outside fora da caixa, na linha de base do texto', () {
      final r = _layout(
        '<ul style="padding-left:40px"><li>a</li></ul>',
        css: '$_css ul{margin:0}',
      );
      final marker = r.items<ListMarkerItem>().single;
      expect(marker.text, '•');
      expect(marker.x, lessThan(40));
      final item = r.items<TextLinesItem>().single;
      expect(item.dx, 40);
      final line = r.page.paragraphs[item.paragraph].lineAt(0);
      expect(marker.baseline, closeTo(item.dy + line.baseline, 1e-6));
    });

    test('marcador de item com parágrafo dentro vai na primeira linha', () {
      final r = _layout(
        '<ol style="padding-left:40px"><li><p style="margin-top:7px">a</p>'
        '</li></ol>',
        css: '$_css ol{margin:0}',
      );
      final marker = r.items<ListMarkerItem>().single;
      expect(marker.text, '1.');
      final item = r.items<TextLinesItem>().single;
      final line = r.page.paragraphs[item.paragraph].lineAt(0);
      expect(marker.baseline, closeTo(item.dy + line.baseline, 1e-6));
      expect(item.dy, closeTo(7, 1e-6));
    });

    test('marcador inside entra no texto da primeira linha', () {
      final r = _layout(
        '<ul style="padding-left:40px;list-style-position:inside">'
        '<li>a</li></ul>',
        css: '$_css ul{margin:0}',
      );
      expect(r.items<ListMarkerItem>(), isEmpty);
      final item = r.items<TextLinesItem>().single;
      // "• a": 3 caracteres de 8 px.
      expect(r.page.paragraphs[item.paragraph].lineAt(0).width, 24);
    });

    test('rtl: marcador à direita da caixa', () {
      final r = _layout(
        '<ul style="padding-right:40px;padding-left:0;direction:rtl">'
        '<li>a</li></ul>',
        css: '$_css ul{margin:0}',
      );
      final marker = r.items<ListMarkerItem>().single;
      expect(marker.x, greaterThanOrEqualTo(360));
    });
  });

  group('imagens', () {
    const sizes = {'OEBPS/text/a.png': ImageSize(800, 600)};

    test('largura auto limitada à disponível, proporção mantida', () {
      final r = _layout('<img src="a.png"/>', sizes: sizes);
      final image = r.items<ImageItem>().single;
      expect(image.path, 'OEBPS/text/a.png');
      expect(image.rect.width, 400);
      expect(image.rect.height, 300);
    });

    test('width CSS com a altura pela proporção', () {
      final r = _layout('<img src="a.png" style="width:100px"/>', sizes: sizes);
      final image = r.items<ImageItem>().single;
      expect(image.rect.width, 100);
      expect(image.rect.height, 75);
    });

    test('imagem em bloco limitada à altura do fragmentador', () {
      final r = _layout(
        '<img src="a.png" style="display:block"/>',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 1600)},
        height: 576,
      );
      final image = r.items<ImageItem>().single;
      expect(image.rect.height, 576);
      expect(image.rect.width, 288);
    });

    test('tamanho ilegível → alt como texto e diagnóstico', () {
      final r = _layout(
        '<p><img src="b.png" alt="Mapa"/></p>',
        sizes: const {'OEBPS/text/b.png': null},
      );
      expect(r.items<ImageItem>(), isEmpty);
      final item = r.items<TextLinesItem>().single;
      expect(r.page.paragraphs[item.paragraph].lineAt(0).width, 32);
      expect(r.count(DiagnosticCodes.layoutImageUnreadable), 1);
    });

    test('ilegível sem alt e em bloco → nada', () {
      final r = _layout(
        '<img src="b.png" style="display:block"/><p>x</p>',
        sizes: const {'OEBPS/text/b.png': null},
      );
      expect(r.items<ImageItem>(), isEmpty);
      expect(r.items<TextLinesItem>(), hasLength(1));
      expect(r.count(DiagnosticCodes.layoutImageUnreadable), 1);
    });
  });

  test('inline-block: shrink-to-fit vira placeholder com as bordas', () {
    final r = _layout(
      '<p>x <span style="display:inline-block;border:1px solid">'
      'aa aaaa</span></p>',
    );
    final box = r.items<BoxDecorationItem>().single;
    expect(box.rect.width, 58);
    // O placeholder do parágrafo de fora tem a largura da caixa de borda.
    final outer = r.items<TextLinesItem>().firstWhere(
      (i) => r.page.paragraphs[i.paragraph].placeholderBoxes.isNotEmpty,
    );
    final placeholder =
        r.page.paragraphs[outer.paragraph].placeholderBoxes.single;
    expect(placeholder.width, 58);
    expect(box.rect.left, closeTo(outer.dx + placeholder.left, 1e-6));
  });

  test('fundo e bordas viram BoxDecorationItem', () {
    final r = _layout(
      '<div style="background-color:red;border-top:2px solid blue">x</div>',
    );
    final box = r.items<BoxDecorationItem>().single;
    final colors = ChapterColors.of(
      r.chapter.styled,
      tree: r.chapter.document.tree,
    );
    expect(box.hasBackground, isTrue);
    expect(colors.background(box.styleRef), 0xFFFF0000);
    expect(box.sides[0].width, 2);
    expect(colors.borderColor(box.sides[0].styleRef, 0), 0xFF0000FF);
    expect(box.sides[1].width, 0);
    expect(box.rect, const LayoutRect(0, 0, 400, 21.2));
    expect(_lineTop(r.page, 0), 2);
  });

  test('positions: um PositionSpan por linha cobrindo o texto', () {
    final r = _layout('<p>${wordsForLines(3)}</p>');
    final spans = r.page.positions;
    expect(spans, hasLength(3));
    expect(spans.map((s) => s.node).toSet(), hasLength(1));
    expect(spans[0].start, 0);
    expect(spans[0].end, 50);
    expect(spans[1].start, 50);
    expect(spans[1].end, 100);
    expect(spans[2].start, 100);
    // A última linha não tem o espaço final: 49 caracteres.
    expect(spans[2].end, 149);
    expect(spans[1].rect.top, closeTo(19.2, 1e-6));
    final tree = r.chapter.document.tree;
    expect(tree.kindOf(spans[0].node), NodeKind.text);
    expect(r.page.start, DocumentPosition(3, spans[0].node, 0));
  });

  group('F-17: linhas remontadas', () {
    // 9 palavras (45 caracteres) e "bbbb­cccc": a primeira linha
    // termina no U+00AD (49 caracteres + hífen = 400 px) e é remontada.
    final text =
        '${List.filled(9, 'aaaa').join(' ')} bbbb&#173;cccc '
        '${wordsForLines(2)}';

    test('um item por sequência não remontada, próprios para as '
        'remontadas, sem pintar duas vezes', () {
      final r = _layout('<p style="text-align:justify">$text</p>');
      final page = r.page;
      final items = r.items<TextLinesItem>();
      final painted = <(int, int)>{};
      var lines = 0;
      for (final item in items) {
        for (var k = 0; k < item.lineCount; k++) {
          expect(
            painted.add((item.paragraph, item.firstLine + k)),
            isTrue,
            reason: 'linha pintada duas vezes',
          );
        }
        lines += item.lineCount;
      }
      final spans = page.positions;
      expect(lines, spans.length);
      // A primeira linha é remontada (pedaço de uma linha com o hífen).
      expect(items.first.lineCount, 1);
      final remounted = page.paragraphs[items.first.paragraph];
      expect(remounted.lineCount, 1);
      expect(remounted.lineAt(0).width, 400);
      // As demais vêm do pedaço base, numa sequência contígua só.
      expect(items, hasLength(2));
      expect(items[1].firstLine, 1);
      expect(items[1].lineCount, lines - 1);
      // Cobertura sem buraco nem repetição.
      for (var i = 1; i < spans.length; i++) {
        expect(spans[i].start, spans[i - 1].end);
      }
    });
  });

  group('fix round 1', () {
    /// Spans de todas as páginas: contíguos no mesmo nó, sem sobreposição,
    /// cobrindo o texto inteiro; devolve quantas linhas partem palavra.
    int checkSpans(_Run r, String text) {
      final spans = [for (final p in r.pages) ...p.positions];
      expect(spans.first.start, 0);
      var split = 0;
      for (var i = 1; i < spans.length; i++) {
        expect(spans[i].node, spans[0].node);
        expect(spans[i].start, spans[i - 1].end, reason: 'linha $i');
        final k = spans[i].start;
        if (text.codeUnitAt(k - 1) != 0x20 && text.codeUnitAt(k) != 0x20) {
          split++;
        }
      }
      expect(spans.last.end, text.length);
      return split;
    }

    final text = List.filled(60, 'representation').join(' ');

    test('hyphens:auto: spans das linhas hifenizadas sem sobreposição', () {
      final r = _layout('<p style="hyphens:auto">$text</p>', hyphenate: true);
      expect(checkSpans(r, text), greaterThan(0));
    });

    test('hyphens:auto: palavra partida entre páginas', () {
      final r = _layout(
        '<p style="hyphens:auto">$text</p>',
        hyphenate: true,
        height: 19.2 * 2,
      );
      expect(r.pages.length, greaterThan(5));
      // Alguma página começa no meio de uma palavra hifenizada.
      final midWord = r.pages.skip(1).where((p) {
        final k = p.positions.first.start;
        return text.codeUnitAt(k - 1) != 0x20;
      });
      expect(midWord, isNotEmpty);
      checkSpans(r, text);
    });

    test('U+FFFC do livro não troca a caixa do placeholder', () {
      final r = _layout(
        '<p>a&#xFFFC;b <img src="a.png" style="width:20px"/></p>',
        sizes: const {'OEBPS/text/a.png': ImageSize(800, 600)},
      );
      final item = r.items<TextLinesItem>().single;
      final paragraph = r.page.paragraphs[item.paragraph];
      final box = paragraph.placeholderBoxes.single;
      expect(box.width, 20);
      final image = r.items<ImageItem>().single;
      expect(image.rect.left, closeTo(item.dx + box.left, 1e-6));
      expect(image.rect.left, 32);
      expect(r.page.positions.first.end, 4);
    });

    test('margens auto em inline-block valem 0', () {
      final r = _layout(
        '<p><span style="display:inline-block;width:50px;margin:0 auto">'
        'a</span>b</p>',
      );
      final outer = r.items<TextLinesItem>().firstWhere(
        (i) => r.page.paragraphs[i.paragraph].placeholderBoxes.isNotEmpty,
      );
      final paragraph = r.page.paragraphs[outer.paragraph];
      expect(paragraph.placeholderBoxes.single.width, 50);
      expect(paragraph.lineCount, 1);
      expect(paragraph.lineAt(0).width, 58);
    });

    test('1.000 listas aninhadas: um marcador por nível; o layout é '
        'quadrático na profundidade (pendência), o teto só pega pior', () {
      // NÃO é tempo linear: o laço do `FlowLayouter.step` custa O(d²) na
      // profundidade d (2,9 / 9,7 / 29,4 / 124 G instruções para d = 750 /
      // 1.500 / 3.000 / 6.000), ver "Layout de listas aninhadas quadrático na
      // profundidade" em docs/PENDENCIAS.md. Com d = 3.000 o teto antigo de
      // 10 s ficava a 1,2–2,5× do custo numa máquina livre. Com d = 1.000
      // (~0,4 s livre) o teto de 10 s só reprova uma regressão grosseira
      // (cúbica, ou um fator de ~20× sobre o quadrático); a regressão
      // original dos marcadores (descer a pilha inteira a cada parágrafo,
      // O(d²)) fica escondida pelo quadrático do laço até ele ser resolvido,
      // e aí este teste volta a ser uma razão linear (`expectScalesLinearly`).
      const depth = 1000;
      late _Run r;
      final micros = bestMicros(
        () => r = _layout(
          '${'<ul><li>t' * depth}${'</li></ul>' * depth}',
          css: '$_css ul{margin:0;padding-left:0}',
        ),
        runs: 2,
      );
      expect(r.items<ListMarkerItem>(), hasLength(depth));
      expect(micros, lessThan(10 * 1000 * 1000));
    });
  });

  test('ruby: base e anotação centralizadas no placeholder', () {
    final r = _layout('<p><ruby>漢字<rt>かんじかんじ</rt></ruby></p>');
    final items = r.items<TextLinesItem>();
    expect(items, hasLength(3));
    final outer = items.first;
    final box = r.page.paragraphs[outer.paragraph].placeholderBoxes.single;
    final annotation = items[1];
    final base = items[2];
    final annotationWidth =
        r.page.paragraphs[annotation.paragraph].maxIntrinsicWidth;
    final baseWidth = r.page.paragraphs[base.paragraph].maxIntrinsicWidth;
    expect(
      annotation.dx,
      closeTo(outer.dx + box.left + (box.width - annotationWidth) / 2, 1e-6),
    );
    expect(
      base.dx,
      closeTo(outer.dx + box.left + (box.width - baseWidth) / 2, 1e-6),
    );
    expect(annotation.dy, lessThan(base.dy));
  });

  test('custo: a paginação de ruby e inline-block em linha justificada '
      'esticada não usa as consultas de geometria (boxesFor, offsetAt)', () {
    // As consultas de geometria são da seleção e do toque. Se a paginação
    // as usa, o programa que só pagina passa a precisar da grade de avanços
    // do medidor falso (que o AOT descartava): cada parágrafo a retém e o
    // GC copia mais (+3,2% de instruções em `layout/table-large`, sem
    // justificado nenhum).
    final m = _QueryCounting();
    final r = _layout(
      '<p style="text-align:justify">aaaa <ruby>漢字<rt>かんじ</rt></ruby> '
      '<span style="display:inline-block;width:30px">b</span> '
      '${wordsForLines(3)}</p>',
      measurer: m,
    );
    final outer = r.items<TextLinesItem>().first;
    final p = r.page.paragraphs[outer.paragraph];
    expect(p.lineCount, greaterThan(1), reason: 'a 1ª linha é esticada');
    expect(p.spec.placeholders.map((s) => s.kind), [
      PlaceholderKind.ruby,
      PlaceholderKind.inlineBlock,
    ]);
    expect(p.lineNumberAt(p.spec.text.indexOf('\u{FFFC}')), 0);
    // O lugar pintado vem das caixas de placeholder da pintura.
    expect(m.painted, greaterThan(0));
    expect(m.boxesFor, 0);
    expect(m.offsetAt, 0);
  });

  test('tabela: células lado a lado e o fluxo continua abaixo', () {
    final r = _layout(
      '<table><tr><td>a</td><td>b</td></tr></table><p>c</p>',
      css: '$_css table{border-spacing:0} td{padding:0}',
    );
    final items = r.items<TextLinesItem>();
    expect(items, hasLength(3));
    expect(items[0].dx, 0);
    expect(items[1].dx, 8);
    expect(_lineTop(r.page, 2), closeTo(19.2, 1e-6));
  });

  test('fragmentador finito: páginas de 30 linhas, sem perder nem repetir', () {
    final r = _layout('<p>${wordsForLines(100)}</p>', height: 576);
    expect(r.pages, hasLength(4));
    final counts = [
      for (final p in r.pages)
        p.items.whereType<TextLinesItem>().fold(0, (s, i) => s + i.lineCount),
    ];
    expect(counts, [30, 30, 30, 10]);
    // A página 2 começa no topo com a linha 31 do parágrafo (o fluxo é
    // contínuo: o corte desloca a origem em −576).
    expect(_lineTop(r.pages[1], 0), closeTo(0, 1e-6));
    expect(r.pages[1].positions.first.start, 30 * 50);
    expect(r.pages[1].clip, const LayoutRect(0, 0, 400, 576));
    // União das linhas = o parágrafo inteiro, sem repetir.
    final spans = [for (final p in r.pages) ...p.positions];
    expect(spans, hasLength(100));
    for (var i = 1; i < spans.length; i++) {
      expect(spans[i].start, spans[i - 1].end);
    }
    expect(spans.last.end, 100 * 50 - 1);
    expect(r.pages[1].start.offset, 30 * 50);
  });

  test('orçamento: pausa e retoma com o mesmo resultado', () {
    final body = [for (var i = 0; i < 20; i++) '<p>${wordsForLines(3)}</p>'];
    final whole = _layout(body.join());
    final clock = FakeClock();
    var paused = 0;
    final sliced = _layout(
      body.join(),
      measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
      clock: clock,
      budget: 300,
      onStep: (s) {
        if (s is FlowPaused) paused++;
      },
    );
    expect(paused, greaterThan(5));
    expect(sliced.page.items.length, whole.page.items.length);
    expect(sliced.page.positions.length, whole.page.positions.length);
  });

  test('parágrafo grande: pausa entre pedaços e retoma sem perder linhas', () {
    final clock = FakeClock();
    var paused = 0;
    final r = _layout(
      '<p>${wordsForLines(40)}</p>',
      measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
      clock: clock,
      budget: 200,
      chunkChars: 200,
      onStep: (s) {
        if (s is FlowPaused) paused++;
      },
    );
    expect(paused, greaterThan(5));
    final spans = r.page.positions;
    expect(spans, hasLength(40));
    for (var i = 1; i < spans.length; i++) {
      expect(spans[i].start, spans[i - 1].end);
      expect(spans[i].rect.top, closeTo(i * 19.2, 1e-6));
    }
  });

  test('bloco partido entre páginas: um fundo por página, sem a borda do '
      'corte', () {
    final r = _layout(
      '<div style="background-color:red;border:2px solid">'
      '${wordsForLines(40)}</div>',
      height: 576,
    );
    expect(r.pages, hasLength(2));
    final first = r.items<BoxDecorationItem>(0).single;
    final second = r.items<BoxDecorationItem>(1).single;
    expect(first.sides[0].width, 2);
    expect(first.sides[2].width, 0);
    expect(first.rect.top, 0);
    expect(second.sides[0].width, 0);
    expect(second.sides[2].width, 2);
    expect(second.rect.top, 0);
    expect(
      ChapterColors.of(
        r.chapter.styled,
        tree: r.chapter.document.tree,
      ).pageBackground,
      isNull,
    );
  });

  test('vertical-align: super pintado dentro do placeholder', () {
    final r = _layout('<p>a<sup>2</sup></p>');
    final items = r.items<TextLinesItem>();
    expect(items, hasLength(2));
    final box = r.page.paragraphs[items[0].paragraph].placeholderBoxes.single;
    expect(items[1].dx, closeTo(items[0].dx + box.left, 1e-6));
    expect(items[1].dy, closeTo(items[0].dy + box.top, 1e-6));
  });

  test('tabela em linha, legenda e bordas colapsadas', () {
    final r = _layout(
      '<p>x <span style="display:inline-table;border-collapse:collapse">'
      '<span style="display:table-row">'
      '<span style="display:table-cell;border:1px solid">a</span>'
      '<span style="display:table-cell;border:3px solid">b</span>'
      '</span></span></p>'
      '<table style="margin:0 auto"><caption>cap</caption>'
      '<tr><td>c</td></tr></table>',
      css: '$_css table{border-spacing:0} td{padding:0}',
    );
    final texts = r.items<TextLinesItem>();
    expect(texts.length, 5);
    final borders = r.items<BoxDecorationItem>();
    expect(borders.any((b) => b.sides[3].width == 3), isTrue);
    // A tabela de bloco (largura 8: a legenda não alarga a tabela)
    // centralizada, com a legenda em cima (pintada depois das células).
    final cell = texts[3];
    final caption = texts[4];
    expect(caption.dx, closeTo((400 - 8) / 2, 1e-6));
    expect(cell.dx, closeTo((400 - 8) / 2, 1e-6));
    expect(cell.dy, greaterThan(caption.dy));
  });

  test('página do body: fundo propagado e documento SVG', () {
    final r = _layout('<p>a</p>', css: '$_css body{background-color:#00ff00}');
    expect(
      ChapterColors.of(
        r.chapter.styled,
        tree: r.chapter.document.tree,
      ).pageBackground,
      0xFF00FF00,
    );
    expect(r.items<BoxDecorationItem>(), isEmpty);
  });

  group('Revisão 3: área degenerada', () {
    for (final width in [0.0, -5.0, double.nan, 1.0]) {
      test('contentWidth $width termina sem exceção', () {
        final r = _layout(
          '<p>abcd</p><p>${wordsForLines(2)}</p>',
          width: width,
        );
        expect(r.pages, hasLength(1));
      });
    }

    test('com 1 px, cada linha tem 1 caractere', () {
      final r = _layout('<p>abcd</p>', width: 1);
      final spans = r.page.positions;
      expect(spans, hasLength(4));
      for (final s in spans) {
        expect(s.end - s.start, 1);
      }
    });

    test('altura NaN ou 0 termina', () {
      for (final h in [double.nan, 0.0, -1.0]) {
        final r = _layout('<p>${wordsForLines(3)}</p>', height: h);
        expect(r.pages, isNotEmpty);
      }
    });
  });

  test('documento vazio → nenhuma página', () {
    final r = _layout('');
    expect(r.pages, isEmpty);
  });

  test('aninhamento profundo sem recursão', () {
    const depth = 3000;
    final r = _layout(
      '${'<div>' * depth}x${'</div>' * depth}'
      '${'<span style="display:inline-block">' * 300}y'
      '${'</span>' * 300}',
    );
    expect(r.items<TextLinesItem>().length, greaterThanOrEqualTo(2));
  });

  test('pathOf: caminho por índices de filhos', () {
    final c = chapter('<p>a</p><p>b<em>c</em></p>');
    final tree = c.document.tree;
    var em = -1;
    for (var n = 0; n < tree.nodeCount; n++) {
      if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == 'em') {
        em = n;
      }
    }
    final path = pathOf(tree, em);
    var n = tree.documentNode;
    for (final index in path) {
      n = tree.firstChildOf(n);
      for (var k = 0; k < index; k++) {
        n = tree.nextSiblingOf(n);
      }
    }
    expect(n, em);
    expect(pathOf(tree, tree.documentNode), isEmpty);
    expect(
      const DocumentPosition(
        1,
        5,
        2,
      ).compareTo(const DocumentPosition(1, 6, 0)),
      lessThan(0),
    );
  });
}

/// [FakeTextMeasurer] que conta as consultas de geometria dos parágrafos
/// e as de [MeasuredParagraph.paintedPlaceholderBoxes].
final class _QueryCounting implements TextMeasurer {
  final FakeTextMeasurer _inner = FakeTextMeasurer();
  int boxesFor = 0;
  int offsetAt = 0;
  int painted = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) =>
      _Counted(this, _inner.layout(spec, width));

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      _Counted(this, _inner.relayout((previous as _Counted).inner, width));
}

final class _Counted implements MeasuredParagraph {
  _Counted(this.owner, this.inner);

  final _QueryCounting owner;
  final MeasuredParagraph inner;

  @override
  ParagraphSpec get spec => inner.spec;
  @override
  int offsetAt(double x, double y) {
    owner.offsetAt++;
    return inner.offsetAt(x, y);
  }

  @override
  List<LayoutRect> boxesFor(int start, int end) {
    owner.boxesFor++;
    return inner.boxesFor(start, end);
  }

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      inner.wordBoundaryAt(offset);
  @override
  double get width => inner.width;
  @override
  double get height => inner.height;
  @override
  int get lineCount => inner.lineCount;
  @override
  LineInfo lineAt(int index) => inner.lineAt(index);
  @override
  int lineNumberAt(int offset) => inner.lineNumberAt(offset);
  @override
  List<LayoutRect> get placeholderBoxes => inner.placeholderBoxes;
  @override
  List<LayoutRect> get paintedPlaceholderBoxes {
    owner.painted++;
    return inner.paintedPlaceholderBoxes;
  }

  @override
  double get minIntrinsicWidth => inner.minIntrinsicWidth;
  @override
  double get maxIntrinsicWidth => inner.maxIntrinsicWidth;
  @override
  void dispose() => inner.dispose();
}
