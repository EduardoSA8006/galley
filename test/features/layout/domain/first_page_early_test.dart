// D4 (fluidez da rolagem, PR 5): a 1ª página de um capítulo longo entra no
// índice cedo, com um custo da ordem das medições dos parágrafos dela, não
// depois de ~35% do capítulo medido.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/data/hyphenator_pool.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/paginator_factory.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/counting_measurer.dart';
import '../../../support/layout_fixture.dart'
    show kLayoutTestEnvironment, wordsForLines;
import '../../../support/reader_fixture.dart';

void main() {
  late EpubBook book;
  late InProcessChapterSource source;
  late FakeClock clock;
  late CountingMeasurer measurer;
  late BookPaginator paginator;

  setUp(() async {
    // 1 capítulo de 1.500 <p> de 40 palavras (60.000 palavras), com a folha
    // padrão (o body com a margem do UA, como num livro real).
    book = await readerBook(
      chapters: 1,
      body: (_) => List.filled(1500, '<p>${wordsForLines(4)}</p>').join(),
    );
    source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
    clock = FakeClock();
    measurer = CountingMeasurer(clock: clock, microsPerChar: 1);
    paginator = buildPaginator(
      book: book,
      source: source,
      pool: HyphenatorPool(
        build: (key) async => HyphenationCatalog.buildForKey(key),
      ),
      config: const LayoutConfig(viewportWidth: 448, viewportHeight: 624),
      measurer: measurer,
      priorityOf: (_) => ChapterPriority.target,
      clock: clock,
    );
  });

  tearDown(() async {
    await source.dispose();
    await book.close();
  });

  test('paginado: a 1ª página entra no índice com ≤ 2× as medições dos '
      'parágrafos dela (60.000 palavras, medidor falso)', () async {
    // Passos de 1.000 µs no FakeClock.
    // Teto: hoje a 1ª página sai em 377 passos; sem ela em 2.000, falha
    // com mensagem em vez de travar até o timeout.
    const maxSteps = 2000;
    var callsAtFirst = -1;
    for (var steps = 0; callsAtFirst < 0; steps++) {
      if (steps >= maxSteps) fail('sem 1ª página em $maxSteps passos');
      await paginator.step(
        target: const DocumentPosition(0, 0, 0),
        budgetMicros: 1000,
      );
      if (paginator.index.pageCountOf(0) >= 1) callsAtFirst = measurer.calls;
    }
    final first = await paginator.page(0);
    expect(
      callsAtFirst,
      lessThanOrEqualTo(2 * first.paragraphs.length),
      reason: 'medições até a 1ª página: $callsAtFirst',
    );
  }, skip: 'até a correção do PR 5');
}
