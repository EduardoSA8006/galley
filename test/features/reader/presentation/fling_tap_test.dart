// Toque que para um arremesso e toque no meio da virada (SP7 7a, Task 1).
//
// Rolagem: o toque que para a rolagem em andamento só para — não chega ao
// `onTap`. Paginada: o toque no meio de uma virada assenta na página mais
// próxima (`kSettleDuration`) e não vai às bordas nem ao `onTap`; o
// arraste que começa no meio de uma virada parte de onde a página está.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;
const Offset _center = Offset(224, 312);

final class _Rig {
  _Rig(this.tester, this.h);

  final WidgetTester tester;
  final ControllerHarness h;
  final List<Offset> taps = [];

  GalleyController get c => h.controller;

  static Future<_Rig> open(
    WidgetTester tester, {
    GalleyLayout layout = const GalleyLayout(),
    String spineAttrs = '',
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: 2,
        linesPerChapter: 100,
        css: kRigCss,
        spineAttrs: spineAttrs,
      ),
    ))!;
    final h = ControllerHarness(layout: layout)..settler = tester.pump;
    final r = _Rig(tester, h);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _w,
            height: _h,
            child: GalleyReader(
              controller: h.controller,
              edgeTaps: const EdgeTapZones(),
              onTap: r.taps.add,
            ),
          ),
        ),
      ),
    );
    unawaited(h.controller.open(book));
    for (var i = 0; i < 20000; i++) {
      final s = h.state.status;
      if (s is ReaderReady || s is ReaderFailed) break;
      await tester.pump();
      await h.driver.pump();
    }
    expect(h.state.status, isA<ReaderReady>());
    await h.drain();
    await tester.pump();
    return r;
  }

  List<PageChanged> get gestureChanges => [
    for (final e in h.pageChanges)
      if (e.origin == PageChangeOrigin.gesture) e,
  ];

  /// A borda esquerda da página [key] na tela (`null`: não desenhada).
  double? leftOf(PageKey key) {
    for (final p in tester.widgetList<GalleyPage>(find.byType(GalleyPage))) {
      if (p.snapshot?.key == key) return tester.getTopLeft(find.byWidget(p)).dx;
    }
    return null;
  }

  /// Arrasta [dx] px (devagar) e solta; depois, se [back] > 0, volta [back]
  /// px a ~200 px/s antes de soltar (arremesso contra o arraste).
  Future<void> dragAndRelease(double dx, {double back = 0}) async {
    final g = await tester.createGesture();
    var t = Duration.zero;
    await g.down(const Offset(_w / 2, 300), timeStamp: t);
    const steps = 10;
    for (var i = 0; i < steps; i++) {
      t += const Duration(milliseconds: 16);
      await g.moveBy(Offset(dx / steps, 0), timeStamp: t);
    }
    // Parado: o arraste até aqui não conta como arremesso.
    t += const Duration(milliseconds: 300);
    await g.moveBy(Offset.zero, timeStamp: t);
    if (back > 0) {
      const backSteps = 5;
      for (var i = 0; i < backSteps; i++) {
        t += const Duration(milliseconds: 10);
        await g.moveBy(
          Offset((dx > 0 ? -back : back) / backSteps, 0),
          timeStamp: t,
        );
      }
    }
    await g.up(timeStamp: t);
  }

  /// Arremesso de [dx] px a [speed] px/s em 4 passos.
  Future<void> fling(double dx, double speed) async {
    const steps = 4;
    final dt = (dx.abs() / steps / speed * 1e6).round();
    final g = await tester.createGesture();
    await g.down(const Offset(_w / 2, 300), timeStamp: Duration.zero);
    for (var i = 1; i <= steps; i++) {
      await g.moveBy(
        Offset(dx / steps, 0),
        timeStamp: Duration(microseconds: dt * i),
      );
    }
    await g.up(timeStamp: Duration(microseconds: dt * steps));
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// [pages] sobe (sem repetir nem voltar) de no mínimo [from] até [to].
void _expectAscending(
  Iterable<int> pages, {
  required int from,
  required int to,
}) {
  final list = pages.toList();
  expect(list, isNotEmpty);
  expect(list.first, greaterThanOrEqualTo(from), reason: '$list');
  expect(list.last, to, reason: '$list');
  for (var i = 1; i < list.length; i++) {
    expect(list[i], greaterThan(list[i - 1]), reason: '$list');
  }
}

void main() {
  group('rolagem', () {
    const scroll = GalleyLayout(mode: ReadingMode.scroll);

    testWidgets('toque que para o arremesso não chega ao onTap', (
      tester,
    ) async {
      final r = await _Rig.open(tester, layout: scroll);
      await tester.fling(
        find.byType(GalleyScrollView),
        const Offset(0, -800),
        3000,
      );
      await tester.pump(const Duration(milliseconds: 16));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(position.activity, isA<BallisticScrollActivity>());
      await tester.tapAt(_center);
      await tester.pump();
      expect(r.taps, isEmpty);
      expect(
        r.h.events,
        contains(const ReaderInteraction(kind: InteractionKind.scroll)),
      );
      expect(position.activity, isA<IdleScrollActivity>());
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('fling parado por um toque: 1 PositionSettled', (tester) async {
      final r = await _Rig.open(tester, layout: scroll);
      await tester.fling(
        find.byType(GalleyScrollView),
        const Offset(0, -800),
        3000,
      );
      await tester.pump(const Duration(milliseconds: 16));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(position.activity, isA<BallisticScrollActivity>());
      await r.h.settle();
      expect(r.h.settles, isEmpty, reason: 'o arremesso ainda corre');
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      // O repouso sai depois da pausa sem rolagem nova.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await r.h.settle();
      expect(r.taps, isEmpty);
      expect(position.activity, isA<IdleScrollActivity>());
      expect(r.h.settles, hasLength(1));
      final e = r.h.settles.single;
      expect(e.origin, PageChangeOrigin.gesture);
      expect(e.position, r.h.state.resumePosition);
      expect(e.progress, r.h.state.progress);
      await r.close();
    });

    testWidgets('toque com a rolagem parada → onTap', (tester) async {
      final r = await _Rig.open(tester, layout: scroll);
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, [_center]);
      // O toque seguinte a um arremesso parado volta a valer.
      await tester.fling(
        find.byType(GalleyScrollView),
        const Offset(0, -800),
        3000,
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, hasLength(1));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, hasLength(2));
      await r.close();
    });

    testWidgets('sem zonas de borda: toque na borda vai ao onTap', (
      tester,
    ) async {
      final r = await _Rig.open(tester, layout: scroll);
      for (final x in [8.0, 440.0]) {
        await tester.tapAt(Offset(x, 312));
        await tester.pumpAndSettle();
      }
      expect(r.taps, const [Offset(8, 312), Offset(440, 312)]);
      expect(r.gestureChanges, isEmpty);
      await r.close();
    });
  });

  group('paginada: toque na virada', () {
    testWidgets('kSettleDuration é 150 ms', (tester) async {
      expect(kSettleDuration, const Duration(milliseconds: 150));
    });

    testWidgets('next() a 60 ms, toque → volta à página 1, um '
        'PageChanged(gesture)', (tester) async {
      final r = await _Rig.open(tester);
      expect(r.h.state.page, 1);
      await r.h.run(r.c.next);
      expect(r.h.state.page, 2);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(_center);
      expect(r.taps, isEmpty);
      await tester.pumpAndSettle();
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 1);
      expect(r.gestureChanges, hasLength(1));
      expect(r.gestureChanges.single.page, 1);
      await r.close();
    });

    testWidgets('next() a 200 ms, toque → assenta na página 2, sem '
        'PageChanged(gesture)', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 2);
      expect(r.gestureChanges, isEmpty);
      await r.close();
    });

    testWidgets('a virada assenta em kSettleDuration', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(_center);
      await tester.pump();
      await tester.pump(kSettleDuration + const Duration(milliseconds: 1));
      expect(r.leftOf(const PageKey(0, 0, 0)), isNull);
      expect(r.leftOf(const PageKey(0, 1, 0)), 0);
      await r.close();
    });

    testWidgets('completing: false voltando com p < 0,5, toque → fica na 1', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      // 200 px (< metade), solto parado: volta animando.
      await r.dragAndRelease(-200);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 1);
      expect(r.gestureChanges, isEmpty);
      await r.close();
    });

    testWidgets('completing: false voltando com p ≥ 0,5, toque → página 2', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      // 300 px e um arremesso contra o arraste: volta animando de ~0,65.
      await r.dragAndRelease(-300, back: 10);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tapAt(_center);
      await tester.pumpAndSettle();
      expect(r.taps, isEmpty);
      expect(r.h.state.page, 2);
      expect(r.gestureChanges, hasLength(1));
      expect(r.gestureChanges.single.page, 2);
      await r.close();
    });

    testWidgets('toque na borda direita no meio da virada anda uma a partir '
        'da de destino', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(const Offset(440, 312));
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      expect(r.gestureChanges.map((c) => c.page), [3]);
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('três toques rápidos na borda direita a partir da 1 → '
        'página 4, sem PageChanged(gesture) para trás', (tester) async {
      final r = await _Rig.open(tester);
      expect(r.h.state.page, 1);
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(const Offset(440, 312));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 4);
      // Toque que chega antes de a sessão virar soma ao pedido pendente: só
      // as páginas que de fato entram na tela, em ordem e sem repetir.
      _expectAscending(r.gestureChanges.map((c) => c.page), from: 2, to: 4);
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('toque na borda esquerda numa virada para a frente volta à de '
        'origem', (tester) async {
      final r = await _Rig.open(tester);
      await tester.tapAt(const Offset(440, 312));
      for (final ms in [60, 200]) {
        await tester.pump(Duration(milliseconds: ms));
        await tester.tapAt(const Offset(8, 312));
        await tester.pump(const Duration(milliseconds: 1));
        await tester.tapAt(const Offset(440, 312));
      }
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tapAt(const Offset(8, 312));
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 1);
      // Cada toque é uma página de fato: sem assentar no meio.
      expect(r.gestureChanges.map((c) => c.page), [2, 1, 2, 1, 2, 1]);
      expect(r.taps, isEmpty);
      // A virada desfeita volta sem salto: a 1 inteira na tela.
      expect(r.leftOf(const PageKey(0, 0, 0)), 0);
      await r.close();
    });

    testWidgets('next() a 200 ms, toque na borda esquerda → volta à 1', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      final x0 = r.leftOf(const PageKey(0, 1, 0))!;
      await tester.tapAt(const Offset(8, 312));
      await tester.pump();
      // A mesma virada, desfeita de onde parou: sem salto.
      expect(r.leftOf(const PageKey(0, 1, 0)), closeTo(x0, 2));
      await tester.pump(const Duration(milliseconds: 16));
      expect(r.leftOf(const PageKey(0, 1, 0)), greaterThan(x0));
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 1);
      expect(r.gestureChanges.map((c) => c.page), [1]);
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('rtl: três toques rápidos na borda esquerda avançam três', (
      tester,
    ) async {
      final r = await _Rig.open(
        tester,
        spineAttrs: 'page-progression-direction="rtl"',
      );
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(const Offset(8, 312));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.tapAt(const Offset(440, 312));
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      final pages = r.gestureChanges.map((c) => c.page).toList();
      expect(pages.last, 3);
      expect(pages.every((p) => p >= 2 && p <= 4), isTrue, reason: '$pages');
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('lado a lado: três toques rápidos na borda direita andam '
        'três pares', (tester) async {
      final r = await _Rig.open(
        tester,
        layout: const GalleyLayout(mode: ReadingMode.spread),
      );
      final first = r.h.state.page!;
      await tester.tapAt(const Offset(440, 312));
      await r.h.drain();
      await tester.pumpAndSettle();
      final step = r.h.state.page! - first;
      expect(step, 2);
      final before = r.gestureChanges.length;
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(const Offset(440, 312));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, first + 4 * step);
      _expectAscending(
        r.gestureChanges.skip(before).map((c) => c.page),
        from: first + 2 * step,
        to: first + 4 * step,
      );
      await r.close();
    });

    testWidgets('arremesso numa virada com p ≥ 0,5 anda uma página a partir '
        'da de destino: duas à frente da origem', (tester) async {
      final r = await _Rig.open(tester);
      expect(r.h.state.page, 1);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await r.fling(-120, 6000);
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      // Sem voltar à origem: um só PageChanged(gesture), o do arremesso.
      expect(r.gestureChanges.map((c) => c.page), [3]);
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('arremesso curto numa virada com p ≥ 0,5 (a de destino ainda '
        'atrás do dedo): duas à frente, sem salto', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 120));
      final x0 = r.leftOf(const PageKey(0, 1, 0))!;
      // Passou da metade, mas falta mais do que o arremesso anda.
      expect(x0, greaterThan(130));
      expect(x0, lessThan(_w / 2));
      await r.fling(-120, 6000);
      await tester.pump();
      // A virada nova parte de onde a página estava (menos o dedo), com
      // a anterior à mostra: nada de salto.
      expect(r.leftOf(const PageKey(0, 1, 0)), closeTo(x0 - 120, 2));
      await tester.pump(const Duration(milliseconds: 16));
      final x1 = r.leftOf(const PageKey(0, 1, 0))!;
      expect(x1, lessThan(x0 - 120));
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      expect(r.gestureChanges.map((c) => c.page), [3]);
      await r.close();
    });

    testWidgets('arremesso no mesmo sentido numa virada com p < 0,5 anda '
        'uma página a partir da de destino: duas à frente', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 30));
      final x0 = r.leftOf(const PageKey(0, 1, 0))!;
      // Antes da metade: a de destino mais longe do que o arremesso anda.
      expect(x0, greaterThan(_w / 2));
      await r.fling(-120, 6000);
      await tester.pump();
      // A virada nova parte de onde a página estava (menos o dedo).
      expect(r.leftOf(const PageKey(0, 1, 0)), closeTo(x0 - 120, 2));
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      // A virada comandada não é desfeita: um só PageChanged(gesture).
      expect(r.gestureChanges.map((c) => c.page), [3]);
      await r.close();
    });

    testWidgets('arremesso no sentido contrário numa virada com p ≥ 0,5 '
        'anda uma página a partir da mais próxima (a de destino): volta à '
        'de origem', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      await r.fling(120, 6000);
      await r.h.drain();
      await tester.pumpAndSettle();
      expect(r.h.state.page, 3);
      expect(r.gestureChanges.map((c) => c.page), [3]);
      await r.close();
    });

    testWidgets('arraste numa virada com p ≥ 0,5 parte da posição da '
        'animação, com a de destino como base', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 200));
      final x0 = r.leftOf(const PageKey(0, 1, 0));
      expect(x0, isNotNull);
      expect(x0, greaterThan(2));
      expect(x0, lessThan(_w / 2));
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(r.leftOf(const PageKey(0, 1, 0)), closeTo(x0! - 30, 2));
      // A sessão ficou na de destino (a mais próxima): nada de voltar.
      expect(r.h.state.page, 2);
      expect(r.gestureChanges, isEmpty);
      await g.up();
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('arraste que começa no meio da virada parte da posição da '
        'animação', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 60));
      final x0 = r.leftOf(const PageKey(0, 0, 0));
      expect(x0, isNotNull);
      expect(x0, lessThan(-2));
      expect(x0, greaterThan(-_w + 2));
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump();
      // A página sai de onde a animação a deixou e anda com o dedo.
      expect(r.leftOf(const PageKey(0, 0, 0)), closeTo(x0! - 30, 2));
      await g.moveBy(const Offset(-10, 0));
      await tester.pump();
      expect(r.leftOf(const PageKey(0, 0, 0)), closeTo(x0 - 40, 2));
      await g.up();
      await tester.pumpAndSettle();
      expect(r.taps, isEmpty);
      await r.close();
    });
  });
}
