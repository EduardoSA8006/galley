// A tabela ampliada: as medidas das células antes do layout
// (`BookPaginator.measureTable`) e o que vale do CSS do livro nela
// (`LayoutConfig.enlargedTable`).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/memory_probe.dart' show TrackingMeasurer;

const String _css =
    'body{margin:0} table{border-spacing:0} '
    'td{padding:0;border:1px solid black}';

String _words(int n) => List.filled(n, 'aaaa').join(' ');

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
    imageSizes: (_, _) async => const {},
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
}
