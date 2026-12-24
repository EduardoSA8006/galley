// ignore_for_file: implementation_imports, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member

/// Medição da vista da tabela ampliada (`GalleyTableView`): tempo até ela
/// ficar pronta, a pior unidade de trabalho, os quadros enquanto ela abre, se
/// move e troca de tema, e a memória. Uma tabela por processo.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/presentation/fragment/fragment_job.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show NoteLayoutKit, readerNoteKitOf, readerPaginatorOf, readerSchedulerOf;
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/table/galley_table_view.dart';
import 'package:galley/src/features/reader/presentation/table/reader_table.dart';

import 'paging.dart';
import 'render_benches.dart';
import 'render_book.dart';

/// O que a tabela de um caso tem: [words] palavras por célula, um link em cada
/// linha ([links]) e [around] palavras no resto do capítulo.
typedef _Shape = ({
  String name,
  int rows,
  int columns,
  int words,
  bool links,
  int around,
});

const List<_Shape> _shapes = [
  (name: '180x10', rows: 180, columns: 10, words: 3, links: false, around: 1),
  (name: '600x3', rows: 600, columns: 3, words: 8, links: false, around: 1),
  (name: '1800x1', rows: 1800, columns: 1, words: 12, links: false, around: 1),
  (name: '20x7', rows: 20, columns: 7, words: 6, links: false, around: 1),
  (
    name: '600x3-links',
    rows: 600,
    columns: 3,
    words: 8,
    links: true,
    around: 1,
  ),
  (
    name: '20x7-long-chapter',
    rows: 20,
    columns: 7,
    words: 6,
    links: false,
    around: 15000,
  ),
  (name: '6000x2', rows: 6000, columns: 2, words: 2, links: false, around: 1),
];

/// Os benchmarks da vista da tabela.
final List<RenderBench> tableViewBenches = [
  for (final shape in _shapes)
    (
      id: 'table_view/${shape.name}',
      run: (host, params) => _tableView(host, params, shape),
    ),
];

const Size _page = Size(412, 720);

const ReaderTheme _light = ReaderTheme(
  background: 0xFFFFFFFF,
  text: 0xFF000000,
  link: 0xFF0000EE,
);

const ReaderTheme _dark = ReaderTheme(
  background: 0xFF000000,
  text: 0xFFFFFFFF,
  link: 0xFF88AAFF,
);

String _chapter(_Shape shape) {
  final (name: _, :rows, :columns, :words, :links, :around) = shape;
  final b = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR"><head>'
    '<title>Tabela</title><style>td{padding:2px;border:1px solid #888}'
    '</style></head><body><p>${pseudoWords(around, seed: 7)}</p><table>',
  );
  for (var r = 0; r < rows; r++) {
    b.write('<tr>');
    for (var c = 0; c < columns; c++) {
      final text = pseudoWords(words, seed: r * columns + c + 1);
      b.write(
        links && c == 0
            ? '<td><a href="c1.xhtml">$text</a></td>'
            : '<td>$text</td>',
      );
    }
    b.write('</tr>');
  }
  b.write('</table><p>Depois.</p></body></html>');
  return '$b';
}

Element? _viewElement() {
  Element? found;
  void visit(Element e) {
    if (e.widget is GalleyTableView) found = e;
    if (found == null) e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return found;
}

RenderBox? _viewBox() => _viewElement()?.findRenderObject() as RenderBox?;

/// As faixas montadas na vista.
List<Element> _stripElements() {
  final found = <Element>[];
  void visit(Element e) {
    if (e.widget is GalleyPage) {
      found.add(e);
    } else {
      e.visitChildren(visit);
    }
  }

  _viewElement()?.visitChildren(visit);
  return found;
}

/// Quanto da tela, com a vista rolada em [y], tem faixa montada.
double _shownHeight(double y) {
  final view = _viewBox();
  var sum = 0.0;
  for (final e in _stripElements()) {
    final box = e.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final shown =
        math.min(top + box.size.height, y + _page.height) - math.max(top, y);
    if (shown > 0) sum += shown;
  }
  return sum;
}

Future<int> _rssKb() async {
  await Future<void>.delayed(const Duration(milliseconds: 300));
  return ProcessInfo.currentRss ~/ 1024;
}

Future<List<RenderMetric>> _tableView(
  RenderHost host,
  RenderParams params,
  _Shape shape,
) async {
  final id = 'table_view/${shape.name}';
  final metrics = <RenderMetric>[];
  void add(String name, num value, [String unit = 'us']) =>
      metrics.add((name: '$id/$name', value: value, unit: unit));

  final controller = GalleyController(
    layout: const GalleyLayout(fallbackFamilies: [kBenchSerif]),
    preferences: renderPreferences(_light),
  );
  final view = ValueNotifier<Widget?>(null);
  final transform = TransformationController();
  await host.mount(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox.fromSize(
          size: _page,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GalleyReader(controller: controller),
              ValueListenableBuilder<Widget?>(
                valueListenable: view,
                builder: (_, child, _) => child == null
                    ? const SizedBox.shrink()
                    : ColoredBox(
                        color: const Color(0xFFFFFFFF),
                        child: InteractiveViewer(
                          constrained: false,
                          transformationController: transform,
                          child: child,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Future<void> until(bool Function() done) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > params.timeout) throw TimeoutException(id);
      await host.tick();
    }
  }

  List<GalleyPage> strips() => [
    for (final e in _stripElements()) e.widget as GalleyPage,
  ];

  try {
    final book = await EpubBook.fromBytes(
      buildRenderBook([utf8.encode(_chapter(shape)), chapterXhtml(500)]),
    );
    unawaited(controller.open(book));
    await until(() => controller.value.status is ReaderReady);
    final kit = readerNoteKitOf(controller)!;
    final scheduler = readerSchedulerOf(controller)!;
    await until(() => readerPaginatorOf(controller)!.complete);

    final tree = (await kit.source.chapter(0)).document.tree;
    var node = 0;
    while (tree.kindOf(node) != NodeKind.element ||
        tree.localNameOf(node) != 'table') {
      node++;
    }

    final before = await _rssKb();
    scheduler.debugResetSliceStats();
    host.startFrames();
    final clock = Stopwatch()..start();
    view.value = GalleyTableView(
      controller: controller,
      table: ReaderTable(
        position: DocumentPosition(0, node, 0),
        naturalWidth: 0,
        isSqueezed: false,
      ),
    );
    await until(() => strips().isNotEmpty);
    add('ready', clock.elapsedMicroseconds);
    final opening = await host.stopFrames();
    add('strips', strips().length, 'count');
    add('width', strips().first.snapshot!.pageSize.width, 'px');
    add('open-worst-slice', scheduler.maxSliceMicros);
    add('open-worst-build', opening.map((f) => f.build).reduce(math.max));
    add('open-worst-raster', opening.map((f) => f.raster).reduce(math.max));
    final after = await _rssKb();
    add('rss-view', (after - before) * 1024, 'bytes');

    // Arrastar até o fim, um terço de tela por quadro.
    final height = _viewBox()!.size.height;
    var blank = 0;
    host.startFrames();
    for (var y = 0.0; y < height; y += _page.height / 3) {
      transform.value = Matrix4.translationValues(0, -y, 0);
      await host.frame();
      if (_shownHeight(y) < math.min(_page.height, height - y) - 1) blank++;
    }
    add('pan-blank-frames', blank, 'count');
    add('pan-frames', (height / (_page.height / 3)).ceil(), 'count');
    final pan = await host.stopFrames();
    add('pan-p90-build', percentile([for (final f in pan) f.build], 0.9));
    add('pan-worst-build', pan.map((f) => f.build).reduce(math.max));
    add('pan-worst-raster', pan.map((f) => f.raster).reduce(math.max));
    add('rss-after-pan', (await _rssKb() - before) * 1024, 'bytes');

    // Tema, com a vista aberta.
    final shown = strips().first.snapshot;
    scheduler.debugResetSliceStats();
    host.startFrames();
    clock.reset();
    controller.preferences = renderPreferences(_dark);
    await until(() => !identical(strips().first.snapshot, shown));
    add('theme', clock.elapsedMicroseconds);
    final theme = await host.stopFrames();
    add('theme-worst-slice', scheduler.maxSliceMicros);
    add('theme-worst-build', theme.map((f) => f.build).reduce(math.max));

    view.value = null;
    await host.frame();
    await _units(kit, node, add);
  } finally {
    controller.dispose();
  }
  return metrics;
}

/// O fragmento, a medida e o layout fora do agendador, uma unidade por vez.
Future<void> _units(
  NoteLayoutKit kit,
  int node,
  void Function(String name, num value, [String unit]) add,
) async {
  final clock = Stopwatch()..start();
  final rss = await _rssKb();
  clock.reset();
  final input = (await kit.source.tableFragment(0, node))!;
  add('fragment', clock.elapsedMicroseconds);
  add('rss-fragment', (await _rssKb() - rss) * 1024, 'bytes');

  final book = kit.targetConfig;
  LayoutConfig config(double width, [TableMeasures? measures]) => LayoutConfig(
    viewportWidth: width,
    viewportHeight: book.pageHeight,
    mode: ReadingMode.scroll,
    margins: const PageInsets.all(0),
    fonts: book.fonts,
    enlargedTable: EnlargedTable(pageWidth: book.pageWidth, measures: measures),
  );
  Future<T> worst<T>(String name, Future<(bool, T)> Function() unit) async {
    var max = 0;
    var total = 0;
    var units = 0;
    while (true) {
      clock.reset();
      final (done, value) = await unit();
      final spent = clock.elapsedMicroseconds;
      units++;
      total += spent;
      max = math.max(max, spent);
      if (done) {
        add('$name-units', units, 'count');
        add('$name-total', total);
        add('$name-worst-unit', max);
        add('$name-last-unit', spent);
        return value;
      }
    }
  }

  final measuring = kit.paginatorFor(input, 0, config(book.pageWidth));
  // A primeira chamada também carrega o capítulo (idiomas, fontes).
  final measures = (await worst('measure', () async {
    final m = await measuring.measureTable(budgetMicros: 1);
    return (m != null, m);
  }))!;
  measuring.dispose();

  final width = math.min(
    measures.max,
    math.max(measures.min, 2.5 * book.pageWidth),
  );
  final paginator = kit.paginatorFor(input, 0, config(width, measures));
  final layout = FragmentLayout(input, 0, width, paginator);
  await worst('layout', () async {
    final step = await paginator.step(
      target: const DocumentPosition(0, 0, 0),
      budgetMicros: 1,
    );
    return (step == LayoutStep.complete, null);
  });
  clock.reset();
  for (var i = 0; i < paginator.index.length; i++) {
    layout.pages.add(await paginator.page(i));
    layout.heights.add(paginator.scrollStripHeightOf(i));
  }
  clock.reset();
  while (layout.measureNext()) {}
  add('extent', clock.elapsedMicroseconds);
  layout.dispose();
}
