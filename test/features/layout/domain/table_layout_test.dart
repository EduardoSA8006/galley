import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

import '../../../support/layout_fixture.dart';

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

/// Medidas das células de [c] com o medidor falso (corpo de 16 px).
final class _Fake {
  _Fake(this.c);

  final TestChapter c;
  final FakeTextMeasurer measurer = FakeTextMeasurer();

  TableStyles get styles =>
      TableStyles(c.styled, viewportWidth: 448, viewportHeight: 624);

  ({double min, double max}) measure(TableCellBox cell) {
    final text = _cellText(c, cell);
    if (text.isEmpty) return (min: 0, max: 0);
    final p = measurer.layout(plainParagraph(text), 1e9);
    return (min: p.minIntrinsicWidth, max: p.maxIntrinsicWidth);
  }

  double height(BlockBox cell, double width) {
    final text = _cellText(c, cell);
    if (text.isEmpty) return 0;
    return measurer.layout(plainParagraph(text), width).height;
  }

  /// Caixas de linha `(top, bottom)` das células da linha [row] de
  /// [g], relativas ao topo da linha.
  List<double> rowCuts(TableGeometry g, int row) {
    final lines = <(double, double)>[];
    for (var i = 0; i < g.cells.length; i++) {
      if (g.cellRows[i] != row) continue;
      final text = _cellText(c, g.cells[i]);
      if (text.isEmpty) continue;
      final content = g.contentRects[i];
      final p = measurer.layout(plainParagraph(text), content.width);
      final dy = content.top - g.rowTops[row];
      for (var k = 0; k < p.lineCount; k++) {
        final line = p.lineAt(k);
        lines.add((dy + line.top, dy + line.top + line.height));
      }
    }
    return safeRowCuts(lines);
  }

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

/// Fragmenta [g] em páginas de [page] px, cada uma começando no topo.
List<double> _slices(TableFragmenter f, {double page = kTestContentHeight}) {
  final ends = <double>[];
  var guard = 0;
  while (!f.done) {
    ends.add(f.next(page, atTop: true));
    if (++guard > 10000) fail('sem progresso');
  }
  return ends;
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

    test('auto: soma dos min maior que o disponível transborda', () {
      final g = _layout(
        '<table><tr><td>${'a' * 30}</td><td>${'b' * 30}</td></tr></table>',
      );
      expect(g.columnWidths, [240, 240]);
      expect(g.width, 480);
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
      final f = TableFragmenter(
        g,
        rowCuts: (row) => fake.rowCuts(g, row),
        sink: sink,
      );
      final ends = _slices(f);
      expect(ends, hasLength(4));
      for (final end in ends) {
        // Todo corte cai numa fronteira de linha (nenhuma dividida).
        expect(
          [...g.rowTops, g.height].any((y) => (y - end).abs() < 0.01),
          isTrue,
          reason: 'corte em $end',
        );
      }
      expect(ends.last, closeTo(g.height, 1e-9));
      expect(sink.diagnostics, isEmpty);
    });

    test('linha que não cabe no espaço restante vai inteira', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(3)}</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final f = TableFragmenter(g, rowCuts: (row) => fake.rowCuts(g, row));
      expect(f.next(40, atTop: false), 0);
      expect(f.next(576, atTop: true), closeTo(57.6, 1e-9));
      expect(f.done, isTrue);
    });

    test('linha maior que a página corta entre linhas de texto', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(40)}</td><td>a</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final sink = CollectingDiagnosticSink();
      final f = TableFragmenter(
        g,
        rowCuts: (row) => fake.rowCuts(g, row),
        sink: sink,
      );
      final ends = _slices(f);
      final line = 19.2;
      expect(ends, hasLength(2));
      // Corte numa fronteira de linha de texto (≤ 576).
      final k = ends.first / line;
      expect((k - k.round()).abs(), lessThan(1e-6));
      expect(ends.first, lessThanOrEqualTo(576.01));
      expect(ends.last, closeTo(g.height, 1e-9));
      expect(sink.diagnostics.map((d) => d.code), [
        DiagnosticCodes.layoutOversizedContent,
      ]);
    });

    test('sem corte seguro: corta no limite e avança', () {
      final c = chapter(
        '<table><tr><td>${wordsForLines(40)}</td></tr></table>',
        css: _css,
      );
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      final f = TableFragmenter(g, rowCuts: (_) => const []);
      expect(_slices(f, page: 100), hasLength(8));
    });

    test('safeRowCuts descarta cortes que atravessam outra linha', () {
      expect(safeRowCuts([(0, 10), (10, 20), (0, 15), (15, 30), (20, 30)]), [
        30,
      ]);
      expect(safeRowCuts([(0, 10), (10, 20), (0, 20)]), [20]);
      expect(safeRowCuts([(0, 10), (10, 20), (0, 10)]), [10, 20]);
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

    test('tabela sem células', () {
      final c = chapter('<table><tr></tr></table>', css: _css);
      final fake = _Fake(c);
      final g = fake.layout(_firstTable(c), 400);
      expect(g.columnWidths, isEmpty);
      expect(g.cellRects, isEmpty);
      expect(TableFragmenter(g, rowCuts: (_) => const []).done, isTrue);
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
