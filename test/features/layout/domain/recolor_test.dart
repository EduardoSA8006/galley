// Spec SP6 §8.14.5: caminho "só cor" do paginador — tema novo sem
// repaginar nem medir (Task 12).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart';

const LayoutConfig _config = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

const ReaderTheme _claro = ReaderTheme(
  background: 0xFFFFFFFF,
  text: 0xFF111111,
  link: 0xFF0033CC,
);

const ReaderTheme _escuro = ReaderTheme(
  background: 0xFF101010,
  text: 0xFFEEEEEE,
  link: 0xFF88AAFF,
);

const ReaderPreferences _prefsClaro = ReaderPreferences(
  theme: Preference(_claro),
);
const ReaderPreferences _prefsEscuro = ReaderPreferences(
  theme: Preference(_escuro),
);
const ReaderPreferences _prefsEscuroMaior = ReaderPreferences(
  theme: Preference(_escuro),
  fontSize: Preference(1.2),
);

/// Corpo de [paragraphs] parágrafos de [lines] linhas.
String _body(int paragraphs, int lines) =>
    List.filled(paragraphs, '<p>${wordsForLines(lines)}</p>').join();

/// Corpos dos capítulos: vários com mais de uma página.
final List<String> _bodies = [
  _body(6, 12),
  _body(4, 10),
  _body(5, 14),
  _body(6, 12),
];

/// Livro com as preferências de cada capítulo e a época de estilo dada.
final class _Book {
  _Book(List<ReaderPreferences> prefs, this.epoch)
    : chapters = [
        for (var i = 0; i < _bodies.length; i++)
          chapter(_bodies[i], prefs: prefs[i]),
      ];

  /// Todos os capítulos com [prefs].
  factory _Book.all(ReaderPreferences prefs, int epoch) =>
      _Book(List.filled(_bodies.length, prefs), epoch);

  final List<TestChapter> chapters;
  final int epoch;
  final List<int> calls = [];
  final List<int> summaryCalls = [];

  ChapterInput _input(int spine) => ChapterInput(
    document: chapters[spine].document,
    styled: chapters[spine].styled,
    styleEpoch: epoch,
  );

  Future<ChapterInput> provide(int spine) async {
    calls.add(spine);
    return _input(spine);
  }

  Future<ChapterSummary> summarize(int spine) async {
    summaryCalls.add(spine);
    return ChapterSummary.of(_input(spine));
  }
}

BookPaginator _paginator(_Book book, FakeTextMeasurer measurer) =>
    BookPaginator(
      chapterCount: book.chapters.length,
      provider: book.provide,
      measurer: measurer,
      config: _config,
      resources: (_) async => null,
      imageSizes: (_, _) async => const {},
    );

Future<void> _finish(BookPaginator p) async {
  for (var i = 0; i < 100000; i++) {
    if (await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        ) ==
        LayoutStep.complete) {
      return;
    }
  }
  fail('a paginação não termina');
}

List<DocumentPosition> _starts(BookPaginator p) => [
  for (var n = 0; n < p.index.length; n++) p.index.startOf(n),
];

/// As páginas guardadas na janela (índice global → página).
Map<int, PageContent> _held(BookPaginator p) => {
  for (var n = 0; n < p.index.length; n++) n: ?p.pageIfReady(n),
};

void main() {
  for (final withSummaries in [false, true]) {
    final how = withSummaries ? 'pelos resumos' : 'pelos capítulos';

    test('claro → escuro ($how): true, mesmo índice, sem medir e as mesmas '
        'páginas guardadas', () async {
      final measurer = FakeTextMeasurer();
      final p = _paginator(_Book.all(_prefsClaro, 0), measurer);
      await _finish(p);
      final starts = _starts(p);
      final held = _held(p);
      expect(held, isNotEmpty);
      final calls = measurer.layoutCalls;

      final dark = _Book.all(_prefsEscuro, 1);
      final ok = await p.recolor(
        provider: dark.provide,
        summaries: withSummaries ? dark.summarize : null,
      );

      expect(ok, isTrue);
      expect(p.complete, isTrue);
      expect(_starts(p), starts);
      expect(measurer.layoutCalls, calls);
      final after = _held(p);
      expect(after.keys, held.keys);
      for (final n in held.keys) {
        expect(identical(after[n], held[n]), isTrue, reason: 'página $n');
        expect(after[n]!.styleEpoch, 0);
      }
      if (withSummaries) expect(dark.calls, isEmpty);
      expect(p.recolorMismatches, 0);

      // Página posta depois (capítulo fora da memória refeito pelo provedor
      // novo): época nova, mesma posição.
      final last = p.index.length - 1;
      final page = await p.page(last);
      expect(page.styleEpoch, 1);
      expect(page.start, starts[last]);
      expect(p.recolorMismatches, 0);
    });

    test('tema e fonte 1,2 ($how): false, índice, provedor e páginas '
        'intactos', () async {
      final measurer = FakeTextMeasurer();
      final p = _paginator(_Book.all(_prefsClaro, 0), measurer);
      await _finish(p);
      final starts = _starts(p);
      final held = _held(p);
      final calls = measurer.layoutCalls;

      final bigger = _Book.all(_prefsEscuroMaior, 1);
      final ok = await p.recolor(
        provider: bigger.provide,
        summaries: withSummaries ? bigger.summarize : null,
      );

      expect(ok, isFalse);
      expect(_starts(p), starts);
      expect(measurer.layoutCalls, calls);
      final after = _held(p);
      expect(after.keys, held.keys);
      for (final n in held.keys) {
        expect(identical(after[n], held[n]), isTrue, reason: 'página $n');
      }
      // O provedor continua o antigo: a página refeita é da época 0.
      final page = await p.page(p.index.length - 1);
      expect(page.styleEpoch, 0);
      expect(p.recolorMismatches, 0);
    });
  }

  test('capítulo fora da memória que muda de hash: contado, zerado no '
      'índice e repaginado com a época nova', () async {
    final measurer = FakeTextMeasurer();
    final p = _paginator(_Book.all(_prefsClaro, 0), measurer);
    await _finish(p);
    const spine = 3;
    final before = p.index.pageCountOf(spine);
    final first = p.index.firstPageOfChapter(spine);
    final held = _held(p);
    expect(held.keys.any((n) => p.index.spineOf(n) == spine), isFalse);

    // Só o capítulo 3 muda de geometria (fonte 1,2) no provedor novo.
    final mixed = _Book([
      _prefsEscuro,
      _prefsEscuro,
      _prefsEscuro,
      _prefsEscuroMaior,
    ], 1);
    expect(await p.recolor(provider: mixed.provide), isTrue);
    expect(p.recolorMismatches, 0);

    // Pedir a página dele carrega o capítulo e acha o hash diferente: a
    // página devolvida é vazia (com a época do capítulo carregado).
    final blank = await p.page(first);
    expect(p.recolorMismatches, 1);
    expect(blank.paragraphs, isEmpty);
    expect(blank.styleEpoch, 1);
    expect(p.index.isStarted(spine), isFalse);
    expect(p.complete, isFalse);

    await _finish(p);
    expect(p.recolorMismatches, 1);
    expect(p.index.pageCountOf(spine), greaterThan(before));
    final redone = await p.page(p.index.firstPageOfChapter(spine));
    expect(redone.styleEpoch, 1);
    expect(redone.paragraphs, isNotEmpty);
    // As guardadas dos outros capítulos continuam as mesmas.
    for (final n in held.keys) {
      expect(identical(p.pageIfReady(n), held[n]), isTrue, reason: 'página $n');
    }
  });

  test('preparePage de capítulo que muda de hash: contado e página vazia '
      'com a época do capítulo', () async {
    final measurer = FakeTextMeasurer();
    final p = _paginator(_Book.all(_prefsClaro, 0), measurer);
    await _finish(p);
    const spine = 3;
    final first = p.index.firstPageOfChapter(spine);
    final mixed = _Book([
      _prefsEscuro,
      _prefsEscuro,
      _prefsEscuro,
      _prefsEscuroMaior,
    ], 7);
    expect(await p.recolor(provider: mixed.provide), isTrue);
    final blank = await p.preparePage(first);
    expect(blank, isNotNull);
    expect(blank!.paragraphs, isEmpty);
    expect(blank.styleEpoch, 7);
    expect(p.recolorMismatches, 1);
  });
}
