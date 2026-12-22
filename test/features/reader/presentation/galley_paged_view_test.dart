// GalleyReader paginado (SP6 §8.4, Task 18): arraste, transições
// plugáveis, toque nas bordas, RTL, lado a lado, geometria da vista e
// mudança de tamanho. Widget tests sobre o `debugGalleyController` (os
// fakes da `ControllerHarness`): as fatias do agendador só andam pelo
// `FakeFrameDriver`.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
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
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/epub_builder.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

const double _w = 448;
const double _h = 624;

/// Transição do app que registra cada chamada.
final class _Recording extends PageTransition {
  _Recording();

  final List<(PageTurnDirection, double)> calls = [];

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    calls.add((direction, progress));
    return PageTransitions.slide.build(
      context,
      outgoing: outgoing,
      incoming: incoming,
      direction: direction,
      progress: progress,
    );
  }
}

/// O leitor montado sobre a harness.
final class _Rig {
  _Rig(this.tester, this.h);

  final WidgetTester tester;
  final ControllerHarness h;
  final List<Offset> taps = [];

  PageTransition transition = PageTransitions.slide;
  EdgeTapZones? edgeTaps = const EdgeTapZones();
  Size area = const Size(_w, _h);

  /// O `showTextPlaceholders` do leitor.
  bool placeholders = true;

  /// O idioma do `Localizations` do app (`null`: app sem `Localizations`).
  Locale? locale;

  /// A pintura do leitor (o `RepaintBoundary` em volta dele).
  final GlobalKey boundary = GlobalKey();

  GalleyController get c => h.controller;

  static Future<_Rig> open(
    WidgetTester tester, {
    GalleyLayout layout = const GalleyLayout(),
    int chapters = 3,
    int lines = 100,
    String spineAttrs = '',
    DocumentPosition? at,
    PageTransition transition = PageTransitions.slide,
    EdgeTapZones? edgeTaps = const EdgeTapZones(),
    bool drain = true,
    EpubBook? book,
    FaultPlan? faults,
    Locale? locale,
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    book ??= (await tester.runAsync(
      () => readerBook(
        chapters: chapters,
        linesPerChapter: lines,
        css: kRigCss,
        spineAttrs: spineAttrs,
      ),
    ))!;
    final h = ControllerHarness(
      layout: layout,
      sourceFactory: faults == null
          ? null
          : (b, _, _) =>
                FaultChapterSource.open(b, faults, ManualSupervisorClock()),
    )..settler = tester.pump;
    final rig = _Rig(tester, h)
      ..locale = locale
      ..transition = transition
      ..edgeTaps = edgeTaps;
    await rig.mount();
    unawaited(h.controller.open(book, at: at));
    await rig.untilReady();
    if (drain) await rig.drain();
    return rig;
  }

  Widget get widget {
    final l = locale;
    return l == null
        ? _reader
        : Localizations(
            locale: l,
            delegates: const [DefaultWidgetsLocalizations.delegate],
            child: _reader,
          );
  }

  Widget get _reader => Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(
        size: area,
        child: RepaintBoundary(
          key: boundary,
          child: GalleyReader(
            controller: h.controller,
            transition: transition,
            edgeTaps: edgeTaps,
            onTap: taps.add,
            showTextPlaceholders: placeholders,
          ),
        ),
      ),
    ),
  );

  Future<void> mount() => tester.pumpWidget(widget);

  Future<void> untilReady() async {
    for (var i = 0; i < 20000; i++) {
      final s = h.state.status;
      if (s is ReaderReady || s is ReaderFailed) break;
      await tester.pump();
      await h.driver.pump();
    }
    expect(h.state.status, isA<ReaderReady>());
    await tester.pump();
  }

  /// Fatias até não haver trabalho (as vizinhas com snapshot).
  Future<void> drain() async {
    await h.drain();
    await tester.pump();
  }

  /// Fatias até [test] valer.
  Future<void> until(bool Function() test) async {
    for (var i = 0; i < 20000 && !test(); i++) {
      await tester.pump();
      await h.driver.pump();
    }
    expect(test(), isTrue);
    await tester.pump();
  }

  /// As páginas desenhadas agora (pela chave do snapshot).
  List<PageKey?> get shown => [
    for (final p in tester.widgetList<GalleyPage>(find.byType(GalleyPage)))
      p.snapshot?.key,
  ];

  List<PageChanged> get changes => h.pageChanges;

  /// Arrasta [dx] px devagar (pausa antes de soltar: sem arremesso).
  Future<void> dragSlow(double dx, {double y = 300}) async {
    final g = await tester.startGesture(Offset(_w / 2, y));
    const steps = 8;
    for (var i = 0; i < steps; i++) {
      await g.moveBy(Offset(dx / steps, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pumpAndSettle();
  }

  /// Arremesso de [dx] px a [speed] px/s em 4 passos (o `flingFrom` usa
  /// 50 passos: num arremesso curto, os 20 últimos não passam do *slop* e
  /// o reconhecedor não o vê como arremesso).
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
    await tester.pumpAndSettle();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  group('arraste', () {
    testWidgets('60% devagar → seguinte, PageChanged(gesture)', (tester) async {
      final r = await _Rig.open(tester);
      expect(r.shown, [const PageKey(0, 0, 0)]);
      await r.dragSlow(-0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(r.shown, [const PageKey(0, 1, 0)]);
      expect(r.changes.last.origin, PageChangeOrigin.gesture);
      expect(r.changes.last.page, 2);
      expect(
        r.h.events,
        contains(const ReaderInteraction(kind: InteractionKind.drag)),
      );
      await r.close();
    });

    testWidgets('20% devagar → fica', (tester) async {
      final r = await _Rig.open(tester);
      final before = r.changes.length;
      await r.dragSlow(-0.2 * _w);
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      expect(r.shown, [const PageKey(0, 0, 0)]);
      expect(r.changes, hasLength(before));
      await r.close();
    });

    testWidgets('fling de 10% a 2.000 px/s → seguinte', (tester) async {
      final r = await _Rig.open(tester);
      await r.fling(-0.1 * _w, 2000);
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(r.changes.last.origin, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('arremesso contra o arraste volta (mesmo com mais de '
        'metade)', (tester) async {
      final r = await _Rig.open(tester);
      final g = await tester.createGesture();
      var t = 0;
      await g.down(const Offset(400, 300), timeStamp: Duration.zero);
      for (var i = 0; i < 20; i++) {
        t += 16000;
        await g.moveBy(
          const Offset(-15, 0),
          timeStamp: Duration(microseconds: t),
        );
      }
      for (var i = 0; i < 4; i++) {
        t += 4000;
        await g.moveBy(
          const Offset(10, 0),
          timeStamp: Duration(microseconds: t),
        );
      }
      await g.up(timeStamp: Duration(microseconds: t));
      await tester.pumpAndSettle();
      // 260 px (58%) para a esquerda, mas o arremesso é para a direita.
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      await r.close();
    });

    testWidgets('última página: arrastar para a esquerda resiste e volta, '
        'sem evento', (tester) async {
      final r = await _Rig.open(
        tester,
        at: DocumentPosition(2, 0, 0, href: readerChapterPath(2)),
      );
      await r.until(() => r.h.state.isLastPage || r.h.currentPage!.local < 3);
      while (!r.h.state.isLastPage) {
        await r.h.run(r.c.next);
        await tester.pumpAndSettle();
      }
      final last = r.h.currentPage!;
      final before = r.changes.length;
      // No meio do arraste, a página anda no máximo 15% da largura.
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(-40, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final dx = tester.getTopLeft(find.byType(GalleyPage).first).dx;
      expect(dx, lessThan(0));
      expect(dx, greaterThanOrEqualTo(-0.15 * _w - 1e-6));
      expect(r.shown, [last], reason: 'sem página vizinha: o fundo');
      await tester.pump(const Duration(milliseconds: 500));
      await g.up();
      await tester.pumpAndSettle();
      expect(r.h.currentPage, last);
      expect(r.shown, [last]);
      expect(tester.getTopLeft(find.byType(GalleyPage)).dx, 0);
      expect(r.changes, hasLength(before));
      await r.close();
    });

    testWidgets('primeira página: arrastar para a direita fica', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final before = r.changes.length;
      await r.dragSlow(0.8 * _w);
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      expect(r.shown, [const PageKey(0, 0, 0)]);
      expect(r.changes, hasLength(before));
      await r.close();
    });

    testWidgets('vizinha sem snapshot resiste e volta', (tester) async {
      final r = await _Rig.open(tester, drain: false);
      // Sem fatias ociosas, a vizinha não tem snapshot ainda.
      final next = r.h.engine.session!.mountedPages.last;
      expect(r.h.engine.pages!.snapshotOf(next), isNull);
      await r.dragSlow(-0.8 * _w);
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      await r.close();
    });
  });

  group('ocioso que nunca roda (#53)', () {
    // Com uma animação contínua no app há sempre quadro pedido e o ocioso
    // não roda: aqui, só fatias urgentes (`urgentOnly`).

    /// Arrasta [dx] px devagar, com só fatias urgentes entre os quadros.
    Future<void> dragUrgentOnly(_Rig r, double dx) async {
      final tester = r.tester;
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      const steps = 8;
      for (var i = 0; i < steps; i++) {
        await g.moveBy(Offset(dx / steps, 0));
        await tester.pump(const Duration(milliseconds: 16));
        await r.h.driver.urgentOnly();
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 500));
      await g.up();
      await tester.pumpAndSettle();
      await r.h.driver.urgentOnly();
      await tester.pumpAndSettle();
    }

    PageKey nextOf(_Rig r) => r.h.engine.session!.mountedPages.last;

    testWidgets('o arrasto vira: a vizinha do sentido é montada como '
        'urgente', (tester) async {
      final r = await _Rig.open(tester, drain: false);
      await r.h.driver.urgentOnly();
      await tester.pump();
      final next = nextOf(r);
      expect(next, const PageKey(0, 1, 0));
      expect(r.h.engine.pages!.snapshotOf(next), isNull);
      expect(r.h.driver.hasIdle, isTrue, reason: 'a vizinha espera o ocioso');
      await dragUrgentOnly(r, -0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(r.shown, [const PageKey(0, 1, 0)]);
      expect(r.changes.last.origin, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('vizinha já pronta: o arrasto não pede trabalho urgente', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      final next = nextOf(r);
      expect(r.h.engine.pages!.snapshotOf(next), isNotNull);
      expect(r.h.driver.hasUrgent, isFalse);
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(-30, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(r.h.driver.hasUrgent, isFalse);
      await g.up();
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('vizinha sem snapshot: o início do arrasto pede trabalho '
        'urgente (controle do anterior)', (tester) async {
      final r = await _Rig.open(tester, drain: false);
      await r.h.driver.urgentOnly();
      await tester.pump();
      expect(r.h.driver.hasUrgent, isFalse);
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(r.h.driver.hasUrgent, isTrue);
      await g.up();
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('arrasto curto que volta: fica, sem PageChanged nem '
        'PositionSettled; a vizinha fica pronta', (tester) async {
      final r = await _Rig.open(tester, drain: false);
      await r.h.driver.urgentOnly();
      await tester.pump();
      final next = nextOf(r);
      final changes = r.changes.length;
      final settles = r.h.settles.length;
      await dragUrgentOnly(r, -0.2 * _w);
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      expect(r.shown, [const PageKey(0, 0, 0)]);
      expect(r.changes, hasLength(changes));
      expect(r.h.settles, hasLength(settles));
      expect(r.h.engine.pages!.snapshotOf(next), isNotNull);
      // Controle: o arrasto seguinte, maior, vira.
      await dragUrgentOnly(r, -0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      await r.close();
    });

    testWidgets('arrasto curto que volta e salto: a vizinha deixa de ser '
        'urgente, o alvo não espera por ela', (tester) async {
      final r = await _Rig.open(tester, drain: false);
      await r.h.driver.urgentOnly();
      await tester.pump();
      final next = nextOf(r);
      final pages = r.h.engine.pages!;
      expect(pages.snapshotOf(next), isNull);
      // Puxa a seguinte (vira urgente) e volta sem rodar fatia nenhuma.
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(r.h.driver.hasUrgent, isTrue, reason: 'controle: puxada');
      await g.up();
      await tester.pumpAndSettle();
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      // Antes de o alvo do salto ficar na tela, a vizinha não é montada.
      var neighborFirst = false;
      final sub = pages.changes.listen((_) {
        if (r.h.currentPage?.spine != 2 && pages.snapshotOf(next) != null) {
          neighborFirst = true;
        }
      });
      addTearDown(sub.cancel);
      var done = false;
      unawaited(r.c.goToSpine(2).whenComplete(() => done = true));
      for (var i = 0; i < 200 && !done; i++) {
        await tester.pump();
        await r.h.driver.urgentOnly();
      }
      expect(done, isTrue);
      expect(r.h.currentPage, const PageKey(2, 0, 0));
      expect(neighborFirst, isFalse);
      await r.close();
    });

    testWidgets('vizinha puxada sem ir à tela: gravada no ocioso como as '
        'outras vizinhas', (tester) async {
      final r = await _Rig.open(tester, drain: false);
      await r.h.driver.urgentOnly();
      await tester.pump();
      final next = nextOf(r);
      final pages = r.h.engine.pages!;
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      await g.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await tester.pumpAndSettle();
      await r.h.driver.urgentOnly();
      await tester.pump();
      expect(pages.snapshotOf(next), isNotNull, reason: 'montada urgente');
      final records = r.h.engine.pictures!.recordCount;
      await r.drain();
      expect(r.h.engine.pictures!.recordCount, greaterThan(records));
      await r.close();
    });

    testWidgets('urgeNeighbor: false com a vizinha desconhecida (fim do '
        'livro, reconfigurando), para o arrasto tentar de novo', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      await r.h.run(() => r.c.goToSpine(2));
      while (!r.c.value.isLastPage) {
        await r.h.run(r.c.next);
      }
      await tester.pumpAndSettle();
      final session = r.h.engine.session!;
      expect(session.urgeNeighbor(forward: true), isFalse);
      // Controle: a anterior, pronta, não pede nada e conta como feita.
      expect(session.urgeNeighbor(forward: false), isTrue);
      expect(r.h.driver.hasUrgent, isFalse);
      session.beginReconfigure();
      expect(session.urgeNeighbor(forward: false), isFalse);
      await r.close();
    });

    testWidgets('só a vizinha do sentido: a do outro lado continua no '
        'ocioso', (tester) async {
      final r = await _Rig.open(
        tester,
        drain: false,
        at: DocumentPosition(1, 0, 0, href: readerChapterPath(1)),
      );
      await r.h.driver.urgentOnly();
      await tester.pump();
      final session = r.h.engine.session!;
      final current = session.currentPage!;
      final mounted = session.mountedPages;
      expect(mounted, hasLength(3), reason: 'anterior, atual e seguinte');
      final previous = mounted.first;
      final next = mounted.last;
      final pages = r.h.engine.pages!;
      expect(pages.snapshotOf(previous), isNull);
      expect(pages.snapshotOf(next), isNull);
      // Para a anterior (arrasto para a direita): só ela fica pronta.
      await dragUrgentOnly(r, 0.2 * _w);
      expect(session.currentPage, current);
      expect(pages.snapshotOf(previous), isNotNull);
      expect(pages.snapshotOf(next), isNull);
      expect(r.h.driver.hasIdle, isTrue, reason: 'a seguinte espera o ocioso');
      // Controle: o ocioso, quando roda, monta a seguinte.
      await r.drain();
      expect(pages.snapshotOf(next), isNotNull);
      await r.close();
    });
  });

  group('toque nas bordas', () {
    testWidgets('x 100 → anterior em ltr; x 224 → onTap', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      await r.drain();
      await tester.tapAt(const Offset(100, 300));
      await tester.pumpAndSettle();
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      expect(r.changes.last.origin, PageChangeOrigin.gesture);
      expect(r.taps, isEmpty);
      await tester.tapAt(const Offset(224, 300));
      await tester.pumpAndSettle();
      expect(r.taps, [const Offset(224, 300)]);
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      expect(
        r.h.events.whereType<ReaderInteraction>().where(
          (e) => e.kind == InteractionKind.tap,
        ),
        hasLength(2),
      );
      await r.close();
    });

    testWidgets('x 100 → seguinte em rtl', (tester) async {
      final r = await _Rig.open(
        tester,
        spineAttrs: 'page-progression-direction="rtl"',
      );
      await tester.tapAt(const Offset(100, 300));
      await tester.pumpAndSettle();
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(r.changes.last.origin, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('edgeTaps null → todo toque vai ao onTap', (tester) async {
      final r = await _Rig.open(tester, edgeTaps: null);
      await tester.tapAt(const Offset(10, 300));
      await tester.tapAt(const Offset(440, 300));
      await tester.pumpAndSettle();
      expect(r.taps, const [Offset(10, 300), Offset(440, 300)]);
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      await r.close();
    });
  });

  group('transições', () {
    testWidgets('none troca em um quadro', (tester) async {
      final r = await _Rig.open(tester, transition: PageTransitions.none);
      await tester.tapAt(const Offset(440, 300));
      await tester.pump();
      expect(r.shown, [const PageKey(0, 1, 0)]);
      await r.close();
    });

    testWidgets('fade no meio do arraste ≈ 0,5 de opacidade', (tester) async {
      final r = await _Rig.open(tester, transition: PageTransitions.fade);
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      await g.moveBy(const Offset(-_w / 2, 0));
      await tester.pump();
      final opacity = tester.widget<Opacity>(find.byType(Opacity));
      expect(opacity.opacity, closeTo(0.5, 1e-6));
      await g.up();
      await tester.pumpAndSettle();
      await r.close();
    });

    testWidgets('a do app recebe progresso crescente e forward', (
      tester,
    ) async {
      final t = _Recording();
      final r = await _Rig.open(tester, transition: t);
      await r.dragSlow(-0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(t.calls, isNotEmpty);
      expect(t.calls.every((c) => c.$1 == PageTurnDirection.forward), isTrue);
      final progress = [for (final c in t.calls) c.$2];
      for (var i = 1; i < progress.length; i++) {
        expect(progress[i], greaterThanOrEqualTo(progress[i - 1] - 1e-9));
      }
      expect(progress.last, closeTo(1, 1e-2));
      await r.close();
    });

    testWidgets('rtl: a seguinte é backward (arraste para a direita)', (
      tester,
    ) async {
      final t = _Recording();
      final r = await _Rig.open(
        tester,
        transition: t,
        spineAttrs: 'page-progression-direction="rtl"',
      );
      // Para a esquerda, em rtl, é a anterior: na primeira, resiste.
      await r.dragSlow(-0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      t.calls.clear();
      await r.dragSlow(0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(t.calls, isNotEmpty);
      expect(t.calls.every((c) => c.$1 == PageTurnDirection.backward), isTrue);
      await r.close();
    });

    testWidgets('next() do app anima e troca', (tester) async {
      final t = _Recording();
      final r = await _Rig.open(tester, transition: t);
      await r.h.run(r.c.next);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        r.shown,
        unorderedEquals([const PageKey(0, 0, 0), const PageKey(0, 1, 0)]),
      );
      await tester.pumpAndSettle();
      expect(r.shown, [const PageKey(0, 1, 0)]);
      // A última composição é perto do fim; depois, só a vista parada.
      expect(t.calls.last.$2, greaterThan(0.8));
      expect(r.changes.last.origin, PageChangeOrigin.program);
      await r.close();
    });
  });

  group('lado a lado', () {
    const spread = GalleyLayout(mode: ReadingMode.spread, spreadGap: 20);
    const pw = (_w - 20) / 2;

    testWidgets('par por capítulo; capítulo ímpar termina com uma página e '
        'o fundo do outro lado; geometria da vista', (tester) async {
      // 30 linhas: 3 páginas por capítulo no lado a lado.
      final r = await _Rig.open(tester, layout: spread, chapters: 2, lines: 30);
      expect(r.shown, [const PageKey(0, 0, 0), const PageKey(0, 1, 0)]);
      expect(r.h.engine.session!.viewGeometry, [
        (const PageKey(0, 0, 0), const Rect.fromLTWH(0, 0, pw, _h)),
        (const PageKey(0, 1, 0), const Rect.fromLTWH(pw + 20, 0, pw, _h)),
      ]);
      await r.dragSlow(-0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 2, 0));
      expect(r.shown, [const PageKey(0, 2, 0)]);
      expect(
        tester.getRect(find.byType(GalleyPage)),
        const Rect.fromLTWH(0, 0, pw, _h),
      );
      // O outro lado: o fundo do tema (branco sem tema), sem página.
      final empty = find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == const Color(0xFFFFFFFF),
      );
      expect(tester.widgetList(empty).length, greaterThan(0));
      expect(r.h.engine.session!.viewGeometry, [
        (const PageKey(0, 2, 0), const Rect.fromLTWH(0, 0, pw, _h)),
      ]);
      // O capítulo seguinte começa numa vista nova.
      await r.drain();
      await r.dragSlow(-0.6 * _w);
      expect(r.shown, [const PageKey(1, 0, 0), const PageKey(1, 1, 0)]);
      await r.close();
    });

    testWidgets('rtl: a que abre fica à direita', (tester) async {
      final r = await _Rig.open(
        tester,
        layout: spread,
        chapters: 2,
        lines: 30,
        spineAttrs: 'page-progression-direction="rtl"',
      );
      expect(
        r.h.engine.session!.viewGeometry,
        unorderedEquals([
          (const PageKey(0, 0, 0), const Rect.fromLTWH(pw + 20, 0, pw, _h)),
          (const PageKey(0, 1, 0), const Rect.fromLTWH(0, 0, pw, _h)),
        ]),
      );
      // A seguinte, em rtl: arrastar para a direita.
      await r.dragSlow(0.6 * _w);
      expect(r.h.currentPage, const PageKey(0, 2, 0));
      expect(
        tester.getRect(find.byType(GalleyPage)),
        const Rect.fromLTWH(pw + 20, 0, pw, _h),
      );
      await r.close();
    });
  });

  testWidgets('geometria: uma página ocupa a área; no arraste, as duas', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    expect(r.h.engine.session!.viewGeometry, [
      (const PageKey(0, 0, 0), const Rect.fromLTWH(0, 0, _w, _h)),
    ]);
    final g = await tester.startGesture(const Offset(_w / 2, 300));
    await g.moveBy(const Offset(-112, 0));
    await tester.pump();
    await tester.pump();
    expect(
      r.h.engine.session!.viewGeometry,
      unorderedEquals([
        (const PageKey(0, 0, 0), const Rect.fromLTWH(-112, 0, _w, _h)),
        (const PageKey(0, 1, 0), const Rect.fromLTWH(_w - 112, 0, _w, _h)),
      ]),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pumpAndSettle();
    await r.close();
  });

  testWidgets('I2: o ocioso termina os capítulos anteriores durante o '
      'arraste; a página arrastada e a de entrada são as mesmas chaves', (
    tester,
  ) async {
    final r = await _Rig.open(
      tester,
      chapters: 4,
      at: DocumentPosition(3, 0, 0, href: readerChapterPath(3)),
      drain: false,
    );
    final paginator = readerPaginatorOf(r.c)!;
    expect(paginator.index.isComplete(0), isFalse);
    final firstBefore = paginator.index.firstPageOfChapter(3);

    final g = await tester.startGesture(const Offset(_w / 2, 300));
    await g.moveBy(const Offset(-0.4 * _w, 0));
    await tester.pump();
    expect(r.shown, contains(const PageKey(3, 0, 0)));
    // O ocioso pagina os capítulos 0–2 (os números globais mudam) e monta
    // a vizinha.
    await r.h.drain();
    await g.moveBy(const Offset(-1, 0));
    await tester.pump();
    expect(paginator.index.isComplete(0), isTrue);
    expect(paginator.index.firstPageOfChapter(3), isNot(firstBefore));
    expect(
      r.shown,
      unorderedEquals([const PageKey(3, 0, 0), const PageKey(3, 1, 0)]),
    );
    await g.moveBy(const Offset(-0.2 * _w + 1, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pumpAndSettle();
    expect(r.h.currentPage, const PageKey(3, 1, 0));
    expect(r.shown, [const PageKey(3, 1, 0)]);
    final first3 = paginator.index.firstPageOfChapter(3);
    expect(r.changes.last.origin, PageChangeOrigin.gesture);
    expect(r.changes.last.page, first3 + 2);
    expect(
      r.changes.where((c) => c.origin == PageChangeOrigin.gesture),
      hasLength(1),
    );
    await r.close();
  });

  testWidgets('Review Focus 1: rotação → attachViewport, a página atual '
      'fica desenhada durante a repaginação e a posição se mantém', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    await r.h.run(r.c.next);
    await tester.pumpAndSettle();
    expect(r.h.currentPage, const PageKey(0, 1, 0));
    final anchor = r.h.anchor;
    tester.view.physicalSize = const Size(_h, _w);
    r.area = const Size(_h, _w);
    await r.mount();
    await tester.pump();
    // Ainda sem fatias: a página de antes, com o snapshot dela.
    expect(r.shown, [const PageKey(0, 1, 0)]);
    await r.until(() => r.h.currentPage?.generation == 1);
    await r.drain();
    expect(readerPaginatorOf(r.c)!.config.viewportWidth, _h);
    expect(r.h.anchor, anchor);
    expect(r.h.showing(anchor!), isTrue);
    expect(r.shown, [r.h.currentPage]);
    expect(
      tester.getRect(find.byType(GalleyPage)),
      const Rect.fromLTWH(0, 0, _h, _w),
    );
    expect(
      r.h.engine.session!.viewGeometry.single.$2,
      const Rect.fromLTWH(0, 0, _h, _w),
    );
    await r.close();
  });

  group('interação mais rápida que o layout', () {
    testWidgets('50 next() seguidos', (tester) async {
      final r = await _Rig.open(tester);
      for (var i = 0; i < 50; i++) {
        unawaited(r.c.next());
        if (i.isEven) await tester.pump(const Duration(milliseconds: 7));
      }
      await r.until(() => r.h.state.isLastPage);
      await r.drain();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(r.h.currentPage, const PageKey(2, 3, 0));
      expect(r.shown, [const PageKey(2, 3, 0)]);
      await r.close();
    });

    testWidgets('arremessos rápidos, um em cima do outro', (tester) async {
      final r = await _Rig.open(tester);
      for (var i = 0; i < 6; i++) {
        final g = await tester.createGesture();
        await g.down(const Offset(400, 300), timeStamp: Duration.zero);
        for (var s = 1; s <= 4; s++) {
          await g.moveBy(
            const Offset(-30, 0),
            timeStamp: Duration(milliseconds: 5 * s),
          );
        }
        await g.up(timeStamp: const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 30));
        await r.h.driver.pump(frames: 3);
        await tester.pump();
      }
      await r.drain();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        r.h.currentPage!.local + 4 * r.h.currentPage!.spine,
        greaterThan(1),
      );
      expect(r.shown, [r.h.currentPage]);
      final gestures = [
        for (final c in r.changes)
          if (c.origin == PageChangeOrigin.gesture) c.page,
      ];
      // Cada arremesso anda uma página (a partir da mais próxima, quando
      // pega a virada anterior no meio).
      expect(
        gestures.length,
        r.h.currentPage!.local + 4 * r.h.currentPage!.spine,
      );
      // E os PageChanged(gesture) andam de uma em uma página até a atual.
      var page = 1;
      for (final g in gestures) {
        expect((g - page).abs(), 1, reason: 'salto em $gestures');
        page = g;
      }
      expect(page, r.h.state.page);
      await r.close();
    });
  });

  testWidgets('tamanho degenerado: área 0 × 0 e sem limites não lançam', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(chapters: 1, linesPerChapter: 40, css: kRigCss),
    ))!;
    final h = ControllerHarness()..settler = tester.pump;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: UnconstrainedBox(child: GalleyReader(controller: h.controller)),
      ),
    );
    unawaited(h.controller.open(book));
    for (var i = 0; i < 20; i++) {
      await tester.pump();
      await h.driver.pump();
    }
    // Sem limites não é tamanho útil: a abertura espera (sem lançar).
    expect(tester.takeException(), isNull);
    expect(h.state.status, isA<ReaderOpening>());
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GalleyReader(controller: h.controller),
      ),
    );
    for (var i = 0; i < 2000 && h.state.status is! ReaderReady; i++) {
      await tester.pump();
      await h.driver.pump();
    }
    expect(h.state.status, isA<ReaderReady>());
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox.shrink(child: GalleyReader(controller: h.controller)),
        ),
      ),
    );
    await h.drain();
    await tester.dragFrom(Offset.zero, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('outro livro aberto no mesmo controller: a vista recomeça', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    await r.h.run(r.c.next);
    await tester.pumpAndSettle();
    final other = (await tester.runAsync(
      () => readerBook(chapters: 2, linesPerChapter: 40, css: kRigCss),
    ))!;
    unawaited(r.c.open(other));
    await r.untilReady();
    await r.drain();
    await tester.pumpAndSettle();
    expect(r.shown, [const PageKey(0, 0, 0)]);
    final page = tester.widget<GalleyPage>(find.byType(GalleyPage));
    expect(
      page.snapshot,
      same(r.h.engine.pages!.snapshotOf(const PageKey(0, 0, 0))),
    );
    await r.close();
  });

  testWidgets('a página arrastada fica sob o dedo mesmo se o app vira '
      'durante o arraste; ao soltar, vale a do app (sem gesto)', (
    tester,
  ) async {
    final r = await _Rig.open(tester);
    final g = await tester.startGesture(const Offset(_w / 2, 300));
    await g.moveBy(const Offset(-0.6 * _w, 0));
    await tester.pump();
    await r.h.run(r.c.next);
    await tester.pump();
    expect(r.h.currentPage, const PageKey(0, 1, 0));
    // Sob o dedo, a mesma página de antes (e não a vizinha da nova).
    expect(r.shown, [
      const PageKey(0, 0, 0),
    ], reason: 'a sessão andou: o arraste resiste e a de entrada é o fundo');
    // E nada anima por baixo do dedo (a virada do app só ao soltar).
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pumpAndSettle();
    expect(r.h.currentPage, const PageKey(0, 1, 0));
    expect(r.shown, [const PageKey(0, 1, 0)]);
    expect(
      r.changes.where((c) => c.origin == PageChangeOrigin.gesture),
      isEmpty,
    );
    await r.close();
  });

  testWidgets('salto do app durante o arraste: a página arrastada '
      'continua desenhada (não vira fundo)', (tester) async {
    final r = await _Rig.open(tester);
    final g = await tester.startGesture(const Offset(_w / 2, 300));
    await g.moveBy(const Offset(-0.3 * _w, 0));
    await tester.pump();
    await r.h.run(() => r.c.goToSpine(2));
    await tester.pump();
    expect(r.h.currentPage, const PageKey(2, 0, 0));
    // (0,0) saiu da montagem (não é vizinha de (2,0)), mas está na tela.
    expect(r.shown, [const PageKey(0, 0, 0)]);
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pumpAndSettle();
    expect(r.shown, [const PageKey(2, 0, 0)]);
    await r.close();
  });

  testWidgets('troca de tema no lado a lado: a moldura (lado vazio) fica '
      'com o tema da página mostrada até o recolor terminar', (tester) async {
    const pw = (_w - 20) / 2;
    const dark = ReaderTheme(
      background: 0xFF000000,
      text: 0xFFEEEEEE,
      link: 0xFF88AAFF,
    );
    final r = await _Rig.open(
      tester,
      layout: const GalleyLayout(mode: ReadingMode.spread, spreadGap: 20),
      chapters: 2,
      lines: 30,
    );
    await r.dragSlow(-0.6 * _w);
    await r.drain();
    expect(r.shown, [const PageKey(0, 2, 0)]);

    /// A cor do lado vazio (a caixa colorida exatamente no lado direito).
    Color side() {
      final boxes = find
          .byType(ColoredBox)
          .evaluate()
          .where(
            (e) =>
                tester.getRect(
                  find.byElementPredicate((x) => identical(x, e)),
                ) ==
                const Rect.fromLTWH(pw + 20, 0, pw, _h),
          );
      return (boxes.last.widget as ColoredBox).color;
    }

    expect(side(), const Color(0xFFFFFFFF));
    r.c.preferences = const ReaderPreferences(theme: Preference(dark));
    // Sem fatias: o worker troca as cores e o engine passa ao tema novo,
    // mas os snapshots ainda são da geração antiga.
    for (
      var i = 0;
      i < 200 && r.h.engine.paintContext.fallbackBackground != dark.background;
      i++
    ) {
      await tester.pump();
    }
    expect(r.h.engine.paintContext.fallbackBackground, dark.background);
    await tester.pump();
    expect(side(), const Color(0xFFFFFFFF));
    await r.drain();
    await tester.pump();
    expect(
      r.h.engine.pages!.snapshotOf(const PageKey(0, 2, 0))!.colorGeneration,
      1,
    );
    expect(side(), const Color(0xFF000000));
    await r.close();
  });

  group('troca de modo (§8.14.4: a vista atual fica até a alvo)', () {
    int shownGen(_Rig r) => r.h.engine.session!.currentPage!.generation;

    /// Larguras visíveis (o recorte do slot) de cada página desenhada.
    List<double> slots(WidgetTester tester) => [
      for (final e in find.byType(GalleyPage).evaluate())
        tester
            .getSize(
              find
                  .ancestor(
                    of: find.byWidget(e.widget),
                    matching: find.byType(ClipRect),
                  )
                  .first,
            )
            .width,
    ];

    testWidgets('paginado → rolagem: a vista paginada fica, com a página, '
        'até a faixa nova ficar pronta', (tester) async {
      final r = await _Rig.open(tester);
      final before = shownGen(r);
      r.c.layout = const GalleyLayout(mode: ReadingMode.scroll);
      var frames = 0;
      for (var i = 0; i < 20000 && shownGen(r) == before; i++) {
        await tester.pump();
        if (shownGen(r) != before) break;
        frames++;
        expect(find.byType(GalleyScrollView), findsNothing, reason: '$i');
        expect(r.shown, isNotEmpty, reason: 'quadro $i sem página');
        expect(r.shown, everyElement(isNotNull), reason: 'quadro $i');
        await r.h.driver.pump();
      }
      expect(frames, greaterThan(0));
      await tester.pump();
      expect(find.byType(GalleyScrollView), findsOneWidget);
      expect(find.byType(GalleyPagedView), findsNothing);
      // Já no primeiro quadro da rolagem, a faixa da âncora na tela.
      await tester.pump();
      expect(r.h.engine.session!.viewGeometry, isNotEmpty);
      await r.close();
    });

    testWidgets('rolagem → paginado: a rolagem fica até a página nova ficar '
        'pronta', (tester) async {
      final r = await _Rig.open(
        tester,
        layout: const GalleyLayout(mode: ReadingMode.scroll),
      );
      expect(find.byType(GalleyScrollView), findsOneWidget);
      final before = shownGen(r);
      r.c.layout = const GalleyLayout();
      var frames = 0;
      for (var i = 0; i < 20000 && shownGen(r) == before; i++) {
        await tester.pump();
        if (shownGen(r) != before) break;
        frames++;
        expect(find.byType(GalleyPagedView), findsNothing, reason: '$i');
        await r.h.driver.pump();
      }
      expect(frames, greaterThan(0));
      await tester.pump();
      expect(find.byType(GalleyPagedView), findsOneWidget);
      expect(r.shown, isNotEmpty);
      await r.close();
    });

    testWidgets('uma página → lado a lado: a página antiga fica inteira (sem '
        'corte pela metade) até o par ficar pronto', (tester) async {
      final r = await _Rig.open(tester);
      tester.view.physicalSize = const Size(2 * _w, _h);
      r.area = const Size(2 * _w, _h);
      await r.mount();
      await r.drain();
      final before = shownGen(r);
      expect(slots(tester), [2 * _w]);
      r.c.layout = const GalleyLayout(mode: ReadingMode.spread);
      var frames = 0;
      for (var i = 0; i < 20000 && shownGen(r) == before; i++) {
        await tester.pump();
        if (shownGen(r) != before) break;
        frames++;
        expect(slots(tester), everyElement(2 * _w), reason: 'quadro $i');
        await r.h.driver.pump();
      }
      expect(frames, greaterThan(0));
      await tester.pump();
      expect(slots(tester), everyElement(_w));
      await r.close();
    });
  });

  group('repaginação e pedido fundido', () {
    /// O início da página local 1 do capítulo 0 (geração 0).
    Future<DocumentPosition> startOfLocal1(WidgetTester tester) async {
      final probe = await _Rig.open(tester);
      final p = readerPaginatorOf(probe.c)!;
      final pos = p.positionOf(p.index.firstPageOfChapter(0) + 1);
      expect(pos.spineIndex, 0);
      await probe.close();
      return pos;
    }

    testWidgets('next() fundido durante a repaginação emite PageChanged '
        'mesmo com (capítulo, local) igual ao antigo', (tester) async {
      final at = await startOfLocal1(tester);
      final r = await _Rig.open(tester, at: at);
      final old = r.h.currentPage!;
      expect((old.spine, old.local, old.generation), (0, 1, 0));
      await r.h.settle();
      final before = r.changes.length;
      // Fonte menor: a âncora cai na página local 0 da geração nova e o
      // next() na local 1, numericamente igual à antiga.
      r.c.preferences = const ReaderPreferences(fontSize: Preference(0.6));
      // Espera o beginReconfigure (o pedido de repaginação pendente) e faz
      // o next() antes do reconfigured.
      await r.until(() => r.h.engine.session!.hasPendingRequest);
      expect(r.h.currentPage!.generation, 0);
      unawaited(r.c.next());
      await r.until(() => r.h.currentPage?.generation == 1);
      await r.drain();
      await r.h.settle();
      final now = r.h.currentPage!;
      expect((now.spine, now.local), (old.spine, old.local));
      expect(now.generation, isNot(old.generation));
      expect(r.changes, hasLength(before + 1));
      expect(r.changes.last.origin, PageChangeOrigin.program);
      await r.close();
    });

    testWidgets('repaginação sem pedido não emite PageChanged', (tester) async {
      final at = await startOfLocal1(tester);
      final r = await _Rig.open(tester, at: at);
      await r.h.settle();
      final before = r.changes.length;
      r.c.preferences = const ReaderPreferences(fontSize: Preference(0.6));
      await r.until(() => r.h.currentPage?.generation == 1);
      await r.drain();
      await r.h.settle();
      expect(r.changes, hasLength(before));
      // Controle positivo: um next() depois emite.
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.changes, hasLength(before + 1));
      await r.close();
    });
  });

  group('resumePosition', () {
    /// Uma posição no meio da 1ª página do capítulo 1 (entre o início dela
    /// e o da seguinte, no mesmo parágrafo).
    Future<DocumentPosition> midFirstPageOfChapter1(WidgetTester tester) async {
      final probe = await _Rig.open(tester);
      final p = readerPaginatorOf(probe.c)!;
      final first = p.index.firstPageOfChapter(1);
      final s0 = p.positionOf(first);
      final s1 = p.positionOf(first + 1);
      expect(s1.spineIndex, 1);
      expect(s1.node, s0.node);
      expect(s1.offset - s0.offset, greaterThan(10));
      await probe.close();
      return DocumentPosition(
        1,
        s0.node,
        (s0.offset + s1.offset) ~/ 2,
        href: readerChapterPath(1),
      );
    }

    testWidgets('abrir com at no meio da página: position é o início, '
        'resumePosition é o at', (tester) async {
      final at = await midFirstPageOfChapter1(tester);
      final r = await _Rig.open(tester, at: at);
      final v = r.c.value;
      expect(v.position, isNot(at)); // prova do recuo
      expect(v.position, r.h.visibleStart);
      expect(v.resumePosition, at.withHref(v.position!.href));
      expect(v.resumePosition!.href, readerChapterPath(1));
      await r.close();
    });

    testWidgets('repaginar (fonte maior) sem virar mantém resumePosition '
        '== at', (tester) async {
      final at = await midFirstPageOfChapter1(tester);
      final r = await _Rig.open(tester, at: at);
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.6));
      await r.until(() => r.h.currentPage?.generation == 1);
      await r.drain();
      expect(r.c.value.status, isA<ReaderReady>());
      expect(r.c.value.resumePosition, at);
      expect(r.c.value.resumePosition!.href, readerChapterPath(1));
      expect(r.c.value.position, isNot(at));
      await r.close();
    });

    testWidgets('depois de virar, resumePosition == position (início da '
        'página)', (tester) async {
      final at = await midFirstPageOfChapter1(tester);
      final r = await _Rig.open(tester, at: at);
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      final v = r.c.value;
      expect(v.position, r.h.visibleStart);
      expect(v.resumePosition, v.position);
      expect(v.resumePosition!.href, v.position!.href);
      expect(v.resumePosition, isNot(at));
      await r.close();
    });

    testWidgets('sem livro: resumePosition é null', (tester) async {
      final h = ControllerHarness();
      expect(h.controller.value.resumePosition, isNull);
      h.controller.dispose();
    });
  });

  group('PositionSettled', () {
    /// Confere o último `PositionSettled`: a origem, a âncora publicada e
    /// o progresso publicado no estado.
    void expectSettled(_Rig r, PageChangeOrigin origin) {
      final s = r.h.settles.last;
      expect(s.origin, origin);
      expect(s.position, r.c.value.resumePosition);
      expect(s.progress, r.c.value.progress);
    }

    /// Uma posição no meio da 1ª página do capítulo 1.
    Future<DocumentPosition> midPage(WidgetTester tester) async {
      final probe = await _Rig.open(tester);
      final p = readerPaginatorOf(probe.c)!;
      final first = p.index.firstPageOfChapter(1);
      final s0 = p.positionOf(first);
      final s1 = p.positionOf(first + 1);
      expect(s1.node, s0.node);
      await probe.close();
      return DocumentPosition(
        1,
        s0.node,
        (s0.offset + s1.offset) ~/ 2,
        href: readerChapterPath(1),
      );
    }

    testWidgets('arraste 60%: nenhum antes do fim da animação; 1 depois, '
        'gesture, position == resumePosition', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.settle();
      expect(r.h.settles, isEmpty, reason: 'a abertura não emite');
      final g = await tester.startGesture(const Offset(_w / 2, 300));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(-0.6 * _w / 8, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 500));
      await r.h.settle();
      expect(r.h.settles, isEmpty, reason: 'arrastando');
      await g.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // A virada anima: a sessão já trocou, a vista ainda não assentou.
      expect(r.shown, hasLength(2));
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      await r.h.settle();
      expect(r.h.pageChanges.last.origin, PageChangeOrigin.gesture);
      expect(r.h.settles, isEmpty, reason: 'antes do fim da animação');
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.shown, [const PageKey(0, 1, 0)]);
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.gesture);
      expect(r.h.settles.last.position, r.c.value.position);
      await r.close();
    });

    testWidgets('pegar a virada e voltar: 2 PageChanged e 0 '
        'PositionSettled; resumePosition == at', (tester) async {
      final at = await midPage(tester);
      final r = await _Rig.open(tester, at: at);
      await r.h.settle();
      final changes = r.changes.length;
      // Toque na borda direita vira; outro toque no meio, logo no começo
      // da virada, a pega e assenta na vista mais próxima (a de antes).
      await tester.tapAt(const Offset(440, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(r.shown, hasLength(2));
      await tester.tapAt(const Offset(_w / 2, 300));
      await tester.pumpAndSettle();
      await r.drain();
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.changes, hasLength(changes + 2));
      expect(r.h.settles, isEmpty);
      expect(r.c.value.resumePosition, at);
      // Controle positivo: uma virada completa emite.
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      await r.close();
    });

    testWidgets('ir e voltar com duas viradas completas: 2', (tester) async {
      final r = await _Rig.open(tester);
      await r.dragSlow(-0.6 * _w);
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.gesture);
      await r.drain();
      await r.dragSlow(0.6 * _w);
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 0, 0));
      expect(r.h.settles, hasLength(2));
      expectSettled(r, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('PageTransitions.none: 1 por virada, progress == '
        'value.progress', (tester) async {
      final r = await _Rig.open(tester, transition: PageTransitions.none);
      final p0 = r.c.value.progress;
      await tester.tapAt(const Offset(440, 300));
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.gesture);
      expect(r.h.settles.last.progress, isNot(p0));
      await r.drain();
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 2, 0));
      expect(r.h.settles, hasLength(2));
      expectSettled(r, PageChangeOrigin.program);
      await r.close();
    });

    testWidgets('goToSpine(2) (troca seca): 1 PositionSettled(program)', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      await r.h.run(() => r.c.goToSpine(2));
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(2, 0, 0));
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      expect(r.h.settles.last.position.spineIndex, 2);
      await r.close();
    });

    testWidgets('goToTocEntry: 1 PositionSettled(program)', (tester) async {
      final r = await _Rig.open(tester);
      await r.h.run(
        () => r.c.goToTocEntry(NavPoint(label: '', path: readerChapterPath(1))),
      );
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(1, 0, 0));
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      expect(r.h.settles.last.position.spineIndex, 1);
      await r.close();
    });

    testWidgets('lado a lado: 1 por virada', (tester) async {
      final r = await _Rig.open(
        tester,
        layout: const GalleyLayout(mode: ReadingMode.spread, spreadGap: 20),
        chapters: 2,
        lines: 30,
      );
      await r.dragSlow(-0.6 * _w);
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 2, 0));
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.gesture);
      await r.drain();
      await r.dragSlow(-0.6 * _w);
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(1, 0, 0));
      expect(r.h.settles, hasLength(2));
      expectSettled(r, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('rtl: 1 por virada', (tester) async {
      final r = await _Rig.open(
        tester,
        spineAttrs: 'page-progression-direction="rtl"',
      );
      await tester.tapAt(const Offset(100, 300));
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.gesture);
      await r.drain();
      await r.dragSlow(0.6 * _w);
      await r.h.settle();
      expect(r.h.currentPage, const PageKey(0, 2, 0));
      expect(r.h.settles, hasLength(2));
      expectSettled(r, PageChangeOrigin.gesture);
      await r.close();
    });

    testWidgets('mudar preferências sem mover: 0 PositionSettled', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      r.c.preferences = const ReaderPreferences(fontSize: Preference(1.4));
      await r.until(() => r.h.currentPage?.generation == 1);
      await r.drain();
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.settles, isEmpty);
      // Controle positivo: virar depois emite.
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      await r.close();
    });

    testWidgets('redimensionar no meio de uma virada animada: 1, depois da '
        'repaginação', (tester) async {
      final r = await _Rig.open(tester);
      unawaited(r.c.next());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(r.shown, hasLength(2), reason: 'virada em curso');
      expect(r.h.currentPage, const PageKey(0, 1, 0));
      tester.view.physicalSize = const Size(_h, _w);
      r.area = const Size(_h, _w);
      await r.mount();
      // A animação termina antes das fatias da repaginação: nada sai.
      await tester.pump(const Duration(seconds: 1));
      await r.h.settle();
      expect(r.h.currentPage!.generation, 0);
      expect(r.h.settles, isEmpty);
      await r.until(() => r.h.currentPage?.generation == 1);
      await r.drain();
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      await r.close();
    });

    testWidgets('next() fundido numa repaginação: o progresso do evento é '
        'o publicado depois da troca (a vista avisa depois do estado)', (
      tester,
    ) async {
      final r = await _Rig.open(tester);
      // Fonte menor: menos páginas; o next() espera a geração nova.
      r.c.preferences = const ReaderPreferences(fontSize: Preference(0.6));
      await r.until(() => r.h.engine.session!.hasPendingRequest);
      final old = r.c.value.progress;
      unawaited(r.c.next());
      await r.until(() => r.h.currentPage?.generation == 1);
      await r.drain();
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.c.value.progress, isNot(old));
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      await r.close();
    });

    testWidgets('abrir outro livro com virada em curso: nenhum '
        'PositionSettled do livro anterior', (tester) async {
      final r = await _Rig.open(tester);
      unawaited(r.c.next());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(r.shown, hasLength(2), reason: 'virada em curso');
      final other = (await tester.runAsync(
        () => readerBook(chapters: 2, linesPerChapter: 40, css: kRigCss),
      ))!;
      unawaited(r.c.open(other));
      await r.untilReady();
      await r.drain();
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.shown, [const PageKey(0, 0, 0)]);
      expect(r.h.settles, isEmpty);
      // Controle positivo: virar no livro novo emite, com a posição dele.
      await r.h.run(r.c.next);
      await tester.pumpAndSettle();
      await r.h.settle();
      expect(r.h.settles, hasLength(1));
      expectSettled(r, PageChangeOrigin.program);
      await r.close();
    });
  });

  testWidgets('paginado: pintura idêntica com showTextPlaceholders true e '
      'false', (tester) async {
    final r = await _Rig.open(tester);
    Future<List<int>> shot() async {
      final b =
          r.boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        final image = await b.toImage();
        try {
          final data = await image.toByteData();
          return data!.buffer.asUint8List().toList();
        } finally {
          image.dispose();
        }
      }))!;
    }

    final on = await shot();
    r.placeholders = false;
    await r.mount();
    await tester.pump();
    final off = await shot();
    expect(off, on);
    // Controle: a página tem tinta (não é só fundo).
    var ink = 0;
    for (var i = 4; i < on.length; i += 4) {
      if (on[i] != on[0] || on[i + 1] != on[1] || on[i + 2] != on[2]) ink++;
    }
    expect(ink, greaterThan(100));
    await r.close();
  });

  group('capítulo indisponível', () {
    const pt = 'Não foi possível abrir este capítulo.';
    const en = 'This chapter could not be opened.';
    const block = PageKey(1, 0, 0);

    /// Livro de 3 capítulos com sumário ("Capítulo 1" a "Capítulo 3").
    Future<EpubBook> tocBook(WidgetTester tester) async => (await tester
        .runAsync(() => readerTocBook(linesPerChapter: 20, css: kRigCss)))!;

    Future<_Rig> open(
      WidgetTester tester, {
      Locale? locale,
      bool toc = true,
      bool atBlock = true,
    }) async => _Rig.open(
      tester,
      lines: 20,
      book: toc ? await tocBook(tester) : null,
      faults: FaultPlan()..crashOn(1, times: 2),
      locale: locale,
      at: atBlock
          ? DocumentPosition(1, 0, 0, href: readerChapterPath(1))
          : null,
    );

    String label(WidgetTester tester) =>
        tester.getSemantics(find.byType(GalleyPage)).label;

    /// Os pixels RGB da área do leitor.
    Future<List<int>> shot(_Rig r) async {
      final b =
          r.boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      return (await r.tester.runAsync(() async {
        final image = await b.toImage();
        try {
          final d = (await image.toByteData())!;
          return [
            for (var i = 0; i < d.lengthInBytes; i += 4) d.getUint32(i) >> 8,
          ];
        } finally {
          image.dispose();
        }
      }))!;
    }

    testWidgets('pinta o bloco centrado e a semântica é um nó com título e '
        'mensagem, no idioma do app', (tester) async {
      final handle = tester.ensureSemantics();
      final r = await open(tester, locale: const Locale('pt', 'BR'));
      expect(r.shown, [block]);
      expect(label(tester), 'Capítulo 2. $pt');
      final node = tester.getSemantics(find.byType(GalleyPage));
      expect(node.childrenCount, 0);
      // O título no idioma do livro; a mensagem, no do app.
      final locales = node.attributedLabel.attributes
          .whereType<LocaleStringAttribute>();
      expect(locales.single.range, const TextRange(start: 0, end: 12));

      final px = await shot(r);
      const w = _w ~/ 1;
      const h = _h ~/ 1;
      var (left, top, right, bottom) = (w, h, 0, 0);
      for (var i = 0; i < px.length; i++) {
        if (px[i] == 0xFFFFFF) continue;
        final (x, y) = (i % w, i ~/ w);
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
      expect(right, greaterThan(left));
      expect((left + right) / 2, closeTo(w / 2, 12));
      expect((top + bottom) / 2, closeTo(h / 2, 12));
      await r.close();
      handle.dispose();
    });

    testWidgets('app sem Localizations: inglês, sem lançar', (tester) async {
      final handle = tester.ensureSemantics();
      final r = await open(tester);
      expect(label(tester), 'Capítulo 2. $en');
      expect(tester.takeException(), isNull);
      await r.close();
      handle.dispose();
    });

    testWidgets('sem título no sumário: só a mensagem', (tester) async {
      final handle = tester.ensureSemantics();
      final r = await open(tester, toc: false, locale: const Locale('pt'));
      expect(label(tester), pt);
      await r.close();
      handle.dispose();
    });

    testWidgets('título pela entrada do sumário que aponta para o documento '
        'de fallback do item', (tester) async {
      final handle = tester.ensureSemantics();
      const xhtml = 'media-type="application/xhtml+xml"';
      final book = (await tester.runAsync(
        () => EpubBook.fromBytes(
          buildEpub({
            readerStylePath: kRigCss,
            for (final i in [0, 1, 2])
              readerChapterPath(i): readerChapter(
                '<p>${wordsForLines(20)}</p>',
              ),
            'OEBPS/ch1.foo': 'formato próprio',
            'OEBPS/nav.xhtml': readerChapter(
              '<nav epub:type="toc"><ol>'
              '<li><a href="ch1.xhtml">Pelo fallback</a></li></ol></nav>',
            ),
            'OEBPS/content.opf': opf3(
              manifest:
                  '<item id="css" href="style.css" media-type="text/css"/>'
                  '<item id="nav" href="nav.xhtml" properties="nav" $xhtml/>'
                  '<item id="c0" href="ch0.xhtml" $xhtml/>'
                  '<item id="foo" href="ch1.foo" '
                  'media-type="application/x-foo" fallback="c1"/>'
                  '<item id="c1" href="ch1.xhtml" $xhtml/>'
                  '<item id="c2" href="ch2.xhtml" $xhtml/>',
              spine:
                  '<itemref idref="c0"/><itemref idref="foo"/>'
                  '<itemref idref="c2"/>',
            ),
          }),
        ),
      ))!;
      final r = await _Rig.open(
        tester,
        book: book,
        faults: FaultPlan()..crashOn(1, times: 2),
        locale: const Locale('pt'),
        at: const DocumentPosition(1, 0, 0),
      );
      expect(r.shown, [block]);
      expect(label(tester), 'Pelo fallback. $pt');
      await r.close();
      handle.dispose();
    });

    testWidgets('trocar o idioma do app refaz o texto pintado e o rótulo', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final r = await open(tester, locale: const Locale('en'));
      final before = await shot(r);
      r.locale = const Locale('pt');
      await r.mount();
      await tester.pump();
      expect(label(tester), 'Capítulo 2. $pt');
      final after = await shot(r);
      expect(after, isNot(before));
      // Controle: remontar com o mesmo idioma não muda nada.
      await r.mount();
      await tester.pump();
      expect(await shot(r), after);
      await r.close();
      handle.dispose();
    });

    testWidgets('virar a página passa pelo bloco (1 → bloco → 3 → bloco)', (
      tester,
    ) async {
      final r = await open(tester, atBlock: false);
      expect(r.shown, [const PageKey(0, 0, 0)]);
      await r.dragSlow(-0.6 * _w);
      expect(r.shown, [block]);
      // Gravado como vizinha, fora da tela, ou já na tela: tem tinta.
      expect((await shot(r)).toSet().length, greaterThan(1));
      await r.drain();
      await r.dragSlow(-0.6 * _w);
      expect(r.shown, [const PageKey(2, 0, 0)]);
      await r.drain();
      await r.dragSlow(0.6 * _w);
      expect(r.shown, [block]);
      await r.close();
    });

    testWidgets('tema escuro: o bloco sai nas cores do tema', (tester) async {
      final r = await open(tester);
      expect(await shot(r), contains(0x000000));
      r.c.preferences = const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF101010,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      );
      await r.drain();
      final px = await shot(r);
      expect(px.first, 0x101010);
      expect(px, contains(0xEEEEEE));
      expect(px, isNot(contains(0x000000)));
      expect(px, isNot(contains(0xFFFFFF)));
      await r.close();
    });

    testWidgets('virada por acessibilidade anuncia o bloco', (tester) async {
      final handle = tester.ensureSemantics();
      final said = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
            message,
          ) async {
            if (message is Map && message['type'] == 'announce') {
              said.add((message['data'] as Map)['message'] as String);
            }
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      final r = await open(tester, atBlock: false, locale: const Locale('pt'));
      final view = tester.getSemantics(find.byType(GalleyPagedView));
      view.owner!.performAction(view.id, SemanticsAction.scrollLeft);
      await r.until(() => r.h.currentPage == block);
      await tester.pumpAndSettle();
      expect(said, ['Capítulo 2. $pt']);
      await r.close();
      handle.dispose();
    });
  });
}
