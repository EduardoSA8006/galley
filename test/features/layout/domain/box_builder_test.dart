import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart';

/// Todas as caixas de [root], em pré-ordem (iterativo), inclusive as que
/// estão dentro de segmentos atômicos e de floats.
List<LayoutBox> allBoxes(LayoutBox root) {
  final out = <LayoutBox>[];
  final stack = <LayoutBox>[root];
  while (stack.isNotEmpty) {
    final box = stack.removeLast();
    out.add(box);
    final kids = <LayoutBox>[];
    switch (box) {
      case BlockBox(:final children):
        kids.addAll(children);
      case InlineContentBox(:final segments):
        for (final s in segments) {
          if (s is AtomicSegment) kids.add(s.box);
        }
      case TableBox(:final rows, :final caption):
        if (caption != null) kids.add(caption);
        kids.addAll(rows);
      case TableRowBox(:final cells):
        kids.addAll(cells);
      case FloatBox(:final content):
        kids.add(content);
      case ImageBox():
        break;
    }
    stack.addAll(kids.reversed);
  }
  return out;
}

List<T> boxesOf<T extends LayoutBox>(LayoutBox root) =>
    allBoxes(root).whereType<T>().toList();

/// Texto de um segmento (ou `null` para os que não são texto).
String? textOf(TestChapter c, InlineSegment s) => switch (s) {
  TextSegment(:final node, :final start, :final end) =>
    c.document.tree.textOf(node).substring(start, end),
  GeneratedTextSegment(:final text) => text,
  _ => null,
};

/// Texto visível de todos os parágrafos.
String visibleText(TestChapter c, BoxTree t) => [
  for (final b in boxesOf<InlineContentBox>(t.root))
    for (final s in b.segments) ?textOf(c, s),
].join();

String nameOf(TestChapter c, int node) => c.document.tree.localNameOf(node);

void main() {
  group('estrutura', () {
    test('<p>a<em>b</em></p>', () {
      final c = chapter('<p>a<em>b</em></p>');
      final root = c.boxes().root as BlockBox;
      expect(nameOf(c, root.node), 'body');
      expect(root.children, hasLength(1));
      final p = root.children.single as BlockBox;
      expect(nameOf(c, p.node), 'p');
      expect(p.kind, BlockKind.block);
      final inline = p.children.single as InlineContentBox;
      expect(inline.node, p.node);
      expect(inline.style, -1);
      expect(inline.startsBlock, isTrue);
      final s = inline.segments;
      expect(s, hasLength(4));
      expect(textOf(c, s[0]), 'a');
      expect(s[1], isA<InlineStart>());
      expect(nameOf(c, (s[1] as InlineStart).element), 'em');
      expect(textOf(c, s[2]), 'b');
      expect(s[3], isA<InlineEnd>());
      expect((s[3] as InlineEnd).element, (s[1] as InlineStart).element);
      final em = (s[1] as InlineStart).element;
      expect((s[1] as InlineStart).style, c.styled.elementStyles[em]);
      expect((s[0] as TextSegment).style, c.styled.elementStyles[p.node]);
    });

    test('<div>x<p>y</p>z</div>: conteúdo misto embrulhado', () {
      final c = chapter('<div>x<p>y</p>z</div>');
      final div = (c.boxes().root as BlockBox).children.single as BlockBox;
      expect(div.children, hasLength(3));
      expect(div.children[0], isA<InlineContentBox>());
      expect(div.children[1], isA<BlockBox>());
      expect(nameOf(c, div.children[1].node), 'p');
      expect(div.children[2], isA<InlineContentBox>());
      expect((div.children[0] as InlineContentBox).startsBlock, isTrue);
      expect((div.children[2] as InlineContentBox).startsBlock, isFalse);
      expect(textOf(c, (div.children[2] as InlineContentBox).segments[0]), 'z');
    });

    test('espaço entre blocos não vira parágrafo', () {
      final c = chapter('\n  <p>a</p>\n  <p>b</p>\n');
      final root = c.boxes().root as BlockBox;
      expect(root.children, hasLength(2));
      expect(root.children.every((b) => b is BlockBox), isTrue);
    });

    test('bloco dentro de inline: o inline é fechado e reaberto', () {
      final c = chapter('<div><span>a<p>b</p>c</span></div>');
      final div = (c.boxes().root as BlockBox).children.single as BlockBox;
      expect(div.children, hasLength(3));
      final first = (div.children[0] as InlineContentBox).segments;
      final last = (div.children[2] as InlineContentBox).segments;
      expect(first.first, isA<InlineStart>());
      expect(first.last, isA<InlineEnd>());
      expect(last.first, isA<InlineStart>());
      expect(textOf(c, last[1]), 'c');
      expect(last.last, isA<InlineEnd>());
    });

    test('display:none some com os descendentes', () {
      final c = chapter('<p style="display:none">x</p><p>y</p>');
      final t = c.boxes();
      expect(boxesOf<BlockBox>(t.root), hasLength(2)); // body + p
      expect((t.root as BlockBox).children, hasLength(1));
      expect(visibleText(c, t), 'y');
    });

    test('<title> no body do modo tolerante não aparece', () {
      final c = chapter('<p>a<title>t</title></p>', mediaType: 'text/html');
      final title = c.document.tree.elementsNamed(1, 'title').single;
      expect(nameOf(c, c.document.tree.parentOf(title)), 'p');
      final t = c.boxes();
      expect(visibleText(c, t), 'a');
    });

    test('body oculto → raiz anônima vazia', () {
      final c = chapter('<p>x</p>', css: 'body{display:none}');
      final root = c.boxes().root as BlockBox;
      expect(root.kind, BlockKind.anonymous);
      expect(root.children, isEmpty);
    });

    test('display:contents some só a caixa do elemento', () {
      final c = chapter('<div style="display:contents"><p>a</p></div>');
      final root = c.boxes().root as BlockBox;
      expect(nameOf(c, root.children.single.node), 'p');
    });

    test('tabela aninhada 200 níveis e inline-table', () {
      final c = chapter(
        '${'<table><tr><td>' * 200}x${'</td></tr></table>' * 200}'
        '<p>a<span style="display:inline-table"><span '
        'style="display:table-cell">b</span></span></p>',
      );
      final t = c.boxes();
      expect(boxesOf<TableBox>(t.root), hasLength(201));
      expect(visibleText(c, t), 'xab');
    });

    test('::before e ::after do body', () {
      final c = chapter(
        '<p>x</p>',
        css:
            'body{margin:0} p{margin:0} '
            'body::before{content:"A"} body::after{content:"Z"}',
      );
      final root = c.boxes().root as BlockBox;
      expect(root.children, hasLength(3));
      final before = (root.children[0] as InlineContentBox).segments.single;
      final after = (root.children[2] as InlineContentBox).segments.single;
      expect((before as GeneratedTextSegment).text, 'A');
      expect((after as GeneratedTextSegment).text, 'Z');
    });

    test('10.000 níveis de <span><p>: segmentos e tempo lineares', () {
      const depth = 10000;
      final sink = CollectingDiagnosticSink();
      final c = chapter('${'<span><p>a</p>' * depth}${'</span>' * depth}');
      final watch = Stopwatch()..start();
      final t = c.boxes(sink: sink);
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(2000));
      final segments = boxesOf<InlineContentBox>(t.root)
          .fold<int>(0, (n, b) => n + b.segments.length);
      // Cada parágrafo tem 1 trecho; os InlineStart/InlineEnd reabertos
      // ficam limitados pelo teto (64 por caixa), não pela profundidade.
      expect(segments, lessThanOrEqualTo(depth * 3));
      expect(visibleText(c, t), 'a' * depth);
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutUnsupported,
        ),
        hasLength(1),
      );
    });

    test('<br> vira LineBreakSegment', () {
      final c = chapter('<p>a<br/>b</p>');
      final inline = boxesOf<InlineContentBox>(c.boxes().root).single;
      expect(inline.segments[1], isA<LineBreakSegment>());
    });

    test('inline-block vira AtomicSegment', () {
      final c = chapter('<p>a<span style="display:inline-block">b</span></p>');
      final p = (c.boxes().root as BlockBox).children.single as BlockBox;
      final inline = p.children.single as InlineContentBox;
      final atomic = inline.segments[1] as AtomicSegment;
      final box = atomic.box as BlockBox;
      expect(box.kind, BlockKind.inlineBlock);
      expect(box.children.single, isA<InlineContentBox>());
    });

    test('float sai para o nível de bloco antes do parágrafo', () {
      final c = chapter(
        '<p>a<img src="../img/x.png" style="float:right"/>b</p>',
      );
      final p = (c.boxes().root as BlockBox).children.single as BlockBox;
      expect(p.children, hasLength(2));
      final f = p.children[0] as FloatBox;
      expect(f.right, isTrue);
      expect((f.content as ImageBox).inline, isFalse);
      expect((f.content as ImageBox).path, 'OEBPS/img/x.png');
      expect(p.children[1], isA<InlineContentBox>());
    });
  });

  group('listas', () {
    List<String?> markers(TestChapter c) => [
      for (final b in boxesOf<BlockBox>(c.boxes().root))
        if (b.kind == BlockKind.listItem) b.markerText,
    ];

    test('<ol start="3">', () {
      expect(markers(chapter('<ol start="3"><li>a</li><li>b</li></ol>')), [
        '3.',
        '4.',
      ]);
    });

    test('<ol reversed>: decrescente, com start e value', () {
      expect(
        markers(chapter('<ol reversed><li>a</li><li>b</li><li>c</li></ol>')),
        ['3.', '2.', '1.'],
      );
      expect(
        markers(chapter('<ol reversed start="10"><li>a</li><li>b</li></ol>')),
        ['10.', '9.'],
      );
      expect(
        markers(
          chapter('<ol reversed><li>a</li><li value="7">b</li><li>c</li></ol>'),
        ),
        ['3.', '7.', '6.'],
      );
    });

    test('<ul> com disco, círculo e quadrado aninhados', () {
      final c = chapter(
        '<ul><li>a<ul><li>b<ul><li>c</li></ul></li></ul></li></ul>',
      );
      expect(markers(c), ['•', '◦', '▪']);
    });

    test('lower-roman no 4º item e value', () {
      final c = chapter(
        '<ol><li>a</li><li>b</li><li>c</li>'
        '<li style="list-style-type:lower-roman">d</li>'
        '<li value="10">e</li><li>f</li></ol>',
      );
      expect(markers(c), ['1.', '2.', '3.', 'iv.', '10.', '11.']);
    });

    test('alfa, romano maiúsculo, string e none', () {
      final c = chapter(
        '<ol style="list-style-type:upper-alpha"><li>a</li><li>b</li></ol>'
        '<ol style="list-style-type:upper-roman" start="1999"><li>a</li></ol>'
        '<ol style="list-style-type:lower-latin" start="27"><li>a</li></ol>'
        '<ul style="list-style-type:\'- \'"><li>a</li></ul>'
        '<ul style="list-style-type:none"><li>a</li></ul>'
        '<ol style="list-style-type:hebrew"><li>a</li></ol>',
      );
      expect(markers(c), ['A.', 'B.', 'MCMXCIX.', 'aa.', '- ', null, '1.']);
    });
  });

  group('pseudo-elementos', () {
    test('::before e ::after', () {
      final c = chapter(
        '<p>x</p>',
        css: 'p{margin:0} p::before{content:"«"} p::after{content:"»"}',
      );
      final s = boxesOf<InlineContentBox>(c.boxes().root).single.segments;
      expect(s.first, isA<GeneratedTextSegment>());
      expect((s.first as GeneratedTextSegment).text, '«');
      expect(textOf(c, s[1]), 'x');
      expect((s.last as GeneratedTextSegment).text, '»');
    });

    test('::first-letter cobre a pontuação inicial e a letra', () {
      final c = chapter(
        '<p>“Era</p>',
        css: 'p{margin:0} p::first-letter{font-size:2em}',
      );
      final p = (c.boxes().root as BlockBox).children.single as BlockBox;
      final s = (p.children.single as InlineContentBox).segments;
      final first = s[0] as TextSegment;
      expect(textOf(c, first), '“E');
      expect(first.style, isNot(c.styled.elementStyles[p.node]));
      final fs = c.styled.styles[first.style][PropertyId.fontSize];
      expect((fs as CssLength).px, 32);
      expect(textOf(c, s[1]), 'ra');
      expect((s[1] as TextSegment).style, c.styled.elementStyles[p.node]);
    });

    test('::first-line marcado só na primeira caixa', () {
      final c = chapter(
        '<div>a<p>b</p>c</div>',
        css: 'p{margin:0} div::first-line{font-weight:bold}',
      );
      final div = (c.boxes().root as BlockBox).children.single as BlockBox;
      final first = div.children[0] as InlineContentBox;
      final last = div.children[2] as InlineContentBox;
      expect(first.firstLineStyle, isNotNull);
      expect(last.firstLineStyle, isNull);
    });
  });

  test('ruby: base e anotação; rp some', () {
    final c = chapter('<p><ruby>漢<rp>(</rp><rt>かん</rt><rp>)</rp></ruby></p>');
    final s = boxesOf<InlineContentBox>(c.boxes().root).single.segments;
    expect(s, hasLength(1));
    final ruby = s.single as RubySegment;
    expect(ruby.base.map((b) => textOf(c, b)).join(), '漢');
    expect(ruby.annotation, 'かん');
    expect(nameOf(c, ruby.element), 'ruby');
    final rt = c.document.tree.elementsNamed(1, 'rt').single;
    expect(ruby.annotationStyle, c.styled.elementStyles[rt]);
  });

  test('ruby com vários rt concatena as anotações', () {
    final c = chapter('<p><ruby>漢<rt>かん</rt>字<rt>じ</rt></ruby></p>');
    final ruby =
        boxesOf<InlineContentBox>(c.boxes().root).single.segments.single
            as RubySegment;
    expect(ruby.base.map((b) => textOf(c, b)).join(), '漢字');
    expect(ruby.annotation, 'かんじ');
  });

  group('imagens', () {
    const svgNs =
        'xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink"';

    test('capa SVG com um só <image>', () {
      final c = chapter(
        '<div><svg $svgNs viewBox="0 0 600 800"><title>Capa</title>'
        '<image width="600" height="800" xlink:href="../img/capa.jpg"/>'
        '</svg></div>',
        path: 'OEBPS/text/capa.xhtml',
      );
      final t = c.boxes();
      final img = boxesOf<ImageBox>(t.root).single;
      expect(img.path, 'OEBPS/img/capa.jpg');
      expect(img.svgCover, isTrue);
      expect(nameOf(c, img.node), 'svg');
      expect(t.imagePaths, ['OEBPS/img/capa.jpg']);
    });

    test('SVG com mais coisas visíveis: ImageBox do próprio documento', () {
      final c = chapter(
        '<svg $svgNs><rect width="10" height="10"/>'
        '<image width="600" height="800" xlink:href="../img/capa.jpg"/></svg>',
        path: 'OEBPS/text/capa.xhtml',
      );
      final img = boxesOf<ImageBox>(c.boxes().root).single;
      expect(img.svgCover, isFalse);
      expect(img.path, 'OEBPS/text/capa.xhtml');
    });

    test('documento SVG: raiz anônima com a imagem', () {
      final c = chapterSource(
        '<svg $svgNs width="600" height="800">'
        '<image width="600" height="800" href="img/capa.jpg"/></svg>',
        path: 'OEBPS/capa.svg',
        mediaType: 'image/svg+xml',
      );
      final root = c.boxes().root as BlockBox;
      expect(root.kind, BlockKind.anonymous);
      final img = root.children.single as ImageBox;
      expect(img.path, 'OEBPS/img/capa.jpg');
      expect(img.svgCover, isTrue);
      expect(img.inline, isFalse);
    });

    test('capa SVG guarda tamanho e preserveAspectRatio do <svg> externo', () {
      final c = chapter(
        '<div><svg $svgNs viewBox="0 0 600 800" '
        'preserveAspectRatio="none">'
        '<image width="1200" height="1600" xlink:href="../img/capa.jpg"/>'
        '</svg></div>',
        path: 'OEBPS/text/capa.xhtml',
      );
      final img = boxesOf<ImageBox>(c.boxes().root).single;
      expect(
        img.intrinsicSize,
        const ImageSize(600, 800, preserveAspectRatio: 'none'),
      );
    });

    test('<svg> embutido que não é capa guarda o tamanho do elemento', () {
      final c = chapter(
        '<svg $svgNs width="100" height="50"><rect width="10" height="10"/>'
        '<circle r="4"/></svg>',
        path: 'OEBPS/text/x.xhtml',
      );
      final img = boxesOf<ImageBox>(c.boxes().root).single;
      expect(img.svgCover, isFalse);
      expect(img.intrinsicSize, const ImageSize(100, 50));
    });

    test('documento SVG no spine: tamanho do <svg> na capa', () {
      final c = chapterSource(
        '<svg $svgNs width="300" height="400">'
        '<image width="1200" height="1600" href="img/capa.jpg"/></svg>',
        path: 'OEBPS/capa.svg',
        mediaType: 'image/svg+xml',
      );
      final root = c.boxes().root as BlockBox;
      final img = root.children.single as ImageBox;
      expect(img.intrinsicSize, const ImageSize(300, 400));
    });

    test('<img> não tem tamanho intrínseco de SVG', () {
      final c = chapter('<p><img src="../img/a.png"/></p>');
      expect(boxesOf<ImageBox>(c.boxes().root).single.intrinsicSize, isNull);
    });

    test('<img> em linha e em bloco, com alt', () {
      final c = chapter(
        '<p>a<img src="../img/a.png" alt="Mapa"/></p>'
        '<img style="display:block" src="../img/b.png"/>'
        '<p><img alt="Sem fonte"/></p>',
      );
      final t = c.boxes();
      final imgs = boxesOf<ImageBox>(t.root);
      expect(imgs, hasLength(2));
      expect(imgs[0].inline, isTrue);
      expect(imgs[0].alt, 'Mapa');
      expect(imgs[1].inline, isFalse);
      expect(t.imagePaths, ['OEBPS/img/a.png', 'OEBPS/img/b.png']);
      expect(visibleText(c, t), 'aSem fonte');
    });
  });

  group('não suportado', () {
    test('flex e absolute → bloco + 2 diagnósticos', () {
      final sink = CollectingDiagnosticSink();
      final c = chapter(
        '<div style="display:flex">a</div>'
        '<div style="position:absolute">b</div>',
      );
      final root = c.boxes(sink: sink).root as BlockBox;
      expect(root.children, hasLength(2));
      expect(root.children.every((b) => b is BlockBox), isTrue);
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutUnsupported,
        ),
        hasLength(2),
      );
    });

    test('100 div flex → 1 diagnóstico', () {
      final sink = CollectingDiagnosticSink();
      chapter('<div style="display:flex">a</div>' * 100).boxes(sink: sink);
      expect(sink.diagnostics, hasLength(1));
      expect(sink.diagnostics.single.code, DiagnosticCodes.layoutUnsupported);
    });

    test('inline-flex vira inline-block; escrita vertical diagnosticada', () {
      final sink = CollectingDiagnosticSink();
      final c = chapter(
        '<p>a<span style="display:inline-flex">b</span></p>'
        '<p style="writing-mode:vertical-rl">c</p>',
      );
      final t = c.boxes(sink: sink);
      final atomic = boxesOf<InlineContentBox>(t.root).first.segments[1];
      expect(
        ((atomic as AtomicSegment).box as BlockBox).kind,
        BlockKind.inlineBlock,
      );
      expect(sink.diagnostics, hasLength(2));
    });
  });

  group('tabelas', () {
    test('estrutura com caption, thead e tfoot', () {
      final c = chapter(
        '<table><caption>T</caption>'
        '<tfoot><tr><td>f</td></tr></tfoot>'
        '<tbody><tr><td>b1</td><td>b2</td></tr></tbody>'
        '<thead><tr><th>h</th></tr></thead></table>',
      );
      final table = boxesOf<TableBox>(c.boxes().root).single;
      expect(table.caption, isNotNull);
      expect(table.caption!.kind, BlockKind.tableCaption);
      expect(table.rows, hasLength(3));
      String cellText(TableCellBox cell) => [
        for (final b in boxesOf<InlineContentBox>(cell))
          for (final s in b.segments) ?textOf(c, s),
      ].join();
      expect(table.rows.map((r) => cellText(r.cells.first)), ['h', 'b1', 'f']);
      expect(table.columnCount, 2);
    });

    test('colspan/rowspan inválidos e limitados', () {
      final c = chapter(
        '<table><tr><td colspan="5000" rowspan="70000">c</td>'
        '<td colspan="0">a</td><td colspan="x">b</td></tr>'
        '<tr><td colspan="x" rowspan="0">d</td><td rowspan="7">e</td></tr>'
        '<tr><td>f</td></tr></table>',
      );
      final sink = CollectingDiagnosticSink();
      final table = boxesOf<TableBox>(c.boxes(sink: sink).root).single;
      final cells = boxesOf<TableCellBox>(table);
      // c fica com 998 colunas (deixa uma para a e uma para b — Ruling
      // T17b: o colspan enorme não empurra as outras células para fora do
      // teto) por 3 linhas (rowspan até o fim da seção); d, e e f cabem
      // nas colunas 998 e 999 das linhas de baixo.
      expect(cells.map((x) => x.colspan), [998, 1, 1, 1, 1, 1]);
      expect(cells.map((x) => x.rowspan), [3, 1, 1, 1, 2, 1]);
      expect(table.columnCount, 1000);
      expect(sink.diagnostics.single.code, DiagnosticCodes.layoutUnsupported);
    });

    test('spans sem teto: inválido → 1; rowspan até o fim da seção', () {
      final c = chapter(
        '<table><thead><tr><td colspan="0" rowspan="9">a</td>'
        '<td colspan="x">b</td><td colspan="3">c</td></tr></thead>'
        '<tbody><tr><td>d</td></tr></tbody></table>',
      );
      final cells = boxesOf<TableCellBox>(c.boxes().root);
      expect(cells.map((x) => x.colspan), [1, 1, 3, 1]);
      expect(cells.map((x) => x.rowspan), [1, 1, 1, 1]);
      expect(boxesOf<TableBox>(c.boxes().root).single.columnCount, 5);
    });

    test('grade grande em tempo linear (k = R = 5.000)', () {
      const k = 5000;
      final c = chapter(
        '<table><tr>${'<td colspan="1000" rowspan="65534">x</td>' * k}</tr>'
        '${'<tr><td>y</td></tr>' * k}</table>',
      );
      final watch = Stopwatch()..start();
      final table = boxesOf<TableBox>(c.boxes().root).single;
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expect(table.columnCount, 1000);
      // Uma coluna para cada célula até o teto (Ruling T17b); as que
      // começariam além dele saem.
      expect(table.rows.first.cells, hasLength(1000));
      expect(table.rows.first.cells.first.rowspan, k + 1);
    });

    test('rowspan ocupa colunas da linha seguinte', () {
      final c = chapter(
        '<table><tr><td rowspan="2">a</td><td>b</td></tr>'
        '<tr><td>c</td><td>d</td></tr></table>',
      );
      expect(boxesOf<TableBox>(c.boxes().root).single.columnCount, 3);
    });

    test('table-* fora de tabela → TableBox anônimo mínimo', () {
      final c = chapter(
        '<div><span style="display:table-cell">a</span>'
        '<span style="display:table-cell">b</span></div>'
        '<div style="display:table-row"><span>c</span></div>',
      );
      final tables = boxesOf<TableBox>(c.boxes().root);
      expect(tables, hasLength(2));
      expect(tables[0].style, -1);
      expect(tables[0].rows.single.cells, hasLength(2));
      expect(tables[0].columnCount, 2);
      expect(tables[1].rows.single.cells.single.kind, BlockKind.anonymous);
    });

    test('texto solto em tr vai para célula anônima', () {
      final c = chapter('<table><tr>x<td>y</td></tr></table>');
      final row = boxesOf<TableRowBox>(c.boxes().root).single;
      expect(row.cells, hasLength(2));
      expect(row.cells[0].kind, BlockKind.anonymous);
    });
  });

  test('10.000 div aninhados sem estouro, < 2 s', () {
    const depth = 10000;
    final c = chapter('${'<div>' * depth}<p>fundo</p>${'</div>' * depth}');
    final watch = Stopwatch()..start();
    final t = c.boxes();
    watch.stop();
    expect(watch.elapsedMilliseconds, lessThan(2000));
    expect(visibleText(c, t), 'fundo');
    expect(t.boxCount, depth + 3); // body + divs + p + InlineContentBox
    layoutStyleHash(c.styled);
  });

  group('layout_style', () {
    test('kLayoutProperties exclui só as de pintura', () {
      const paint = {
        PropertyId.color,
        PropertyId.backgroundColor,
        PropertyId.backgroundImage,
        PropertyId.backgroundRepeat,
        PropertyId.backgroundPosition,
        PropertyId.backgroundSize,
        PropertyId.opacity,
        PropertyId.visibility,
        PropertyId.borderTopColor,
        PropertyId.borderRightColor,
        PropertyId.borderBottomColor,
        PropertyId.borderLeftColor,
        PropertyId.textDecorationColor,
        PropertyId.textEmphasisColor,
      };
      expect(kLayoutProperties.toSet(), hasLength(kLayoutProperties.length));
      expect(kLayoutProperties.toSet(), {
        for (var p = 0; p < kPropertyCount; p++)
          if (!paint.contains(p)) p,
      });
    });

    test('resolveLength', () {
      double r(CssValue v, {double base = 200}) => resolveLength(
        v,
        percentBase: base,
        viewportWidth: 400,
        viewportHeight: 600,
      );
      expect(r(const CssLength(px: 10, percent: 50, vw: 10, vh: 10)), 210);
      expect(r(const CssKeyword(CssKeywords.auto)), isNaN);
      expect(r(const CssNumber(2)), isNaN);
      expect(r(const CssLength(percent: 10), base: double.infinity), isNaN);
      expect(r(const CssLength(px: 5), base: double.infinity), 5);
      expect(r(const CssLength(percent: 10), base: double.nan), isNaN);
    });

    test('layoutStyleHash: tema não muda; tamanho de fonte muda', () {
      const body = '<h1>T</h1><p>a <a href="#x">b</a></p>';
      final none = styledChapter(body);
      final dark = styledChapter(
        body,
        prefs: const ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF000000,
              text: 0xFFEEEEEE,
              link: 0xFF88AAFF,
            ),
          ),
        ),
      );
      final bigger = styledChapter(
        body,
        prefs: const ReaderPreferences(fontSize: Preference(1.2)),
      );
      expect(
        dark.styles.map((s) => s.stableHash).toSet(),
        isNot(none.styles.map((s) => s.stableHash).toSet()),
      );
      expect(layoutStyleHash(dark), layoutStyleHash(none));
      expect(layoutStyleHash(bigger), isNot(layoutStyleHash(none)));
      expect(layoutStyleHash(styledChapter(body)), layoutStyleHash(none));
    });

    test('layoutStyleHash: ter ou não fundo muda; a cor dele e o tema não', () {
      int hash(String css, [int? theme]) => layoutStyleHash(
        styledChapter(
          '<p>a</p>',
          css: css,
          prefs: theme == null
              ? ReaderPreferences.none
              : ReaderPreferences(
                  theme: Preference(
                    ReaderTheme(
                      background: theme,
                      text: 0xFF888888,
                      link: 0xFF88AAFF,
                    ),
                  ),
                ),
        ),
      );
      final none = hash('p{color:red}');
      final painted = hash('p{background:#eee}');
      expect(painted, isNot(none));
      expect(hash('p{background:#111}'), painted);
      expect(hash('p{background:transparent}'), none);
      for (final theme in [0xFF000000, 0xFFFFFFFF]) {
        expect(hash('p{color:red}', theme), none);
        expect(hash('p{background:#eee}', theme), painted);
      }
    });
  });

  group('fragmento', () {
    BoxTree fragment(TestChapter c, BoxFragment f) => buildBoxTree(
      c.document,
      c.styled,
      sink: const NullDiagnosticSink(),
      fragment: f,
    );

    test('BoxFragment(root: p, skip: [(t, 0, 3)]) sobre <p>1. Texto</p> → '
        'só Texto', () {
      final c = chapter('<p>1. Texto</p><p>Outro</p>');
      final tree = c.document.tree;
      final p = tree.elementsNamed(Namespaces.xhtml, 'p').first;
      final t = tree.firstChildOf(p);
      final boxes = fragment(
        c,
        BoxFragment(root: p, skip: [(node: t, start: 0, end: 3)]),
      );
      expect(visibleText(c, boxes), 'Texto');
      expect(boxes.root.node, p);
    });

    test('elemento de skip com end == -1 sai inteiro; faixa no meio corta o '
        'texto', () {
      final c = chapter('<p>Antes <a href="#x">Voltar</a> depois fim</p>');
      final tree = c.document.tree;
      final p = tree.elementsNamed(Namespaces.xhtml, 'p').single;
      final a = tree.elementsNamed(Namespaces.xhtml, 'a').single;
      final last = tree.nextSiblingOf(a);
      final boxes = fragment(
        c,
        BoxFragment(
          root: p,
          skip: [(node: a, start: 0, end: -1), (node: last, start: 7, end: 11)],
        ),
      );
      expect(visibleText(c, boxes), 'Antes  depois');
    });

    test('raiz com display: none (folha da editora) vira bloco; filho '
        'display: none continua fora', () {
      final c = chapter(
        '<aside id="n"><p>Nota <span class="x">oculta</span> aqui</p></aside>',
        css: 'aside{display:none} .x{display:none}',
      );
      final aside = c.document.tree.elementById('n')!;
      expect(visibleText(c, c.boxes()), isEmpty);
      final boxes = fragment(c, BoxFragment(root: aside));
      expect(visibleText(c, boxes), 'Nota  aqui');
      final root = boxes.root as BlockBox;
      expect(root.node, aside);
      expect(root.kind, BlockKind.block);
    });

    test('raiz li: sem marcador (list-style-type: none)', () {
      final c = chapter('<ol><li id="e1">Nota de fim.</li></ol>');
      final li = c.document.tree.elementById('e1')!;
      final boxes = fragment(c, BoxFragment(root: li));
      expect(visibleText(c, boxes), 'Nota de fim.');
      for (final b in allBoxes(boxes.root)) {
        if (b is BlockBox) expect(b.markerText, isNull);
      }
      expect(
        boxesOf<InlineContentBox>(boxes.root)
            .expand((b) => b.segments)
            .whereType<GeneratedTextSegment>(),
        isEmpty,
      );
    });
  });
}
