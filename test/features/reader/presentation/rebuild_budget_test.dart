// Orçamento de reconstruções do leitor (otimização E1): a virada animada
// não reconstrói a `GalleyPagedView` a cada tick (só a transição, num
// `AnimatedBuilder`), e a rolagem não reconstrói o `GalleyReader` a cada
// topo informado. Contados com `debugOnRebuildDirtyWidget`. Os vizinhos:
// a semântica segue a página nova, o fundo da rolagem segue o tema, a troca
// de modo e de tamanho ainda reconstroem.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_paged_view.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

const double _w = 448;
const double _h = 624;

/// Transição do app que registra cada progresso pedido.
final class _Recording extends PageTransition {
  final List<double> calls = [];

  @override
  Widget build(
    BuildContext context, {
    required Widget outgoing,
    required Widget incoming,
    required PageTurnDirection direction,
    required double progress,
  }) {
    calls.add(progress);
    return PageTransitions.slide.build(
      context,
      outgoing: outgoing,
      incoming: incoming,
      direction: direction,
      progress: progress,
    );
  }
}

/// Reconstruções por tipo de widget, enquanto ligado.
final class _Rebuilds {
  _Rebuilds() {
    debugOnRebuildDirtyWidget = (e, _) {
      final n = e.widget.runtimeType;
      counts[n] = (counts[n] ?? 0) + 1;
      total++;
    };
    addTearDown(stop);
  }

  final Map<Type, int> counts = {};
  int total = 0;

  int of(Type t) => counts[t] ?? 0;

  void stop() => debugOnRebuildDirtyWidget = null;

  @override
  String toString() {
    final sorted = counts.entries.toList()..sort((a, b) => b.value - a.value);
    return 'total=$total; '
        '${sorted.take(10).map((e) => '${e.key}=${e.value}').join(', ')}';
  }
}

/// O leitor montado sobre a harness.
final class _Rig {
  _Rig(this.tester, this.h);

  final WidgetTester tester;
  final ControllerHarness h;
  final _Recording transition = _Recording();
  Size area = const Size(_w, _h);

  static Future<_Rig> open(
    WidgetTester tester, {
    GalleyLayout layout = const GalleyLayout(),
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(chapters: 3, linesPerChapter: 100, css: kRigCss),
    ))!;
    final h = ControllerHarness(layout: layout)..settler = tester.pump;
    final rig = _Rig(tester, h);
    await rig.mount();
    unawaited(h.controller.open(book));
    await rig.until(() {
      final s = h.state.status;
      return s is ReaderReady || s is ReaderFailed;
    });
    expect(h.state.status, isA<ReaderReady>());
    await h.drain();
    await tester.pumpAndSettle();
    return rig;
  }

  Future<void> mount() => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(
          size: area,
          child: GalleyReader(controller: h.controller, transition: transition),
        ),
      ),
    ),
  );

  /// Fatias até [test] valer (com teto).
  Future<void> until(bool Function() test) async {
    for (var i = 0; i < 20000 && !test(); i++) {
      await tester.pump();
      await h.driver.pump();
    }
    expect(test(), isTrue);
    await tester.pump();
  }

  /// Quadros de 16 ms até não haver quadro pedido (com teto); devolve
  /// quantos.
  Future<int> framesUntilIdle({int max = 200}) async {
    var frames = 0;
    while (frames < max && tester.binding.hasScheduledFrame) {
      await tester.pump(const Duration(milliseconds: 16));
      frames++;
    }
    expect(tester.binding.hasScheduledFrame, isFalse);
    return frames;
  }

  /// O `Semantics` da raiz da vista paginada (o das ações de virar).
  RenderSemanticsAnnotations get rootSemantics => tester
      .renderObjectList<RenderSemanticsAnnotations>(
        find.descendant(
          of: find.byType(GalleyPagedView),
          matching: find.byType(Semantics),
        ),
      )
      .first;

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  testWidgets('virada animada: a GalleyPagedView reconstrói ≤ 3 vezes e as '
      'propriedades do Semantics da raiz trocam ≤ 3 vezes; a transição '
      'recebe cada quadro', (tester) async {
    final semantics = tester.ensureSemantics();
    final r = await _Rig.open(tester);
    expect(r.h.currentPage, const PageKey(0, 0, 0));
    final view = tester.getSemantics(find.byType(GalleyPagedView));
    expect(
      view,
      isSemantics(hasScrollLeftAction: true, hasScrollRightAction: false),
    );

    r.transition.calls.clear();
    final rebuilds = _Rebuilds();
    final properties = <SemanticsProperties>{r.rootSemantics.properties};
    unawaited(r.h.controller.next());
    var frames = 0;
    // Até a virada terminar (sem quadro pedido), com teto.
    while (frames < 200 && (frames == 0 || tester.binding.hasScheduledFrame)) {
      await tester.pump(const Duration(milliseconds: 16));
      await r.h.driver.pump();
      properties.add(r.rootSemantics.properties);
      frames++;
    }
    rebuilds.stop();

    // Controle positivo: houve virada animada, quadro a quadro, até o fim.
    expect(r.h.currentPage, const PageKey(0, 1, 0));
    expect(r.transition.calls.length, greaterThanOrEqualTo(10));
    expect(r.transition.calls.last, greaterThan(0.95));
    for (var i = 1; i < r.transition.calls.length; i++) {
      expect(
        r.transition.calls[i],
        greaterThanOrEqualTo(r.transition.calls[i - 1]),
      );
    }
    // O orçamento: a vista só reconstrói nas trocas (início e fim).
    expect(
      rebuilds.of(GalleyPagedView),
      lessThanOrEqualTo(3),
      reason: '$rebuilds',
    );
    // Cada `SemanticsProperties` novo (o do começo fora) é um
    // `markNeedsSemanticsUpdate` (não tem `==`): antes, um por tick.
    expect(properties.length - 1, lessThanOrEqualTo(3), reason: '$rebuilds');

    // Vizinho: a semântica acompanha a página nova (ações e rótulo).
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byType(GalleyPagedView)),
      isSemantics(hasScrollLeftAction: true, hasScrollRightAction: true),
    );
    final page = tester.widget<GalleyPage>(find.byType(GalleyPage));
    expect(page.snapshot!.key, const PageKey(0, 1, 0));
    expect(tester.getSemantics(find.byType(GalleyPage)).label, isNotEmpty);
    await r.close();
    semantics.dispose();
  });

  testWidgets('rolagem: 40 quadros de arraste e 40 de inércia reconstroem '
      'o GalleyReader e o Scrollable ≤ 2 vezes (≤ 45 elementos no total)', (
    tester,
  ) async {
    final r = await _Rig.open(
      tester,
      layout: const GalleyLayout(mode: ReadingMode.scroll),
    );
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(GalleyScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final start = scrollable.position.pixels;
    final top = r.h.state.position;
    var notified = 0;
    void count() => notified++;
    r.h.controller.addListener(count);
    addTearDown(() => r.h.controller.removeListener(count));

    final rebuilds = _Rebuilds();
    final g = await tester.startGesture(const Offset(_w / 2, 500));
    for (var i = 0; i < 40; i++) {
      await g.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    rebuilds.stop();

    // Controle positivo: rolou e o controller avisou o topo novo várias
    // vezes (cada aviso reconstruía o leitor inteiro).
    expect(scrollable.position.pixels - start, greaterThan(600));
    expect(r.h.state.position, isNot(top));
    expect(notified, greaterThanOrEqualTo(5));
    expect(
      rebuilds.of(GalleyReader),
      lessThanOrEqualTo(2),
      reason: '$rebuilds',
    );
    expect(rebuilds.of(Scrollable), lessThanOrEqualTo(2), reason: '$rebuilds');
    expect(rebuilds.total, lessThanOrEqualTo(45), reason: '$rebuilds');
    await tester.pumpAndSettle();
    await r.close();
  });

  testWidgets('rolagem: troca de tema → o fundo sob as faixas acompanha '
      '(o leitor reconstrói pelo fundo)', (tester) async {
    final r = await _Rig.open(
      tester,
      layout: const GalleyLayout(mode: ReadingMode.scroll),
    );
    Color background() => tester
        .widget<ColoredBox>(
          find
              .ancestor(
                of: find.byType(GalleyScrollView),
                matching: find.byType(ColoredBox),
              )
              .first,
        )
        .color;
    expect(background(), const Color(0xFFFFFFFF));
    r.h.controller.preferences = const ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF88AAFF),
      ),
    );
    await r.until(() => background() == const Color(0xFF101010));
    await r.close();
  });

  testWidgets('troca de modo (paginado → rolagem → paginado) e de tamanho: '
      'o leitor reconstrói', (tester) async {
    final r = await _Rig.open(tester);
    expect(find.byType(GalleyPagedView), findsOneWidget);
    r.h.controller.layout = const GalleyLayout(mode: ReadingMode.scroll);
    await r.until(() => find.byType(GalleyScrollView).evaluate().isNotEmpty);
    expect(find.byType(GalleyPagedView), findsNothing);
    r.h.controller.layout = const GalleyLayout();
    await r.until(() => find.byType(GalleyPagedView).evaluate().isNotEmpty);
    expect(find.byType(GalleyScrollView), findsNothing);

    r.area = const Size(_w - 100, _h - 100);
    await r.mount();
    await r.until(
      () =>
          tester.widget<GalleyPagedView>(find.byType(GalleyPagedView)).size ==
          const Size(_w - 100, _h - 100),
    );
    await r.close();
  });
}
