import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/layout_fixture.dart';

const LayoutConfig _config = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
);

/// Capítulo de [lines] linhas num só `<p>`.
TestChapter _lines(int lines) => chapter('<p>${wordsForLines(lines)}</p>');

CharWidthCalibration _fakeCalibration() =>
    calibrate(FakeTextMeasurer(), const [kTestBodyStyle]);

int _estimate(TestChapter c) => estimatePageCount(
  chapterStats(c.document, c.styled),
  _fakeCalibration(),
  contentWidth: kTestContentWidth,
  contentHeight: kTestContentHeight,
);

BookPaginator _paginator(
  List<TestChapter> chapters, {
  FakeClock? clock,
  double microsPerChar = 0,
}) => BookPaginator(
  chapterCount: chapters.length,
  provider: (i) async =>
      ChapterInput(document: chapters[i].document, styled: chapters[i].styled),
  measurer: FakeTextMeasurer(clock: clock, microsPerChar: microsPerChar),
  config: _config,
  resources: (_) async => null,
  imageSizes: resolveImageSizes,
  clock: clock,
);

Future<void> _finish(BookPaginator p) async {
  for (var i = 0; i < 100000; i++) {
    final s = await p.step(
      target: const DocumentPosition(0, 0, 0),
      budgetMicros: 1 << 30,
    );
    if (s == LayoutStep.complete) return;
  }
  fail('a paginação não termina');
}

void main() {
  group('calibração', () {
    test('medidor falso: 0,5 em por caractere', () {
      final cal = _fakeCalibration();
      expect(cal.emPerCharFor('serif', 400, false), 0.5);
    });

    test('estilo ausente → média dos presentes; vazia → 0,5', () {
      final cal = CharWidthCalibration(const {
        'serif|400|false': 0.4,
        'sans-serif|700|true': 0.6,
      });
      expect(cal.emPerCharFor('serif', 400, false), 0.4);
      expect(cal.emPerCharFor('mono', 400, false), closeTo(0.5, 1e-12));
      expect(
        CharWidthCalibration(const {}).emPerCharFor('serif', 400, false),
        0.5,
      );
    });

    test('a amostra tem 1.000 caracteres', () {
      expect(kCalibrationSample.length, 1000);
    });

    test('tamanhos diferentes da mesma família somam na média em em', () {
      final cal = calibrate(FakeTextMeasurer(), const [
        TextStyleSpec(fontFamilies: ['serif'], fontSize: 12),
        TextStyleSpec(fontFamilies: ['serif'], fontSize: 30),
        TextStyleSpec(fontFamilies: ['serif'], fontSize: 16, italic: true),
      ]);
      expect(cal.emPerCharFor('serif', 400, false), 0.5);
      expect(cal.emPerCharFor('serif', 400, true), 0.5);
    });
  });

  group('estatísticas do capítulo', () {
    test('um registro por bloco com a fonte dominante', () {
      final c = chapter(
        '<p>${wordsForLines(2)}</p>'
        '<h1 style="font-size:32px">Título</h1>'
        '<p>  aaaa   <i>bbbb</i>  </p>',
      );
      final stats = chapterStats(c.document, c.styled);
      expect(stats.blocks, hasLength(3));
      expect(stats.blocks[0], ('serif|400|false', 16.0, 19.2, 99));
      expect(stats.blocks[1].$1, startsWith('serif|700|'));
      expect(stats.blocks[1].$2, 32);
      expect(stats.blocks[1].$4, 'Título'.length);
      // Espaços colapsados e aparados; "aaaa bbbb" = 9 caracteres.
      expect(stats.blocks[2], ('serif|400|false', 16.0, 19.2, 9));
    });

    test('display:none não conta; bloco sem texto não gera registro', () {
      final c = chapter(
        '<div style="display:none"><p>escondido</p></div>'
        '<div> </div><p>abc</p>',
      );
      final stats = chapterStats(c.document, c.styled);
      expect(stats.blocks, hasLength(1));
      expect(stats.blocks.single.$4, 3);
    });

    test('texto depois de um bloco interno é outro registro', () {
      final c = chapter('<div>abc<p>de</p>fghi</div>');
      final stats = chapterStats(c.document, c.styled);
      expect([for (final b in stats.blocks) b.$4], [3, 2, 4]);
    });
  });

  group('estimativa', () {
    test('300 linhas → 10 páginas, igual ao exato', () async {
      final c = _lines(300);
      expect(_estimate(c), 10);
      final p = _paginator([c]);
      await _finish(p);
      expect(p.index.length, 10);
    });

    test('301 linhas → 11 páginas, igual ao exato', () async {
      final c = _lines(301);
      expect(_estimate(c), 11);
      final p = _paginator([c]);
      await _finish(p);
      expect(p.index.length, 11);
    });

    test('sem texto → 0 páginas; uma letra → 1', () {
      expect(_estimate(chapter('<div></div>')), 0);
      expect(_estimate(chapter('<p>a</p>')), 1);
    });

    test('em isolate dá o mesmo que localmente', () async {
      final stats = chapterStats(_lines(301).document, _lines(301).styled);
      final cal = _fakeCalibration();
      final local = estimatePageCount(
        stats,
        cal,
        contentWidth: 400,
        contentHeight: 576,
      );
      final remote = await Isolate.run(
        () => estimatePageCount(
          stats,
          cal,
          contentWidth: 400,
          contentHeight: 576,
        ),
      );
      expect(remote, local);
      final sentStats = await Isolate.run(
        () => chapterStats(_lines(301).document, _lines(301).styled),
      );
      expect(sentStats.blocks, stats.blocks);
    });
  });

  group('paginador', () {
    test('total = exato nos paginados + estimativa nos outros; depois de '
        'complete, o exato', () async {
      final clock = FakeClock();
      final p = _paginator(
        [_lines(360), _lines(301), _lines(300)],
        clock: clock,
        microsPerChar: 1,
      );
      expect(p.estimatedTotalPages, 0);
      p.setEstimates(const [10, 10, 10]);
      expect(p.estimatedTotalPages, 30);
      for (var i = 0; i < 100000 && !p.index.isComplete(0); i++) {
        await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 2000,
        );
      }
      expect(p.index.isComplete(0), isTrue);
      expect(p.index.isComplete(1), isFalse);
      expect(p.index.pageCountOf(0), 12);
      expect(p.estimatedTotalPages, 32);
      // Início do capítulo 1: 12 páginas antes de 32.
      expect(p.progressOf(const DocumentPosition(1, 0, 0)), 12 / 32);
      await _finish(p);
      expect(p.complete, isTrue);
      expect(p.index.length, 33);
      expect(p.estimatedTotalPages, 33);
      final start2 = p.positionOf(p.index.firstPageOfChapter(2));
      expect(p.progressOf(start2), 23 / 33);
    });

    test('progresso nas bordas e na página exata', () async {
      final p = _paginator([_lines(60), _lines(30)])
        ..setEstimates(const [5, 5]);
      expect(p.progressOf(const DocumentPosition(-1, 0, 0)), 0);
      expect(p.progressOf(const DocumentPosition(2, 0, 0)), 1);
      // Nada paginado: o capítulo 1 começa depois da estimativa do 0.
      expect(p.progressOf(const DocumentPosition(1, 0, 0)), 5 / 10);
      await _finish(p);
      // Exato: 2 + 1 páginas; a última página tem 2 antes.
      expect(p.estimatedTotalPages, 3);
      expect(p.progressOf(p.positionOf(1)), 1 / 3);
      expect(p.progressOf(p.positionOf(2)), 2 / 3);
      // A estimativa nunca vira posição: pageOf é só o índice exato.
      expect(p.pageOf(p.positionOf(2)), 2);
    });

    test('setEstimates com o tamanho errado lança ArgumentError', () {
      final p = _paginator([_lines(1)]);
      expect(() => p.setEstimates(const [1, 2]), throwsArgumentError);
    });

    test('progresso sem páginas nem estimativas é 0', () {
      final p = _paginator([_lines(1)]);
      expect(p.progressOf(const DocumentPosition(0, 0, 0)), 0);
    });
  });
}
