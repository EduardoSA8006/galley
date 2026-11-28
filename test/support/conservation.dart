// Verificador de conservação de elementos (Task 21) para os testes: nenhum
// elemento visível pode sumir do layout.
//
// A lógica vive em `lib/src/features/layout/domain/conservation.dart` (sem
// `dart:ui`, importável pelo pacote de benchmark — o modo `wide` e o job de
// PR da Task 20 usam a mesma função nos 300 livros). Aqui ficam o
// reexporte e atalhos para paginar um `TestChapter` com o medidor falso.
//
// Uso nas Tasks 12/13/18/20:
//
//   final r = checkConservation(
//     tree: document.tree,
//     styled: styled,
//     pages: pages,               // todas as páginas do capítulo, em ordem
//     diagnostics: diagnostics,   // os do layout deste capítulo
//     documentPath: document.path,
//   );
//   expect(r.violations, isEmpty, reason: r.describe());
//
// Com o medidor real, passe `paragraphText: null` (o texto gerado não é
// conferido) ou uma função que leia o texto do parágrafo.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/box_builder.dart';
import 'package:galley/src/features/layout/domain/conservation.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import 'layout_fixture.dart';

export 'package:galley/src/features/layout/domain/conservation.dart';

/// Páginas e diagnósticos de um capítulo paginado.
typedef PaginatedChapter = ({
  List<PageContent> pages,
  List<Diagnostic> diagnostics,
  int work,
});

/// Pagina [document] estilizado por [styled] com o medidor falso, em
/// [width] × [height] (padrão: a página dos testes), com os tamanhos de
/// imagem [imageSizes] (sem ele, toda imagem da árvore de caixas mede
/// 120 × 80).
PaginatedChapter paginate(
  ParsedDocument document,
  StyledDocument styled, {
  double width = kTestContentWidth,
  double height = kTestContentHeight,
  Map<String, ImageSize?>? imageSizes,
  int chunkChars = 1500,
}) {
  final sink = CollectingDiagnosticSink();
  final boxes = buildBoxTree(document, styled, sink: sink);
  final flow = FlowLayouter(
    boxes,
    document,
    styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes:
          imageSizes ??
          {for (final p in boxes.imagePaths) p: const ImageSize(120, 80)},
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      chunkChars: chunkChars,
    ),
    spineIndex: 0,
    contentWidth: width,
    fragmentainerHeight: height,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    if (guard > 100000) throw StateError('o fluxo não termina');
    final step = flow.step();
    if (step is FlowPage) pages.add(step.page);
    if (step is FlowEnd) break;
  }
  return (
    pages: pages,
    diagnostics: List.of(sink.diagnostics),
    work: layoutWork(flow, pages),
  );
}

/// Trabalho determinístico de um layout: as unidades de [flow], as linhas
/// pintadas e as páginas de [pages] (o custo cresce com elas; independe da
/// máquina).
int layoutWork(FlowLayouter flow, List<PageContent> pages) {
  var lines = 0;
  for (final p in pages) {
    for (final item in p.items) {
      if (item is TextLinesItem) lines += item.lineCount;
    }
  }
  return flow.workUnits + lines + pages.length;
}

/// [checkConservation] do capítulo [c] com [pages] e [diagnostics].
ConservationReport conservationOf(
  TestChapter c,
  List<PageContent> pages,
  List<Diagnostic> diagnostics,
) => checkConservation(
  tree: c.document.tree,
  styled: c.styled,
  pages: pages,
  diagnostics: diagnostics,
  documentPath: c.document.path,
);

/// Falha o teste se [report] tem violações.
void expectConserved(ConservationReport report, {String context = ''}) {
  expect(
    report.violations,
    isEmpty,
    reason: '${context.isEmpty ? '' : '$context: '}${report.describe()}',
  );
}
