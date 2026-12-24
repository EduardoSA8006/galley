// A rolagem com o capítulo ainda em montagem (spec da rolagem progressiva,
// §§3, 4 e 7): o texto pronto não se move enquanto o resto chega, o topo além
// dele não é posição de leitura, e o fim provisório não é fim. As fatias são
// contadas pelo driver falso; nada de tempo de parede.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/search_hit.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_handles.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/breaking_measurer.dart';
import '../../../support/controller_harness.dart';
import '../../../support/memory_probe.dart';
import '../../../support/reader_fixture.dart';
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

const double _h = 600;

GalleyLayout _layout({double side = 24}) => GalleyLayout(
  mode: ReadingMode.scroll,
  margins: PageInsets(left: side, right: side, top: 24, bottom: 24),
);

/// O leitor sobre um livro de capítulos com [sizes] parágrafos de `lines`
/// linhas (2, se não vier).
class _Reader {
  _Reader(this.tester, this.h, this.factory, this.tracker);

  final WidgetTester tester;
  final ControllerHarness h;
  final CountingPaintFactory factory;
  final NativeTracker tracker;

  /// O medidor que lança, com `breaksAt` (capítulo → parágrafo).
  BreakingMeasurer? broken;

  static Future<_Reader> open(
    WidgetTester tester,
    List<int> sizes, {
    int at = 0,
    int lines = 2,
    double inset = 0,
    DocumentPosition? position,
    FaultPlan? faults,
    Map<int, int> breaksAt = const {},
    bool plainBreaks = false,
    bool links = false,
  }) async {
    tester.view
      ..physicalSize = const Size(400, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: sizes.length,
        css:
            '${breaksAt.isEmpty ? 'body{margin:0}' : kBreakingCss} '
            'p{margin:0 0 8px}',
        body: (s) {
          String p(int i) => links
              ? '<p><a href="https://exemplo.org/$i">aaaa aaaa</a> '
                    '${wordsForLines(lines)}</p>'
              : '<p>${wordsForLines(lines)}</p>';
          return [
            for (var i = 0; i < sizes[s]; i++)
              i == breaksAt[s] ? '<p>$kBreakingText</p>' : p(i),
          ].join();
        },
      ),
    ))!;
    final tracker = NativeTracker()..install();
    addTearDown(tracker.uninstall);
    final factory = CountingPaintFactory();
    BreakingMeasurer? broken;
    final h = ControllerHarness(
      layout: _layout(),
      trackMeasurer: true,
      wrapMeasurer: breaksAt.isEmpty
          ? null
          : (inner) => broken = BreakingMeasurer(inner, plainToo: plainBreaks),
      paintFactory: factory,
      sourceFactory: faults == null
          ? null
          : (b, _, _) =>
                FaultChapterSource.open(b, faults, ManualSupervisorClock()),
    )..settler = tester.pump;
    final r = _Reader(tester, h, factory, tracker)..broken = broken;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, _h),
            padding: EdgeInsets.only(top: inset),
          ),
          child: GalleyReader(controller: h.controller),
        ),
      ),
    );
    final opened = h.controller.open(
      book,
      at: position ?? DocumentPosition(at, 0, 0),
    );
    for (var i = 0; i < 5000 && h.state.status is! ReaderReady; i++) {
      await tester.pump();
      await h.driver.urgentUpTo(1);
    }
    await opened;
    await r.frame();
    return r;
  }

  BookPaginator get paginator => h.engine.paginator!;

  RenderGalleyScrollSliver get sliver =>
      tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;

  ScrollPosition get scroll =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  /// Um quadro e o relatório dele, sem fatia nenhuma.
  Future<void> frame() => tester.pump(const Duration(milliseconds: 16));

  /// Um quadro com [urgent] fatias urgentes e [background] de fundo.
  Future<void> tick({int urgent = 1, int background = 0}) async {
    await h.driver.urgentUpTo(urgent);
    await h.driver.backgroundOnly(slices: background);
    await frame();
  }

  /// Quadros até [done], conferindo [each] em cada um.
  Future<void> until(
    bool Function() done, {
    void Function()? each,
    int background = 1,
  }) async {
    for (var i = 0; !done(); i++) {
      if (i > 1000) fail('não terminou');
      await tick(background: background);
      each?.call();
    }
  }

  /// A rolagem do usuário até [pixels] e o repouso dela.
  Future<void> scrollTo(double pixels) async {
    scroll.jumpTo(pixels);
    await frame();
    await tester.pump(const Duration(milliseconds: 300));
    await frame();
  }

  /// Onde a faixa ([spine], [local]) está na tela, ou `null` fora dela.
  double? topOf(int spine, int local) {
    for (final (k, rect) in sliver.visibleRects) {
      if (k.spine == spine && k.local == local) return rect.top;
    }
    return null;
  }

  /// O que está vivo: parágrafos medidos e de pintura, `Picture` e retenções.
  (int, int, int, int) get alive => (
    (h.measurer as TrackingMeasurer).live,
    factory.live,
    tracker.pictures.length,
    h.engine.pages!.debugRetained,
  );

  double get ready => paginator.partialScrollOf(0)!.extent;

  List<T> events<T extends ReaderEvent>() => h.events.whereType<T>().toList();

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// A posição no topo da tela, pelo que está desenhado.
DocumentPosition _topLine(_Reader r) {
  final (key, rect) = r.sliver.visibleRects.first;
  final page = r.h.engine.pages!.snapshotOf(key)!.content;
  return positionAtPoint(page, page.clip.left + 1, 1 - rect.top)!;
}

/// Onde a linha de [p] está na tela, pelo que está desenhado.
double _drawnTop(_Reader r, DocumentPosition p) => [
  for (final (key, rect) in r.sliver.visibleRects)
    for (final box in rectsForRange(
      r.h.engine.pages!.snapshotOf(key)!.content,
      p,
      DocumentPosition(p.spineIndex, p.node, p.offset + 1),
    ))
      rect.top + box.top,
].reduce(math.min);

void main() {
  group('altura', () {
    testWidgets('o texto aparece com o capítulo em montagem e não se move até '
        'ele completar', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      expect(r.paginator.index.isComplete(0), isFalse);
      expect(r.sliver.visibleStrips, isNotEmpty);
      await r.scrollTo(250);
      final top = r.topOf(0, 0);
      expect(top, -250);
      await r.until(
        () => r.paginator.index.isComplete(0),
        each: () => expect(r.topOf(0, 0), top),
      );
      await r.frame();
      expect(r.topOf(0, 0), top);
      expect(r.sliver.debugUncoveredPaint, isNull);
      await r.close();
    });

    testWidgets('topo no esqueleto: o texto entra no lugar, sem mover a '
        'rolagem', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final at = r.ready + 1000;
      await r.scrollTo(at);
      expect(r.sliver.visibleStrips, isEmpty);
      expect(r.sliver.debugUncoveredPaint, StripPaint.genericSkeleton);
      await r.until(
        () => r.sliver.visibleStrips.isNotEmpty,
        each: () => expect(r.scroll.pixels, at),
      );
      expect(r.paginator.index.isComplete(0), isFalse);
      await r.close();
    });

    testWidgets('esqueleto no topo e o capítulo seguinte na tela: o texto '
        'dele não se move quando o de cima completa', (tester) async {
      final r = await _Reader.open(tester, [800, 60, 5]);
      final model = r.sliver.strips!.model;
      await r.scrollTo(model.offsetOf(1) - 200);
      expect(r.sliver.visibleStrips, isEmpty);
      await r.until(() => r.topOf(1, 0) != null);
      expect(r.paginator.index.isComplete(0), isFalse);
      final top = r.topOf(1, 0);
      final before = model.extentOf(0);
      await r.until(
        () => r.paginator.index.isComplete(0),
        each: () => expect(r.topOf(1, 0), closeTo(top!, 1e-6)),
      );
      await r.frame();
      expect(model.extentOf(0), isNot(before), reason: 'controle');
      expect(r.topOf(1, 0), closeTo(top!, 1e-6));
      await r.close();
    });

    testWidgets('último capítulo, topo no fim do que está pronto: completar '
        'não encolhe a rolagem sob o leitor', (tester) async {
      final r = await _Reader.open(tester, [90]);
      expect(r.paginator.index.isComplete(0), isFalse);
      await r.scrollTo(r.ready - 20);
      final top = r.topOf(0, r.sliver.visibleStrips.first.local);
      final key = r.sliver.visibleStrips.first;
      await r.until(
        () => r.paginator.index.isComplete(0),
        each: () => expect(r.topOf(0, key.local), top),
      );
      await r.frame();
      expect(r.topOf(0, key.local), top);
      await r.close();
    });

    testWidgets('faixas da vista: nenhuma além das prontas do capítulo do '
        'topo; as do seguinte, sim', (tester) async {
      final r = await _Reader.open(tester, [800, 60, 5]);
      final strips = r.sliver.strips!;
      final start = strips.model.offsetOf(1);
      expect(strips.stripsIn(start - 300, start), isEmpty);
      await r.scrollTo(start - 200);
      await r.until(() => strips.countOf(1) > 0);
      expect(
        strips.stripsIn(start - 300, start + 10).map((k) => (k.spine, k.local)),
        [(1, 0)],
      );
      final near = strips.nearest(0)!;
      expect((near.spine, near.local), (0, strips.countOf(0) - 1));
      await r.close();
    });
  });

  testWidgets('arremesso que alcança a frente ainda não montada: esqueleto, '
      'nunca branco, e nenhum salto quando o texto chega', (tester) async {
    final r = await _Reader.open(tester, [800, 5]);
    await tester.fling(find.byType(Scrollable), const Offset(0, -300), 6000);
    // O 1º quadro da inércia só marca o começo dela.
    await r.frame();
    var last = r.scroll.pixels;
    var step = double.infinity;
    var skeleton = 0;
    var inkAfter = 0;
    var frames = 0;
    var arrived = false;
    // A montagem só anda depois de o leitor passar do que está pronto.
    for (; r.scroll.isScrollingNotifier.value; frames++) {
      if (frames > 2000) fail('o arremesso não para');
      if (skeleton > 3) await r.h.driver.urgentUpTo(1);
      await r.frame();
      // Só a inércia move a tela, cada vez mais devagar.
      final moved = r.scroll.pixels - last;
      expect(moved, inInclusiveRange(0, step + 0.01), reason: 'quadro $frames');
      step = moved;
      last = r.scroll.pixels;
      final start = r.sliver.strips!.model.offsetOf(0);
      for (final (k, rect) in r.sliver.visibleRects) {
        expect(rect.top, closeTo(start + k.local * _h - last, 1e-6));
      }
      expect(r.sliver.debugUncoveredPaint, isNot(StripPaint.background));
      expect(
        r.sliver.debugStripPaint.values,
        everyElement(isNot(StripPaint.background)),
      );
      if (r.sliver.debugUncoveredPaint != null) {
        skeleton++;
      } else if (skeleton > 0 && moved > 0) {
        arrived = true;
      }
    }
    expect(skeleton, greaterThan(3), reason: 'controle: passou do pronto');
    expect(arrived, isTrue, reason: 'controle: o texto chegou em movimento');
    expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
    // Parado: o texto entra no lugar.
    await r.until(() {
      final ink =
          r.sliver.debugUncoveredPaint == null &&
          r.sliver.debugStripPaint.values.every((p) => p == StripPaint.ink);
      if (ink) inkAfter++;
      return inkAfter > 0 && r.paginator.index.isComplete(0);
    }, each: () => expect(r.scroll.pixels, last));
    await r.close();
  });

  group('faixas antigas durante a troca', () {
    /// Uma troca de margem parada no meio: a tela é a antiga, com o pedido à
    /// espera. Devolve as faixas antigas.
    Future<List<PageKey>> held(_Reader r) async {
      final old = r.sliver.visibleStrips;
      r.h.controller.layout = _layout(side: 60);
      await r.frame();
      await r.frame();
      expect(r.h.engine.session!.hasPendingRequest, isTrue);
      expect(r.sliver.visibleStrips, old, reason: 'controle: tela antiga');
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      return old;
    }

    void gone(_Reader r, List<PageKey> old) {
      final generation = r.h.engine.session!.generation;
      for (final k in old) {
        expect(k.generation, isNot(generation));
        expect(r.h.engine.pages!.snapshotOf(k), isNull, reason: '$k');
      }
      expect(r.sliver.visibleStrips.map((k) => k.generation).toSet(), {
        generation,
      });
    }

    testWidgets('trocada: nada antigo fica, e a memória é a de antes', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [120, 5]);
      // A página que sai fica presa até a montagem seguinte (para a
      // transição): uma rolada, ida e volta, solta as da troca.
      Future<void> settle() async {
        for (final at in [_h, 0.0, 0.0]) {
          await r.scrollTo(at);
          for (var i = 0; i < 3; i++) {
            await r.h.drain();
            await r.frame();
          }
        }
      }

      await settle();
      final before = r.alive;
      for (var i = 0; i < 3; i++) {
        final old = await held(r);
        await r.until(() => !r.h.engine.session!.hasPendingRequest);
        await settle();
        gone(r, old);
        r.h.controller.layout = _layout();
        await settle();
        // O capítulo vizinho pode sair da memória: medidos, nunca mais.
        final (measured, painted, pictures, retained) = r.alive;
        expect(measured, lessThanOrEqualTo(before.$1), reason: 'volta $i');
        expect(
          (painted, pictures, retained),
          (before.$2, before.$3, before.$4),
          reason: 'volta $i',
        );
      }
      await r.close();
    });

    testWidgets('outro capítulo no meio da troca: nada do antigo fica', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [800, 5, 5, 60]);
      final old = await held(r);
      final away = r.h.controller.goTo(const DocumentPosition(3, 0, 0));
      await r.until(() => !r.h.engine.session!.hasPendingRequest);
      await away;
      await r.frame();
      await r.frame();
      gone(r, old);
      expect(r.sliver.visibleStrips.map((k) => k.spine).toSet(), {3});
      await r.close();
    });

    testWidgets('livro fechado no meio da troca: zero parágrafos, Picture e '
        'retenções', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      await held(r);
      final store = r.h.engine.pages!;
      final measurer = r.h.measurer as TrackingMeasurer;
      expect(r.tracker.pictures, isNotEmpty, reason: 'controle');
      await r.close();
      await tester.pump();
      expect(measurer.live, 0);
      expect(r.factory.live, 0);
      expect(r.tracker.pictures, isEmpty);
      expect(store.debugRetained, 0);
    });
  });

  group('posição', () {
    testWidgets('topo no esqueleto: a posição fica na última exata; o texto '
        'chega e sai um PageChanged e um PositionSettled', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final state = r.h.state;
      r.h.events.clear();
      await r.scrollTo(r.ready + 30 * _h);
      for (var i = 0; i < 3; i++) {
        await r.tick();
      }
      expect(r.sliver.visibleStrips, isEmpty);
      expect(r.h.state.position, state.position);
      expect(r.h.state.resumePosition, state.resumePosition);
      expect(r.h.state.page, state.page);
      expect(r.events<PageChanged>(), isEmpty);
      expect(r.events<PositionSettled>(), isEmpty);
      await r.until(() => r.paginator.index.isComplete(0));
      await r.frame();
      expect(r.events<PageChanged>(), hasLength(1));
      expect(r.events<PageChanged>().single.origin, PageChangeOrigin.gesture);
      expect(r.events<PositionSettled>(), hasLength(1));
      expect(r.h.state.resumePosition! > state.resumePosition!, isTrue);
      expect(r.h.state.position, r.h.state.resumePosition);
      await r.close();
    });

    // Parágrafos longos: a altura real fica abaixo da estimada, e o fim
    // provisório vira o fim de verdade. Curtos: ela passa da estimada, e o
    // leitor fica à mesma distância do começo, antes do fim.
    for (final (name, size, lines) in [
      ('menor que a estimada', 80, 20),
      ('maior que a estimada', 800, 2),
    ]) {
      testWidgets('fim provisório do livro não é fim, com a altura real '
          '$name', (tester) async {
        final r = await _Reader.open(tester, [size], lines: lines);
        final shorter = lines > 2;
        final resume = r.h.state.resumePosition;
        final model = r.sliver.strips!.model;
        r.h.events.clear();
        await r.scrollTo(r.scroll.maxScrollExtent);
        final at = r.scroll.pixels;
        for (var i = 0; i < 3; i++) {
          await r.tick();
        }
        expect(r.paginator.index.isComplete(0), isFalse);
        final before = model.extentOf(0);
        expect(r.h.state.isLastPage, isFalse);
        expect(r.h.state.progress, lessThan(1));
        expect(r.h.state.pagesLeftInChapter, isNull);
        expect(r.h.state.resumePosition, resume);
        expect(r.events<PositionSettled>(), isEmpty);
        expect(r.events<BookEndReached>(), isEmpty);
        await r.until(() => r.paginator.index.isComplete(0));
        await r.frame();
        expect(model.extentOf(0) < before, shorter, reason: 'controle');
        // Sem gesto novo.
        expect(r.events<PositionSettled>(), hasLength(1));
        if (shorter) {
          expect(r.scroll.pixels, closeTo(r.scroll.maxScrollExtent, 0.5));
          expect(r.events<BookEndReached>(), hasLength(1));
          expect(
            r.h.events.lastIndexWhere((e) => e is PositionSettled),
            lessThan(r.h.events.indexWhere((e) => e is BookEndReached)),
          );
        } else {
          expect(r.scroll.pixels, at);
          expect(r.events<BookEndReached>(), isEmpty);
        }
        expect(r.h.state.isLastPage, shorter);
        await r.close();
      });
    }

    testWidgets('esqueleto no topo, o capítulo seguinte na tela: ele ganha '
        'texto e os pedidos saem, sem evento nem posição nova', (tester) async {
      final r = await _Reader.open(tester, [800, 60, 5]);
      final state = r.h.state;
      r.h.events.clear();
      await r.scrollTo(r.sliver.strips!.model.offsetOf(1) - 200);
      expect(r.h.engine.session!.debugDemands.map((d) => d.spine), contains(1));
      await r.until(() => r.topOf(1, 0) != null);
      await r.until(
        () =>
            r.h.engine.pages!.snapshotOf(r.sliver.visibleStrips.first) != null,
      );
      expect(r.paginator.index.isComplete(0), isFalse);
      expect(r.events<PageChanged>(), isEmpty);
      expect(r.events<PositionSettled>(), isEmpty);
      expect(r.h.state.position, state.position);
      expect(r.h.state.page, state.page);
      expect(r.h.engine.session!.topUnknown, isTrue);
      await r.until(() => r.paginator.index.isComplete(0));
      await r.frame();
      expect(r.events<PageChanged>(), hasLength(1));
      expect(r.h.state.position!.spineIndex, 0);
      await r.close();
    });

    testWidgets('goTo além do que está pronto espera na tela atual e pousa '
        'na linha certa', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final node = r.paginator.positionOf(2).node;
      final target = DocumentPosition(0, node * 8, 0);
      expect(r.paginator.pageOf(target), isNull);
      final done = r.h.controller.goTo(target);
      await r.tick();
      expect(r.scroll.pixels, 0);
      await r.until(() => r.scroll.pixels > 0);
      await done;
      expect(r.paginator.index.isComplete(0), isFalse);
      final page = r.paginator.pageOf(target)!;
      expect(r.sliver.visibleStrips.map((k) => k.local), contains(page));
      await r.close();
    });

    // O alvo cai em qualquer ponto do que cada fatia publica, inclusive na
    // última faixa pronta: o salto espera o resto da tela, do mesmo capítulo.
    testWidgets('goTo a qualquer distância: no quadro do salto a tela já está '
        'cheia', (tester) async {
      for (var i = 20; i < 40; i++) {
        final r = await _Reader.open(tester, [300, 5]);
        final step = r.paginator.positionOf(1).node / 4;
        final target = DocumentPosition(0, (step * i).round(), 0);
        final done = r.h.controller.goTo(target);
        await r.until(
          () => !r.h.engine.session!.hasPendingRequest,
          background: 0,
        );
        await done;
        await r.frame();
        final reason = 'nó ${target.node}';
        expect(r.scroll.pixels, greaterThan(0), reason: reason);
        expect(r.sliver.debugUncoveredPaint, isNull, reason: reason);
        expect(
          r.sliver.debugStripPaint.values,
          everyElement(StripPaint.ink),
          reason: reason,
        );
        expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
        await r.close();
      }
    });

    // O topo num capítulo sem faixa nenhuma é informado como o começo dele:
    // pedir esse começo ainda é um pedido.
    testWidgets('sumário do capítulo em cujo esqueleto o leitor está: vai ao '
        'começo dele', (tester) async {
      final r = await _Reader.open(tester, [5, 800, 5], at: 2);
      final model = r.sliver.strips!.model;
      await r.scrollTo(model.offsetOf(2) - 2000);
      expect(model.publishedOf(1), 0, reason: 'controle');
      const target = DocumentPosition(1, 0, 0);
      var landed = false;
      final done = r.h.controller.goTo(target).then((_) => landed = true);
      await r.until(() => landed);
      await done;
      await r.frame();
      expect(r.scroll.pixels, closeTo(model.offsetOf(1), 0.5));
      expect(r.topOf(1, 0), 0);
      expect(r.h.state.position, target);
      await r.close();
    });

    for (final (name, sizes, at, start) in [
      ('do capítulo em montagem', [800, 5], 0, 6000.0),
      ('de um capítulo sem texto nenhum', [5, 800, 5], 2, -6000.0),
    ]) {
      testWidgets('next e previous com o topo no esqueleto $name: uma tela a '
          'partir dali, quando o texto chega', (tester) async {
        for (final step in [1, -1]) {
          final r = await _Reader.open(tester, sizes, at: at);
          final model = r.sliver.strips!.model;
          final chapter = sizes.indexOf(800);
          await r.scrollTo(
            start > 0 ? r.ready + start : model.offsetOf(at) + start,
          );
          final from = r.scroll.pixels - model.offsetOf(chapter);
          var landed = false;
          final done =
              (step > 0 ? r.h.controller.next() : r.h.controller.previous())
                  .then((_) => landed = true);
          final before = r.scroll.pixels;
          await r.tick(background: 1);
          expect(r.scroll.pixels, before, reason: 'espera na tela atual');
          await r.until(() => landed);
          await done;
          await r.frame();
          final to = r.scroll.pixels - model.offsetOf(chapter);
          // Na primeira linha inteira da faixa.
          final strip = ((from / _h).floor() + step) * _h;
          expect(to, inInclusiveRange(strip, strip + 30), reason: 'de $from');
          expect(r.h.state.position!.spineIndex, chapter);
          expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
          await r.close();
        }
      });
    }

    testWidgets('next no esqueleto de um capítulo que acaba antes dali: a '
        'última tela dele, sem pular texto', (tester) async {
      // Altura real bem abaixo da estimada.
      final r = await _Reader.open(tester, [80, 60], lines: 20);
      final model = r.sliver.strips!.model;
      await r.scrollTo(model.offsetOf(1) - _h - 50);
      final estimated = model.extentOf(0);
      expect(r.h.engine.session!.topUnknown, isTrue, reason: 'controle');
      var landed = false;
      final done = r.h.controller.next().then((_) => landed = true);
      await r.until(() => landed);
      await done;
      await r.frame();
      expect(model.extentOf(0), lessThan(estimated - _h), reason: 'controle');
      expect(r.h.state.position!.spineIndex, 0);
      expect(
        r.sliver.visibleStrips.first.local,
        r.paginator.index.pageCountOf(0) - 1,
      );
      await r.close();
    });

    testWidgets('goTo na mesma tela durante a montagem: o resto do capítulo '
        'continua', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      for (var i = 0; i < 3; i++) {
        await r.tick(background: 1);
      }
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      final done = r.h.controller.goTo(const DocumentPosition(0, 0, 0));
      await r.tick();
      await done;
      // Só fatias de fundo: a ociosa não conta.
      await r.until(() => r.paginator.index.isComplete(0));
      await r.close();
    });

    testWidgets('fim do livro na tela com o topo no esqueleto: não é a última '
        'página, e a montagem mira o que aparece', (tester) async {
      final r = await _Reader.open(tester, [800, 3]);
      await r.scrollTo(r.sliver.strips!.model.offsetOf(1) - 200);
      await r.until(() => r.paginator.index.isComplete(1));
      await r.scrollTo(r.scroll.maxScrollExtent);
      await r.tick();
      expect(r.topOf(1, 0), isNotNull, reason: 'controle');
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      expect(r.h.engine.session!.topUnknown, isTrue, reason: 'controle');
      expect(r.h.state.isLastPage, isFalse);
      expect(r.h.state.position!.spineIndex, 0);
      expect(r.h.engine.scheduler!.target!.spineIndex, 1);
      await r.close();
    });

    testWidgets('topo no esqueleto do capítulo seguinte: as páginas que faltam '
        'são as da última posição exata', (tester) async {
      final r = await _Reader.open(tester, [60, 800, 5]);
      await r.until(() => r.paginator.index.isComplete(0));
      final count = r.paginator.index.pageCountOf(0);
      await r.scrollTo((count - 2) * _h);
      await r.until(() => (r.paginator.partialScrollOf(1)?.strips ?? 0) > 6);
      final left = r.h.state.pagesLeftInChapter;
      expect(left, lessThan(3), reason: 'controle');
      final ready = r.paginator.partialScrollOf(1)!.extent;
      await r.scrollTo(r.sliver.strips!.model.offsetOf(1) + ready + 9000);
      expect(r.h.engine.session!.topUnknown, isTrue, reason: 'controle');
      expect(r.h.state.position!.spineIndex, 0);
      expect(r.h.state.pagesLeftInChapter, left);
      await r.close();
    });

    testWidgets('com o topo no esqueleto, goTo à posição de antes volta a '
        'ela', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final before = r.h.state.position!;
      await r.scrollTo(r.ready + 30 * _h);
      final back = r.h.controller.goTo(before);
      await r.tick();
      await r.frame();
      await back;
      expect(r.h.engine.session!.topUnknown, isFalse);
      expect(r.scroll.pixels, 0);
      expect(r.h.state.position, before);
      await r.close();
    });
  });

  // Um capítulo sem faixa nenhuma vale como o trecho sem texto do parcial: o
  // começo dele não é onde o leitor está.
  group('topo num capítulo ainda sem texto', () {
    /// O fim do livro na tela, com o último capítulo mais curto que ela.
    Future<_Reader> atEnd(WidgetTester tester, {DocumentPosition? position}) =>
        _Reader.open(tester, [5, 800, 3], at: 2, position: position);

    void place(_Reader r, ReaderState before) {
      final now = r.h.state;
      expect(now.resumePosition, before.resumePosition);
      expect(now.position, before.position);
      expect(now.progress, before.progress);
      expect(now.isLastPage, isFalse);
      expect(r.events<BookEndReached>(), isEmpty);
    }

    testWidgets('no fim do livro, abrir e trocar a letra duas vezes não perde '
        'o lugar; fechar ali e reabrir volta a ele', (tester) async {
      var r = await atEnd(tester);
      expect(r.paginator.index.pageCountOf(1), 0, reason: 'controle');
      expect(r.h.engine.session!.topUnknown, isTrue);
      const at = DocumentPosition(2, 0, 0);
      expect(r.h.state.resumePosition, at);
      expect(r.h.state.page, isNotNull);
      for (final size in [0.9, 0.8]) {
        r.h.controller.preferences = ReaderPreferences(
          fontSize: Preference(size),
        );
        for (var i = 0; i < 6; i++) {
          await r.tick();
          expect(r.h.state.resumePosition, at, reason: 'letra $size');
          expect(r.events<BookEndReached>(), isEmpty);
        }
      }
      expect(r.paginator.index.isComplete(1), isFalse, reason: 'controle');
      final before = r.h.state;
      final saved = before.resumePosition!;
      await r.close();

      r = await atEnd(tester, position: saved);
      expect(r.h.state.resumePosition, saved);
      expect(r.topOf(2, 0), isNotNull);
      expect(r.h.state.progress, closeTo(before.progress, 0.02));
      await r.close();
    });

    testWidgets('subir até ele: posição, página e progresso ficam nos da '
        'última posição exata até o texto chegar', (tester) async {
      final r = await _Reader.open(tester, [5, 800, 60], at: 2);
      final before = r.h.state;
      r.h.events.clear();
      final start = r.sliver.strips!.model.offsetOf(2);
      await r.scrollTo(start - 300);
      await r.until(
        () => !r.h.engine.session!.topUnknown,
        each: () {
          if (r.h.engine.session!.topUnknown) {
            place(r, before);
            expect(r.h.state.page, before.page);
          }
        },
      );
      expect(r.h.state.position!.spineIndex, 1);
      expect(r.h.state.position!.node, greaterThan(1000), reason: 'o fim dele');
      await r.until(() => r.events<PositionSettled>().isNotEmpty);
      expect(r.h.state.resumePosition, r.h.state.position);
      await r.close();
    });

    testWidgets('capítulo que falha: o bloco de aviso dá a posição', (
      tester,
    ) async {
      final r = await _Reader.open(
        tester,
        [5, 800, 60],
        at: 2,
        faults: FaultPlan()..crashOn(1, times: 2),
      );
      await r.scrollTo(r.sliver.strips!.model.offsetOf(2) - 300);
      await r.until(() => r.paginator.index.isComplete(1));
      for (var i = 0; i < 2; i++) {
        await r.tick(background: 1);
      }
      expect(r.h.engine.session!.topUnknown, isFalse);
      expect(r.h.state.position!.spineIndex, 1);
      await r.until(() => r.events<PositionSettled>().isNotEmpty);
      expect(r.h.state.resumePosition!.spineIndex, 1);
      await r.close();
    });

    testWidgets('capítulo vazio de verdade: a posição é a do que aparece', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [60, 0, 60], at: 2);
      await r.scrollTo(r.sliver.strips!.model.offsetOf(2) - 100);
      await r.until(
        () =>
            r.paginator.index.isComplete(0) && r.paginator.index.isComplete(1),
      );
      await r.frame();
      expect(r.paginator.index.pageCountOf(1), 0, reason: 'controle');
      expect(r.h.engine.session!.topUnknown, isFalse);
      expect(r.sliver.visibleStrips, isNotEmpty);
      expect(
        r.h.state.position!.spineIndex,
        r.sliver.visibleStrips.first.spine,
      );
      await r.close();
    });
  });

  // O texto vem do livro, e só o desenho depende do que está montado.
  group('na fronteira do que está pronto', () {
    /// O começo da última faixa pronta do capítulo 0 e uma posição umas 20
    /// faixas adiante.
    (DocumentPosition, DocumentPosition) around(_Reader r) {
      final last = r.paginator.partialScrollOf(0)!.strips - 1;
      final start = DocumentPosition(0, r.paginator.positionOf(last).node, 0);
      final end = DocumentPosition(0, start.node * 20 ~/ last, 3);
      expect(r.paginator.pageOf(end), isNull, reason: 'controle');
      return (start, end);
    }

    Finder handle({required bool start}) => find.byWidgetPredicate(
      (w) => w is SelectionHandle && w.isStart == start,
    );

    testWidgets('seleção que passa dali: o texto inteiro já; a alça do fim '
        'quando a faixa dela chega', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final (start, end) = around(r);
      await r.scrollTo(r.ready - 400);
      r.h.controller.select(start, end);
      await r.frame();
      final selected = r.h.controller.selection.value!;
      expect((selected.start, selected.end), (start, end));
      expect(selected.text.length, greaterThan(1000));
      expect(handle(start: false), findsNothing);
      await r.until(
        () => r.paginator.pageOf(end) != null,
        each: () {
          final now = r.h.controller.selection.value!;
          expect((now.start, now.end), (start, end));
          expect(now.text, selected.text);
        },
      );
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      await r.scrollTo(r.paginator.pageOf(end)! * _h);
      await r.until(() => handle(start: false).evaluate().isNotEmpty);
      expect(handle(start: true), findsNothing);
      expect(r.h.controller.selection.value!.text, selected.text);
      await r.close();
    });

    testWidgets('fala que passa dali: a tela fica no texto e acompanha a '
        'frase de agora quando ela chega', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final (start, end) = around(r);
      r.h.events.clear();
      DocumentPosition plus(DocumentPosition p, int nodes) =>
          DocumentPosition(0, p.node + nodes, 0);
      final first = r.h.controller.showSpoken(end, plus(end, 1));
      await r.tick();
      expect(r.scroll.pixels, 0);
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      // A voz não espera a tela: já vai na frase seguinte.
      final now = plus(end, 60);
      final second = r.h.controller.showSpoken(now, plus(now, 1));
      expect(r.h.engine.session!.marks.spoken!.start, now);
      await r.until(
        () => !r.h.engine.session!.hasPendingRequest,
        each: () => expect(
          r.sliver.debugStripPaint.values,
          allOf(isNotEmpty, everyElement(StripPaint.ink)),
        ),
      );
      await first;
      await second;
      await r.frame();
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      expect(r.h.engine.session!.isInView(now), isTrue);
      expect(r.events<PageChanged>(), hasLength(1));
      expect(r.events<PageChanged>().single.origin, PageChangeOrigin.speech);
      expect(start < now, isTrue);
      await r.close();
    });

    testWidgets('busca: acha também o que ainda não foi montado, e ir a um '
        'resultado de lá pousa nele', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      final total = r.paginator.treeOf(0)!;
      final search = r.h.controller.search(
        'aaaa',
        options: const SearchOptions(maxResults: 100000),
      );
      final hits = <SearchHit>[];
      search.results.listen(hits.add);
      var over = false;
      unawaited(search.done.then((_) => over = true));
      for (var i = 0; !over && i < 100; i++) {
        await r.frame();
      }
      expect(over, isTrue);
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      expect(hits, isNotEmpty);
      final inChapter = hits.where((h) => h.start.spineIndex == 0).toList();
      expect(
        inChapter.last.start.node,
        greaterThan(total.nodeCount * 0.9),
        reason: 'até o fim do capítulo',
      );
      final (_, end) = around(r);
      final hit = inChapter.firstWhere((h) => h.start > end);
      final done = r.h.controller.showSearchHit(hit);
      await r.until(() => !r.h.engine.session!.hasPendingRequest);
      await done;
      await r.frame();
      expect(r.h.engine.session!.isInView(hit.start), isTrue);
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      await r.close();
    });
  });

  // O parágrafo 200 (ou outro) lança sempre que é medido com o estilo do
  // livro: o capítulo passa ao layout simples.
  group('erro interno no meio do capítulo', () {
    int generation(_Reader r) => r.h.engine.session!.generation;

    /// O layout simples do capítulo [spine] já saiu.
    bool failed(_Reader r, [int spine = 0]) =>
        r.paginator.hadInternalError(spine) &&
        r.paginator.index.isComplete(spine);

    /// Onde a linha da âncora está na tela (a faixa dela precisa estar nela).
    double anchorTop(_Reader r) {
      final session = r.h.engine.session!;
      final at = session.anchor;
      return session
          .rectsFor(at, DocumentPosition(at.spineIndex, at.node + 2, 0))
          .map((rect) => rect.top)
          .reduce(math.min);
    }

    /// O leitor na segunda tela, com o capítulo ainda sem erro.
    Future<void> read(_Reader r) async {
      await r.until(() => r.ready > 3 * _h);
      await r.scrollTo(_h + 100);
      expect(failed(r), isFalse, reason: 'controle');
      expect(r.h.engine.session!.topUnknown, isFalse, reason: 'controle');
    }

    void inkOnly(_Reader r) {
      expect(r.sliver.debugUncoveredPaint, isNull);
      expect(
        r.sliver.debugStripPaint.values,
        allOf(isNotEmpty, everyElement(StripPaint.ink)),
      );
    }

    /// O livro inteiro montado, e nada mais por fazer: sem laço.
    Future<void> finish(_Reader r) async {
      for (var i = 0; i < 3; i++) {
        await r.h.drain();
        await r.frame();
      }
      expect(r.paginator.complete, isTrue);
      expect(r.h.driver.hasUrgent, isFalse);
      expect(r.h.driver.hasBackground, isFalse);
      expect(r.h.driver.hasIdle, isFalse);
    }

    void errors(_Reader r, int count) => expect(
      r.h.diagnostics(DiagnosticCodes.layoutInternalError),
      hasLength(count),
    );

    testWidgets('na tela: o texto antigo fica até o novo, na mesma posição, '
        'uma geração, um diagnóstico, sem laço', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await read(r);
      final anchor = r.h.engine.session!.anchor;
      final before = r.h.state;
      final line = anchorTop(r);
      final notes = r.h.engine.session!.styleGeneration;
      final old = r.sliver.visibleStrips;
      r.h.events.clear();
      var held = 0;
      await r.until(
        () => r.sliver.visibleStrips.first.generation == 1,
        each: () {
          inkOnly(r);
          expect(r.h.state.resumePosition, before.resumePosition);
          if (r.sliver.visibleStrips.first.generation == 1) return;
          expect(r.sliver.visibleStrips, old);
          expect(anchorTop(r), line);
          if (failed(r)) held++;
        },
      );
      expect(held, greaterThan(0), reason: 'controle: a troca esperou');
      expect(r.h.engine.session!.anchor, anchor);
      expect(anchorTop(r), closeTo(0, 1), reason: 'a linha de leitura no topo');
      expect(
        r.h.engine.session!.styleGeneration,
        notes,
        reason: 'uma nota aberta não é refeita',
      );
      expect(r.events<PageChanged>(), isEmpty);
      expect(r.events<PositionSettled>(), isEmpty);
      await finish(r);
      inkOnly(r);
      expect(generation(r), 1);
      expect(r.broken!.broke, 1);
      errors(r, 1);
      expect(r.h.engine.session!.anchor, anchor);
      await r.close();
    });

    testWidgets('sem nada publicado: a mesma geração, no layout simples', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 0});
      inkOnly(r);
      await finish(r);
      expect(generation(r), 0);
      expect(r.broken!.broke, 1);
      errors(r, 1);
      await r.close();
    });

    testWidgets('sair do capítulo e voltar: sem outro recomeço', (
      tester,
    ) async {
      final r = await _Reader.open(
        tester,
        [400, 60, 60, 60, 60],
        breaksAt: {0: 200},
      );
      await finish(r);
      expect(generation(r), 1);
      for (final spine in [4, 0]) {
        await r.h.run(() => r.h.controller.goTo(DocumentPosition(spine, 0, 0)));
        await r.frame();
        expect(r.sliver.visibleStrips.first.spine, spine);
        inkOnly(r);
      }
      expect(generation(r), 1);
      expect(r.broken!.broke, 1);
      errors(r, 1);
      await r.close();
    });

    testWidgets('trocar a letra tenta de novo, uma vez por troca', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await finish(r);
      for (final (i, size) in [1.2, 0.9].indexed) {
        r.h.controller.preferences = ReaderPreferences(
          fontSize: Preference(size),
        );
        await r.frame();
        await finish(r);
        inkOnly(r);
        expect(r.broken!.broke, i + 2);
        // A da letra e, no máximo, a do erro.
        expect(generation(r), lessThanOrEqualTo(1 + 2 * (i + 1)));
      }
      await r.close();
    });

    testWidgets('trocar a letra no quadro do erro, antes de o texto novo '
        'chegar', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await read(r);
      final anchor = r.h.engine.session!.anchor;
      await r.until(() => failed(r), each: () => inkOnly(r));
      expect(r.h.engine.session!.hasPendingRequest, isTrue, reason: 'controle');
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      await r.until(
        () => !r.h.engine.session!.hasPendingRequest,
        each: () => inkOnly(r),
      );
      expect(r.h.engine.session!.anchor, anchor);
      await finish(r);
      inkOnly(r);
      expect(r.broken!.broke, 2);
      expect(r.h.engine.session!.anchor, anchor);
      await r.close();
    });

    testWidgets('trocar o tema no quadro do erro: cor nova, mesma posição', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await read(r);
      final anchor = r.h.engine.session!.anchor;
      await r.until(() => failed(r), each: () => inkOnly(r));
      r.h.controller.preferences = const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF101010,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      );
      await r.until(
        () => !r.h.engine.session!.hasPendingRequest,
        each: () => inkOnly(r),
      );
      await finish(r);
      inkOnly(r);
      for (final k in r.sliver.visibleStrips) {
        expect(
          r.h.engine.pages!.snapshotOf(k)!.paintContext!.fallbackBackground,
          0xFF101010,
        );
      }
      expect(r.h.engine.session!.anchor, anchor);
      expect(generation(r), 1);
      expect(r.broken!.broke, 1);
      await r.close();
    });

    testWidgets('fechar no quadro do erro: nenhum parágrafo fica vivo', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await r.until(() => failed(r));
      expect(r.h.engine.session!.hasPendingRequest, isTrue, reason: 'controle');
      final store = r.h.engine.pages!;
      await r.close();
      expect((r.h.measurer as TrackingMeasurer).live, 0);
      expect(r.factory.live, 0);
      expect(r.tracker.pictures, isEmpty);
      expect(store.debugRetained, 0);
    });

    testWidgets('o layout simples também lança: o capítulo fica sem texto, a '
        'tela passa ao seguinte, sem laço', (tester) async {
      final r = await _Reader.open(
        tester,
        [400, 60],
        breaksAt: {0: 200},
        plainBreaks: true,
      );
      await r.until(
        () => r.sliver.visibleStrips.first.spine == 1,
        each: () => inkOnly(r),
      );
      await finish(r);
      expect(r.paginator.index.pageCountOf(0), 0);
      expect(generation(r), 1);
      expect((r.broken!.broke, r.broken!.brokePlain), (1, 1));
      errors(r, 2);
      await r.close();
      expect((r.h.measurer as TrackingMeasurer).live, 0);
    });

    testWidgets('fora da tela, o capítulo seguinte: a tela não se move nem '
        'troca de geração, e o texto dele é o do layout simples', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [60, 400, 5], breaksAt: {1: 200});
      await r.until(() => r.paginator.index.isComplete(0));
      expect(failed(r, 1), isFalse, reason: 'controle');
      // No meio de uma linha: uma troca de geração a levaria ao topo.
      await r.scrollTo(3 * _h + 7);
      final top = r.topOf(0, 3);
      expect(top, isNotNull, reason: 'controle');
      await r.until(
        () => failed(r, 1),
        each: () {
          inkOnly(r);
          expect(r.topOf(0, 3), top);
        },
      );
      await finish(r);
      expect(generation(r), 0);
      expect(r.topOf(0, 3), top);
      await r.scrollTo(r.sliver.strips!.model.offsetOf(1));
      await finish(r);
      inkOnly(r);
      for (final k in r.sliver.visibleStrips) {
        final page = r.h.engine.pages!.snapshotOf(k)!.content;
        expect(
          page.paragraphs.first.spec.baseStyle.fontFamilies.first,
          'serif',
        );
      }
      expect(r.broken!.broke, 1);
      errors(r, 1);
      await r.close();
    });

    testWidgets('a vizinha já montada fora da tela é trocada pela do layout '
        'simples', (tester) async {
      final r = await _Reader.open(tester, [60, 400, 5], breaksAt: {1: 200});
      await r.until(() => r.paginator.index.isComplete(0));
      final start = r.sliver.strips!.model.offsetOf(1);
      // A primeira faixa do capítulo 1 logo abaixo da tela, montada.
      await r.scrollTo(start - _h - 1);
      await r.until(
        () =>
            r.h.engine.pages!.debugMounted > 1 &&
            r.h.engine.pages!.snapshotOf(const PageKey(1, 0, 0)) != null,
      );
      expect(failed(r, 1), isFalse, reason: 'controle');
      expect(r.topOf(1, 0), isNull, reason: 'controle');
      final at = r.scroll.pixels;
      await r.until(
        () => failed(r, 1),
        each: () => expect(r.scroll.pixels, at),
      );
      await finish(r);
      expect(generation(r), 0);
      await r.scrollTo(start);
      await finish(r);
      inkOnly(r);
      final page = r.h.engine.pages!.snapshotOf(const PageKey(1, 0, 0))!;
      expect(
        page.content.paragraphs.first.spec.baseStyle.fontFamilies.first,
        'serif',
      );
      await r.close();
    });

    testWidgets('topo no esqueleto do capítulo: o lugar fica, e o texto entra '
        'ali', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      final at = r.ready + 16 * _h;
      await r.scrollTo(at);
      expect(r.h.engine.session!.topUnknown, isTrue, reason: 'controle');
      await r.until(
        () => r.sliver.visibleStrips.isNotEmpty,
        each: () => expect(r.scroll.pixels, at),
      );
      expect(failed(r), isTrue, reason: 'controle');
      await finish(r);
      inkOnly(r);
      expect(r.scroll.pixels, at);
      expect(generation(r), 0);
      expect(r.h.engine.session!.topUnknown, isFalse);
      expect(r.broken!.broke, 1);
      await r.close();
    });

    testWidgets('no meio de um arremesso: nunca branco, e a leitura não volta '
        'ao começo', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 120});
      await tester.fling(find.byType(Scrollable), const Offset(0, -300), 3000);
      await r.frame();
      var last = 0.0;
      for (var i = 0; r.scroll.isScrollingNotifier.value; i++) {
        if (i > 1000) fail('o arremesso não para');
        await r.tick(background: 1);
        expect(r.sliver.debugUncoveredPaint, isNot(StripPaint.background));
        expect(
          r.sliver.debugStripPaint.values,
          everyElement(isNot(StripPaint.background)),
        );
        last = math.max(last, r.scroll.pixels);
      }
      expect(failed(r), isTrue, reason: 'controle');
      await finish(r);
      inkOnly(r);
      expect(r.scroll.pixels, greaterThan(last / 2));
      expect(generation(r), lessThanOrEqualTo(1));
      expect(r.broken!.broke, 1);
      await r.close();
    });

    /// O leitor na segunda tela, com 8 telas prontas e um arremesso a
    /// [velocity] px/s, até o quadro do erro.
    Future<void> flungIntoError(_Reader r, double velocity) async {
      await r.until(() => r.ready > 8 * _h);
      await r.scrollTo(_h + 100);
      await r.tester.fling(
        find.byType(Scrollable),
        const Offset(0, -100),
        velocity,
      );
      await r.frame();
      await r.frame();
      expect(failed(r), isFalse, reason: 'controle');
      while (!failed(r)) {
        await r.h.driver.urgentUpTo(1);
        await r.h.driver.backgroundOnly(slices: 1);
      }
      expect(r.h.engine.session!.hasPendingRequest, isTrue, reason: 'controle');
    }

    for (final (velocity, wait) in [(1500.0, 3), (3000.0, 0), (3000.0, 8)]) {
      testWidgets('arremesso a $velocity px/s e $wait quadros de espera: a '
          'troca não desfaz o que foi rolado', (tester) async {
        final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
        await flungIntoError(r, velocity);
        final from = r.scroll.pixels;
        for (var i = 0; i < wait; i++) {
          await r.frame();
          inkOnly(r);
        }
        if (wait > 0) {
          expect(r.scroll.pixels, greaterThan(from + 50), reason: 'controle');
          expect(r.h.state.resumePosition, _topLine(r));
        }
        var line = _topLine(r);
        var top = _drawnTop(r, line);
        for (var i = 0; r.sliver.visibleStrips.first.generation == 0; i++) {
          if (i > 20) fail('a troca não vem');
          line = _topLine(r);
          top = _drawnTop(r, line);
          await r.tick();
          inkOnly(r);
        }
        // A linha que estava no topo no quadro anterior continua nele.
        expect(_drawnTop(r, line), closeTo(top, 28.8));
        await tester.pump(const Duration(seconds: 3));
        await finish(r);
        inkOnly(r);
        expect(generation(r), 1);
        expect(r.events<PositionSettled>().last.position, r.h.state.position);
        await r.close();
      });
    }

    testWidgets('rolagem durante a espera de uma letra nova pedida depois do '
        'erro: a troca vai ao último lugar informado', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await flungIntoError(r, 1500);
      await r.frame();
      await r.frame();
      final at = r.h.state.resumePosition!;
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      await r.until(() => !r.h.engine.session!.hasPendingRequest);
      expect(r.h.state.resumePosition! < at, isFalse);
      await r.close();
    });

    testWidgets('goTo durante a espera: a rolagem que ainda anda não o '
        'desfaz', (tester) async {
      final r = await _Reader.open(tester, [400, 60], breaksAt: {0: 200});
      await flungIntoError(r, 1500);
      final done = r.h.controller.goTo(const DocumentPosition(1, 0, 0));
      await r.frame();
      await r.frame();
      await r.until(() => !r.h.engine.session!.hasPendingRequest);
      await done;
      expect(r.h.state.resumePosition!.spineIndex, 1);
      await r.close();
    });

    testWidgets('erro com uma margem nova na fila do paginador: a sessão '
        'fica com a geração dela', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await read(r);
      r.h.controller.layout = _layout(side: 40);
      // Na frente do `reconfigure`, já com a sessão parada.
      final step = r.paginator.step(
        target: const DocumentPosition(0, 700, 0),
        budgetMicros: 1 << 40,
      );
      await r.frame();
      await step;
      expect(r.broken!.broke, 1, reason: 'controle');
      expect(generation(r), 1, reason: 'a troca é a da margem');
      await finish(r);
      inkOnly(r);
      // A da margem e a do segundo erro, já com ela.
      expect(r.broken!.broke, 2);
      expect(generation(r), 2);
      await r.close();
    });

    testWidgets('erro com a letra nova ainda por aparecer: nenhuma geração a '
        'mais', (tester) async {
      final r = await _Reader.open(tester, [400, 5], breaksAt: {0: 200});
      await read(r);
      final anchor = r.h.engine.session!.anchor;
      await r.until(
        () => r.sliver.debugStripPaint.values.every((p) => p == StripPaint.ink),
      );
      expect(failed(r), isFalse, reason: 'controle');
      final store = r.h.engine.pages!..debugHoldBuilds = true;
      r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      );
      await r.until(() => generation(r) == 1);
      await r.until(
        () => r.paginator.partialScrollOf(0) != null,
        each: () => inkOnly(r),
      );
      await r.paginator.stepChapter(0, budgetMicros: 1 << 40);
      await r.frame();
      inkOnly(r);
      expect(failed(r), isTrue, reason: 'controle');
      expect(r.sliver.visibleStrips.first.generation, 0, reason: 'controle');
      expect(generation(r), 1);
      store.debugHoldBuilds = false;
      await finish(r);
      inkOnly(r);
      expect(generation(r), 1);
      expect(r.h.engine.session!.anchor, anchor);
      await r.close();
    });

    testWidgets('toque em link e destaque de busca durante a espera seguem o '
        'que está desenhado', (tester) async {
      final r = await _Reader.open(
        tester,
        [400, 5],
        breaksAt: {0: 200},
        links: true,
      );
      await flungIntoError(r, 1500);
      await r.frame();
      await r.frame();
      final session = r.h.engine.session!;
      expect(session.hasPendingRequest, isTrue, reason: 'controle');
      // O primeiro parágrafo que começa na tela.
      late (int, double) seen;
      for (final (key, rect) in r.sliver.visibleRects) {
        final page = r.h.engine.pages!.snapshotOf(key)!.content;
        final tree = r.paginator.treeOf(0)!;
        for (final p in page.positions) {
          final parent = tree.parentOf(p.node);
          if (tree.localNameOf(parent) != 'a') continue;
          final box = rectsForRange(
            page,
            DocumentPosition(0, p.node, 0),
            DocumentPosition(0, p.node, 1),
          ).firstOrNull;
          if (box == null || rect.top + box.top < 40) continue;
          seen = (p.node, rect.top + box.top);
          break;
        }
      }
      final (node, top) = seen;
      expect(
        session.positionAt(Offset(30, top + 5))!.node,
        node,
        reason: 'o toque cai no texto desenhado ali',
      );
      expect(session.hasLinkAt(Offset(30, top + 5)), isTrue);
      expect(
        session
            .rectsFor(
              DocumentPosition(0, node, 0),
              DocumentPosition(0, node, 4),
            )
            .single
            .top,
        closeTo(top, 0.01),
      );
      final hit = SearchHit(
        start: DocumentPosition(0, node, 0),
        end: DocumentPosition(0, node, 4),
        chapter: r.h.state.chapter!,
        spineIndex: 0,
        excerpt: 'aaaa',
        matchStart: 0,
        matchEnd: 4,
      );
      final shown = r.h.controller.showSearchHit(hit);
      expect(session.marks.searchHit!.start, hit.start);
      await r.until(() => !session.hasPendingRequest, each: () => inkOnly(r));
      await shown;
      await tester.pump(const Duration(seconds: 3));
      await finish(r);
      expect(session.marks.searchHit!.start, hit.start);
      expect(session.isInView(hit.start), isTrue);
      await r.close();
    });
  });

  // Letra, margem e giro: a troca espera com o texto antigo na tela.
  group('rolagem durante a espera de uma troca', () {
    final changes = <String, void Function(_Reader r)>{
      'letra': (r) => r.h.controller.preferences = const ReaderPreferences(
        fontSize: Preference(1.2),
      ),
      'margem': (r) => r.h.controller.layout = _layout(side: 60),
      'giro': (r) => r.tester.view.physicalSize = const Size(700, 380),
    };

    bool waiting(_Reader r) => r.h.engine.session!.hasPendingRequest;

    /// A troca [change] à espera, com o texto novo segurado.
    Future<_Reader> held(
      WidgetTester tester,
      void Function(_Reader r) change,
    ) async {
      final r = await _Reader.open(tester, [400, 60]);
      await r.until(() => r.ready > 8 * _h);
      await r.scrollTo(_h + 107);
      await r.until(
        () =>
            r.h.engine.pages!.snapshotOf(const PageKey(0, 3, 0)) != null &&
            r.sliver.debugStripPaint.values.every((p) => p == StripPaint.ink),
      );
      r.h.engine.pages!.debugHoldBuilds = true;
      change(r);
      for (var i = 0; r.h.engine.session!.generation == 0; i++) {
        if (i > 50) fail('a troca não começa');
        await r.tick();
      }
      expect(waiting(r), isTrue, reason: 'controle');
      r.h.events.clear();
      return r;
    }

    /// Rola 300 px na espera; devolve a linha que ficou no topo.
    Future<DocumentPosition> roll(_Reader r, [double by = 300]) async {
      final before = _topLine(r);
      await r.scrollTo(r.scroll.pixels + by);
      final line = _topLine(r);
      expect(line, isNot(before), reason: 'controle');
      expect(r.sliver.visibleStrips.first.generation, 0, reason: 'controle');
      return line;
    }

    Future<void> release(_Reader r) async {
      r.h.engine.pages!.debugHoldBuilds = false;
      await r.until(() => !waiting(r));
      await r.frame();
    }

    changes.forEach((name, change) {
      testWidgets('$name, sem rolar: a linha de leitura fica', (tester) async {
        final r = await held(tester, change);
        final anchor = r.h.engine.session!.anchor;
        await release(r);
        expect(r.h.state.resumePosition, anchor);
        expect(_drawnTop(r, anchor), closeTo(0, 1));
        expect(r.events<PageChanged>(), isEmpty);
        expect(r.events<PositionSettled>(), isEmpty);
        await r.close();
      });

      testWidgets('$name, rolar: a troca vai à linha rolada, e o lugar salvo é '
          'ela', (tester) async {
        final r = await held(tester, change);
        final line = await roll(r);
        expect(r.h.state.resumePosition, line, reason: 'já na espera');
        await release(r);
        await tester.pump(const Duration(milliseconds: 300));
        await r.frame();
        expect(r.h.state.resumePosition, line);
        expect(_drawnTop(r, line), closeTo(0, 1));
        expect(r.events<PositionSettled>().single.position, line);
        // Na mesma faixa: nada mudou de página.
        expect(r.events<PageChanged>(), isEmpty);
        await r.close();
      });

      testWidgets(
        '$name, cruzar de faixa rolando: um PageChanged do gesto, com '
        'a troca',
        (tester) async {
          final r = await held(tester, change);
          final line = await roll(r, _h);
          expect(r.events<PageChanged>(), isEmpty);
          await release(r);
          final event = r.events<PageChanged>().single;
          expect(event.origin, PageChangeOrigin.gesture);
          expect(event.position, line);
          expect(event.page, r.h.state.page);
          await r.close();
        },
      );

      testWidgets('$name, arremessar: a linha do topo continua nele', (
        tester,
      ) async {
        final r = await held(tester, change);
        final from = r.scroll.pixels;
        await tester.fling(
          find.byType(Scrollable),
          const Offset(0, -100),
          2000,
        );
        for (var i = 0; i < 5; i++) {
          await r.frame();
        }
        expect(r.scroll.pixels, greaterThan(from + 100), reason: 'controle');
        r.h.engine.pages!.debugHoldBuilds = false;
        late DocumentPosition line;
        for (var i = 0; r.sliver.visibleStrips.first.generation == 0; i++) {
          if (i > 30) fail('a troca não vem');
          line = _topLine(r);
          await r.tick();
        }
        // Até uma linha da letra maior, para cima ou para baixo.
        expect(_drawnTop(r, line), closeTo(0, 28.8 * 1.2));
        await tester.pump(const Duration(seconds: 3));
        await r.close();
      });

      testWidgets('$name, rolar e goTo: chega ao destino', (tester) async {
        final r = await held(tester, change);
        await roll(r);
        final done = r.h.controller.goTo(const DocumentPosition(1, 0, 0));
        // A rolagem depois do pedido não o desfaz.
        await roll(r, 60);
        await release(r);
        await done;
        expect(r.h.state.resumePosition, const DocumentPosition(1, 0, 0));
        await r.close();
      });

      for (final step in [1, -1]) {
        testWidgets('$name, rolar e ${step > 0 ? 'next' : 'previous'}: anda a '
            'partir da linha rolada', (tester) async {
          final r = await held(tester, change);
          final line = await roll(r, _h);
          final done = step > 0
              ? r.h.controller.next()
              : r.h.controller.previous();
          await release(r);
          await done;
          expect(
            r.h.engine.session!.currentPage!.local,
            r.paginator.index.localPageOf(0, line) + step,
          );
          expect(
            r.events<PageChanged>().single.origin,
            PageChangeOrigin.program,
          );
          await r.close();
        });
      }

      testWidgets(
        '$name, rolar e trocar a letra de novo: a linha rolada fica',
        (tester) async {
          final r = await held(tester, change);
          final line = await roll(r);
          r.h.controller.preferences = const ReaderPreferences(
            fontSize: Preference(0.8),
          );
          for (var i = 0; r.h.engine.session!.generation == 1; i++) {
            if (i > 50) fail('a segunda troca não começa');
            await r.tick();
          }
          // 70 px: o topo cai numa linha, e não no vão entre dois parágrafos
          // (ali a linha, que já passou, continua fora da tela).
          final last = await roll(r, 70);
          await release(r);
          expect(line < last, isTrue, reason: 'controle');
          expect(r.h.state.resumePosition, last);
          expect(_drawnTop(r, last), closeTo(0, 1));
          await r.close();
        },
      );
    });

    testWidgets('cruzar de faixa e trocar; outra troca, sem rolar, não emite '
        'outro PageChanged', (tester) async {
      final r = await held(tester, (r) {
        r.h.controller.preferences = const ReaderPreferences(
          fontSize: Preference(2),
        );
      });
      await roll(r, _h);
      final old = r.sliver.visibleStrips.first;
      await release(r);
      expect(r.events<PageChanged>(), hasLength(1), reason: 'controle');
      // Na letra nova a faixa tem outro número: é o que a faixa antiga
      // guardada confundiria com uma passagem.
      expect(
        r.h.engine.session!.currentPage!.local,
        isNot(old.local),
        reason: 'controle',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await r.frame();
      r.h.events.clear();
      final generation = r.h.engine.session!.generation;
      changes['margem']!(r);
      await r.until(
        () => r.h.engine.session!.generation > generation && !waiting(r),
      );
      await r.frame();
      expect(r.events<PageChanged>(), isEmpty);
      await r.close();
    });

    testWidgets('rolar antes de o paginador ser reconfigurado: também vale', (
      tester,
    ) async {
      final r = await _Reader.open(tester, [120, 60, 60]);
      await r.until(() => r.ready > 3 * _h);
      await r.scrollTo(100);
      // Um capítulo que não chega do worker segura a fila do paginador.
      final gate = r.h.source.holdChapter[2] = Completer<void>();
      final step = r.paginator.stepChapter(2);
      r.h.controller.layout = _layout(side: 60);
      await r.frame();
      final session = r.h.engine.session!;
      expect(session.paused, isTrue, reason: 'controle');
      await r.scrollTo(400);
      expect(session.paused, isTrue, reason: 'controle');
      final line = _topLine(r);
      expect(r.h.state.resumePosition, line);
      gate.complete();
      await step;
      await r.until(() => !session.paused && !waiting(r));
      await r.frame();
      expect(r.h.state.resumePosition, line);
      expect(_drawnTop(r, line), closeTo(0, 1));
      await r.close();
    });
  });

  group('cancelamento, tema e fechamento', () {
    testWidgets('goTo longe solta o capítulo parcial, que mantém a altura; a '
        'volta mostra o mesmo texto', (tester) async {
      // O primeiro incompleto do livro (o 0) nunca é solto: o parcial é o 1.
      final r = await _Reader.open(tester, [800, 800, 5, 5, 5, 5, 60], at: 1);
      for (var i = 0; i < 6; i++) {
        await r.tick(background: 1);
      }
      final model = r.sliver.strips!.model;
      final extent = model.extentOf(1);
      expect(model.publishedOf(1), greaterThan(0));
      final away = r.h.controller.goTo(const DocumentPosition(6, 0, 0));
      // Enquanto o salto espera, a tela fica com o texto de antes.
      await r.until(
        () => !r.h.engine.session!.hasPendingRequest,
        each: () => expect(
          r.sliver.debugStripPaint.values,
          allOf(isNotEmpty, everyElement(StripPaint.ink)),
        ),
      );
      await away;
      await r.until(() => r.paginator.partialScrollOf(1) == null);
      await r.frame();
      expect(r.paginator.index.isComplete(1), isFalse, reason: 'controle');
      expect(model.publishedOf(1), 0);
      expect(model.extentOf(1), extent);
      final back = r.h.controller.goTo(const DocumentPosition(1, 0, 0));
      await r.until(() => !r.h.engine.session!.hasPendingRequest);
      await back;
      await r.frame();
      expect(r.topOf(1, 0), 0);
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      expect(model.extentOf(1), extent);
      await r.close();
    });

    testWidgets('tema no meio da montagem: cor nova em todas as faixas, mesma '
        'posição, sem recomeçar o capítulo', (tester) async {
      const dark = ReaderTheme(
        background: 0xFF101010,
        text: 0xFFEEEEEE,
        link: 0xFF88AAFF,
      );
      final r = await _Reader.open(tester, [800, 5]);
      await r.scrollTo(250);
      final strips = r.paginator.partialScrollOf(0)!.strips;
      final position = r.h.state.position;
      final top = r.topOf(0, 0);
      r.h.controller.preferences = const ReaderPreferences(
        theme: Preference(dark),
      );
      int? color(PageKey k) =>
          r.h.engine.pages!.snapshotOf(k)?.paintContext?.fallbackBackground;
      bool dressed() =>
          r.sliver.visibleStrips.every((k) => color(k) == 0xFF101010);
      await r.until(dressed, each: () => expect(r.topOf(0, 0), top));
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      expect(
        r.paginator.partialScrollOf(0)!.strips,
        greaterThanOrEqualTo(strips),
      );
      expect(r.h.state.position, position);
      // As que saem depois, também.
      for (var i = 0; i < 12; i++) {
        await r.scrollTo(r.scroll.pixels + _h);
        await r.until(
          () =>
              r.sliver.debugStripPaint.values.every((p) => p == StripPaint.ink),
        );
        expect(dressed(), isTrue);
      }
      expect(r.paginator.index.isComplete(0), isFalse, reason: 'controle');
      await r.close();
    });

    testWidgets('fechar no meio da montagem: nenhum parágrafo medido fica '
        'vivo', (tester) async {
      final r = await _Reader.open(tester, [800, 5]);
      for (var i = 0; i < 4; i++) {
        await r.tick(background: 1);
      }
      expect(r.paginator.index.isComplete(0), isFalse);
      final measurer = r.h.measurer as TrackingMeasurer;
      expect(measurer.live, greaterThan(0), reason: 'controle');
      await r.close();
      expect(measurer.live, 0);
    });
  });
}
