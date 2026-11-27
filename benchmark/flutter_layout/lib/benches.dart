// ignore_for_file: implementation_imports

/// Benchmarks do modo `flutter-layout`: o paginador do Galley com o medidor
/// real ([FlutterTextMeasurer], `dart:ui`) e a Noto Serif embutida.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart'
    show FakeClock;
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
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
const double _pageHeight = 800;

/// Larguras do `flutter/relayout-width` (a primeira é a dos demais).
const double _narrow = 360;
const double _wide = 412;

/// Orçamento do `flutter/steps-4ms`.
const int kStepBudgetMicros = 4000;

/// Orçamento de um passo que não deve parar por tempo.
const int _unbounded = 1 << 30;

/// Resultado de uma iteração: o checksum (determinístico) e, nos
/// benchmarks com orçamento, os estouros e o maior passo.
typedef IterationResult = ({int checksum, int? overruns, int? maxStepMicros});

/// Um benchmark do app: [prepare] monta a entrada (fora da medição) e
/// devolve a iteração.
typedef FlutterBench = ({
  String id,
  Future<IterationResult> Function() Function() prepare,
});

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
  const env = StyleEnvironment(pageWidth: _wide, pageHeight: _pageHeight);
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

LayoutConfig _config(double width) => LayoutConfig(
  viewportWidth: width,
  viewportHeight: _pageHeight,
  fonts: const FontContext(fallbackFamilies: [kBenchSerif]),
);

BookPaginator _paginator(
  ChapterInput chapter, {
  required double width,
  required LayoutClock clock,
}) => BookPaginator(
  chapterCount: 1,
  provider: (_) async => chapter,
  measurer: const FlutterTextMeasurer(),
  config: _config(width),
  resources: (_) async => null,
  imageSizes: (_, _) async => const {},
  hyphenators: HyphenationCatalog.forLanguage,
  bookLanguage: 'pt-BR',
  clock: clock,
);

const DocumentPosition _origin = DocumentPosition(0, 0, 0);

/// Leva [p] ao fim; devolve o maior passo em µs (com [timed]).
Future<int> _complete(
  BookPaginator p, {
  int budget = _unbounded,
  bool timed = false,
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
    if (timed && watch.elapsedMicroseconds > maxStep) {
      maxStep = watch.elapsedMicroseconds;
    }
    if (r == LayoutStep.complete) return maxStep;
  }
}

/// Soma de páginas, itens e linhas do índice de [p] (determinística).
Future<int> _checksum(BookPaginator p) async {
  final pages = p.index.length;
  if (pages == 0) throw StateError('o capítulo não paginou nenhuma página');
  var sum = pages * 7;
  for (var n = 0; n < pages; n++) {
    final content = await p.page(n);
    sum += content.items.length;
    for (final item in content.items) {
      if (item is TextLinesItem) sum += item.lineCount;
    }
  }
  return sum;
}

/// Os benchmarks do app, em ordem.
final List<FlutterBench> flutterBenches = [
  (
    id: 'flutter/chapter-large',
    prepare: () {
      final chapter = styledChapter(chapterXhtml(kChapterWords));
      return () async {
        final p = _paginator(chapter, width: _wide, clock: FakeClock());
        await _complete(p);
        return (
          checksum: await _checksum(p),
          overruns: null,
          maxStepMicros: null,
        );
      };
    },
  ),
  (
    id: 'flutter/relayout-width',
    prepare: () {
      final chapter = styledChapter(chapterXhtml(kChapterWords));
      return () async {
        final p = _paginator(chapter, width: _narrow, clock: FakeClock());
        await _complete(p);
        var sum = await _checksum(p);
        await p.reconfigure(config: _config(_wide), keep: _origin);
        await _complete(p);
        sum = sum * 31 + await _checksum(p);
        return (checksum: sum, overruns: null, maxStepMicros: null);
      };
    },
  ),
  (
    id: 'flutter/hyphenated-justify',
    prepare: () {
      final chapter = styledChapter(
        chapterXhtml(
          kHyphenatedWords,
          css: 'p{text-align:justify;hyphens:auto}',
        ),
      );
      return () async {
        final p = _paginator(chapter, width: _narrow, clock: FakeClock());
        await _complete(p);
        return (
          checksum: await _checksum(p),
          overruns: null,
          maxStepMicros: null,
        );
      };
    },
  ),
  (
    id: 'flutter/steps-4ms',
    prepare: () {
      final chapter = styledChapter(chapterXhtml(kChapterWords));
      return () async {
        // Relógio real: o orçamento de 4 ms vale em tempo de parede, como
        // no app de leitura. As quebras não dependem do orçamento (F-17),
        // então o checksum continua determinístico.
        final p = _paginator(chapter, width: _wide, clock: StopwatchClock());
        final maxStep = await _complete(
          p,
          budget: kStepBudgetMicros,
          timed: true,
        );
        return (
          checksum: await _checksum(p),
          overruns: p.budgetOverruns,
          maxStepMicros: maxStep,
        );
      };
    },
  ),
];
