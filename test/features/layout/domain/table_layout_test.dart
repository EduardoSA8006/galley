import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/time_guard.dart';

/// Folha base dos testes: sem espaçamento nem padding.
const String _css =
    'body{margin:0} p{margin:0} table{border-spacing:0} td,th{padding:0}';

/// Primeira tabela da árvore de [c], em pré-ordem (iterativo).
TableBox _firstTable(TestChapter c) {
  final stack = <LayoutBox>[c.boxes().root];
  while (stack.isNotEmpty) {
    final box = stack.removeLast();
    if (box is TableBox) return box;
    if (box is BlockBox) stack.addAll(box.children.reversed);
  }
  throw StateError('sem tabela');
}

/// Texto direto da célula (os `InlineContentBox` filhos).
String _cellText(TestChapter c, BlockBox cell) {
  final out = StringBuffer();
  for (final child in cell.children) {
    if (child is! InlineContentBox) continue;
    for (final s in child.segments) {
      if (s is TextSegment) {
        out.write(c.document.tree.textOf(s.node).substring(s.start, s.end));
      }
    }
  }
  return out.toString().trim();
}

/// Medidas das células de [c] com o medidor falso: corpo de 16 px; texto
/// que começa com `z` em 20 px (linhas de 24 px).
final class _Fake {
  _Fake(this.c);

  final TestChapter c;
  final FakeTextMeasurer measurer = FakeTextMeasurer();

  TableStyles get styles =>
      TableStyles(c.styled, viewportWidth: 448, viewportHeight: 624);

  static ParagraphSpec _spec(String text) => text.startsWith('z')
      ? plainParagraph(
          text,
          style: const TextStyleSpec(fontFamilies: ['serif'], fontSize: 20),
        )
      : plainParagraph(text);

  ({double min, double max}) measure(TableCellBox cell) {
    final text = _cellText(c, cell);
    if (text.isEmpty) return (min: 0, max: 0);
    final p = measurer.layout(_spec(text), 1e9);
    return (min: p.minIntrinsicWidth, max: p.maxIntrinsicWidth);
  }

  double height(BlockBox cell, double width) {
    final text = _cellText(c, cell);
    if (text.isEmpty) return 0;
    return measurer.layout(_spec(text), width).height;
  }

  /// Linhas de texto `(top, bottom)` de cada célula de [g], relativas ao
  /// topo do conteúdo.
  TableCellLines linesOf(TableGeometry g) => (i) {
    final text = _cellText(c, g.cells[i]);
    if (text.isEmpty) return const [];
    final p = measurer.layout(_spec(text), g.contentRects[i].width);
    return [
      for (var k = 0; k < p.lineCount; k++)
        (p.lineAt(k).top, p.lineAt(k).top + p.lineAt(k).height),
    ];
  };

  TableGeometry layout(TableBox table, double available) => layoutTable(
    table,
    available,
    styles: styles,
    measure: measure,
    cellHeight: height,
    captionHeight: height,
  );
}

TableGeometry _layout(String body, {String css = _css, double width = 400}) {
  final c = chapter(body, css: css);
  return _Fake(c).layout(_firstTable(c), width);
}

/// O [TableLayouter] da primeira tabela de [body], medido e resolvido em
/// [width] px.
TableLayouter _layouter(String body, {String css = _css, double width = 200}) {
  final c = chapter(body, css: css);
  final fake = _Fake(c);
  final t = TableLayouter(_firstTable(c), fake.styles);
  if (t.needsIntrinsicWidths) {
    for (var i = 0; i < t.cellCount; i++) {
      final m = fake.measure(t.cellAt(i));
      t.setIntrinsicWidths(i, m.min, m.max);
    }
  }
  t.resolveWidths(width);
  return t;
}

/// Fragmenta em páginas de [page] px, cada uma começando no topo.
List<TableFragment> _fragments(
  TableFragmenter f, {
  double page = kTestContentHeight,
}) {
  final out = <TableFragment>[];
  final bound = _callBound(f, page);
  while (!f.done) {
    final frag = f.next(page, atTop: true);
    // No topo de um fragmentador vazio a tabela sempre avança.
    expect(frag.isEmpty, isFalse, reason: 'fragmento vazio no topo');
    out.add(frag);
    if (out.length > bound) fail('sem progresso: mais de $bound chamadas');
  }
  return out;
}

/// Teto de chamadas a `next` no topo de páginas de [page] px: cada chamada
/// põe ao menos uma unidade (item, linha da tabela, moldura, legenda) ou
/// consome uma página inteira de extensão. A extensão é a altura natural
/// mais o que os empurrões podem acrescentar (menos que a altura do item,
/// da linha ou da legenda empurrados).
int _callBound(TableFragmenter f, double page) {
  final g = f.geometry;
  var units = g.rowTops.length + 4; // + molduras, legenda e a final
  var extent = 2 * g.height + (g.captionRect?.height ?? 0);
  for (var i = 0; i < g.cells.length; i++) {
    final items = f.cellLines(i);
    units += items.length;
    for (final it in items) {
      extent += it.$2 - it.$1;
    }
  }
  return units + (extent / page).ceil() + 1;
}

/// Fragmentador de [g] com os itens do medidor falso.
TableFragmenter _fragmenter(
  _Fake fake,
  TableGeometry g, {
  double page = kTestContentHeight,
  DiagnosticSink sink = const NullDiagnosticSink(),
  TableCellLines? lines,
}) => TableFragmenter(
  g,
  cellLines: lines ?? fake.linesOf(g),
  fragmentainerHeight: page,
  sink: sink,
);

/// Invariantes da fragmentação: nenhum item cruza o fim do fragmento
/// (salvo um item mais alto que [page], sozinho no topo); nenhum
/// fragmento de altura 0 com conteúdo; caixas dentro do fragmento; e as
/// partes de cada célula cobrem todos os itens dela, em ordem, sem
/// repetir.
void _checkParts(
  TableGeometry g,
  TableCellLines lines,
  List<TableFragment> frags, {
  double page = kTestContentHeight,
}) {
  final nextLine = <int, int>{};
  for (final frag in frags) {
    expect(frag.height, greaterThan(0), reason: 'fragmento vazio');
    expect(frag.height, lessThanOrEqualTo(page + 0.01));
    for (final part in frag.parts) {
      final l = lines(part.cell);
      expect(part.firstLine, nextLine[part.cell] ?? 0, reason: '$part');
      nextLine[part.cell] = part.firstLine + part.lineCount;
      expect(part.boxTop, greaterThanOrEqualTo(-1e-6), reason: '$part');
      expect(part.boxBottom, lessThanOrEqualTo(frag.height + 0.01));
      for (var k = part.firstLine; k < part.firstLine + part.lineCount; k++) {
        final top = part.dy + l[k].$1;
        final bottom = part.dy + l[k].$2;
        expect(top, greaterThanOrEqualTo(-0.01), reason: '$part item $k');
        final tall = l[k].$2 - l[k].$1 > page;
        if (!tall) {
          expect(
            bottom,
            lessThanOrEqualTo(frag.height + 0.01),
            reason: '$part item $k cruza o fim (altura ${frag.height})',
          );
        } else if (k != part.firstLine) {
          // Fix round 1 da Task 11 (I2): o item alto pode ficar abaixo do
          // recuo da célula se é o primeiro dela no fragmento (senão sairia
          // um fragmento só com as bordas da célula).
          expect(top, closeTo(0, 0.01), reason: 'item alto fora do topo');
        } else {
          // Isento (primeiro da célula, abaixo do recuo): ainda começa
          // dentro do fragmento.
          expect(top, lessThan(frag.height), reason: '$part item $k');
        }
      }
    }
  }
  for (var i = 0; i < g.cells.length; i++) {
    expect(nextLine[i] ?? 0, lines(i).length, reason: 'célula $i');
  }
}

void main() {
  group('larguras', () {
    test('auto: sobra proporcional a max − min', () {
      final g = _layout(
        '<table><tr><td>aa</td><td>${'aaaa ' * 100}</td></tr></table>',
      );
      expect(g.columnWidths, [16, 384]);
      expect(g.width, 400);
      expect(g.cellRects[1].left, 16);
    });

    test('auto: tabela estreita fica na soma dos max', () {
      final g = _layout('<table><tr><td>aa</td><td>aaaa</td></tr></table>');
      expect(g.columnWidths, [16, 32]);
      expect(g.width, 48);
    });

    test('auto: soma dos min maior que o disponível encolhe na proporção '
        'das mínimas (Task 21b, I2: nada sai da página)', () {
      final g = _layout(
        '<table><tr><td>${'a' * 30}</td><td>${'b' * 30}</td></tr></table>',
      );
      expect(g.columnWidths, [200, 200]);
      expect(g.width, 400);
    });

    test('auto: encolhida, nenhuma coluna abaixo de 1em (Task 21b); sem '
        'caber nem assim, a tabela transborda', () {
      final g = _layout(
        '<table><tr>${List.generate(40, (i) => '<td>c$i</td>').join()}'
        '</tr></table>',
      );
      for (final w in g.columnWidths) {
        expect(w, greaterThanOrEqualTo(16 - 1e-6));
      }
      expect(g.width, greaterThan(400));
    });

    test('auto: width da tabela maior que a soma dos max', () {
      final g = _layout(
        '<table style="width:400px"><tr><td>aa</td><td>aaaaaa</td></tr>'
        '</table>',
      );
      expect(g.columnWidths, [100, 300]);
    });

    test('auto: colspan distribui o excesso igualmente', () {
      final g = _layout(
        '<table><tr><td colspan="2">${'a' * 20}</td></tr>'
        '<tr><td>aa</td><td>aa</td></tr></table>',
      );
      expect(g.columnWidths, [80, 80]);
      expect(g.cellRects[0].width, 160);
    });

    test('fixed: larguras da primeira linha, resto dividido', () {
      final g = _layout(
        '<table style="table-layout:fixed;width:400px"><tr>'
        '<td style="width:100px">a</td><td>${'a' * 100}</td></tr></table>',
      );
      expect(g.columnWidths, [100, 300]);
    });

    test('fixed: colunas sem largura repartem por igual', () {
      final g = _layout(
        '<table style="table-layout:fixed;width:400px"><tr>'
        '<td style="width:40%">a</td><td>b</td><td>c</td></tr></table>',
      );
      expect(g.columnWidths, [160, 120, 120]);
    });

    test('fixed sem width cai no auto', () {
      final g = _layout(
        '<table style="table-layout:fixed"><tr><td>aa</td></tr></table>',
      );
      expect(g.columnWidths, [16]);
    });

    test('auto: width da célula vira mínimo da coluna', () {
      final g = _layout(
        '<table><tr><td style="width:200px">aa</td>'
        '<td>${'aaaa ' * 100}</td></tr></table>',
      );
      expect(g.columnWidths, [200, 200]);
    });

    test('auto: width de <col> respeitado', () {
      final g = _layout(
        '<table><colgroup><col style="width:150px"/><col/></colgroup>'
        '<tr><td>aa</td><td>${'aaaa ' * 100}</td></tr></table>',
      );
      expect(g.columnWidths, [150, 250]);
    });

    test('auto: <colgroup span> sem <col> vale para as colunas', () {
      final g = _layout(
        '<table><colgroup span="2" style="width:60px"></colgroup>'
        '<tr><td>a</td><td>a</td></tr></table>',
      );
      expect(g.columnWidths, [60, 60]);
    });

    test('fixed: <col> antes das células da primeira linha', () {
      final g = _layout(
        '<table style="table-layout:fixed;width:400px">'
        '<col style="width:100px"/><col span="2" style="width:50px"/>'
        '<tr><td style="width:300px">a</td><td>b</td><td>c</td><td>d</td>'
        '</tr></table>',
      );
      expect(g.columnWidths, [100, 50, 50, 200]);
    });
  });

  group('atributos do HTML', () {
    const css = 'body{margin:0} p{margin:0}';

    test('border, cellpadding e cellspacing somam à moldura', () {
      TableGeometry of(String attributes) => _layout(
        '<table $attributes><tr><td>aa</td><td>aaaa</td></tr></table>',
        css: css,
      );
      // Folha padrão: espaço de 2 px entre as células, padding de 1 px.
      expect(of('').width, 58);
      expect(of('border="0"').width, 58);
      expect(of('cellspacing="0" cellpadding="0"').width, 48);
      // 3 + 3 da tabela e 1 + 1 de cada célula.
      expect(of('border="3"').width, 68);
      expect(of('cellpadding="4"').width, 70);
      expect(of('cellspacing="5"').width, 67);
    });

    test('width da tabela em px e em %, sempre dentro da página', () {
      double of(String value) => _layout(
        '<table width="$value"><tr><td>aa</td><td>aaaa</td></tr></table>',
        css: css,
      ).width;
      expect(of('200'), 200);
      expect(of('50%'), closeTo(200, 1e-6));
      expect(of('600px'), closeTo(400, 1e-6));
      expect(of('99999999999'), closeTo(400, 1e-6));
      expect(of('0'), 58);
      expect(of('-5'), 58);
    });

    test('width de célula e de col, em px e em %', () {
      List<double> of(String table, String col, String cell) => _layout(
        '<table $table><col $col/><col/><tr><td $cell>aa</td><td>aaaa</td>'
        '</tr></table>',
      ).columnWidths;
      expect(of('', '', 'width="100"'), [100, 32]);
      expect(of('', 'width="100"', ''), [100, 32]);
      expect(of('', 'width="20%"', ''), [16, 64]);
      expect(of('width="400"', 'width="20%"', ''), [80, 320]);
      expect(of('width="400"', '', 'width="40%"'), [160, 240]);
      const fixed = 'width="400" style="table-layout:fixed"';
      expect(of(fixed, 'width="20%"', ''), [80, 320]);
      expect(of(fixed, '', 'width="40%"'), [160, 240]);
    });

    test('valores enormes não tiram a tabela da página', () {
      for (final attributes in [
        'border="99999999"',
        'cellpadding="99999999"',
        'cellspacing="99999999"',
        'border="99999999" cellpadding="99999999" cellspacing="99999999" '
            'width="99999999999"',
      ]) {
        final g = _layout(
          '<table $attributes><tr><td width="99999999999">aa</td>'
          '<td>aaaa</td></tr></table>',
          css: css,
        );
        expect(g.width, lessThanOrEqualTo(400 + 1e-6), reason: attributes);
        expect(g.height.isFinite, isTrue, reason: attributes);
        for (final w in g.columnWidths) {
          expect(w, greaterThan(0), reason: attributes);
        }
      }
    });
  });

  group('colspan e rowspan', () {
    test('colspan 2 ocupa a tabela inteira', () {
      final g = _layout(
        '<table style="width:400px"><tr><td colspan="2">x</td></tr>'
        '<tr><td>a</td><td>b</td></tr></table>',
      );
      expect(g.cellRects[0].width, 400);
      expect(g.cellRects[1].width + g.cellRects[2].width, 400);
    });

    test('rowspan 2: altura = soma das duas linhas', () {
      final g = _layout(
        '<table><tr><td rowspan="2">x</td><td>a</td></tr>'
        '<tr><td>b</td></tr></table>',
      );
      expect(g.rowHeights, [closeTo(19.2, 1e-9), closeTo(19.2, 1e-9)]);
      expect(g.cellRects[0].height, closeTo(38.4, 1e-9));
      expect(g.cellRects[2].top, closeTo(19.2, 1e-9));
      expect(g.cellRects[2].left, g.columnWidths[0]);
    });

    test('rowspan reparte o excesso na última linha coberta', () {
      final g = _layout(
        '<table style="width:100px"><tr><td rowspan="2">'
        '${'aaaa ' * 15}</td><td>a</td></tr><tr><td>b</td></tr></table>',
      );
      // Coluna 0 com 92 px: 2 palavras por linha, 8 linhas; a 1ª linha da
      // tabela fica com 19,2 e a 2ª recebe o excesso.
      expect(g.rowHeights[0], closeTo(19.2, 1e-9));
      expect(
        g.rowHeights[0] + g.rowHeights[1],
        closeTo(g.cellRects[0].height, 1e-9),
      );
      expect(g.rowHeights[1], greaterThan(19.2));
    });

    test('vertical-align middle centraliza o conteúdo', () {
      final g = _layout(
        '<table><tr><td>${'aaaa ' * 3}</td>'
        '<td style="vertical-align:middle">b</td>'
        '<td style="vertical-align:bottom">c</td>'
        '<td style="vertical-align:top">d</td></tr></table>',
        width: 100,
      );
      final h = g.rowHeights[0];
      expect(g.contentRects[1].top, closeTo((h - 19.2) / 2, 1e-9));
      expect(g.contentRects[2].top, closeTo(h - 19.2, 1e-9));
      expect(g.contentRects[3].top, 0);
    });
  });

  group('bordas', () {
    test('separate com border-spacing', () {
      final g = _layout(
        '<table><tr><td>aa</td><td>aaaa</td></tr></table>',
        css: '$_css table{border-spacing:4px}',
      );
      expect(g.cellRects[0].left, 4);
      expect(g.cellRects[1].left, 4 + g.columnWidths[0] + 4);
      expect(g.width, 4 + 16 + 4 + 32 + 4);
      expect(g.height, closeTo(4 + 19.2 + 4, 1e-9));
    });

    test('separate soma bordas e padding da célula', () {
      final g = _layout(
        '<table><tr><td style="border:2px solid;padding:3px">aa</td>'
        '</tr></table>',
      );
      expect(g.columnWidths, [16 + 10]);
      expect(g.contentRects[0], const LayoutRect(5, 5, 16, 19.2));
    });

    test('collapse: a borda mais larga vence, sem espaçamento', () {
      final g = _layout(
        '<table><tr><td style="border-right:1px solid">aa</td>'
        '<td style="border-left:3px solid">aa</td></tr></table>',
        css: '$_css table{border-collapse:collapse;border-spacing:9px}',
      );
      final b = g.collapsedBorders!;
      expect(b.columnLineWidths, [0, 3, 0]);
      expect(b.vertical(0, 1).width, 3);
      expect(b.vertical(0, 1).style, CssKeywords.solid);
      expect(g.columnWidths, [16 + 1.5, 16 + 1.5]);
      expect(g.cellRects[1].left, 17.5);
      expect(g.contentRects[1].left, 17.5 + 1.5);
    });

    test('collapse: empate de largura decide pelo estilo', () {
      final g = _layout(
        '<table><tr><td style="border-right:3px dotted">a</td>'
        '<td style="border-left:3px double">b</td></tr>'
        '<tr><td style="border-right:2px dashed">a</td>'
        '<td style="border-left:2px solid">b</td></tr></table>',
        css: '$_css table{border-collapse:collapse}',
      );
      final b = g.collapsedBorders!;
      expect(b.vertical(0, 1).style, CssKeywords.doubleKeyword);
      expect(b.vertical(1, 1).style, CssKeywords.solid);
      expect(b.columnLineWidths[1], 3);
    });

    test('collapse: hidden suprime a borda', () {
      final g = _layout(
        '<table style="border:4px solid"><tr>'
        '<td style="border-left:1px hidden">a</td></tr></table>',
        css: '$_css table{border-collapse:collapse}',
      );
      final b = g.collapsedBorders!;
      expect(b.vertical(0, 0).width, 0);
      expect(b.vertical(0, 1).width, 4);
      expect(b.horizontal(0, 0).width, 4);
    });
  });

  group('legenda', () {
    test('caption acima e abaixo', () {
      const body = '<table><caption>T</caption><tr><td>aa</td></tr></table>';
      final top = _layout(body);
      expect(top.captionRect, LayoutRect(0, 0, 16, 19.2));
      expect(top.gridRect.top, closeTo(19.2, 1e-9));
      expect(top.cellRects[0].top, closeTo(19.2, 1e-9));
      final bottom = _layout(body, css: '$_css caption{caption-side:bottom}');
      expect(bottom.cellRects[0].top, 0);
      expect(bottom.captionRect!.top, closeTo(19.2, 1e-9));
      expect(bottom.height, closeTo(38.4, 1e-9));
    });
  });

  group('fragmentação', () {
    test('100 linhas cortam entre linhas da tabela', () {
      final c = chapter(
        '<table>${'<tr><td>a</td></tr>' * 100}</table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final sink = CollectingDiagnosticSink();
      final frags = _fragments(_fragmenter(fake, g, sink: sink));
      expect(frags.map((f) => f.rows.length), [30, 30, 30, 10]);
      expect(frags[1].rows.first.top, 0);
      expect(frags[1].rows.last.bottom, closeTo(576, 1e-6));
      _checkParts(g, fake.linesOf(g), frags);
      expect(sink.diagnostics, isEmpty);
    });

    test('linha que não cabe no espaço restante vai inteira', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(3)}</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final f = _fragmenter(fake, g);
      expect(f.next(40, atTop: false).isEmpty, isTrue);
      expect(f.next(576, atTop: true).height, closeTo(57.6, 1e-9));
      expect(f.done, isTrue);
    });

    test('linha maior que a página: corte por célula entre linhas', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(40)}</td>'
        '<td style="padding-top:7px">${'zzzz ' * 300}</td>'
        '<td style="vertical-align:middle">c</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      expect(g.rowHeights.single, greaterThan(576));
      final sink = CollectingDiagnosticSink();
      final frags = _fragments(_fragmenter(fake, g, sink: sink));
      expect(frags.length, greaterThanOrEqualTo(2));
      _checkParts(g, fake.linesOf(g), frags);
      expect(frags.first.parts.map((p) => p.cell).toSet(), {0, 1, 2});
      expect(sink.diagnostics.map((d) => d.code), [
        DiagnosticCodes.layoutOversizedContent,
      ]);
    });

    test('linha partida seguida de mais linhas da tabela', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(40)}</td></tr>'
        '${'<tr><td>a</td></tr>' * 40}</table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final frags = _fragments(_fragmenter(fake, g));
      _checkParts(g, fake.linesOf(g), frags);
      // Página 1: 30 linhas da célula; página 2: as 10 restantes (192 px)
      // e 20 linhas da tabela.
      expect(frags[0].parts.single.lineCount, 30);
      expect(frags[1].rows.first.bottom, closeTo(192, 1e-6));
      expect(frags[1].rows, hasLength(21));
    });

    for (final n in [40, 80]) {
      test('sonda: rowspan 2 com $n linhas e linha de baixo gigante', () {
        final c = chapter(
          '<table><tr><td rowspan="2">${wordsForLines(n)}</td><td>a</td>'
          '</tr><tr><td>b</td></tr></table>',
          css: _css,
        );
        final fake = _Fake(c);
        final g = fake.layout(_firstTable(c), 400);
        final frags = _fragments(_fragmenter(fake, g));
        _checkParts(g, fake.linesOf(g), frags);
        // O conteúdo da célula de rowspan cabe na tabela partida.
        expect(frags, hasLength((n * 19.2 / 576).ceil()));
      });
    }

    test('rowspan atravessando o corte é partido por célula', () {
      final c = chapter(
        '<table><tr><td rowspan="40">${wordsForLines(40)}</td><td>a</td>'
        '</tr>${'<tr><td>a</td></tr>' * 39}</table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final frags = _fragments(_fragmenter(fake, g));
      expect(frags, hasLength(2));
      _checkParts(g, fake.linesOf(g), frags);
    });

    test('item mais alto que a página vai sozinho no topo', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(40)}</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final frags = _fragments(_fragmenter(fake, g, page: 10), page: 10);
      expect(frags, hasLength(40));
      _checkParts(g, fake.linesOf(g), frags, page: 10);
    });

    test('célula sem texto com height:1000px ocupa duas páginas', () {
      final c = chapter(
        '<table><tr><td style="height:1000px"></td><td>a</td></tr>'
        '<tr><td>b</td><td>c</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final frags = _fragments(_fragmenter(fake, g));
      _checkParts(g, fake.linesOf(g), frags);
      expect(frags.map((f) => f.height), [
        576,
        closeTo(1000 - 576 + 19.2, 1e-6),
      ]);
      expect(frags[1].tableBottom, closeTo(1000 - 576 + 19.2, 1e-6));
    });

    test('bloco atômico (imagem) de 500 px vai inteiro', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(20)}</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      // A célula: 20 linhas de texto e depois uma imagem de 500 px.
      List<(double, double)> lines(int i) => [
        for (var k = 0; k < 20; k++) (k * 19.2, (k + 1) * 19.2),
        (384, 884),
      ];
      final frags = _fragments(_fragmenter(fake, g, lines: lines));
      _checkParts(g, lines, frags);
      expect(frags, hasLength(2));
      expect(frags[0].parts.single.lineCount, 20);
      expect(frags[1].parts.single.dy + 384, closeTo(0, 1e-6));
      expect(frags[1].height, closeTo(500, 1e-6));
    });

    for (final (css, page) in [
      ('border-top:700px solid', 576.0),
      ('border-spacing:700px', 576.0),
      ('border-spacing:10px', 10.0),
    ]) {
      test('moldura antes da 1ª linha ≥ página termina ($css, $page)', () {
        final c = chapter(
          '<table style="$css"><tr><td>a</td></tr><tr><td>b</td></tr>'
          '</table>',
          css: _css,
        );
        final fake = _Fake(c);
        final g = fake.layout(_firstTable(c), 400);
        final frags = _fragments(_fragmenter(fake, g, page: page), page: page);
        _checkParts(g, fake.linesOf(g), frags, page: page);
        // Sem item mais alto que a página, nada da altura se perde (com
        // página de 10 px as linhas de 19,2 são recortadas e a sobra não
        // ocupa espaço).
        if (page > 19.2) {
          final total = frags.fold<double>(0, (a, f) => a + f.height);
          expect(total, greaterThanOrEqualTo(g.height - 0.01));
        }
      });
    }

    test('moldura de baixo maior que a página não se perde', () {
      final c = chapter(
        '<table style="border-bottom:700px solid"><tr><td>a</td></tr>'
        '</table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      expect(g.height, closeTo(719.2, 1e-6));
      final frags = _fragments(_fragmenter(fake, g));
      _checkParts(g, fake.linesOf(g), frags);
      expect(frags.map((f) => f.height), [576, closeTo(143.2, 1e-6)]);
      expect(frags[0].tableBottom, isNull);
      expect(frags[1].tableBottom, closeTo(143.2, 1e-6));
    });

    // Linha de altura 0 que começa exatamente no fim de um fragmentador
    // (antes: `tableBottom` nunca saía e a tabela não terminava).
    for (final (name, body, page) in [
      (
        'height:100px + linha vazia, página 100',
        '<tr style="height:100px"><td></td></tr><tr><td></td></tr>',
        100.0,
      ),
      (
        'height:100px + linha vazia + legenda de baixo, página 100',
        '<caption style="caption-side:bottom">x</caption>'
            '<tr style="height:100px"><td></td></tr><tr><td></td></tr>',
        100.0,
      ),
      (
        'height:576px + linha vazia, página 576',
        '<tr style="height:576px"><td></td></tr><tr><td></td></tr>',
        576.0,
      ),
      (
        '30 linhas de texto + linha vazia',
        '${'<tr><td>a</td></tr>' * 30}<tr><td></td></tr>',
        576.0,
      ),
      (
        '30 linhas de texto + linha vazia com height:0',
        '${'<tr><td>a</td></tr>' * 30}<tr style="height:0"><td></td></tr>',
        576.0,
      ),
      (
        'height:100px + duas linhas vazias, página 50',
        '<tr style="height:100px"><td></td></tr>'
            '<tr><td></td></tr><tr><td></td></tr>',
        50.0,
      ),
    ]) {
      test('linha de altura 0 no fim da página termina ($name)', () {
        final c = chapter('<table>$body</table>', css: _css);
        final fake = _Fake(c);
        final g = fake.layout(_firstTable(c), 400);
        final f = _fragmenter(fake, g, page: page);
        final frags = _fragments(f, page: page);
        expect(f.done, isTrue);
        _checkParts(g, fake.linesOf(g), frags, page: page);
        // O fim da tabela sai uma vez só, e nada da altura se perde.
        expect(frags.where((x) => x.tableBottom != null), hasLength(1));
        final total = frags.fold<double>(0, (a, x) => a + x.height);
        expect(total, closeTo(g.height, 0.01));
        expect(f.next(page, atTop: true).isEmpty, isTrue);
      });
    }

    test('fuzz: rowspan, vertical-align, alturas 0 e múltiplas da página', () {
      var seed = 12345;
      int rnd(int n) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return seed % n;
      }

      const aligns = ['top', 'middle', 'bottom'];
      final sink = CollectingDiagnosticSink();
      final conserved = <String?>[];
      for (var t = 0; t < 120; t++) {
        final page = switch (rnd(4)) {
          0 => 576.0,
          1 => 200.0 + rnd(300),
          2 => 100.0,
          _ => 5.0 + rnd(46),
        };
        // Altura que cai exatamente numa quebra de página (ou 0).
        String exact() => '${(rnd(3) * page).toInt()}px';
        final rows = 1 + rnd(8);
        final cols = 1 + rnd(3);
        final busy = List<int>.filled(cols, 0);
        final tableStyle = StringBuffer();
        if (rnd(3) == 0) tableStyle.write('border-spacing:${rnd(800)}px;');
        if (rnd(3) == 0) tableStyle.write('border-top:${rnd(800)}px solid;');
        if (rnd(3) == 0) {
          tableStyle.write('border-bottom:${rnd(800)}px solid;');
        }
        if (rnd(4) == 0) tableStyle.write('border-collapse:collapse;');
        if (rnd(4) == 0) {
          tableStyle.write('padding:${rnd(60)}px;');
        }
        final html = StringBuffer('<table style="$tableStyle">');
        for (var r = 0; r < rows; r++) {
          html.write(switch (rnd(5)) {
            0 => '<tr style="height:${exact()}">',
            1 => '<tr style="height:0">',
            _ => '<tr>',
          });
          for (var col = 0; col < cols; col++) {
            if (busy[col] > r) continue;
            final span = 1 + rnd(rows - r);
            busy[col] = r + span;
            final style = StringBuffer(
              'vertical-align:${aligns[rnd(3)]};padding:${rnd(9)}px',
            );
            switch (rnd(6)) {
              case 0:
                style.write(';height:${100 + rnd(900)}px');
              case 1:
                style.write(';height:${exact()}');
            }
            final text = rnd(3) == 0
                ? ''
                : (rnd(2) == 0
                      ? wordsForLines(1 + rnd(45))
                      : 'z ${'zzzz ' * rnd(200)}');
            html.write('<td rowspan="$span" style="$style">$text</td>');
          }
          html.write('</tr>');
        }
        html.write('</table>');
        final c = chapter(html.toString(), css: _css);
        final fake = _Fake(c);
        final g = fake.layout(_firstTable(c), 400);
        final frags = _fragments(
          _fragmenter(fake, g, page: page, sink: sink),
          page: page,
        );
        _checkParts(g, fake.linesOf(g), frags, page: page);
        // O fim da tabela sai uma vez (tabela de altura 0: nada a pôr).
        expect(
          frags.where((x) => x.tableBottom != null),
          hasLength(g.height > 0 ? 1 : 0),
          reason: '$html (página $page)',
        );
        // Conservação de elementos (Task 21) no fluxo paginado inteiro, sem
        // tolerância (Task 21b).
        final out = paginate(c.document, c.styled, height: page);
        final kept = conservationOf(c, out.pages, out.diagnostics);
        conserved.add(
          kept.ok ? null : '$html (página $page): ${kept.violations.take(3)}',
        );
      }
      final broken = conserved.whereType<String>().toList();
      expect(broken, isEmpty, reason: broken.take(3).join('\n'));
      // A salvaguarda de término nunca dispara.
      expect(
        sink.diagnostics.where((d) => d.message.contains('without progress')),
        isEmpty,
      );
    });
  });

  group('robustez', () {
    test('tabela aninhada 200 níveis sem recursão', () {
      final c = chapter(
        '${'<table><tr><td>' * 200}aa${'</td></tr></table>' * 200}',
        css: _css,
      );
      final fake = _Fake(c);
      final outer = _firstTable(c);
      final geometry = _layoutNested(outer, fake, 400);
      expect(geometry.width, 16);
      expect(geometry.height, closeTo(19.2, 1e-9));
    });

    test('grade grande em tempo linear', () {
      final c = chapter(
        '<table><tr>${'<td>a</td>' * 1000}</tr>'
        '${'<tr><td colspan="1000">b</td></tr>' * 2000}</table>',
        css: _css,
      );
      final fake = _Fake(c);
      final watch = Stopwatch()..start();
      final g = fake.layout(_firstTable(c), 400);
      watch.stop();
      expect(g.columnWidths, hasLength(1000));
      expect(g.rowHeights, hasLength(2001));
      expect(watch.elapsedMilliseconds, lessThan(5000));
    });

    test('medidas absurdas viram 0', () {
      final c = chapter('<table><tr><td>a</td></tr></table>', css: _css);
      final g = layoutTable(
        _firstTable(c),
        double.nan,
        styles: _Fake(c).styles,
        measure: (_) => (min: double.nan, max: -5),
        cellHeight: (_, _) => double.infinity,
      );
      expect(g.columnWidths, [0]);
      expect(g.rowHeights, [0]);
    });

    test('fixed não mede o conteúdo', () {
      final c = chapter(
        '<table style="table-layout:fixed;width:300px"><tr><td>a</td>'
        '<td>b</td></tr></table>',
        css: _css,
      );
      var calls = 0;
      final g = layoutTable(
        _firstTable(c),
        400,
        styles: _Fake(c).styles,
        measure: (_) {
          calls++;
          return (min: 0, max: 0);
        },
        cellHeight: (_, _) => 10,
      );
      expect(calls, 0);
      expect(g.columnWidths, [150, 150]);
    });

    test('tabela anônima herda border-spacing do bloco pai', () {
      final g = _layout(
        '<div style="border-spacing:5px"><span style="display:table-cell">'
        'aa</span></div>',
      );
      expect(g.cellRects.single, const LayoutRect(5, 5, 16, 19.2));
      expect(g.width, 26);
    });

    test('collapse em grade grande', () {
      final c = chapter(
        '<table style="border:1px solid">'
        '${'<tr>${'<td style="border:1px solid">a</td>' * 50}</tr>' * 500}'
        '</table>',
        css: '$_css table{border-collapse:collapse}',
      );
      final g = _Fake(c).layout(_firstTable(c), 400);
      final b = g.collapsedBorders!;
      expect(b.columnLineWidths, everyElement(1));
      expect(b.rowLineWidths, hasLength(501));
      expect(b.horizontal(250, 25).width, 1);
    });

    test('collapse: colspan 1000 + 100 000 linhas em memória e tempo '
        'lineares', () {
      // Montagem fora da medida: só o layout da grade conta. Tempo pela
      // razão entre 12 500 e 100 000 linhas (um teto absoluto ficava a ~1×
      // do custo numa máquina livre).
      final tables = <int, (_Fake, TableBox)>{};
      for (final rows in const [12500, 100000]) {
        final c = chapter(
          '<table><tr><td colspan="1000" style="border:1px solid">h</td></tr>'
          '${'<tr><td>a</td></tr>' * rows}</table>',
          css: '$_css table{border-collapse:collapse}',
        );
        tables[rows] = (_Fake(c), _firstTable(c));
      }
      late TableGeometry g;
      expectScalesLinearly(
        (rows) {
          final (fake, table) = tables[rows]!;
          g = fake.layout(table, 400);
        },
        small: 12500,
        big: 100000,
      );
      expect(tables[100000]!.$2.columnCount, 1000);
      final b = g.collapsedBorders!;
      // Trechos proporcionais às células, não a linhas × colunas.
      expect(
        b.verticalSegments.length + b.horizontalSegments.length,
        lessThan(10),
      );
      expect(b.horizontal(1, 0).width, 1);
      expect(b.horizontal(1, 999).width, 1);
      expect(b.vertical(0, 1000).width, 1);
      expect(b.vertical(5, 1).width, 0);
    });

    test('collapse: bordas por célula em trechos', () {
      final g = _layout(
        '<table><tr><td style="border:2px solid">a</td><td>b</td></tr>'
        '<tr><td>c</td><td style="border-left:1px dashed">d</td></tr>'
        '</table>',
        css: '$_css table{border-collapse:collapse}',
      );
      final b = g.collapsedBorders!;
      expect(b.vertical(0, 0).width, 2);
      expect(b.vertical(0, 1).width, 2);
      expect(b.vertical(1, 1).style, CssKeywords.dashed);
      expect(b.vertical(1, 0).width, 0);
      expect(b.horizontal(1, 0).width, 2);
      expect(b.horizontal(1, 1).width, 0);
      expect(b.columnLineWidths, [2, 2, 0]);
      expect(b.rowLineWidths, [2, 2, 0]);
    });

    test('tabela sem células', () {
      final c = chapter('<table><tr></tr></table>', css: _css);
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      expect(g.columnWidths, isEmpty);
      expect(g.cellRects, isEmpty);
      expect(
        TableFragmenter(
          g,
          cellLines: (_) => const [],
          fragmentainerHeight: 576,
        ).done,
        isTrue,
      );
    });
  });

  group('tabela que não cabe cede o padding lateral das células', () {
    // Palavras de 10 letras: 80 px cada; duas colunas pedem 160 px.
    const word = 'aaaaaaaaaa';
    String two({String attributes = '', String cell = ''}) =>
        '<table $attributes><tr><td $cell>$word</td><td $cell>$word</td></tr>'
        '<tr><td $cell>$word</td><td $cell>b</td></tr></table>';

    /// Os recuos laterais `(esquerda, direita)` do conteúdo de cada célula.
    List<(double, double)> insets(TableLayouter t) {
      final g = t.finish();
      return [
        for (var i = 0; i < t.cellCount; i++)
          (
            g.contentRects[i].left - g.cellRects[i].left,
            g.cellRects[i].right - g.contentRects[i].right,
          ),
      ];
    }

    void near(List<(double, double)> actual, List<(double, double)> expected) {
      expect(actual, hasLength(expected.length));
      for (var i = 0; i < actual.length; i++) {
        expect(
          actual[i].$1,
          closeTo(expected[i].$1, 0.01),
          reason: '$i $actual',
        );
        expect(
          actual[i].$2,
          closeTo(expected[i].$2, 0.01),
          reason: '$i $actual',
        );
      }
    }

    test('só o necessário para as palavras ficarem inteiras', () {
      // 200 − 160 = 40 px para 4 recuos: 10 px cada, e não 21.
      final t = _layouter(two(), css: '$_css td{padding:5px 21px}');
      near(insets(t), List.filled(4, (10.0, 10.0)));
      expect(t.squeezed, isFalse);
      expect(t.width, closeTo(200, 0.01));
      for (var i = 0; i < 3; i++) {
        expect(t.cellContentWidth(i), closeTo(80, 0.01));
      }
      // O de cima e o de baixo ficam.
      final g = t.finish();
      expect(g.contentRects[0].top - g.cellRects[0].top, 5);
      expect(t.limitedCells, [0, 1, 2, 3]);
    });

    test('cellpadding e padding do CSS dão o mesmo', () {
      const css = 'body{margin:0} table{border-spacing:0}';
      for (final width in [400.0, 200.0, 163.0, 120.0]) {
        final a = _layouter(
          two(attributes: 'cellpadding="21"'),
          css: css,
          width: width,
        );
        final b = _layouter(two(), css: '$css td{padding:21px}', width: width);
        expect(a.finish().contentRects, b.finish().contentRects);
        expect(a.finish().cellRects, b.finish().cellRects);
      }
    });

    test('tabela que cabe não muda, até o último px', () {
      const css = '$_css td{padding:0 21px}';
      for (final width in [400.0, 244.0]) {
        final t = _layouter(two(), css: css, width: width);
        near(insets(t), List.filled(4, (21.0, 21.0)));
        expect(t.limitedCells, isEmpty);
        expect(t.debugBoundsPasses, 1);
      }
      expect(_layouter(two(), css: css, width: 243).limitedCells, isNotEmpty);
    });

    test('as larguras declaradas cedem antes do padding', () {
      final t = _layouter(
        two(cell: 'width="150"'),
        css: '$_css td{padding:0 5px}',
      );
      near(insets(t), List.filled(4, (5.0, 5.0)));
      expect(t.limitedCells, isEmpty);
      expect(t.squeezed, isFalse);
    });

    test('para no piso, e daí aperta as colunas', () {
      // Sem borda, 0,2em da letra da célula; com borda, 1 px além dela.
      for (final (css, inset) in [
        ('', 3.2),
        ('td{font-size:20px}', 4.0),
        ('td{border:1px solid}', 2.0),
        ('td{border:3px solid;font-size:20px}', 4.0),
      ]) {
        final t = _layouter(
          two(),
          css: '$_css td{padding:0 21px} $css',
          width: 120,
        );
        near(insets(t), List.filled(4, (inset, inset)));
        expect(t.squeezed, isTrue);
        expect(t.width, closeTo(120, 0.01));
        expect(t.cellContentWidth(0), closeTo(60 - 2 * inset, 0.01));
      }
    });

    test('piso por lado: conta a borda da célula ou a da vizinha', () {
      List<(double, double)> of(String css, [String? body]) => insets(
        _layouter(
          body ?? two(),
          css: '$_css td{padding:0 21px} $css',
          width: 90,
        ),
      );
      // Só a borda esquerda de cada célula: a linha entre as colunas vale para
      // os dois lados; a ponta direita da tabela não tem nenhuma.
      near(of('td{border-left:1px solid}'), [
        (2.0, 1.0),
        (2.0, 3.2),
        (2.0, 1.0),
        (2.0, 3.2),
      ]);
      near(of('td{border-right:1px solid}'), [
        (3.2, 2.0),
        (1.0, 2.0),
        (3.2, 2.0),
        (1.0, 2.0),
      ]);
      // Horizontal, sem estilo e de 0 px não separam colunas.
      near(
        of('td{border-top:1px solid;border-bottom:1px solid}'),
        List.filled(4, (3.2, 3.2)),
      );
      near(of('td{border-left:5px none}'), List.filled(4, (3.2, 3.2)));
      near(of('td{border-left:0 solid}'), List.filled(4, (3.2, 3.2)));
      // Só a estrutura conta: a cor da borda muda com o tema.
      near(
        of('td{border-left:1px solid transparent}'),
        of('td{border-left:1px solid}'),
      );
    });

    test('a moldura da tabela separa só as pontas', () {
      final t = _layouter(
        two(),
        css: '$_css td{padding:0 21px} table{border:1px solid}',
        width: 90,
      );
      near(insets(t), [(1.0, 3.2), (3.2, 1.0), (1.0, 3.2), (3.2, 1.0)]);
    });

    test('rowspan: a borda precisa cobrir a altura toda', () {
      String body(String second) =>
          '<table><tr><td rowspan="2">$word</td><td class="b">$word</td></tr>'
          '<tr><td class="$second">$word</td></tr></table>';
      List<(double, double)> of(String second) => insets(
        _layouter(
          body(second),
          css: '$_css td{padding:0 21px} .b{border-left:1px solid}',
          width: 90,
        ),
      );
      near(of('b'), [(3.2, 1.0), (2.0, 3.2), (2.0, 3.2)]);
      near(of('c'), [(3.2, 3.2), (2.0, 3.2), (3.2, 3.2)]);
    });

    test('colapsada: vale a borda desenhada', () {
      List<(double, double)> of(String css, [String row2 = '']) => insets(
        _layouter(
          '<table><tr><td>$word</td><td>$word</td></tr>'
          '<tr $row2><td>$word</td><td>$word</td></tr></table>',
          css: '$_css table{border-collapse:collapse} td{padding:0 21px} $css',
          width: 90,
        ),
      );
      // Meia linha (2 px) mais o piso.
      near(of('td{border:4px solid}'), List.filled(4, (3.0, 3.0)));
      near(of('td{border-top:4px solid}'), List.filled(4, (3.2, 3.2)));
      // `hidden` vence a vizinha e apaga a linha do meio.
      near(
        of('td{border-left:4px solid} td:first-child{border-right:hidden}'),
        [(3.0, 3.2), (3.2, 3.2), (3.0, 3.2), (3.2, 3.2)],
      );
      // A linha do meio só existe na 1ª linha: a largura dela conta nas duas,
      // a borda não.
      near(of('td+td{border-left:4px solid} .n td{border:none}', 'class="n"'), [
        (3.2, 3.0),
        (3.0, 3.2),
        (3.2, 5.2),
        (5.2, 3.2),
      ]);
    });

    test('o que já é menor que o piso fica como o livro pediu', () {
      for (final padding in ['0', '0.5px', '1px', '3px']) {
        final px = double.parse(padding.replaceAll('px', ''));
        final t = _layouter(
          two(),
          css: '$_css td{padding:0 $padding}',
          width: 120,
        );
        near(insets(t), List.filled(4, (px, px)));
        expect(t.limitedCells, isEmpty);
      }
      final mixed = _layouter(
        two(),
        css: '$_css td{padding:0 21px 0 0}',
        width: 120,
      );
      near(insets(mixed), List.filled(4, (0.0, 3.2)));
    });

    test('recuo pendurado: a 1ª linha não invade a coluna ao lado', () {
      // `text-indent: -20px` pede 20 px livres do lado em que a linha começa.
      const hanging = 'padding:0 25px 0 30px;text-indent:-20px';
      for (final (css, inner, left, right) in [
        ('td{$hanging}', word, 23.2, 3.2),
        (
          'td{padding:0 30px}',
          '$word<p style="text-indent:-20px">b</p>',
          23.2,
          3.2,
        ),
        // As palavras não cabem: o espaço do parágrafo também encolhe, e
        // não conta.
        (
          'td{padding:0 30px} p{padding-left:20px;text-indent:-20px}',
          '$word<p>b</p>',
          23.2,
          3.2,
        ),
        // `%` negativo, sobre a maior largura da célula (60 px).
        ('td{padding:0 30px} p{margin-left:-20%}', '$word<p>b</p>', 15.2, 3.2),
        ('td{padding:0 30px} p{margin:0 -7px}', '$word<p>b</p>', 10.2, 10.2),
        ('td{padding:0 30px;text-indent:-20px;direction:rtl}', word, 3.2, 23.2),
        ('td{padding:0 30px;text-indent:20px}', word, 3.2, 3.2),
      ]) {
        final t = _layouter(
          '<table><tr><td>$inner</td><td>$inner</td></tr></table>',
          css: '$_css $css',
          width: 60,
        );
        near(insets(t), List.filled(2, (left, right)));
      }
    });

    test('recuo que já passa do padding para a vizinha: a tabela não cede', () {
      final t = _layouter(
        two(),
        css: '$_css td{padding:0 30px 0 12px;text-indent:-20px}',
        width: 150,
      );
      expect(t.paddingYielded, isFalse);
      near(insets(t), List.filled(4, (12.0, 30.0)));
    });

    test('recuo pendurado com espaço próprio: a célula cede tudo', () {
      // As palavras cabem, e o parágrafo guarda os 20 px dele.
      final t = _layouter(
        '<table><tr><td>$word<p>b</p></td><td>$word</td></tr></table>',
        css:
            '$_css td{padding:0 30px} '
            'p{padding-left:20px;text-indent:-20px}',
        width: 175,
      );
      expect(t.squeezed, isFalse);
      final (l, r) = insets(t).first;
      expect(l, lessThan(20));
      expect(l, closeTo(r, 0.01));
    });

    test('uma célula com tabelas aninhadas conta os dois lados do conteúdo', () {
      final t = _layouter(
        '<table><tr><td>$word<table><tr><td><p style="margin:0 -9px 0 -5px">b</p>'
        '</td></tr></table></td><td>$word</td></tr></table>',
        css: '$_css td{padding:0 21px}',
        width: 90,
      );
      near([insets(t).first], [(8.2, 12.2)]);
    });

    test('com mais de 8 tabelas uma dentro da outra, a de fora não cede', () {
      TableLayouter at(int inner) => _layouter(
        '<table><tr><td>$word${'<table><tr><td>' * inner}b'
        '${'</td></tr></table>' * (inner + 1)}',
        css: '$_css td{padding:0 21px}',
        width: 60,
      );
      expect(at(8).paddingYielded, isTrue);
      expect(at(9).paddingYielded, isFalse);
    });

    test('resolver outra vez, noutra largura: parte do padding do livro', () {
      for (final css in [
        'td{padding:0 20px;width:100px}',
        'td{padding:0 20px}',
        'table{table-layout:fixed;width:300px} td{padding:0 20px;width:100px}',
      ]) {
        TableLayouter at(double width) =>
            _layouter(two(), css: '$_css $css', width: width);
        final again = at(180);
        for (final width in [180.0, 260.0, 120.0, 400.0]) {
          again.resolveWidths(width);
          final fresh = at(width);
          expect(insets(again), insets(fresh), reason: '$css $width');
          expect(again.width, fresh.width, reason: '$css $width');
          expect(again.squeezed, fresh.squeezed, reason: '$css $width');
          expect(again.minContentWidth, fresh.minContentWidth);
          expect(
            again.paddingYielded,
            fresh.paddingYielded,
            reason: '$css $width',
          );
        }
      }
    });

    test('mesma proporção em todas: a coluna continua alinhada', () {
      // A 2ª linha tem outra palavra e a mesma folga: o texto começa no
      // mesmo x. Paddings diferentes cedem na mesma proporção.
      final t = _layouter(
        two(),
        css: '$_css td{padding:0 11px 0 31px}',
        width: 202,
      );
      final g = t.finish();
      expect(g.contentRects[0].left, g.contentRects[2].left);
      expect(g.contentRects[1].left, g.contentRects[3].left);
      final (l, r) = insets(t).first;
      expect((l - 3.2) / 27.8, closeTo((r - 3.2) / 7.8, 0.001));
      expect(l + r, closeTo(21, 0.01));
    });

    test('células de recuos diferentes: quase toda a área é usada', () {
      // Palavra curta com recuo grande e longa com pequeno: a que manda na
      // coluna muda no meio da redução.
      final t = _layouter(
        '<table><tr><td style="padding:0 60px">aa</td><td>$word</td></tr>'
        '<tr><td style="padding:0 4px">$word</td><td>b</td></tr></table>',
        width: 180,
      );
      expect(t.squeezed, isFalse);
      expect(t.cellContentWidth(2), greaterThanOrEqualTo(80 - 0.01));
      expect(t.cellContentWidth(1), greaterThanOrEqualTo(80 - 0.01));
      final (l, _) = insets(t).first;
      // Cabe com 42 px; a redução para perto disso, sem descer ao piso.
      expect(l, inInclusiveRange(37, 42.01));
    });

    test('colspan, bordas e bordas colapsadas', () {
      const body =
          '<table><tr><td colspan="2">$word $word</td></tr>'
          '<tr><td>$word</td><td>$word</td></tr></table>';
      for (final (border, side) in [
        ('td{border:3px solid}', 3.0),
        ('table{border-collapse:collapse} td{border:4px solid}', 2.0),
      ]) {
        final t = _layouter(body, css: '$_css td{padding:0 21px} $border');
        final (l, r) = insets(t)[1];
        expect(t.squeezed, isFalse, reason: border);
        expect(l, inExclusiveRange(side + 1, side + 21), reason: border);
        expect(r, closeTo(l, 0.01), reason: border);
        expect(t.cellContentWidth(1), closeTo(80, 0.01), reason: border);
        // A célula larga cede igual: começa no mesmo x da de baixo.
        final g = t.finish();
        expect(g.contentRects[0].left, closeTo(g.contentRects[1].left, 0.01));
        expect(t.limitedCells, [0, 1, 2]);
      }
      // Só a célula larga não cabe.
      final wide = _layouter(
        '<table><tr><td colspan="2">${word * 2}</td></tr>'
        '<tr><td>a</td><td>b</td></tr></table>',
        css: '$_css td{padding:0 21px}',
        width: 180,
      );
      expect(wide.squeezed, isFalse);
      expect(wide.cellContentWidth(0), closeTo(160, 0.01));
    });

    test('da direita para a esquerda: os lados cedem igual', () {
      final t = _layouter(
        two(attributes: 'dir="rtl"'),
        css: '$_css td{padding:0 21px}',
      );
      near(insets(t), List.filled(4, (10.0, 10.0)));
      expect(t.squeezed, isFalse);
    });

    test('continua alvo da vista ampliada, com a largura do livro', () {
      final body =
          '<table><tr><td>$word</td><td>$word</td></tr>'
          '<tr><td>a</td><td>b</td></tr></table>';
      for (final width in [240.0, 200.0, 120.0]) {
        final t = _layouter(
          body,
          css: '$_css td{padding:0 21px}',
          width: width,
        );
        expect(t.naturalWidth, 244);
        expect(t.finish().enlargeableWidth, 244, reason: '$width');
      }
    });

    test('resolver de novo parte do padding do livro', () {
      final t = _layouter(two(), css: '$_css td{padding:0 21px}', width: 120);
      t.resolveWidths(400);
      near(insets(t), List.filled(4, (21.0, 21.0)));
      expect(t.limitedCells, isEmpty);
      t.resolveWidths(200);
      near(insets(t), List.filled(4, (10.0, 10.0)));
    });

    test('tabela aninhada: nada sai da página e nada some', () {
      const inner = '<table><tr><td>$word</td><td>$word</td></tr></table>';
      const body =
          '<table><tr><td>$inner</td><td>$word</td></tr>'
          '<tr><td>a</td><td>b</td></tr></table>';
      for (final width in [320.0, 260.0, 200.0, 90.0]) {
        final c = chapter(
          body,
          css: '$_css td{padding:2px 21px;border:1px solid}',
        );
        final r = paginate(c.document, c.styled, width: width);
        expectConserved(
          conservationOf(c, r.pages, r.diagnostics),
          context: '$width',
        );
      }
    });

    test('custo: a tabela que não cabe tem um teto de passadas', () {
      final t = _layouter(
        two(cell: 'width="150"'),
        css: '$_css td{padding:0 21px}',
        width: 120,
      );
      expect(t.debugBoundsPasses, lessThanOrEqualTo(7));
    });
  });

  group('largura natural e tabela que ganha ao ampliar', () {
    // Palavras de 1 letra ([chars] ímpar): a mínima de uma coluna é 8 px; a
    // máxima, 8 px por caractere.
    String text(int chars) => ('a ' * chars).substring(0, chars);
    String grid(String a, String b, {String attributes = ''}) =>
        '<table $attributes><tr><td>$a</td><td>$b</td></tr>'
        '<tr><td>x</td><td>y</td></tr></table>';

    test('a largura declarada da célula não conta', () {
      final t = _layouter(
        grid(text(39), 'b'),
        css: '$_css td{width:50px}',
        width: 400,
      );
      expect(t.naturalWidth, greaterThanOrEqualTo(39 * 8));
      expect(t.finish().enlargeableWidth, t.naturalWidth);
    });

    test('a do <col> e a da tabela também não', () {
      const col = '<table style="width:120px"><col style="width:30px"/>';
      final t = _layouter(
        grid(text(39), 'b').replaceFirst('<table >', col),
        width: 400,
      );
      expect(t.naturalWidth, 40 * 8);
    });

    test('é alvo a partir de 1,5 vez a largura recebida', () {
      // Máxima de 39 + 1 caracteres: 320 px.
      final body = grid(text(39), 'b');
      TableGeometry at(double ratio) =>
          _layouter(body, width: 320 / ratio).finish();
      expect(at(1.51).enlargeableWidth, 320);
      expect(at(1.49).enlargeableWidth, isNull);
      expect(at(1.49).squeezed, isFalse);
      expect(at(0.5).enlargeableWidth, isNull);
    });

    test('espremida é alvo em qualquer razão', () {
      final g = _layouter(grid('a' * 15, 'b' * 15), width: 200).finish();
      expect(g.squeezed, isTrue);
      expect(g.enlargeableWidth, 240);
    });

    test('não é alvo: uma linha, uma coluna, diagramação e fixed', () {
      final wide = text(99);
      double? of(String body, {String css = _css}) =>
          _layouter(body, css: css).finish().enlargeableWidth;
      expect(of(grid(wide, 'b')), isNotNull, reason: 'controle');
      expect(
        of('<table><tr><td>$wide</td><td>b</td><td>c</td></tr></table>'),
        isNull,
      );
      expect(
        of(
          '<table><tr><td>$wide</td></tr><tr><td>b</td></tr>'
          '<tr><td>c</td></tr></table>',
        ),
        isNull,
      );
      // Grade de 2 × 2 com um lado só: colspan em todas, linha vazia.
      expect(
        of(
          '<table><tr><td colspan="2">$wide</td></tr>'
          '<tr><td colspan="2">b</td></tr></table>',
        ),
        isNull,
      );
      expect(
        of('<table><tr></tr><tr><td>$wide</td><td>b</td></tr></table>'),
        isNull,
      );
      for (final role in ['presentation', 'none', ' None ']) {
        expect(
          of(grid(wide, 'b', attributes: 'role="$role"')),
          isNull,
          reason: role,
        );
      }
      expect(of(grid(wide, 'b', attributes: 'role="grid"')), isNotNull);
      expect(
        of(grid(wide, 'b'), css: '$_css table{table-layout:fixed;width:100px}'),
        isNull,
      );
    });

    group('tabela com link em metade das linhas ou mais não é alvo', () {
      final wide = text(99);
      const link = '<a href="c1.xhtml">z</a>';
      String row(String a, [String b = 'b']) =>
          '<tr><td>$a</td><td>$b</td></tr>';
      bool target(String rows) =>
          _layouter('<p>$link</p><table>$rows</table><p>$link</p>')
              .finish()
              .enlargeableWidth !=
          null;

      test('sumário, com o link em qualquer célula e profundidade', () {
        expect(target(row(wide) * 4), isTrue, reason: 'controle');
        expect(target(row('$link $wide') * 4), isFalse);
        expect(target(row(wide, link) * 4), isFalse);
        // Os links dela são os únicos do capítulo.
        expect(
          _layouter('<table>${row(link) + row(wide)}</table>')
              .finish()
              .enlargeableWidth,
          isNull,
        );
        expect(target(row(wide, '<p><b>$link</b></p>') * 4), isFalse);
      });

      test('espremida também', () {
        String squeezed(String b) => row('a' * 15, b) * 3;
        expect(target(squeezed('b' * 15)), isTrue, reason: 'controle');
        expect(target(squeezed('<a href="#n">${'b' * 15}</a>')), isFalse);
      });

      test('de dados com um ou outro link continua alvo', () {
        final ref = row('$wide <a href="#n1">1</a>');
        expect(target('$ref${row(wide) * 4}'), isTrue);
        expect(target('$ref${row(wide)}$ref${row(wide) * 2}'), isTrue);
        // Vários links na mesma linha contam uma vez.
        expect(target('${row(link * 9)}${row(wide) * 2}'), isTrue);
        expect(
          target('${row('a' * 15, 'b' * 15) * 3}${row(link)}'),
          isTrue,
          reason: 'espremida',
        );
      });

      test('exatamente metade já não é', () {
        expect(target(row(link) * 2 + row(wide) * 2), isFalse);
        expect(target(row(link) * 2 + row(wide) * 3), isTrue);
        expect(target(row(link) + row(wide)), isFalse);
      });

      test('uma linha nunca é alvo, com ou sem link', () {
        expect(target(row(wide)), isFalse);
        expect(target(row(wide, link)), isFalse);
      });

      test('a linha do cabeçalho conta; a sem célula não', () {
        final head = '<thead>${row('t', 'u')}</thead>';
        final foot = '<tfoot>${row('v', 'x')}</tfoot>';
        String body(String rows) => '<tbody>$rows</tbody>';
        expect(target('$head${body(row(wide, link))}'), isFalse);
        expect(target('$head$foot${body(row(wide, link))}'), isTrue);
        expect(target('$head$foot${body(row(wide, link) * 2)}'), isFalse);
        expect(target('${row(link) * 2}${row(wide) * 2}<tr></tr>'), isFalse);
      });

      test('a célula com rowspan conta só na linha em que começa', () {
        String spanned(int n) =>
            '<tr><td rowspan="$n">$link</td><td>$wide</td></tr>'
            '${'<tr><td>$wide</td></tr>' * (n - 1)}';
        expect(target(spanned(3)), isTrue);
        expect(target(spanned(2)), isFalse);
      });

      test('o link da tabela de dentro conta para a linha de fora', () {
        final inner = '<table>${row(link) * 2}</table>';
        expect(target(row(inner, wide) + row(wide)), isFalse);
        expect(target(row(inner, wide) + row(wide) * 2), isTrue);
      });

      test('só <a> com href é link; o da legenda não é de linha', () {
        expect(target(row('<a id="p1">z</a> $wide') * 4), isTrue);
        expect(
          target('<caption>$link</caption>${row('<a id="q"/>$wide') * 2}'),
          isTrue,
        );
        // A âncora sem href antes do link, na mesma linha.
        expect(target(row('<a id="p"/>$link $wide') * 4), isFalse);
      });
    });

    test('caixas sem elemento de tabela não são alvo', () {
      final wide = text(99);
      const row = 'display:table-row';
      const cell = 'display:table-cell';
      String rows() =>
          '<div style="$row"><div style="$cell">$wide</div>'
          '<div style="$cell">b</div></div>';
      expect(
        _layouter('<div>${rows()}${rows()}</div>').finish().enlargeableWidth,
        isNull,
      );
      expect(
        _layouter('<div style="display:table">${rows()}${rows()}</div>')
            .finish()
            .enlargeableWidth,
        isNotNull,
      );
    });

    test('tabela sem conteúdo não é alvo', () {
      expect(_layouter(grid('', '')).finish().enlargeableWidth, isNull);
    });

    test('conta os espaços do livro, não os reduzidos para caber', () {
      final spaced = _layouter(
        grid(text(39), 'b'),
        css: '$_css table{border-spacing:80px}',
      );
      expect(spaced.spacingLimited, isTrue);
      expect(spaced.naturalWidth, 320 + 3 * 80);

      final framed = _layouter(
        grid(text(39), 'b'),
        css: '$_css table{padding:0 150px;border:4px solid}',
      );
      expect(framed.spacingLimited, isTrue);
      expect(framed.naturalWidth, 320 + 300 + 8);

      for (final width in ['', 'width:10px']) {
        final padded = _layouter(
          grid(text(39), 'b'),
          css: '$_css td{padding:0 150px;$width}',
        );
        expect(padded.limitedCells, isNotEmpty);
        expect(padded.naturalWidth, 320 + 4 * 150, reason: width);
      }
    });

    test('ler a largura natural não muda o layout', () {
      final body = grid(text(39), 'b');
      const css = '$_css table{border-spacing:60px} td{width:50px}';
      final a = _layouter(body, css: css);
      final b = _layouter(body, css: css)..naturalWidth;
      expect(b.width, a.width);
      expect(b.finish().cellRects, a.finish().cellRects);
    });

    test('colspan: a largura natural conta o espaçamento coberto', () {
      final t = _layouter(
        '<table><tr><td colspan="2">${text(39)}</td></tr>'
        '<tr><td>a</td><td>b</td></tr></table>',
        css: '$_css table{border-spacing:10px}',
      );
      // A célula cobre o espaço do meio; sobram os das pontas.
      expect(t.naturalWidth, text(39).length * 8 + 20);
    });

    test('custo: no máximo uma passada a mais, e só com largura declarada', () {
      int passes(String body, {String css = _css}) =>
          (_layouter(body, css: css)..finish()).debugBoundsPasses;
      final wide = grid(text(39), 'b');
      expect(passes(wide), 1);
      expect(passes(wide, css: '$_css td{width:50px}'), 2);
      expect(
        passes('<table><tr><td>a</td><td>b</td><td>c</td></tr></table>'),
        1,
      );
      expect(
        passes(
          grid(text(39), 'b', attributes: 'role="none"'),
          css: '$_css td{width:50px}',
        ),
        1,
      );
    });
  });
}

/// Layout de tabelas aninhadas (célula com só uma tabela dentro) com
/// pilha explícita: o protocolo em fases do [TableLayouter] que o
/// `FlowLayouter` segue.
TableGeometry _layoutNested(TableBox outer, _Fake fake, double width) {
  TableBox? nestedOf(TableCellBox cell) =>
      cell.children.whereType<TableBox>().firstOrNull;

  // Fase 1: larguras intrínsecas em pós-ordem.
  final intrinsic = <TableBox, ({double min, double max})>{};
  final stack = <(TableLayouter, int)>[(TableLayouter(outer, fake.styles), 0)];
  final layouters = <TableBox, TableLayouter>{outer: stack.first.$1};
  while (stack.isNotEmpty) {
    final (t, i) = stack.removeLast();
    if (i == t.cellCount) {
      intrinsic[t.table] = t.intrinsicWidths;
      continue;
    }
    final cell = t.cellAt(i);
    final nested = nestedOf(cell);
    if (nested != null && !intrinsic.containsKey(nested)) {
      stack.add((t, i));
      final child = TableLayouter(nested, fake.styles);
      layouters[nested] = child;
      stack.add((child, 0));
      continue;
    }
    final m = nested != null ? intrinsic[nested]! : fake.measure(cell);
    t.setIntrinsicWidths(i, m.min, m.max);
    stack.add((t, i + 1));
  }

  // Fase 2: larguras de cima para baixo, alturas de baixo para cima.
  final done = <TableBox, TableGeometry>{};
  final root = layouters[outer]!..resolveWidths(width);
  final stack2 = <(TableLayouter, int)>[(root, 0)];
  while (stack2.isNotEmpty) {
    final (t, i) = stack2.removeLast();
    if (i == t.cellCount) {
      done[t.table] = t.finish();
      continue;
    }
    final cell = t.cellAt(i);
    final nested = nestedOf(cell);
    if (nested != null && !done.containsKey(nested)) {
      stack2.add((t, i));
      stack2.add((layouters[nested]!..resolveWidths(t.cellContentWidth(i)), 0));
      continue;
    }
    t.setCellContentHeight(
      i,
      nested != null
          ? done[nested]!.height
          : fake.height(cell, t.cellContentWidth(i)),
    );
    stack2.add((t, i + 1));
  }
  return done[outer]!;
}
