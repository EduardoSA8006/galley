// ignore_for_file: implementation_imports, invalid_use_of_internal_member
//
// O verificador de conservação (`conservation.dart`) é `@internal` do
// pacote `galley`: fica em `lib/src` só para os testes do pacote e este
// modo usarem a mesma lógica (sem `dart:ui`). O uso fora do pacote é
// confinado a este arquivo — o aviso `invalid_use_of_internal_member` é
// silenciado só aqui, como o `implementation_imports` do resto do
// benchmark —, e nada dele chega à API pública (`galley.dart`).

import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/conservation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';

/// Largura da página do `wide` (a dos testes e dos benchmarks de layout).
const double kWidePageWidth = 448;

/// Altura da página do `wide`.
const double kWidePageHeight = 624;

/// Orçamento de um passo do `wide`: o paginador vai ao fim de cada
/// capítulo num passo só (o relógio é falso; o tempo não influi).
const int _unboundedBudgetMicros = 1 << 30;

/// Teto de passos do paginador por livro (guarda contra laço infinito).
const int _maxSteps = 10000000;

/// Um caso de perda de texto: o documento (capítulo) e o tipo. Sem trecho
/// do texto do livro: o relatório do CI é público.
final class WideCase {
  /// Cria o caso do documento [document] com o tipo [kind].
  const WideCase(this.document, this.kind);

  /// Caminho do documento no EPUB.
  final String document;

  /// Tipo: o `ConservationKind` da exceção (`textHole`, ...) ou
  /// [readingTextKind].
  final String kind;

  /// Tipo dos casos de texto de leitura fora das páginas.
  static const String readingTextKind = 'reading-text';

  @override
  bool operator ==(Object other) =>
      other is WideCase && other.document == document && other.kind == kind;

  @override
  int get hashCode => Object.hash(document, kind);

  @override
  String toString() => '$document $kind';
}

/// O que a paginação de um livro no `wide` produziu.
final class BookPagination {
  /// Cria o resultado.
  const BookPagination({
    required this.pages,
    this.chapters = 0,
    this.violations = 0,
    this.violatingChapters = 0,
    this.exceptions = 0,
    this.oversized = 0,
    this.textFailures = 0,
    this.exceptionCases = const [],
    this.textCases = const [],
  });

  /// Total de páginas do livro.
  final int pages;

  /// Capítulos conferidos pelo verificador de conservação.
  final int chapters;

  /// Falhas de conservação (algo visível sumiu ou se repetiu).
  final int violations;

  /// Capítulos com ao menos uma falha.
  final int violatingChapters;

  /// Faltas aceitas pelo verificador (corte de último recurso sob
  /// `layout.oversizedContent`, imagem ilegível sem `alt`).
  final int exceptions;

  /// Diagnósticos `layout.oversizedContent` do livro.
  final int oversized;

  /// Capítulos em que o texto do documento nas páginas difere do
  /// `ReadingText` (`textConserved`).
  final int textFailures;

  /// Uma entrada por exceção de conservação (vazio se o verificador
  /// injetado não informa os casos).
  final List<WideCase> exceptionCases;

  /// Uma entrada por capítulo de [textFailures].
  final List<WideCase> textCases;
}

/// Pagina [chapters] (os documentos do spine já estilizados) de [book];
/// [resources] são os recursos do manifest já lidos (fontes desofuscadas).
typedef BookPaginate = Future<BookPagination> Function(
  EpubBook book,
  List<ChapterInput> chapters,
  Map<String, Uint8List> resources,
);

/// Resultado da conferência de um capítulo: falhas, faltas aceitas e
/// falha de conservação do texto (0 ou 1: `textConserved`).
final class ChapterCheckResult {
  /// Cria o resultado; os casos são opcionais (verificadores de teste).
  const ChapterCheckResult({
    required this.violations,
    required this.exceptions,
    required this.textFailures,
    this.exceptionKinds = const [],
  });

  /// Falhas de conservação.
  final int violations;

  /// Faltas aceitas.
  final int exceptions;

  /// 1 se o texto de leitura não se conserva nas páginas.
  final int textFailures;

  /// O tipo (`ConservationKind.name`) de cada exceção.
  final List<String> exceptionKinds;
}

/// Confere o capítulo [chapter] paginado em [pages] (congeladas), com os
/// diagnósticos do layout dele ([diagnostics]).
typedef ChapterCheck = ChapterCheckResult Function(
  ChapterInput chapter,
  List<PageContent> pages,
  List<Diagnostic> diagnostics,
);

/// Conferência padrão: o verificador de conservação na página do `wide` e a
/// conservação do texto de leitura (`textConserved`) com o `ReadingText` do
/// capítulo (as notas ocultas saem dos dois lados: o estilizador do `wide`
/// as esconde pelo mesmo `linkPass`).
ChapterCheckResult conservationCheck(
  ChapterInput chapter,
  List<PageContent> pages,
  List<Diagnostic> diagnostics,
) {
  final report = checkConservation(
    tree: chapter.document.tree,
    styled: chapter.styled,
    pages: pages,
    diagnostics: diagnostics,
    documentPath: chapter.document.path,
    paragraphText: _frozenText,
    viewportWidth: kWidePageWidth,
    viewportHeight: kWidePageHeight,
  );
  final links = linkPass(chapter.document.tree, path: chapter.document.path);
  final reading = buildReadingText(
    0,
    chapter.document.tree,
    chapter.styled,
    links,
  );
  final text = textConserved(pages, reading, chapter.document.tree);
  return ChapterCheckResult(
    violations: report.violations.length,
    exceptions: report.exceptions.length,
    textFailures: text.ok ? 0 : 1,
    exceptionKinds: [for (final e in report.exceptions) e.kind.name],
  );
}

/// Paginador padrão do `wide`: `BookPaginator` com o medidor falso
/// ([measurer] troca, para testes), página [kWidePageWidth] ×
/// [kWidePageHeight] em `singlePage`, relógio falso, hifenização pelo
/// catálogo e `dc:language` como idioma de reserva.
///
/// Depois de paginar, percorre as páginas em ordem (cada uma congelada
/// enquanto está na janela de memória) e confere cada capítulo com o
/// verificador de conservação, com os diagnósticos do layout daquele
/// documento.
///
/// Um `layout.internalError` (na paginação ou ao refazer as páginas para
/// a conferência) lança [WideLayoutInternalError] (`crashed`). [check]
/// troca a conferência de cada capítulo (testes).
Future<BookPagination> paginateBook(
  EpubBook book,
  List<ChapterInput> chapters,
  Map<String, Uint8List> resources, {
  TextMeasurer? measurer,
  ChapterCheck check = conservationCheck,
}) async {
  final clock = FakeClock();
  final sink = CollectingDiagnosticSink();
  final languages = book.metadata.languages;
  final paginator = BookPaginator(
    chapterCount: chapters.length,
    provider: (i) async => chapters[i],
    measurer: measurer ?? FakeTextMeasurer(clock: clock),
    config: const LayoutConfig(
      viewportWidth: kWidePageWidth,
      viewportHeight: kWidePageHeight,
    ),
    resources: (p) async => resources[p],
    imageSizes: resolveImageSizes,
    bookLanguage: languages.isEmpty ? null : languages.first,
    hyphenators: HyphenationCatalog.forLanguage,
    sink: sink,
    clock: clock,
  );
  const origin = DocumentPosition(0, 0, 0);
  for (var steps = 0; ; steps++) {
    final r = await paginator.step(
      target: origin,
      budgetMicros: _unboundedBudgetMicros,
    );
    if (r == LayoutStep.complete) break;
    if (steps > _maxSteps) throw StateError('a paginação não termina');
  }
  void internalErrors() {
    for (final d in sink.diagnostics) {
      if (d.code == DiagnosticCodes.layoutInternalError) {
        throw WideLayoutInternalError(d.location ?? '', d.message);
      }
    }
  }

  internalErrors();
  var violations = 0;
  var violatingChapters = 0;
  var exceptions = 0;
  var checked = 0;
  var textFailures = 0;
  final exceptionCases = <WideCase>[];
  final textCases = <WideCase>[];
  final total = paginator.index.length;
  var n = 0;
  for (var c = 0; c < chapters.length; c++) {
    final pages = <PageContent>[];
    final frozen = Map<MeasuredParagraph, _Frozen>.identity();
    final count = paginator.index.pageCountOf(c);
    for (var k = 0; k < count && n < total; k++, n++) {
      paginator.memory.focus(n);
      pages.add(_freeze(await paginator.page(n), frozen));
    }
    internalErrors();
    final prefix = '${chapters[c].document.path}#';
    final r = check(chapters[c], pages, [
      for (final d in sink.diagnostics)
        if (d.location?.startsWith(prefix) ?? false) d,
    ]);
    checked++;
    violations += r.violations;
    if (r.violations > 0) violatingChapters++;
    exceptions += r.exceptions;
    textFailures += r.textFailures;
    final path = chapters[c].document.path;
    for (final k in r.exceptionKinds) {
      exceptionCases.add(WideCase(path, k));
    }
    if (r.textFailures > 0) {
      textCases.add(WideCase(path, WideCase.readingTextKind));
    }
  }
  return BookPagination(
    pages: total,
    chapters: checked,
    violations: violations,
    violatingChapters: violatingChapters,
    exceptions: exceptions,
    textFailures: textFailures,
    exceptionCases: exceptionCases,
    textCases: textCases,
    oversized: sink.diagnostics
        .where((d) => d.code == DiagnosticCodes.layoutOversizedContent)
        .length,
  );
}

/// O paginador emitiu `layout.internalError`: uma exceção inesperada no
/// layout (bug do Galley).
final class WideLayoutInternalError implements Exception {
  /// Cria o erro com o local e a mensagem do diagnóstico.
  const WideLayoutInternalError(this.location, this.message);

  /// `Diagnostic.location` do diagnóstico.
  final String location;

  /// `Diagnostic.message` do diagnóstico.
  final String message;

  @override
  String toString() =>
      'erro interno do Galley (layout.internalError) em $location: $message';
}

PageContent _freeze(PageContent page, Map<MeasuredParagraph, _Frozen> f) =>
    PageContent(
      paragraphs: [for (final m in page.paragraphs) f[m] ??= _Frozen(m)],
      sources: page.sources,
      items: page.items,
      positions: page.positions,
      clip: page.clip,
      start: page.start,
      styleEpoch: page.styleEpoch,
    );

String? _frozenText(MeasuredParagraph p) =>
    p is _Frozen ? p.text : fakeParagraphText(p);

/// Cópia da geometria (e do texto, no medidor falso) de um parágrafo: a
/// janela de memória descarta os parágrafos das páginas que ficam para
/// trás, e o verificador confere o capítulo inteiro de uma vez.
final class _Frozen implements MeasuredParagraph {
  _Frozen(MeasuredParagraph m)
    : width = m.width,
      height = m.height,
      lineCount = m.lineCount,
      _lines = [for (var i = 0; i < m.lineCount; i++) m.lineAt(i)],
      placeholderBoxes = List.of(m.placeholderBoxes),
      minIntrinsicWidth = m.minIntrinsicWidth,
      maxIntrinsicWidth = m.maxIntrinsicWidth,
      spec = m.spec,
      text = fakeParagraphText(m);

  final List<LineInfo> _lines;

  /// Texto do parágrafo (só no medidor falso).
  final String? text;

  @override
  final ParagraphSpec spec;

  // Só a geometria foi copiada: as consultas da pintura não valem aqui.
  @override
  int offsetAt(double x, double y) =>
      throw UnsupportedError('parágrafo congelado');

  @override
  List<LayoutRect> boxesFor(int start, int end) =>
      throw UnsupportedError('parágrafo congelado');

  @override
  List<LayoutRect> get paintedPlaceholderBoxes =>
      throw UnsupportedError('parágrafo congelado');

  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      throw UnsupportedError('parágrafo congelado');

  @override
  final double width;
  @override
  final double height;
  @override
  final int lineCount;
  @override
  final List<LayoutRect> placeholderBoxes;
  @override
  final double minIntrinsicWidth;
  @override
  final double maxIntrinsicWidth;

  @override
  LineInfo lineAt(int index) => _lines[index];

  @override
  int lineNumberAt(int offset) {
    var lo = 0;
    var hi = _lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_lines[mid].start <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  @override
  void dispose() {}
}
