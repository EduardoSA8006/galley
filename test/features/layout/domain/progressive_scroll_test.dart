// Rolagem com as faixas publicadas conforme ficam prontas
// (`BookPaginator.publishesInParts`): quando o alvo fica pronto, memória,
// refazer e erro. A igualdade com o corte de uma vez vai em `compareScroll`.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/breaking_measurer.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/scroll_harness.dart';
import '../../../support/strip_matcher.dart';

/// Conta os parágrafos medidos e os vivos, e recusa o uso de um descartado.
final class _Measurer implements TextMeasurer {
  /// Com [clock], medir leva 1 µs por caractere.
  _Measurer({FakeClock? clock})
    : _inner = clock == null
          ? FakeTextMeasurer()
          : FakeTextMeasurer(clock: clock, microsPerChar: 1);

  final FakeTextMeasurer _inner;
  int calls = 0;
  int live = 0;

  @override
  MeasuredParagraph layout(ParagraphSpec spec, double width) {
    calls++;
    live++;
    return _Paragraph(this, _inner.layout(spec, width));
  }

  @override
  MeasuredParagraph relayout(MeasuredParagraph previous, double width) {
    calls++;
    final p = (previous as _Paragraph).._check();
    p.gone = true;
    return _Paragraph(this, _inner.relayout(p.inner, width));
  }
}

final class _Paragraph implements MeasuredParagraph {
  _Paragraph(this._owner, this.inner);

  final _Measurer _owner;
  final MeasuredParagraph inner;
  bool gone = false;

  void _check() {
    if (gone) throw StateError('parágrafo usado depois do descarte');
  }

  T _use<T>(T Function(MeasuredParagraph) f) {
    _check();
    return f(inner);
  }

  @override
  ParagraphSpec get spec => _use((p) => p.spec);
  @override
  int offsetAt(double x, double y) => _use((p) => p.offsetAt(x, y));
  @override
  List<LayoutRect> boxesFor(int start, int end) =>
      _use((p) => p.boxesFor(start, end));
  @override
  ({int start, int end}) wordBoundaryAt(int offset) =>
      _use((p) => p.wordBoundaryAt(offset));
  @override
  double get width => _use((p) => p.width);
  @override
  double get height => _use((p) => p.height);
  @override
  int get lineCount => _use((p) => p.lineCount);
  @override
  LineInfo lineAt(int index) => _use((p) => p.lineAt(index));
  @override
  int lineNumberAt(int offset) => _use((p) => p.lineNumberAt(offset));
  @override
  List<LayoutRect> get placeholderBoxes => _use((p) => p.placeholderBoxes);
  @override
  List<LayoutRect> get paintedPlaceholderBoxes =>
      _use((p) => p.paintedPlaceholderBoxes);
  @override
  double get minIntrinsicWidth => _use((p) => p.minIntrinsicWidth);
  @override
  double get maxIntrinsicWidth => _use((p) => p.maxIntrinsicWidth);

  @override
  void dispose() {
    _check();
    gone = true;
    _owner.live--;
  }
}

String _p(int lines, [String text = '']) =>
    '<p>$text ${wordsForLines(lines)}</p>';

TestChapter _paras(int n, [int lines = 1]) =>
    chapter(List.filled(n, _p(lines)).join());

/// Nó de texto com [needle] e o elemento dele.
({DocumentPosition text, DocumentPosition element}) _at(
  TestChapter c,
  String needle,
) {
  final t = c.document.tree;
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) == NodeKind.text && t.textOf(n).contains(needle)) {
      return (
        text: DocumentPosition(0, n, t.textOf(n).indexOf(needle)),
        element: DocumentPosition(0, t.parentOf(n), 0),
      );
    }
  }
  fail('"$needle" não está no capítulo');
}

Future<void> _untilReady(
  BookPaginator p,
  DocumentPosition target, {
  int budgetMicros = 1,
}) async {
  for (var i = 0; i < 100000; i++) {
    final r = await p.step(target: target, budgetMicros: budgetMicros);
    if (r != LayoutStep.progressed) return;
  }
  fail('o alvo não fica pronto');
}

/// Linhas de uma tabela com região (duas colunas, com texto que quebra).
String _regionRows(int n) =>
    '<tr><td>${List.filled(40, 'aaaa').join(' ')}</td><td>b</td></tr>'
        '<tr><td>aaaa</td><td>c</td></tr>' *
    n;

void main() {
  const start = DocumentPosition(0, 0, 0);

  group('até o alvo', () {
    test('o começo custa o mesmo com qualquer tamanho de capítulo', () async {
      Future<int> cost(int n, {bool cutOnce = false}) async {
        final m = _Measurer();
        final p = scrollPaginator([_paras(n)], measurer: m, cutOnce: cutOnce);
        await _untilReady(p, start);
        expect(p.index.isComplete(0), cutOnce);
        expect(p.index.pageCountOf(0), greaterThanOrEqualTo(3));
        return m.calls;
      }

      final few = await cost(300);
      // 33 parágrafos por faixa: 3 faixas e as duas telas de folga.
      expect(few, lessThan(6 * 34));
      for (final n in [800, 1600, 3000]) {
        expect(await cost(n), few);
      }
      // Controle: cortando só no fim, o capítulo inteiro.
      expect(await cost(800, cutOnce: true), greaterThanOrEqualTo(800));
    });

    test('o meio custa até ele, mais seis telas', () async {
      final c = _paras(3000);
      final m = _Measurer();
      final p = scrollPaginator([c], measurer: m);
      final body = c.document.tree;
      var seen = 0;
      var node = 0;
      while (seen < 1500) {
        if (body.kindOf(++node) == NodeKind.text) seen++;
      }
      final target = DocumentPosition(0, node, 0);
      await _untilReady(p, target);
      expect(p.index.isComplete(0), isFalse);
      expect(m.calls, inInclusiveRange(1500, 1500 + 6 * 34));
      final k = p.index.localPageOf(0, target);
      expect(p.index.pageCountOf(0), greaterThanOrEqualTo(k + 3));
    });

    test('cortando só no fim nada sai antes dele', () async {
      final p = scrollPaginator([_paras(300)], cutOnce: true);
      final seen = <int>[];
      await finishChapterByUnits(p, onPublished: (a, b) => seen.add(a));
      expect(seen, [0]);
      expect(p.index.isComplete(0), isTrue);
    });
  });

  for (final budget in [1, 200, 4000, 1 << 40]) {
    test('com fatias de $budget µs: igual ao capítulo de uma vez', () async {
      Future<List<PageContent>> strips({required bool cutOnce}) async {
        final clock = FakeClock();
        final p = scrollPaginator(
          [_paras(300, 3)],
          cutOnce: cutOnce,
          clock: clock,
          measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
        );
        await finishChapterByUnits(p, budgetMicros: budget);
        return stripsOf(p);
      }

      expectSameStrips(
        await strips(cutOnce: false),
        await strips(cutOnce: true),
      );
    });
  }

  // Conteúdo lado a lado: o posterior sai antes do anterior. `compareScroll`
  // confere todo elemento e todo texto a cada publicação.
  group('alvo pronto só na faixa final', () {
    final tall = List.filled(60, _p(2)).join();
    final after = List.filled(80, _p(2)).join();
    const verse =
        '<span style="margin-left:1em">aaaa aaaa</span><br/>aaaa aaaa<br/>';
    // Colunas de 150 px: 18 caracteres por linha.
    final cases = <String, String>{
      'fim de um float alto com texto ao lado':
          '<div style="float:left;width:150px">$tall<p>zzz fim</p></div>'
          '$after',
      'fim da primeira de duas células altas':
          '<table><tr><td>$tall<p>zzz fim</p></td><td>$tall</td></tr></table>'
          '$after',
      'primeiro de dois inline-block altos':
          '<p><span style="display:inline-block;width:150px">'
          '${wordsForLines(60)} <b>zzz fim</b></span> '
          '<span style="display:inline-block;width:150px">'
          '${wordsForLines(60)}</span></p>$after',
      'primeiro de dois floats altos':
          '<div style="float:left;width:150px">$tall<p>zzz fim</p></div>'
          '<div style="float:left;width:150px">$tall</div>$after',
      // As formas dos dois capítulos do corpus público em que a regra antiga
      // mais errava, com texto inventado.
      'poema bilíngue em duas colunas de tabela':
          '${_p(3)}<table><tr><td style="width:40%"><p>${verse * 90}<b>zzz '
          'fim</b></p></td><td style="width:40%"><p>${verse * 90}</p></td>'
          '</tr></table>$after',
      'poema num div inline-block entre parágrafos':
          '${_p(3)}<div style="display:inline-block;margin-bottom:1em">'
          '<p>${verse * 90}</p><p>zzz fim</p></div>$after',
    };
    cases.forEach((name, body) {
      test(name, () async {
        final c = chapter(body);
        final r = await compareScroll(c);
        expect(r.early, greaterThan(5));
        final at = _at(c, 'zzz');
        for (final target in [at.text, at.element]) {
          final p = scrollPaginator([c]);
          await _untilReady(p, target);
          final page = p.index.localPageOf(0, target);
          await finishChapterByUnits(p);
          expect(p.index.localPageOf(0, target), page);
        }
      });
    });

    test('o texto ao lado de um float alto não espera o fim dele', () async {
      final c = chapter(
        '<div style="float:left;width:150px">${tall * 4}<p>zzz fim</p></div>'
        '<p>yyy ${wordsForLines(4)}</p>$after',
      );
      final p = scrollPaginator([c]);
      await _untilReady(p, _at(c, 'yyy').text);
      expect(p.index.isComplete(0), isFalse);
      expect(p.index.isDetermined(0, _at(c, 'zzz').text), isFalse);
      expect(p.index.isDetermined(0, _at(c, 'zzz').element), isFalse);
    });
  });

  group('memória', () {
    /// 33 parágrafos de uma linha por faixa de 624 px.
    const slack = 4 * 34;

    test('até o teto: tudo preso, como de uma vez', () async {
      Future<int> live({required bool cutOnce}) async {
        final m = _Measurer();
        final p = scrollPaginator(
          [_paras(kScrollHoldMaxParagraphs)],
          measurer: m,
          cutOnce: cutOnce,
        );
        await finishChapterByUnits(p);
        expect(p.memory.heldChapters, [0]);
        expect(m.live, p.memory.paragraphCount);
        return m.live;
      }

      expect(await live(cutOnce: false), await live(cutOnce: true));
    });

    for (final n in [kScrollHoldMaxParagraphs + 1, 4000]) {
      test('$n parágrafos: no teto também durante a montagem', () async {
        final m = _Measurer();
        final p = scrollPaginator([_paras(n)], measurer: m);
        var most = 0;
        for (var done = false; !done;) {
          done = await p.stepChapter(0, budgetMicros: 1) == LayoutStep.complete;
          most = math.max(most, m.live);
        }
        expect(most, lessThanOrEqualTo(kScrollHoldMaxParagraphs + slack));
        expect(p.memory.heldChapters, isEmpty);
        expect(p.memory.paragraphVisits, lessThanOrEqualTo(4 * n));
        expect(m.live, p.memory.paragraphCount);
        expect(p.hadInternalError(0), isFalse);
      });
    }

    test('capítulo preso: a contagem de parágrafos visitados inclui guardar '
        'as faixas', () async {
      final p = scrollPaginator([_paras(300)]);
      await finishChapterByUnits(p);
      expect(p.memory.heldChapters, {0});
      expect(p.memory.paragraphVisits, inInclusiveRange(300, 4 * 300));
    });

    test('parágrafo que atravessa a última faixa pronta segue vivo', () async {
      // Acima do teto, só a janela segura as faixas; parágrafos de 3 telas.
      final c = chapter(
        List.filled(kScrollHoldMaxParagraphs, _p(1)).join() +
            List.filled(12, _p(100)).join() +
            List.filled(100, _p(1)).join(),
      );
      final m = _Measurer();
      final p = scrollPaginator([c], measurer: m);
      await finishChapterByUnits(p);
      expect(p.hadInternalError(0), isFalse);
      final once = scrollPaginator([c], cutOnce: true);
      await finishChapterByUnits(once);
      // O foco chega à última faixa pronta depois de ela ter sido solta: a
      // seguinte mostra o mesmo parágrafo.
      for (var known = 66; known < 90; known += 5) {
        final q = scrollPaginator([c], measurer: _Measurer());
        while (q.index.pageCountOf(0) < known) {
          await q.stepChapter(0, budgetMicros: 1);
        }
        final next = q.index.pageCountOf(0);
        expect(q.memory.heldChapters, isEmpty);
        q.memory.focus(next - 1);
        while (q.index.pageCountOf(0) == next) {
          await q.stepChapter(0, budgetMicros: 1);
        }
        // Ler um parágrafo descartado lança.
        expect(describeStrip(q.memory.lookup(0, next)!), isNotEmpty);
      }
      expect(p.index.pageCountOf(0), once.index.pageCountOf(0));
      for (var k = 0; k < p.index.pageCountOf(0); k++) {
        expect(
          describeStrip(await p.page(k)),
          describeStrip(await once.page(k)),
        );
      }
      expect(m.live, p.memory.paragraphCount);
    });

    test('capítulo largado no meio não deixa parágrafo vivo', () async {
      final m = _Measurer();
      final p = scrollPaginator([_paras(1000)], measurer: m);
      while (p.index.pageCountOf(0) < 6) {
        await p.stepChapter(0, budgetMicros: 1);
      }
      expect(m.live, greaterThan(6 * 30));
      p.dispose();
      await p.retarget(start);
      expect(m.live, 0);
    });

    test('só capítulo completo vai para o cache', () async {
      final m = _Measurer();
      final p = scrollPaginator([_paras(1000)], measurer: m);
      while (p.index.pageCountOf(0) < 6) {
        await p.stepChapter(0, budgetMicros: 1);
      }
      await p.reconfigureNow(
        config: const LayoutConfig(viewportWidth: 300, viewportHeight: 400),
        keep: start,
      );
      await p.reconfigureNow(config: kScrollTestConfig, keep: start);
      expect(p.index.isComplete(0), isFalse);
      expect(p.partialScrollOf(0)?.strips ?? 0, lessThan(6));
    });
  });

  group('refazer uma faixa solta', () {
    // Refaz com pedaços pequenos (a contagem de faixas novas varia) as
    // últimas do índice de um capítulo em montagem.
    for (final (name, c, from) in [
      ('600 parágrafos', _paras(600), 12),
      ('6000 parágrafos', _paras(6000), 12),
      ('parágrafos de 3 telas', chapter(_p(100) * 8), 3),
      ('um parágrafo só', chapter(_p(400)), 1),
    ]) {
      test('$name: as últimas faixas do índice, com o capítulo em '
          'montagem', () async {
        final once = scrollPaginator([c], cutOnce: true);
        await finishChapterByUnits(once);
        for (var known = from; known <= from + 5; known++) {
          // Com custo por letra, a montagem publica de uma em uma, e o
          // refazer, sem orçamento, passa do índice.
          final clock = FakeClock();
          final p = scrollPaginator(
            [c],
            clock: clock,
            measurer: FakeTextMeasurer(clock: clock, microsPerChar: 1),
          );
          while (p.index.pageCountOf(0) < known) {
            await p.stepChapter(0, budgetMicros: 1);
          }
          final count = p.index.pageCountOf(0);
          for (final back in [1, if (count > 1) 2]) {
            p.memory.dropChapter(0);
            expect(p.memory.lookup(0, count - back), isNull);
            final page = await p.page(count - back);
            final got = describeStrip(page, byLine: true);
            final want = describeStrip(
              await once.page(count - back),
              byLine: true,
            );
            final at = firstDifference(got, want, tolerance: kStripTolerance);
            expect(
              at,
              -1,
              reason:
                  '$count faixas, $back do fim: '
                  '${at < 0 ? '' : '${got.elementAtOrNull(at)} x '
                            '${want.elementAtOrNull(at)}'}',
            );
            // A vizinha à frente vem junto: não refaz o capítulo por ela.
            expect(p.memory.lookup(0, count - 1), isNotNull);
            expect(p.memory.lookup(0, count), isNull);
          }
          await finishChapterByUnits(p);
          expect(p.index.pageCountOf(0), once.index.pageCountOf(0));
          expect(p.hadInternalError(0), isFalse);
        }
      });
    }

    // A caixa com a borda da esquerda tracejada segura tudo até fechar, perto
    // do fim. Refazer usa pedaços maiores e pode passar dali para o fim do
    // capítulo sem outra tentativa.
    test('caixa que segura as faixas fecha perto do fim: a refeita é a mesma, '
        'e nada além do índice', () async {
      var redone = 0;
      for (var n = 1; n <= 6; n++) {
        final c = chapter(
          '${_p(1) * 20}<div style="border-left:2px dashed #333">'
          '${_p(25) * n}</div>${_p(4)}',
        );
        final once = scrollPaginator([c], cutOnce: true);
        await finishChapterByUnits(once);
        final p = scrollPaginator([c]);
        var known = 0;
        while (await p.stepChapter(0, budgetMicros: 1) != LayoutStep.complete) {
          final now = p.index.pageCountOf(0);
          if (now == known) continue;
          known = now;
          p.memory.dropChapter(0);
          final got = describeStrip(await p.page(now - 1), byLine: true);
          final want = describeStrip(await once.page(now - 1), byLine: true);
          expect(
            firstDifference(got, want, tolerance: kStripTolerance),
            -1,
            reason: '$n parágrafos, faixa ${now - 1}: ${got.length} itens',
          );
          expect(p.memory.lookup(0, now), isNull);
          redone++;
        }
        expect(p.index.pageCountOf(0), once.index.pageCountOf(0));
        for (final (k, strip) in (await stripsOf(p)).indexed) {
          expect(
            firstDifference(
              describeStrip(strip, byLine: true),
              describeStrip(await once.page(k), byLine: true),
              tolerance: kStripTolerance,
            ),
            -1,
            reason: '$n parágrafos, faixa $k do capítulo completo',
          );
        }
        expect(p.hadInternalError(0), isFalse);
      }
      expect(redone, greaterThan(3), reason: 'controle');
    });

    test('com o capítulo em montagem: para depois da vizinhança, nada além '
        'do índice, e a montagem segue igual', () async {
      final c = _paras(6000);
      final m = _Measurer();
      final p = scrollPaginator([c], measurer: m);
      while (p.index.pageCountOf(0) < 120) {
        await p.stepChapter(0, budgetMicros: 1);
      }
      final known = p.index.pageCountOf(0);
      expect(p.memory.lookup(0, 50), isNull);
      p.memory.focus(0);
      p.memory.focus(50);
      final before = m.calls;
      final again = describeStrip(await p.page(50));
      expect(
        m.calls - before,
        lessThanOrEqualTo(51 * 33 + kScrollHoldMaxParagraphs + 6 * 34),
      );
      expect(p.index.pageCountOf(0), known);
      expect(p.memory.lookup(0, known), isNull);
      // No fim do que há: não passa do índice.
      p.memory.focus(known - 5);
      await p.page(known - 5);
      expect(p.memory.lookup(0, known), isNull);
      await finishChapterByUnits(p);
      final once = scrollPaginator([c], cutOnce: true);
      await finishChapterByUnits(once);
      expect(p.index.pageCountOf(0), once.index.pageCountOf(0));
      expect(p.hadInternalError(0), isFalse);
      expect(again, describeStrip(await once.page(50)));
      for (final k in [0, 49, 119, p.index.length - 1]) {
        expect(
          describeStrip(await p.page(k)),
          describeStrip(await once.page(k)),
        );
      }
      expect(m.live, p.memory.paragraphCount);
    });

    test('fatiado (preparePage): a mesma faixa', () async {
      final c = _paras(5000);
      final p = scrollPaginator([c]);
      await finishChapterByUnits(p);
      final n = p.index.length ~/ 2;
      p.memory.focus(n);
      PageContent? page;
      for (var i = 0; page == null && i < 100000; i++) {
        page = await p.preparePage(n, budgetMicros: 1);
      }
      final once = scrollPaginator([c], cutOnce: true);
      await finishChapterByUnits(once);
      expect(describeStrip(page!), describeStrip(await once.page(n)));
    });
  });

  test('uma publicação por fatia, com tudo o que ficou pronto nela; só quem '
      'espera uma faixa a recebe no meio da fatia', () async {
    (BookPaginator, FakeTextMeasurer) open() {
      final clock = FakeClock();
      final m = FakeTextMeasurer(clock: clock, microsPerChar: 1);
      return (scrollPaginator([_paras(2000)], measurer: m, clock: clock), m);
    }

    // As faixas prontas com os mesmos parágrafos medidos, uma a uma.
    final reference = <int, int>{};
    final (single, measured) = open();
    while (await single.stepChapter(0, budgetMicros: 1) !=
        LayoutStep.complete) {
      reference[measured.layoutCalls] = single.index.pageCountOf(0);
    }

    final (p, m) = open();
    var cuts = 0;
    p.debugOnCut = () => cuts++;
    var slices = 0;
    for (var before = 0; ; slices++) {
      cuts = 0;
      final r = await p.stepChapter(0, budgetMicros: 4000);
      expect(cuts, lessThanOrEqualTo(1), reason: 'fatia $slices');
      if (r == LayoutStep.complete) break;
      final now = p.index.pageCountOf(0);
      // A primeira fatia ainda não enche as duas telas que a 1ª faixa pede.
      if (slices > 0) expect(now, greaterThan(before + 1), reason: 'controle');
      expect(now, reference[m.layoutCalls], reason: '$slices');
      before = now;
    }
    expect(slices, greaterThan(5), reason: 'controle');

    // Esperando a janela do começo: para assim que ela fica pronta.
    final (q, _) = open();
    const start = DocumentPosition(0, 0, 0);
    while (await q.step(target: start, budgetMicros: 1 << 40) ==
        LayoutStep.progressed) {}
    expect(q.index.pageCountOf(0), inInclusiveRange(2, 5));
  });

  for (final failAt in [1, 4]) {
    test('erro no corte $failAt: layout simples, um diagnóstico e no máximo '
        'um recomeço', () async {
      final sink = CollectingDiagnosticSink();
      final m = _Measurer();
      final p = scrollPaginator([_paras(400)], measurer: m, sink: sink);
      var cuts = 0;
      p.debugOnCut = () {
        if (++cuts == failAt) throw StateError('corte');
      };
      var restarts = 0;
      await finishChapterByUnits(
        p,
        onPublished: (before, now) {
          if (now < before) restarts++;
        },
      );
      expect(p.hadInternalError(0), isTrue);
      expect(restarts, lessThanOrEqualTo(1));
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutInternalError,
        ),
        hasLength(1),
      );
      // O texto todo, no layout simples; os parágrafos do primeiro layout
      // foram soltos.
      expect(p.index.isComplete(0), isTrue);
      expect(p.index.pageCountOf(0), greaterThan(10));
      expect(m.live, p.memory.paragraphCount);
      // Não recomeça de novo, nem ao refazer uma faixa.
      await p.page(p.index.length - 1);
      expect(cuts, failAt);
    });
  }

  group('medida que lança sempre no meio do capítulo', () {
    late _Measurer live;
    late BreakingMeasurer broken;
    late CollectingDiagnosticSink sink;
    late List<int> resetsSeen;
    setUp(() {
      live = _Measurer();
      sink = CollectingDiagnosticSink();
      resetsSeen = [];
    });

    BookPaginator open(List<TestChapter> book, {bool plainToo = false}) {
      broken = BreakingMeasurer(live, plainToo: plainToo);
      final p = scrollPaginator(book, measurer: broken, sink: sink);
      p.onPublishedReset = (spine) {
        // O que saiu já não está no índice, e nada do novo entrou.
        expect(p.index.pageCountOf(spine), 0);
        expect(p.index.isComplete(spine), isFalse);
        resetsSeen.add(spine);
      };
      return p;
    }

    TestChapter bad(int at) => chapter(
      [for (var i = 0; i < 400; i++) _p(1, i == at ? kBreakingText : '')]
          .join(),
      css: kBreakingCss,
    );

    void happened({
      required List<int> resets,
      required int errors,
      required int broke,
    }) {
      expect(resetsSeen, resets);
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutInternalError,
        ),
        hasLength(errors),
      );
      expect(broken.broke, broke);
    }

    test('com faixas publicadas: um aviso, um diagnóstico, layout simples, e '
        'nada do primeiro layout fica vivo', () async {
      final p = open([bad(200)]);
      await finishChapterByUnits(p);
      happened(resets: [0], errors: 1, broke: 1);
      expect(p.hadInternalError(0), isTrue);
      expect(p.index.pageCountOf(0), greaterThan(10));
      expect(live.live, p.memory.paragraphCount);
      p.dispose();
      await pumpEventQueue();
      expect(live.live, 0);
    });

    // A rolagem publica uma vez por fatia: o erro pega faixas prontas que
    // ainda não saíram. `null`: tudo numa fatia, e nenhuma saiu.
    for (final slice in <int?>[4000, null]) {
      test('no meio de uma fatia ${slice == null ? 'única' : 'de $slice µs'}, '
          'com faixas prontas por publicar', () async {
        /// Quantas faixas já saíram quando o layout lança, e o que fica.
        Future<(int, List<List<String>>)> run(int budget) async {
          final clock = FakeClock();
          live = _Measurer(clock: clock);
          resetsSeen = [];
          sink = CollectingDiagnosticSink();
          broken = BreakingMeasurer(live);
          final p = scrollPaginator(
            [bad(200)],
            measurer: broken,
            sink: sink,
            clock: clock,
          );
          var published = -1;
          broken.onBreak = () => published = p.index.pageCountOf(0);
          p.onPublishedReset = resetsSeen.add;
          await finishChapterByUnits(p, budgetMicros: budget);
          happened(resets: [if (published > 0) 0], errors: 1, broke: 1);
          expect(p.hadInternalError(0), isTrue);
          expect(live.live, p.memory.paragraphCount);
          final strips = (await stripsOf(p)).map(describeStrip).toList();
          p.dispose();
          await pumpEventQueue();
          expect(live.live, 0);
          return (published, strips);
        }

        final (ready, simple) = await run(1);
        final (published, strips) = await run(slice ?? 1 << 40);
        expect(ready, greaterThan(published), reason: 'controle');
        expect(published, slice == null ? 0 : greaterThan(0));
        expect(strips, simple);
      });
    }

    test('sem nada publicado: nenhum aviso', () async {
      final p = open([bad(0)]);
      await finishChapterByUnits(p);
      happened(resets: [], errors: 1, broke: 1);
      expect(p.hadInternalError(0), isTrue);
    });

    test('sair do capítulo e voltar: segue no layout simples, sem tentar de '
        'novo', () async {
      final p = open([
        _paras(5),
        bad(200),
        for (var i = 0; i < 5; i++) _paras(5),
      ]);
      const there = DocumentPosition(1, 0, 0);
      await _untilReady(p, there);
      while (!p.index.isComplete(1)) {
        await p.stepChapter(1, budgetMicros: 1);
      }
      await _untilReady(p, const DocumentPosition(6, 0, 0));
      expect(p.memory.heldChapters, isNot(contains(1)), reason: 'controle');
      await _untilReady(p, there);
      final page = await p.page(p.pageOf(there)!);
      expect(page.paragraphs.first.spec.baseStyle.fontFamilies.first, 'serif');
      happened(resets: [1], errors: 1, broke: 1);
    });

    test('capítulo recarregado na mesma configuração (o tema mudou a medida '
        'dele): direto no layout simples', () async {
      final others = [_paras(5), for (var i = 0; i < 5; i++) _paras(5)];
      List<TestChapter> book(String css) => [
        others.first,
        chapter(
          [for (var i = 0; i < 400; i++) _p(1, i == 200 ? kBreakingText : '')]
              .join(),
          css: css,
        ),
        ...others.skip(1),
      ];
      final p = open(book(kBreakingCss));
      const there = DocumentPosition(1, 0, 0);
      // Uma unidade por vez: há faixas publicadas quando o layout lança.
      while (!p.index.isComplete(1)) {
        await p.stepChapter(1, budgetMicros: 1);
      }
      await _untilReady(p, const DocumentPosition(6, 0, 0));
      final next = book('$kBreakingCss p{padding-left:9px}');
      expect(
        await p.recolor(
          provider: (s) async =>
              ChapterInput(document: next[s].document, styled: next[s].styled),
        ),
        isTrue,
      );
      await p.page(p.index.firstPageOfChapter(1));
      expect(p.recolorMismatches, 1, reason: 'controle');
      await _untilReady(p, there);
      while (!p.index.isComplete(1)) {
        await p.stepChapter(1, budgetMicros: 1);
      }
      expect(p.hadInternalError(1), isTrue);
      happened(resets: [1], errors: 1, broke: 1);
    });

    test('outra configuração tenta de novo, uma vez', () async {
      final p = open([bad(200)]);
      await finishChapterByUnits(p);
      await p.reconfigure(config: kTinyScrollConfig, keep: start);
      expect(p.hadInternalError(0), isFalse);
      await finishChapterByUnits(p);
      happened(resets: [0, 0], errors: 1, broke: 2);
      expect(p.hadInternalError(0), isTrue);
    });

    test('o layout simples também lança: capítulo sem páginas, sem '
        'laço', () async {
      final p = open([bad(200), _paras(5)], plainToo: true);
      await finishChapterByUnits(p);
      // O erro do layout e o do layout simples.
      happened(resets: [0], errors: 2, broke: 1);
      expect(broken.brokePlain, 1);
      expect(p.index.pageCountOf(0), 0);
      expect(live.live, 0);
    });

    test('faixa sendo refeita quando o layout lança: a nova é do layout '
        'simples', () async {
      final p = open([bad(200)]);
      while (p.index.pageCountOf(0) < 3) {
        await p.stepChapter(0, budgetMicros: 1);
      }
      p.memory.dropChapter(0);
      expect(await p.preparePage(2, budgetMicros: 1), isNull);
      await finishChapterByUnits(p);
      p.memory.dropChapter(0);
      PageContent? page;
      while (page == null) {
        page = await p.preparePage(2, budgetMicros: 1);
      }
      expect(page.paragraphs.first.spec.baseStyle.fontFamilies.first, 'serif');
      expect(page.start, p.positionOf(2));
    });

    test('depois do erro, uma imagem que falha uma vez ainda é pedida de '
        'novo', () async {
      final book = [
        bad(200),
        chapter('<p>aaaa</p><p><img src="i.png" alt="x"/></p>'),
      ];
      broken = BreakingMeasurer(live);
      var asked = 0;
      final p = BookPaginator(
        chapterCount: book.length,
        provider: (s) async =>
            ChapterInput(document: book[s].document, styled: book[s].styled),
        measurer: broken,
        config: kScrollTestConfig,
        resources: (_) async => null,
        imageSizes: (paths, _) async {
          if (++asked == 1) throw WorkerFailedException('x', fatal: false);
          return {for (final path in paths) path: const ImageSize(120, 80)};
        },
      )..onPublishedReset = resetsSeen.add;
      await finishChapterByUnits(p);
      expect(resetsSeen, [0], reason: 'controle');
      await p.stepChapter(1, budgetMicros: 1 << 40);
      expect(asked, 2);
      final page = await p.page(p.index.firstPageOfChapter(1));
      expect(page.items.whereType<ImageItem>(), hasLength(1));
    });

    test('pedidos feitos antes do erro não valem depois dele', () async {
      final p = open([bad(200)]);
      while (p.index.pageCountOf(0) < 3) {
        await p.stepChapter(0, budgetMicros: 1);
      }
      final step = p.stepChapter(0, budgetMicros: 1 << 40);
      final page = p.preparePage(2);
      await step;
      expect(resetsSeen, [0], reason: 'controle');
      expect(await page, isNull);
      expect(await p.preparePage(2, budgetMicros: 1 << 40), isNotNull);
    });
  });

  // Achados pela revisão: o que não tem texto, no topo de um embutido, também
  // não pode subir para uma faixa já publicada.
  group('sobe no máximo uma tela', () {
    final cases = {
      'uma imagem com padding':
          '<img style="margin-top:-9000px;padding-top:700px" src="i.png" '
          'alt="x"/>',
      'a região de uma tabela com a legenda abaixo do topo':
          '<ol style="padding-top:700px"><li><span style="display:inline-block;'
          'margin-top:-9000px"><table><caption style="margin-top:1500px">aaaa'
          '</caption>${_regionRows(1)}</table></span></li></ol>',
    };
    cases.forEach((name, html) {
      test(name, () async {
        final r = await compareScroll(
          chapter(
            html.startsWith('<ol')
                ? '${_p(400)}$html${_p(60)}'
                : '${_p(400)}<p>${wordsForLines(200)} $html aaaa</p>${_p(60)}',
          ),
          config: kTinyScrollConfig,
        );
        expect(r.early, greaterThan(10));
      });
    });
  });

  // O limite é de uma tela, não o topo do capítulo: o que sobe pouco no
  // começo dele fica onde sempre ficou.
  group('subida pequena no começo do capítulo: nada muda', () {
    for (final (name, head) in [
      ('margem negativa', '<p style="margin-top:-6px">aaaa bbbb</p>'),
      (
        'margem negativa num bloco com padding',
        '<div style="padding-top:2px"><p style="margin-top:-9px">aaaa</p></div>',
      ),
      (
        'embutido com conteúdo acima da linha',
        '<p>aaaa <span style="display:inline-block">'
            '<span style="display:block;margin-top:-7px">bb</span></span></p>',
      ),
      (
        'imagem em linha que passa do topo da linha',
        '<p><img src="i.png" alt="" style="margin-top:-9px"/> aaaa</p>',
      ),
      (
        'float com margem negativa',
        '<div style="float:left;margin-top:-8px">bb</div><p>aaaa</p>',
      ),
      (
        'tabela com margem negativa',
        '<table style="margin-top:-8px"><tr><td>bb</td></tr></table>',
      ),
    ]) {
      test(name, () async {
        final c = chapter('$head${_p(3) * 6}');
        final p = scrollPaginator([c]);
        await finishChapterByUnits(p);
        // Sem o cabeçalho: a referência crua não tem o início que o índice
        // guarda.
        List<String> drawn(List<PageContent> strips) => [
          for (final s in strips) ...describeStrip(s, byLine: true).skip(1),
        ];
        final got = drawn(await stripsOf(p));
        final want = drawn(referenceStripsOf(c));
        final at = firstDifference(got, want, tolerance: kStripTolerance);
        expect(
          at,
          -1,
          reason:
              '${got.elementAtOrNull(at < 0 ? 0 : at)} x '
              '${want.elementAtOrNull(at < 0 ? 0 : at)}',
        );
      });
    }
  });

  test('alvo num float ainda em montagem, com o começo do parágrafo já '
      'pronto', () async {
    final body =
        '<br/><span style="float:right;width:150px"><p>'
        '<span style="display:inline-block">'
        '${List.filled(400, 'ccccccc').join(' ')}</span></p></span>bb bb bb';
    for (final config in [kScrollTestConfig, kTinyScrollConfig]) {
      await compareScroll(chapter(body), config: config);
    }
  });

  test('tabela que passa do fim do capítulo: a região acaba nele', () async {
    final body =
        '${_p(100)}<div style="margin-bottom:-140px"><table>'
        '${_regionRows(8)}</table></div><p>aaaa</p>';
    final c = chapter(body);
    final r = await compareScroll(c, config: kTinyScrollConfig);
    expect(r.early, greaterThan(3));
    // Controle: a tabela passa do fim, e a última faixa mostra parte dela.
    final p = scrollPaginator([c], config: kTinyScrollConfig);
    await finishChapterByUnits(p);
    final last = (await stripsOf(p)).last;
    expect(last.items.whereType<TableRegionItem>().map((r) => r.rect.bottom), [
      lessThan(last.clip.bottom),
    ]);
  });

  test(
    'primeira faixa sem conteúdo de leitura: o início é o de uma vez',
    () async {
      final c = chapter(
        '<ul style="min-height:900px"><li></li></ul>${_p(100, 'zzz')}',
      );
      await compareScroll(c, config: kTinyScrollConfig);
    },
  );

  // Achado pelo sorteio (semente 12467): o marcador é tudo o que há de um
  // item vazio, e subia sem limite para uma faixa já publicada.
  for (final box in ['float:left', 'display:inline-block']) {
    test(
      'marcador de item vazio que sobe dentro de um embutido: $box',
      () async {
        final r = await compareScroll(
          chapter(
            '${_p(200)}<div style="$box;width:150px"><p>aaaa</p>'
            '<ul style="margin-top:-3000px"><li></li></ul></div>${_p(100)}',
          ),
        );
        expect(r.early, greaterThan(3));
      },
    );
  }
}
