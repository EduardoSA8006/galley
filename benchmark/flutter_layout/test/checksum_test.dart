// ignore_for_file: implementation_imports

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley_flutter_layout/paging.dart';

/// Páginas e checksum de [words] palavras paginadas com orçamento [budget]
/// e custo simulado [microsPerChar] (o relógio falso anda com a medição,
/// então o tamanho dos pedaços muda com o custo, como com o relógio real).
Future<(int, int)> _run(
  int words, {
  required int budget,
  required double microsPerChar,
}) async {
  final chapter = styledChapter(chapterXhtml(words));
  final clock = FakeClock();
  final p = benchPaginator(
    chapter,
    measurer: FakeTextMeasurer(clock: clock, microsPerChar: microsPerChar),
    width: kWide,
    clock: clock,
  );
  await completePaginator(p, budget: budget);
  return (p.index.length, indexChecksum(p));
}

void main() {
  test('o checksum do índice não depende do orçamento nem do custo', () async {
    // Sem orçamento: pedaço máximo.
    final (pages, reference) = await _run(
      20000,
      budget: kUnboundedBudget,
      microsPerChar: 0,
    );
    expect(pages, greaterThan(20));
    // Com 4 ms e custos de 0 a 10 µs por caractere, o pedaço vai do máximo
    // a menos que um parágrafo (o número de TextLinesItem muda: a revisão
    // da Task 19 viu o checksum antigo mudar a partir de 5 µs).
    for (final cost in [0.0, 1.0, 3.0, 5.0, 10.0]) {
      final (n, sum) = await _run(
        20000,
        budget: kStepBudgetMicros,
        microsPerChar: cost,
      );
      expect(n, pages, reason: 'páginas com $cost µs/caractere');
      expect(sum, reference, reason: 'checksum com $cost µs/caractere');
    }
  });

  test('o checksum distingue quebras diferentes', () async {
    final chapter = styledChapter(chapterXhtml(5000));
    Future<int> at(double width) async {
      final p = benchPaginator(
        chapter,
        measurer: FakeTextMeasurer(),
        width: width,
        clock: FakeClock(),
      );
      await completePaginator(p);
      return indexChecksum(p);
    }

    expect(await at(kNarrow), isNot(await at(kWide)));
  });
}
