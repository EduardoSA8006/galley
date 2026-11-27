// ignore_for_file: implementation_imports

/// Entrada e paginação dos benchmarks do modo `flutter-layout`, sem
/// `dart:ui`: o medidor vem de fora (o real em `benches.dart`, o falso nos
/// testes de `test/`).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

/// Família interna da Noto Serif registrada pelo app.
const String kBenchSerif = 'GalleyBenchSerif';

/// Palavras do capítulo grande.
const int kChapterWords = 100000;

/// Palavras do texto justificado e hifenizado.
const int kHyphenatedWords = 20000;

/// Palavras por parágrafo.
const int _wordsPerParagraph = 120;

/// Altura das páginas.
const double kPageHeight = 800;

/// Largura estreita (`flutter/relayout-width`, `flutter/hyphenated-justify`).
const double kNarrow = 360;

/// Largura padrão.
const double kWide = 412;

/// Orçamento do `flutter/steps-4ms`.
const int kStepBudgetMicros = 4000;

/// Orçamento de um passo que não deve parar por tempo.
const int kUnboundedBudget = 1 << 30;

/// [count] palavras pseudo-portuguesas determinísticas, separadas por
/// espaço (o mesmo gerador por sílabas dos testes do medidor real).
String pseudoWords(int count, {int seed = 7}) {
  const syllables = [
    'ra', 'te', 'mo', 'ca', 'li', 'do', 'su', 'pe', 'na', 'vi', //
    'ção', 'tro', 'men', 'gra', 'des', 'lho', 'ber', 'tu', 'fa', 'quei',
  ];
  var state = seed;
  int next(int bound) {
    state = (state * 1103515245 + 12345) & 0x7FFFFFFF;
    return state % bound;
  }

  final out = StringBuffer();
  for (var w = 0; w < count; w++) {
    if (w > 0) out.write(' ');
    final n = 1 + next(4);
    for (var s = 0; s < n; s++) {
      out.write(syllables[next(syllables.length)]);
    }
    if (next(12) == 0) out.write(',');
  }
  return out.toString();
}

/// XHTML de [words] palavras em parágrafos de [_wordsPerParagraph], com um
/// título a cada 20 parágrafos e a folha [css].
Uint8List chapterXhtml(int words, {String css = ''}) {
  final b = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR"><head>'
    '<title>Capítulo</title><style>p{margin:0 0 0.5em;text-indent:1.5em} '
    '$css</style></head><body>',
  );
  final paragraphs = (words / _wordsPerParagraph).ceil();
  for (var i = 0; i < paragraphs; i++) {
    if (i % 20 == 0) b.write('<h2>Parte ${i ~/ 20 + 1}</h2>');
    b.write('<p>${pseudoWords(_wordsPerParagraph, seed: i + 1)}</p>');
  }
  b.write('</body></html>');
  return Uint8List.fromList(utf8.encode(b.toString()));
}

/// Preferências: as famílias genéricas viram a Noto Serif registrada
/// (determinístico: nada de fontes do sistema).
const ReaderPreferences _prefs = ReaderPreferences(
  genericFamilies: {
    'serif': kBenchSerif,
    'sans-serif': kBenchSerif,
    'monospace': kBenchSerif,
  },
);

/// Capítulo estilizado de [xhtml].
ChapterInput styledChapter(Uint8List xhtml) {
  const env = StyleEnvironment(pageWidth: kWide, pageHeight: kPageHeight);
  final document = parseDocumentBytes(xhtml, path: 'OEBPS/capitulo.xhtml');
  final matched = matchDocument(
    BookStyleContext(resolve: (_) => null, bookKey: 'flutter-layout'),
    document,
    env,
  );
  if (matched.internalError != null) {
    throw StateError('erro interno no casamento: ${matched.internalError}');
  }
  final StyledDocument styled = restyle(matched, _prefs);
  if (styled.internalError != null) {
    throw StateError('erro interno no estilo: ${styled.internalError}');
  }
  return ChapterInput(document: document, styled: styled);
}

/// Configuração da página de largura [width].
LayoutConfig layoutConfig(double width) => LayoutConfig(
  viewportWidth: width,
  viewportHeight: kPageHeight,
  fonts: const FontContext(fallbackFamilies: [kBenchSerif]),
);

/// Paginador de um capítulo só com [measurer] e [clock].
BookPaginator benchPaginator(
  ChapterInput chapter, {
  required TextMeasurer measurer,
  required double width,
  required LayoutClock clock,
}) => BookPaginator(
  chapterCount: 1,
  provider: (_) async => chapter,
  measurer: measurer,
  config: layoutConfig(width),
  resources: (_) async => null,
  imageSizes: (_, _) async => const {},
  hyphenators: HyphenationCatalog.forLanguage,
  bookLanguage: 'pt-BR',
  clock: clock,
);

const DocumentPosition _origin = DocumentPosition(0, 0, 0);

/// Leva [p] ao fim com [budget] µs por passo; devolve o maior passo em µs.
Future<int> completePaginator(
  BookPaginator p, {
  int budget = kUnboundedBudget,
}) async {
  final watch = Stopwatch();
  var maxStep = 0;
  for (var steps = 0; ; steps++) {
    if (steps > 10000000) throw StateError('a paginação não termina');
    watch
      ..reset()
      ..start();
    final r = await p.step(target: _origin, budgetMicros: budget);
    watch.stop();
    if (watch.elapsedMicroseconds > maxStep) {
      maxStep = watch.elapsedMicroseconds;
    }
    if (r == LayoutStep.complete) return maxStep;
  }
}

/// Checksum do índice de páginas de [p]: o número de páginas e a posição
/// onde cada uma começa.
///
/// Só lê o índice (O(páginas), sem refazer nada) e é invariante ao
/// orçamento e ao tamanho dos pedaços de medição: as quebras não dependem
/// deles (F-17), mas o número de `TextLinesItem` por página depende (um
/// por pedaço), então os itens de pintura ficam de fora.
int indexChecksum(BookPaginator p) {
  final pages = p.index.length;
  if (pages == 0) throw StateError('o capítulo não paginou nenhuma página');
  var sum = pages;
  for (var n = 0; n < pages; n++) {
    final s = p.index.startOf(n);
    sum = (sum * 31 + s.node * 1009 + s.offset) & 0x3FFFFFFFFFFF;
  }
  return sum;
}
