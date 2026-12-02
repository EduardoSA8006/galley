// ignore_for_file: implementation_imports, invalid_use_of_internal_member

/// Benchmarks do modo `flutter-layout`: o paginador do Galley com o medidor
/// real ([FlutterTextMeasurer], `dart:ui`) e a Noto Serif embutida.
library;

import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart'
    show FakeClock;
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import 'paging.dart';

/// Resultado de uma iteração: o checksum (calculado por quem mede, **fora**
/// do cronômetro, a partir do índice já pronto) e, nos benchmarks com
/// orçamento, os estouros e o maior passo.
typedef IterationResult = ({
  int Function() checksum,
  int? overruns,
  int? maxStepMicros,
});

/// Um benchmark do app: [prepare] monta a entrada (fora da medição) e
/// devolve a iteração.
typedef FlutterBench = ({
  String id,
  Future<IterationResult> Function() Function() prepare,
});

BookPaginator _paginator(
  ChapterInput chapter, {
  required double width,
  required LayoutClock clock,
}) => benchPaginator(
  chapter,
  measurer: const FlutterTextMeasurer(),
  width: width,
  clock: clock,
);

/// Paginação inteira, sem orçamento (relógio parado: pedaço máximo).
Future<IterationResult> Function() _whole(ChapterInput chapter, double width) =>
    () async {
      final p = _paginator(chapter, width: width, clock: FakeClock());
      await completePaginator(p);
      return (
        checksum: () => indexChecksum(p),
        overruns: null,
        maxStepMicros: null,
      );
    };

/// Os benchmarks do app, em ordem.
final List<FlutterBench> flutterBenches = [
  (
    id: 'flutter/chapter-large',
    prepare: () => _whole(styledChapter(chapterXhtml(kChapterWords)), kWide),
  ),
  (
    id: 'flutter/relayout-width',
    prepare: () {
      final chapter = styledChapter(chapterXhtml(kChapterWords));
      return () async {
        final p = _paginator(chapter, width: kNarrow, clock: FakeClock());
        await completePaginator(p);
        // O índice em 360 px some no reconfigure: o checksum dele (só
        // aritmética sobre ~500 inícios de página, µs) fica no tempo.
        final narrow = indexChecksum(p);
        await p.reconfigureNow(
          config: layoutConfig(kWide),
          keep: const DocumentPosition(0, 0, 0),
        );
        await completePaginator(p);
        return (
          checksum: () => narrow * 31 + indexChecksum(p),
          overruns: null,
          maxStepMicros: null,
        );
      };
    },
  ),
  (
    id: 'flutter/hyphenated-justify',
    prepare: () => _whole(
      styledChapter(
        chapterXhtml(
          kHyphenatedWords,
          css: 'p{text-align:justify;hyphens:auto}',
        ),
      ),
      kNarrow,
    ),
  ),
  (
    id: 'flutter/steps-4ms',
    prepare: () {
      final chapter = styledChapter(chapterXhtml(kChapterWords));
      return () async {
        // Relógio real: o orçamento de 4 ms vale em tempo de parede, como
        // no app de leitura. O tamanho dos pedaços varia com o relógio, mas
        // as quebras não (F-17): o checksum do índice é o do chapter-large.
        final p = _paginator(chapter, width: kWide, clock: StopwatchClock());
        final maxStep = await completePaginator(p, budget: kStepBudgetMicros);
        return (
          checksum: () => indexChecksum(p),
          overruns: p.budgetOverruns,
          maxStepMicros: maxStep,
        );
      };
    },
  ),
];
