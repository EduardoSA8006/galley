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

    test('knownProgressOf: null sem estimativa nem livro completo, e fora do '
        'livro; depois, a mesma conta', () async {
      const second = DocumentPosition(1, 0, 0);
      final p = _paginator([_lines(60), _lines(30)]);
      expect(p.knownProgressOf(second), isNull);
      // Estimativa que não diz nada (capítulos ilegíveis): ainda não se sabe.
      p.setEstimates(const [0, 0]);
      expect(p.knownProgressOf(second), isNull);
      p.setEstimates(const [5, 5]);
      expect(p.knownProgressOf(second), p.progressOf(second));
      for (final spine in [-1, 2]) {
        expect(p.knownProgressOf(DocumentPosition(spine, 0, 0)), isNull);
      }

      final exact = _paginator([_lines(60), _lines(30)]);
      while (!exact.complete) {
        expect(exact.knownProgressOf(second), isNull);
        await exact.step(target: second, budgetMicros: 1);
      }
      expect(exact.knownProgressOf(second), 2 / 3);
    });

    test('knownProgressOf: estimativa toda zero é como nenhuma, também com '
        'páginas já feitas', () async {
      final p = _paginator([_lines(60), _lines(30), _lines(30)])
        ..setEstimates(const [0, 0, 0]);
      const last = DocumentPosition(2, 0, 0);
      for (var i = 0; i < 100000 && !p.index.isComplete(0); i++) {
        await p.step(target: const DocumentPosition(0, 0, 0), budgetMicros: 1);
      }
      expect(p.index.pageCountOf(0), 2);
      expect(p.complete, isFalse);
      expect(p.knownProgressOf(last), isNull);
      expect(p.progressKnown, isFalse);
      await _finish(p);
      expect(p.knownProgressOf(last), 3 / 4);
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

  group('revisão (fix round 1)', () {
    List<int> chars(TestChapter c) => [
      for (final b in chapterStats(c.document, c.styled).blocks) b.$4,
    ];

    test('texto dentro de SVG não conta, mas marca conteúdo não textual', () {
      final c = chapter(
        '<p>ab<svg xmlns="http://www.w3.org/2000/svg">'
        '<text>XYZ</text></svg>cd</p>',
      );
      final stats = chapterStats(c.document, c.styled);
      expect([for (final b in stats.blocks) b.$4], [4]);
      expect(stats.hasNonTextContent, isTrue);
    });

    test('line-height explícito entra na altura', () {
      final factor = chapter(
        '<p style="line-height:2">${wordsForLines(18)}</p>',
      );
      final stats = chapterStats(factor.document, factor.styled);
      expect(stats.blocks.single.$3, 32);
      // 18 linhas × 32 = 576 → 1 página; 19 → 2.
      expect(_estimate(factor), 1);
      expect(
        _estimate(chapter('<p style="line-height:2">${wordsForLines(19)}</p>')),
        2,
      );
      final px = chapter('<p style="line-height:24px">abc</p>');
      expect(chapterStats(px.document, px.styled).blocks.single.$3, 24);
    });

    test('<br> e quebras de pre/pre-wrap/pre-line contam como linhas', () {
      expect(chars(chapter('<p>x<br/>y</p>')), [1, 1]);
      expect(chars(chapter('<p>x<br/><br/>y</p>')), [1, 0, 1]);
      expect(chars(chapter('<p>x <br/> y</p>')), [1, 1]);
      expect(chars(chapter('<pre>l1\nl2\n</pre>')), [2, 2]);
      expect(chars(chapter('<p style="white-space:pre-wrap">a\n\nb</p>')), [
        1,
        0,
        1,
      ]);
      // pre-line: espaços colapsam, quebras ficam.
      expect(
        chars(chapter('<p style="white-space:pre-line">a  \n  b\nc</p>')),
        [1, 1, 1],
      );
      // 30 linhas vazias de 19,2 px cabem numa página; 31, não.
      expect(_estimate(chapter('<p>${'<br/>' * 30}</p>')), 1);
      expect(_estimate(chapter('<p>${'<br/>' * 31}</p>')), 2);
    });

    test('capítulo sem texto com imagem, SVG ou tabela → 1 página', () {
      expect(_estimate(chapter('<div><img src="a.png" alt=""/></div>')), 1);
      expect(
        _estimate(
          chapter(
            '<svg xmlns="http://www.w3.org/2000/svg" width="10" '
            'height="10"></svg>',
          ),
        ),
        1,
      );
      expect(_estimate(chapter('<table><tr><td></td></tr></table>')), 1);
      expect(_estimate(chapter('<div style="display:none"><img/></div>')), 0);
    });

    test('capítulo em andamento: total nunca abaixo das páginas feitas e '
        'progresso exato dentro dele', () async {
      final clock = FakeClock();
      final p = _paginator([_lines(360)], clock: clock, microsPerChar: 1)
        ..setEstimates(const [5]);
      for (var i = 0; i < 100000 && p.index.pageCountOf(0) <= 6; i++) {
        await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 2000,
        );
      }
      expect(p.index.isComplete(0), isFalse);
      final done = p.index.pageCountOf(0);
      expect(done, greaterThan(6));
      expect(p.estimatedTotalPages, done);
      expect(p.estimatedTotalPages, greaterThanOrEqualTo(p.index.length));
      expect(p.progressOf(p.positionOf(1)), 1 / done);
    });

    test('capítulo em andamento além da estimativa: posição que ele ainda '
        'não alcançou nunca dá 1', () async {
      final clock = FakeClock();
      final p = _paginator([_lines(360)], clock: clock, microsPerChar: 1)
        ..setEstimates(const [5]);
      for (var i = 0; i < 100000 && p.index.pageCountOf(0) <= 6; i++) {
        await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 2000,
        );
      }
      expect(p.index.isComplete(0), isFalse);
      final done = p.index.pageCountOf(0);
      // Falta ao menos a página dela: `done` antes, `done + 1` ao todo.
      const end = DocumentPosition(0, 1 << 30, 0);
      expect(p.progressOf(end), done / (done + 1));
      await _finish(p);
      expect(p.progressOf(end), (p.index.length - 1) / p.index.length);
    });

    test('reconfigure com metade da altura: a estimativa antiga é '
        'reescalada (total dobra e fica estável)', () async {
      final p = _paginator([_lines(300), _lines(300), _lines(300), _lines(300)])
        ..setEstimates(const [10, 10, 10, 10]);
      await _finish(p);
      expect(p.estimatedTotalPages, 40);
      // Conteúdo 400 × 288: metade das linhas por página.
      await p.reconfigureNow(
        config: const LayoutConfig(viewportWidth: 448, viewportHeight: 336),
        keep: const DocumentPosition(0, 0, 0),
      );
      expect(p.complete, isFalse);
      final totals = <int>{p.estimatedTotalPages};
      for (var i = 0; i < 100000; i++) {
        final s = await p.step(
          target: const DocumentPosition(0, 0, 0),
          budgetMicros: 1 << 30,
        );
        totals.add(p.estimatedTotalPages);
        if (s == LayoutStep.complete) break;
      }
      expect(p.index.length, 80);
      expect(totals, {80});
      // Uma estimativa nova vale na área nova, sem reescala.
      p.setEstimates(const [20, 20, 20, 20]);
      expect(p.estimatedTotalPages, 80);
    });

    // Revisão final (carry T14): a reescala pela área não tinha limite;
    // em 30×30 o conteúdo vira 1×1 e a escala ~2e5.
    // Rodada 2 (Minor 2): tolerância de 2× (a sonda da revisão deu razões
    // entre 0,57 e 1,25).
    for (final (w, h) in const [(30.0, 30.0), (100.0, 100.0), (60.0, 2000.0)]) {
      test('reconfigure para ${w.toInt()}×${h.toInt()}: a reescala fica a até '
          '2× do exato', () async {
        final small = LayoutConfig(viewportWidth: w, viewportHeight: h);
        // Estimativa exata em 448×624: 300 linhas → 10 páginas.
        final book = [_lines(300), _lines(300)];
        final exact = _paginator(book);
        await exact.reconfigureNow(
          config: small,
          keep: const DocumentPosition(0, 0, 0),
        );
        await _finish(exact);
        final real = exact.index.length;
        final p = _paginator(book)..setEstimates(const [10, 10]);
        expect(p.estimatedTotalPages, 20);
        await p.reconfigureNow(
          config: small,
          keep: const DocumentPosition(0, 0, 0),
        );
        final scaled = p.estimatedTotalPages;
        expect(scaled, lessThanOrEqualTo(2 * real), reason: 'exato: $real');
        expect(scaled * 2, greaterThanOrEqualTo(real), reason: 'exato: $real');
      });
    }

    test('estimativas enormes não estouram o total', () {
      final p = _paginator([_lines(1), _lines(1), _lines(1)])
        ..setEstimates(const [1 << 62, 1 << 62, 1 << 62]);
      expect(p.estimatedTotalPages, greaterThan(0));
      expect(
        p.progressOf(const DocumentPosition(1, 0, 0)),
        inInclusiveRange(0, 1),
      );
    });
  });
}
