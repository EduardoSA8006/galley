// A tabela ampliada: as medidas das células antes do layout
// (`BookPaginator.measureTable`) e o que vale do CSS do livro nela
// (`LayoutConfig.enlargedTable`).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/presentation/table/table_width.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/memory_probe.dart' show TrackingMeasurer;

const String _css =
    'body{margin:0} table{border-spacing:0} '
    'td{padding:0;border:1px solid black}';

String _words(int n) => List.filled(n, 'aaaa').join(' ');

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/larga.png': ImageSize(1800, 900),
  'OEBPS/text/foto.png': ImageSize(220, 150),
};

/// Conta os parágrafos medidos (não os refeitos em outra largura).
final class _CountingMeasurer implements TextMeasurer {
  _CountingMeasurer(this.inner);

  final TextMeasurer inner;
  final List<double> widths = [];

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    widths.add(width);
    return inner.layout(spec, width);
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) =>
      inner.relayout(previous, width);
}

/// A tabela `#t` de [body] como a vista a mostra.
final class _View {
  _View(String body, {String css = '', this.measurer, this.clock})
    : _chapter = chapter(body, css: '$_css $css');

  final TestChapter _chapter;
  final TextMeasurer? measurer;
  final FakeClock? clock;

  late final ChapterInput input = ChapterInput(
    document: _chapter.document,
    styled: _chapter.styled,
    boxes: buildTableBoxTree(
      _chapter.document,
      _chapter.styled,
      table: _chapter.document.tree.elementById('t')!,
      sink: const NullDiagnosticSink(),
    ),
  );

  BookPaginator paginator(double width, EnlargedTable table) => BookPaginator(
    chapterCount: 1,
    provider: (_) async => input,
    measurer: measurer ?? FakeTextMeasurer(),
    clock: clock,
    config: LayoutConfig(
      viewportWidth: width,
      viewportHeight: 5000,
      mode: ReadingMode.scroll,
      margins: const PageInsets.all(0),
      enlargedTable: table,
    ),
    resources: (_) async => null,
    imageSizes: (paths, _) async => {for (final p in paths) p: _sizes[p]},
  );

  /// Mede as células com fatias de [budget] µs; conta em [slices].
  Future<TableMeasures> measure({int budget = 1 << 30}) async {
    final p = paginator(340, const EnlargedTable(pageWidth: 340));
    addTearDown(p.dispose);
    slices = 0;
    while (true) {
      slices++;
      final m = await p.measureTable(budgetMicros: budget);
      if (m != null) return m;
    }
  }

  int slices = 0;

  /// As caixas das células na largura [width], na ordem do documento.
  Future<List<LayoutRect>> cells(double width, {bool measured = true}) async {
    final p = paginator(
      width,
      EnlargedTable(
        pageWidth: 340,
        measures: measured ? await measure() : null,
      ),
    );
    addTearDown(p.dispose);
    while (await p.step(target: const DocumentPosition(0, 0, 0)) !=
        LayoutStep.complete) {}
    final tree = _chapter.document.tree;
    return [
      for (var i = 0; i < p.index.length; i++)
        for (final item in (await p.page(i)).items)
          if (item is BoxDecorationItem && tree.localNameOf(item.node) == 'td')
            item.rect,
    ];
  }

  Future<List<double>> widths(double width) async => [
    for (final r in await cells(width)) r.width,
  ];
}

/// Uma linha com uma frase de [a] e outra de [b] palavras.
String _table(int a, int b, {String attributes = '', String cols = ''}) =>
    '<table id="t" $attributes>$cols'
    '<tr><td>${_words(a)}</td><td>${_words(b)}</td></tr></table>';

void main() {
  test('medidas: a maior palavra e a linha inteira, com as bordas', () async {
    final m = await _View(_table(10, 4)).measure();
    // 8 px por letra; 10 palavras com espaços: 49 letras.
    expect(m.min, 2 * (32 + 2));
    expect(m.max, 49 * 8 + 19 * 8 + 4);
    expect(m.text, hasLength(2));
  });

  test('uma caixa de texto por fatia, com o relógio apertado', () async {
    final clock = FakeClock();
    final view = _View(
      '<table id="t">${'<tr><td>aaaa</td><td>b</td></tr>' * 20}</table>',
      measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1000),
      clock: clock,
    );
    await view.measure(budget: 1);
    expect(view.slices, greaterThanOrEqualTo(40));
  });

  test('o layout usa as medidas: nenhuma célula é medida de novo', () async {
    final measurer = _CountingMeasurer(FakeTextMeasurer());
    final view = _View(_table(10, 4), measurer: measurer);
    final measures = await view.measure();
    expect(measurer.widths, everyElement(double.infinity));
    measurer.widths.clear();
    final p = view.paginator(
      600,
      EnlargedTable(pageWidth: 340, measures: measures),
    );
    addTearDown(p.dispose);
    while (await p.step(target: const DocumentPosition(0, 0, 0)) !=
        LayoutStep.complete) {}
    expect(measurer.widths, isNot(contains(double.infinity)));
  });

  test('medir não deixa parágrafo vivo', () async {
    final measurer = TrackingMeasurer(FakeTextMeasurer());
    await _View(_table(10, 4), measurer: measurer).measure();
    expect(measurer.live, 0);
  });

  group('do CSS do livro', () {
    late List<LayoutRect> plain;

    setUp(() async {
      plain = await _View(_table(30, 10)).cells(500);
      expect(plain, hasLength(2));
    });

    for (final (name, css) in [
      ('width em %', '#t{width:50%}'),
      ('width em px', '#t{width:200px}'),
      ('max-width', '#t{max-width:50%}'),
      ('min-width', '#t{min-width:2000px}'),
      ('margens', '#t{margin:30px 25%}'),
      ('margem negativa', '#t{margin:-9px -40px}'),
      ('table-layout: fixed', '#t{table-layout:fixed;width:100px}'),
      ('float', '#t{float:right}'),
      ('inline-table', '#t{display:inline-table}'),
      ('width da célula em px', 'td{width:50px}'),
    ]) {
      test('não vale: $name', () async {
        expect(await _View(_table(30, 10), css: css).cells(500), plain);
      });
    }

    test('não vale: width da coluna em px, no estilo e no atributo', () async {
      for (final cols in [
        '<colgroup><col style="width:50px"/><col/></colgroup>',
        '<colgroup><col width="50"/><col width="400"/></colgroup>',
      ]) {
        final view = _View(_table(30, 10, cols: cols));
        expect(await view.cells(500), plain, reason: cols);
      }
    });

    test('vale na tabela de dentro: o width em px dela', () async {
      const inner = '<table style="width:200px"><tr><td>a</td></tr></table>';
      final view = _View(
        '<table id="t"><tr><td>$inner</td><td>${_words(3)}</td></tr></table>',
      );
      final widths = await view.widths(600);
      expect(widths, contains(200));
      final m = await view.measure();
      expect(m.min, 200 + 2 + 32 + 2);
    });

    test('vw é da página do livro, não da vista', () async {
      final view = _View(_table(1, 1), css: 'td{padding-left:10vw}');
      expect(await view.widths(900), [32 + 2 + 34, 32 + 2 + 34]);
    });
  });

  group('imagem na célula pede no máximo a largura da página;', () {
    String row(String cell) =>
        '<table id="t"><tr><td>$cell</td><td>${_words(25)}</td></tr></table>';

    for (final (name, cell) in [
      ('em linha', '<img src="larga.png" alt=""/>'),
      ('em bloco', '<img src="larga.png" alt="" style="display:block"/>'),
      ('com texto', 'aa <img src="larga.png" alt=""/> bb'),
      ('float', '<img src="larga.png" alt="" style="float:left"/>'),
      ('com width', '<img src="foto.png" alt="" style="width:1800px"/>'),
      (
        'em tabela de dentro',
        '<table><tr><td><img src="larga.png" alt=""/></td></tr></table>',
      ),
    ]) {
      test('mais larga que ela: $name', () async {
        final m = await _View(row(cell)).measure();
        // A imagem, a palavra e as bordas das células (e da de dentro).
        expect(m.min, inInclusiveRange(340 + 32 + 4, 340 + 32 + 6));
        final view = tableViewWidth(
          page: 340,
          area: 340,
          min: m.min,
          max: m.max,
        );
        expect(view, 850);
        final [image, text] = [
          for (final w in await _View(row(cell)).widths(view))
            if (w != 340 + 2) w,
        ].sublist(0, 2);
        expect(image + text, closeTo(850, 1));
        // Bem mais que uma palavra (32 px) por linha.
        expect(text, greaterThan(200));
      });
    }

    test('menor que ela: a largura toda', () async {
      final m = await _View(row('<img src="foto.png" alt=""/>')).measure();
      expect(m.min, 220 + 32 + 4);
    });
  });

  test('o % de célula e de coluna vale, sobre a largura da vista', () async {
    for (final (name, cols, css) in [
      ('célula', '', 'td:first-child{width:40%}'),
      ('coluna', '<col><col>', 'col:first-child{width:40%}'),
      ('atributo da coluna', '<col width="40%"><col>', ''),
      ('com px na outra', '<col width="40%"><col width="50">', ''),
    ]) {
      final w = await _View(_table(10, 40, cols: cols), css: css).widths(600);
      expect(w.first, closeTo(240, 0.5), reason: name);
      expect(w.last, closeTo(360, 0.5), reason: name);
    }
  });

  test('sem as medidas, o layout é o mesmo', () async {
    final body =
        '<table id="t" style="table-layout:fixed;width:90px">'
        '<tr><td rowspan="2">${_words(12)}</td><td colspan="2">${_words(5)}'
        '</td></tr><tr><td>${_words(2)}</td><td><ul><li>${_words(7)}</li>'
        '</ul></td></tr></table>';
    for (final width in [200.0, 340.0, 600.0, 850.0]) {
      expect(
        await _View(body).cells(width),
        await _View(body).cells(width, measured: false),
        reason: '$width',
      );
    }
  });

  test(
    'mais estreita que a vista: no meio, com a largura do conteúdo',
    () async {
      final rects = await _View(_table(2, 2)).cells(340);
      const cell = 9 * 8 + 2;
      expect([for (final r in rects) r.width], [cell, cell]);
      expect(rects.first.left, (340 - 2 * cell) / 2);
    },
  );

  test('largura natural: nenhuma linha quebra', () async {
    final view = _View(_table(23, 11));
    final m = await view.measure();
    final rects = await view.cells(m.max);
    expect(rects.first.height, closeTo(19.2 + 2, 0.01));
  });

  group('tabela feita para travar o leitor: o trabalho cresce com o tamanho, '
      'não mais que ele;', () {
    /// Medidas de texto, passos e caixas olhadas para ceder padding, com um
    /// parágrafo por fatia, na largura [limit] (`null`: a da vista).
    Future<({int texts, int steps, int visits})> work(
      String body, {
      double? limit,
    }) async {
      final measurer = _CountingMeasurer(FakeTextMeasurer());
      final view = _View(body, css: 'td{padding:0 21px}', measurer: measurer);
      TableLayouter.debugOverhangVisits = 0;
      var steps = 0;
      final measuring = view.paginator(
        340,
        const EnlargedTable(pageWidth: 340),
      );
      TableMeasures? m;
      while (m == null) {
        m = await measuring.measureTable(budgetMicros: 1);
        steps++;
      }
      measuring.dispose();
      final p = view.paginator(
        limit ?? math.max(m.min, 850),
        EnlargedTable(pageWidth: 340, measures: m),
      );
      while (await p.step(
            target: const DocumentPosition(0, 0, 0),
            budgetMicros: 1,
          ) !=
          LayoutStep.complete) {
        steps++;
      }
      expect(p.index.length, greaterThan(0));
      p.dispose();
      return (
        texts: measurer.widths.length,
        steps: steps,
        visits: TableLayouter.debugOverhangVisits,
      );
    }

    for (final (name, shape) in [
      ('uma célula', '<table><tr><td>@</td></tr></table>'),
      ('duas células', '<table><tr><td>a</td><td>@</td></tr></table>'),
      ('título', '<table><caption>@</caption><tr><td>aaaa</td></tr></table>'),
      (
        'colspan',
        '<table><tr><td>a</td><td>b</td></tr>'
            '<tr><td colspan="2">@</td></tr></table>',
      ),
      (
        'float',
        '<table><tr><td><div style="float:left">@</div></td></tr></table>',
      ),
      (
        'inline-block',
        '<table><tr><td>a <span style="display:inline-block">@</span></td>'
            '</tr></table>',
      ),
    ]) {
      test('tabelas uma dentro da outra: $name', () async {
        final [open, close] = shape.split('@');
        // Raso primeiro: o que dobra por nível falha aqui, sem travar.
        for (final depth in [14, 200, 600]) {
          final body = '${open * depth}${'a' * 60}${close * depth}'
              .replaceFirst('<table', '<table id="t"');
          for (final limit in [null, 300.0]) {
            final w = await work(body, limit: limit);
            printOnFailure('$depth, $limit: $w');
            expect(w.texts / depth, lessThan(8));
            expect(w.steps / depth, lessThan(40));
            expect(w.visits / depth, lessThan(100));
          }
        }
      });
    }

    test('milhares de células', () async {
      for (final (name, body, cells) in [
        for (final n in [500, 8000])
          ('$n linhas', '<tr><td>a</td><td>bb cc</td></tr>' * n, 2 * n),
        ('1.000 colunas', '<tr>${'<td>a b</td>' * 1000}</tr>', 1000),
        (
          'rowspan',
          '<tr><td rowspan="9000">a</td><td>b</td></tr>' * 1000,
          2000,
        ),
        (
          'colspan',
          [for (var i = 1; i <= 1000; i++) '<tr><td colspan="$i">a</td></tr>']
              .join(),
          1000,
        ),
      ]) {
        for (final limit in [null, 300.0]) {
          final w = await work('<table id="t">$body</table>', limit: limit);
          printOnFailure('$name, $limit: $w');
          expect(w.texts, lessThanOrEqualTo(3 * cells), reason: name);
          expect(w.steps, lessThan(8 * cells + 50), reason: name);
          expect(w.visits, lessThanOrEqualTo(4 * cells), reason: name);
        }
      }
    });
  });
}
