// Fluidez da rolagem contínua (medição, perf/fluidez-medicao): num
// arremesso rápido, a faixa que entra na tela aparece só com o fundo e o
// texto surge alguns quadros depois. O leitor de produção (worker em isolate
// e `SchedulerFrameDriver`) pela API pública, no molde do teste do #42: os
// quadros no relógio falso, o worker no tempo real.
//
// Meta: **0 quadros com faixa visível sem snapshot** (o `paint` só desenha o
// fundo) e nenhuma área visível sem faixa (capítulo ainda estimado). O que
// cada quadro mostrou vem do próprio sliver (`debugStripPaint` e
// `debugUncoveredPaint`): tinta, esqueleto ou só o fundo. Os
// casos "longo" (capítulo já posto) valem desde o PR 2: a vista mede a
// velocidade e a sessão monta a janela à frente. Os "fronteira" (capítulo
// ainda não posto) valem desde o PR 6 (demanda de capítulo). Desde o PR 7
// (spec D6), acima de L (3 telas/s) o arremesso tem plano: D (destino) e T
// montadas primeiro, e as faixas de S (voando) passam em esqueleto de
// propósito. Ali a meta vira: nenhum quadro só com o fundo, nenhum quadro
// sem tinta à velocidade de leitura e tinta faltando só em S. O relatório de
// cada caso sai no stdout, na linha `fluidez:`. A tag `timing` tira o
// arquivo da execução padrão (roda em job próprio no CI).
@Tags(['timing'])
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show debugGalleyController, readerEngineOf;
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart'
    show ParagraphSpec;
import 'package:galley/src/features/reader/domain/scroll_window.dart'
    show readingSpeedFor;
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart'
    show FlingTargets, ReaderSession;
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/reader_fixture.dart';

const double _w = 400;
const double _h = 700;

String _body(String name, int paragraphs) => [
  for (var i = 0; i < paragraphs; i++)
    '<p id="p$i">$name, parágrafo $i. ${'palavra ' * 30}</p>',
].join();

/// O que um arremesso mostrou, quadro a quadro.
final class _Report {
  int frames = 0;

  /// Quadros com alguma faixa visível sem snapshot.
  int blankStripFrames = 0;

  /// Quadros em que o sliver pintou só o fundo numa faixa visível ou na
  /// área sem faixa.
  int backgroundFrames = 0;

  /// Quadros com alguma faixa visível ou área sem faixa pintada sem tinta
  /// (esqueleto ou fundo).
  int inklessFrames = 0;

  /// Dos [inklessFrames], os de velocidade de leitura (abaixo de
  /// `readingSpeedFor` da tela): ali, a falta de tinta se vê.
  int inklessReadingFrames = 0;

  /// Quadros com algum esqueleto (exato ou genérico) na tela.
  int skeletonFrames = 0;

  /// Quadros com parte da área pintada sem faixa nenhuma (capítulo
  /// estimado).
  int uncoveredFrames = 0;

  /// A maior área sem tinta num quadro, em px.
  double maxBlankPx = 0;

  /// Faixas novas (entraram na tela durante o arremesso).
  int newStrips = 0;

  /// Por faixa nova: quadros entre entrar na tela e sair com tinta (0 = já
  /// entrou pintada).
  final List<int> latencies = [];

  /// Faixas que saíram sem nunca terem sido pintadas, fora das que voaram
  /// (S de algum plano: em esqueleto de propósito, spec D6).
  int neverPainted = 0;

  /// Das faixas novas, as de S que nunca foram pintadas (esperado).
  int neverPaintedFlying = 0;

  /// Quadros (índice) com alguma faixa visível sem tinta fora de S do
  /// plano do quadro (`session.flingTargets?.flying`).
  final List<int> inklessOutsideFlyingAt = [];

  /// As faixas desses quadros.
  final Set<PageKey> inklessOutsideFlying = {};

  /// Quadros com alguma faixa de D visível sem tinta. D é o do último
  /// plano com D (abaixo de L o plano segue, com D e T vazios).
  final List<int> inklessDestinationAt = [];

  /// O D do último plano com D.
  List<PageKey> destination = const [];

  /// O plano do 1º quadro que teve plano, e o índice desse quadro.
  FlingTargets? firstPlan;
  int? firstPlanAt;

  /// Os planos não nulos, na ordem, sem repetir o mesmo seguido.
  final List<FlingTargets> plans = [];

  /// Todas as faixas de S de algum plano.
  final Set<PageKey> flying = {};

  double travel = 0;

  /// O maior número de faixas montadas na loja num quadro.
  int maxMounted = 0;

  /// Faixas cujo builder começou durante o arremesso.
  int built = 0;

  /// Das [built], as que nunca chegaram à tela.
  int wasted = 0;

  int get worstLatency => latencies.fold(0, math.max);

  int get paintedLate => latencies.where((l) => l > 0).length;

  @override
  String toString() =>
      'quadros=$frames percurso=${travel.round()}px '
      'quadros-faixa-vazia=$blankStripFrames '
      'quadros-fundo=$backgroundFrames '
      'quadros-sem-tinta=$inklessFrames '
      'quadros-sem-tinta-leitura=$inklessReadingFrames '
      'quadros-esqueleto=$skeletonFrames '
      'quadros-sem-faixa=$uncoveredFrames '
      'maior-vazio=${maxBlankPx.round()}px '
      'faixas-novas=$newStrips pintadas-atrasadas=$paintedLate '
      'nunca-pintadas=$neverPainted '
      'voando-nunca-pintadas=$neverPaintedFlying '
      'quadros-sem-tinta-fora-de-S=${inklessOutsideFlyingAt.length} '
      'quadros-D-sem-tinta=${inklessDestinationAt.length} '
      'plano-no-quadro=$firstPlanAt |D|=${firstPlan?.destination.length} '
      '|T|=${firstPlan?.tail.length} |S|=${flying.length} '
      'planos=${plans.length} '
      'pior-atraso=${worstLatency}q '
      'montadas-max=$maxMounted montadas=$built desperdicadas=$wasted '
      'atrasos=${latencies.join(',')} '
      'sem-tinta-fora-de-S-em=${inklessOutsideFlyingAt.join(',')} '
      'D-sem-tinta-em=${inklessDestinationAt.join(',')}';
}

final class _Rig {
  final WidgetTester tester;
  final GalleyController controller;

  _Rig._(this.tester, this.controller, this.frame, this.placeholders);

  /// O intervalo entre quadros (16 ms a 60 Hz, 8 ms a 120 Hz).
  final Duration frame;

  final bool placeholders;

  /// O leitor, com ou sem a animação do app ao lado ([spin]).
  Widget tree({required bool spin}) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      children: [
        GalleyReader(
          controller: controller,
          showTextPlaceholders: placeholders,
        ),
        // Sem ocioso (o livro só é posto até onde a vista pede): a
        // fronteira de capítulo logo depois de abrir.
        if (spin) const _Spinner(),
      ],
    ),
  );

  /// Para a animação do app (o mesmo leitor, sem reabrir).
  Future<void> stopAnimation() => tester.pumpWidget(tree(spin: false));

  /// Abre o livro de [paragraphs] parágrafos por capítulo. Sem [idle], uma
  /// animação do app ao lado (o ocioso não anda). [refreshRate]: a taxa da
  /// tela (e o passo dos quadros); [controller]: um controller próprio (ex.:
  /// com uma fábrica de pintura mais cara); [placeholders]: o
  /// `showTextPlaceholders` do leitor.
  static Future<_Rig> open(
    WidgetTester tester, {
    required List<int> paragraphs,
    required bool idle,
    double refreshRate = 60,
    GalleyController? controller,
    bool placeholders = true,
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (refreshRate != 60) {
      tester.view.display.refreshRate = refreshRate;
      addTearDown(tester.view.display.resetRefreshRate);
    }
    final frame = Duration(microseconds: (1e6 / refreshRate).floor());
    final names = ['Um', 'Dois', 'Três', 'Quatro', 'Cinco', 'Seis'];
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: paragraphs.length,
        body: (i) => _body(names[i % names.length], paragraphs[i]),
      ),
    ))!;
    addTearDown(() => tester.runAsync(book.close));
    final c = (controller ?? GalleyController())
      ..layout = const GalleyLayout(mode: ReadingMode.scroll);
    final rig = _Rig._(tester, c, frame, placeholders);
    await tester.pumpWidget(rig.tree(spin: !idle));
    unawaited(c.open(book));
    for (var i = 0; i < 800 && c.value.status is! ReaderReady; i++) {
      await rig.frames(1);
    }
    expect(c.value.status, isA<ReaderReady>());
    return rig;
  }

  /// O worker anda no tempo real; os quadros, no falso.
  Future<void> frames(int n) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(frame);
    }
  }

  /// Sem quadro pedido, para o ocioso andar (só com [idle] no [open]).
  Future<void> settle(bool Function() done, {int max = 3000}) async {
    for (var i = 0; i < max && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  RenderGalleyScrollSliver get sliver =>
      tester.allRenderObjects.whereType<RenderGalleyScrollSliver>().single;

  ScrollPosition get position =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position;

  Future<void> goTo(DocumentPosition target) async {
    var done = false;
    unawaited(controller.goTo(target).whenComplete(() => done = true));
    for (var i = 0; i < 1000 && !done; i++) {
      await frames(1);
    }
    expect(done, isTrue);
    await frames(20);
  }

  /// O gesto do arremesso para baixo (o conteúdo sobe) a [speed] px/s:
  /// arraste de 120 px em 4 passos e soltura, sem quadro.
  Future<void> drag(double speed) async {
    const dy = 120.0;
    const steps = 4;
    final dt = (dy / steps / speed * 1e6).round();
    final g = await tester.createGesture();
    await g.down(const Offset(_w / 2, _h * 0.7), timeStamp: Duration.zero);
    for (var i = 1; i <= steps; i++) {
      await g.moveBy(
        const Offset(0, -dy / steps),
        timeStamp: Duration(microseconds: dt * i),
      );
    }
    await g.up(timeStamp: Duration(microseconds: dt * steps));
  }

  /// Toque (down e up) no centro, sem quadro.
  Future<void> tap() async {
    final g = await tester.createGesture();
    await g.down(const Offset(_w / 2, _h / 2));
    await g.up();
  }

  ReaderSession get session => readerEngineOf(controller).session!;

  /// Arremesso a [speed] px/s ([drag]); depois, quadros até a inércia
  /// parar e mais [after]. [onFrame]: no observar de cada quadro;
  /// [act]: depois de observar o quadro (ex.: um toque ou outro gesto).
  Future<_Report> fling(
    double speed, {
    void Function(int frame)? onFrame,
    Future<void> Function(int frame)? act,
    int after = 0,
  }) async {
    final engine = readerEngineOf(controller);
    final report = _Report();
    final seen = <PageKey, int>{};
    final painted = <PageKey>{};
    final latencyOf = <PageKey, int>{};
    final start = position.pixels;
    var last = start;
    final frameSeconds = frame.inMicroseconds / 1e6;
    final reading = readingSpeedFor(_h);
    engine.pages!.debugBuiltKeys.clear();

    // O que o sliver pintou no último quadro (o `paint` dele), não o que a
    // loja tem: tinta, esqueleto ou só o fundo, por faixa e na área sem
    // faixa.
    void observe() {
      report.maxMounted = math.max(
        report.maxMounted,
        engine.pages!.debugMounted,
      );
      // O plano do quadro (D guardado no 1º que tiver plano).
      final plan = session.flingTargets;
      if (plan != null) {
        if (report.firstPlan == null) {
          report
            ..firstPlan = plan
            ..firstPlanAt = report.frames;
        }
        if (report.plans.isEmpty || !_samePlan(report.plans.last, plan)) {
          report.plans.add(plan);
        }
        report.flying.addAll(plan.flying);
        if (plan.destination.isNotEmpty) {
          report.destination = plan.destination;
        }
      }
      // A velocidade do quadro (no 1º, ainda a do arraste).
      final pixels = position.pixels;
      final velocity = report.frames == 0
          ? speed
          : (pixels - last).abs() / frameSeconds;
      last = pixels;
      onFrame?.call(report.frames);
      final s = sliver;
      final strips = s.strips;
      if (strips == null) return;
      final paint = s.debugStripPaint;
      final uncoveredPaint = s.debugUncoveredPaint;
      final top = s.layoutScrollOffset;
      final bottom = top + s.viewportExtent;
      var covered = 0.0;
      var blank = 0.0;
      var anyBlank = false;
      var outsideFlying = false;
      var destinationInkless = false;
      final shown = <StripPaint>{?uncoveredPaint};
      for (final k in s.visibleStrips) {
        final a = math.max(top, strips.topOf(k));
        final b = math.min(bottom, strips.topOf(k) + strips.heightOf(k));
        final part = math.max(0.0, b - a);
        covered += part;
        if (engine.pages!.snapshotOf(k) == null) anyBlank = true;
        final kind = paint[k] ?? StripPaint.background;
        shown.add(kind);
        if (!seen.containsKey(k)) {
          seen[k] = report.frames;
          if (report.frames > 0) report.newStrips++;
        }
        if (kind == StripPaint.ink) {
          if (painted.add(k) && seen[k]! > 0) {
            latencyOf[k] = report.frames - seen[k]!;
          }
        } else {
          blank += part;
          if (!(plan?.flying.contains(k) ?? false)) {
            outsideFlying = true;
            report.inklessOutsideFlying.add(k);
          }
          if (report.destination.contains(k)) destinationInkless = true;
        }
      }
      final uncovered = uncoveredPaint == null
          ? 0.0
          : math.max(0.0, s.viewportExtent - covered);
      if (anyBlank) report.blankStripFrames++;
      if (outsideFlying) report.inklessOutsideFlyingAt.add(report.frames);
      if (destinationInkless) report.inklessDestinationAt.add(report.frames);
      if (uncoveredPaint != null) report.uncoveredFrames++;
      if (shown.contains(StripPaint.background)) report.backgroundFrames++;
      if (shown.contains(StripPaint.exactSkeleton) ||
          shown.contains(StripPaint.genericSkeleton)) {
        report.skeletonFrames++;
      }
      if (shown.any((p) => p != StripPaint.ink)) {
        report.inklessFrames++;
        if (velocity < reading) report.inklessReadingFrames++;
      }
      report.maxBlankPx = math.max(report.maxBlankPx, blank + uncovered);
    }

    await drag(speed);
    observe();
    var still = 0;
    for (var i = 0; i < 600; i++) {
      await frames(1);
      report.frames++;
      observe();
      if (!position.isScrollingNotifier.value && still++ >= after) break;
      await act?.call(report.frames);
    }
    // Faixas novas que nunca chegaram a ser pintadas na tela; as de S,
    // à parte.
    final unpainted = [
      for (final k in seen.keys)
        if (seen[k]! > 0 && !painted.contains(k)) k,
    ];
    report
      ..neverPainted = unpainted.where((k) => !report.flying.contains(k)).length
      ..neverPaintedFlying = unpainted.where(report.flying.contains).length
      ..travel = position.pixels - start
      ..built = engine.pages!.debugBuiltKeys.length
      ..wasted = [
        for (final k in engine.pages!.debugBuiltKeys)
          if (!seen.containsKey(k)) k,
      ].length;
    report.latencies.addAll([
      for (final MapEntry(:key, :value) in latencyOf.entries)
        if (!report.flying.contains(key)) value,
    ]);
    return report;
  }

  static bool _samePlan(FlingTargets a, FlingTargets b) =>
      listEquals(a.destination, b.destination) &&
      listEquals(a.tail, b.tail) &&
      setEquals(a.flying, b.flying);

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  /// Capítulo longo já posto, do começo dele.
  Future<_Rig> openLong(
    WidgetTester tester, {
    double refreshRate = 60,
    GalleyController? controller,
  }) async {
    final r = await _Rig.open(
      tester,
      paragraphs: const [20, 400, 20],
      idle: true,
      refreshRate: refreshRate,
      controller: controller,
    );
    final paginator = readerEngineOf(r.controller).paginator!;
    // O livro inteiro posto (o ocioso anda sem quadro pedido).
    await r.settle(() => paginator.complete);
    expect(paginator.complete, isTrue);
    await r.goTo(const DocumentPosition(1, 0, 0));
    return r;
  }

  /// PR 7 (spec D6): acima de L o arremesso tem plano; as faixas de S
  /// passam em esqueleto de propósito. Nenhum quadro só com o fundo, nenhum
  /// quadro sem tinta à velocidade de leitura, tinta faltando só em S do
  /// plano do quadro e D com tinta desde que entra na tela.
  void expectPlanned(_Report report) {
    expect(report.firstPlan, isNotNull, reason: 'controle: plano; $report');
    expect(report.flying, isNotEmpty, reason: 'controle: S; $report');
    expect(report.destination, isNotEmpty, reason: 'controle: D; $report');
    expect(report.backgroundFrames, 0, reason: '$report');
    expect(report.inklessReadingFrames, 0, reason: '$report');
    expect(report.inklessOutsideFlyingAt, isEmpty, reason: '$report');
    expect(report.inklessDestinationAt, isEmpty, reason: '$report');
    expect(report.neverPainted, 0, reason: '$report');
  }

  /// Capítulo longo já posto, do começo dele: arremesso a [speed] px/s.
  Future<_Report> long(
    WidgetTester tester,
    double speed, {
    String label = '',
    double refreshRate = 60,
    GalleyController? controller,
    int? maxSliceMicros,
  }) async {
    final r = await openLong(
      tester,
      refreshRate: refreshRate,
      controller: controller,
    );
    final scheduler = readerEngineOf(r.controller).scheduler!
      ..debugResetSliceStats();
    final report = await r.fling(speed);
    // ignore: avoid_print
    print(
      'fluidez: longo ${speed.round()} px/s$label: $report '
      'maior-fatia=${scheduler.maxSliceMicros}µs',
    );
    expect(report.travel, greaterThan(_h), reason: 'controle: $report');
    expect(report.uncoveredFrames, 0, reason: '$report');
    expect(report.maxMounted, lessThanOrEqualTo(8), reason: '$report');
    if (speed < 5000) {
      // Abaixo do plano: nenhuma faixa vazia (desde o PR 2).
      expect(report.backgroundFrames, 0, reason: '$report');
      expect(report.blankStripFrames, 0, reason: '$report');
    } else {
      expectPlanned(report);
    }
    if (speed >= 8000) {
      // Monta D e T (do 1º quadro com plano) e quase nada além (com o PR 2
      // eram ~14).
      final plan = report.firstPlan!;
      expect(
        report.built,
        lessThanOrEqualTo(plan.destination.length + plan.tail.length + 2),
        reason: '$report',
      );
      // Parou em D, que chegou com tinta.
      final s = r.sliver;
      expect(plan.destination.every(s.visibleStrips.contains), isTrue);
      expect([
        for (final k in plan.destination) s.debugStripPaint[k],
      ], everyElement(StripPaint.ink));
    }
    if (maxSliceMicros != null) {
      expect(
        scheduler.maxSliceMicros,
        lessThanOrEqualTo(maxSliceMicros),
        reason: 'a maior fatia do arremesso',
      );
    }
    await r.close();
    return report;
  }

  group('arremesso na rolagem contínua: nenhuma faixa vazia', () {
    for (final speed in const [2000.0, 5000.0, 8000.0]) {
      testWidgets(
        'capítulo longo, já posto, a ${speed.round()} px/s',
        (tester) => long(tester, speed),
      );
    }

    testWidgets(
      'capítulo longo a 8.000 px/s, 120 Hz',
      (tester) => long(tester, 8000, label: ' a 120 Hz', refreshRate: 120),
    );

    testWidgets(
      'capítulo longo a 8.000 px/s, montagem 5× mais cara',
      (tester) => long(
        tester,
        8000,
        label: ' com montagem 5×',
        controller: debugGalleyController(paintFactory: _SlowPaintFactory(5)),
        // A montagem cara não estoura o quadro: a fatia é cortada no
        // orçamento (medido: ~3,7 ms; 8 ms é o teto da spec).
        maxSliceMicros: 8000,
      ),
    );
  });

  group('arremesso na rolagem contínua: fronteira de capítulo', () {
    for (final speed in const [2000.0, 5000.0, 8000.0]) {
      testWidgets('cruzando a fronteira de capítulo logo depois de abrir, a '
          '${speed.round()} px/s', (tester) async {
        final r = await _Rig.open(
          tester,
          paragraphs: const [40, 200, 200, 200],
          idle: false,
        );
        // Perto do fim do capítulo 0: o arremesso entra no 1 e no 2, que
        // o ocioso (parado pela animação do app) ainda não pôs.
        await r.goTo(const DocumentPosition(0, 70, 0));
        final report = await r.fling(speed);
        // ignore: avoid_print
        print('fluidez: fronteira ${speed.round()} px/s: $report');
        expect(report.travel, greaterThan(_h), reason: 'controle: $report');
        expect(report.uncoveredFrames, lessThanOrEqualTo(2), reason: '$report');
        expect(report.backgroundFrames, 0, reason: '$report');
        await r.close();
      });
    }

    for (final speed in const [5000.0, 8000.0]) {
      testWidgets('arremesso em direção à borda: a 1ª faixa do seguinte '
          'existe antes de a borda entrar na tela, a ${speed.round()} px/s', (
        tester,
      ) async {
        final r = await _Rig.open(
          tester,
          paragraphs: const [40, 200, 200, 200],
          idle: false,
        );
        final index = readerEngineOf(r.controller).paginator!.index;
        await r.goTo(const DocumentPosition(0, 70, 0));
        const next = 1;
        // O 1º quadro em que o pé da vista alcança o começo do seguinte.
        int? borderFrame;
        var faixaNaBorda = false;
        final report = await r.fling(
          speed,
          onFrame: (frame) {
            if (borderFrame != null) return;
            final s = r.sliver;
            final model = s.strips!.model;
            var start = 0.0;
            for (var c = 0; c < next; c++) {
              start += model.extentOf(c);
            }
            if (s.layoutScrollOffset + s.viewportExtent >= start) {
              borderFrame = frame;
              faixaNaBorda = index.pageCountOf(next) > 0;
            }
          },
        );
        // ignore: avoid_print
        print(
          'fluidez: borda ${speed.round()} px/s: quadro da borda '
          '$borderFrame, faixa do seguinte: $faixaNaBorda; $report',
        );
        expect(report.travel, greaterThan(_h), reason: 'controle: $report');
        expect(borderFrame, isNotNull, reason: 'a borda entrou na tela');
        expect(faixaNaBorda, isTrue, reason: 'quadro $borderFrame: $report');
        await r.close();
      });
    }
  });

  // Task 6.2: parado perto da borda, o capítulo seguinte é posto sem
  // rolar — com animação do app (o ocioso não anda), pela demanda de fundo
  // nas fatias depois dos quadros; sem animação, sem pedir quadro para
  // adiantar trabalho (ruling C8: no máximo 1 quadro, o da mudança de
  // extensão estimada → exata, e nenhum antes dela; a 1ª faixa medida em
  // iterações, não em quadros).
  group('parado perto da borda', () {
    for (final (spin, semantics) in const [
      (true, true),
      (false, true),
      (false, false),
    ]) {
      testWidgets(
        'parado a 1 faixa da borda (animação: $spin'
        '${semantics ? '' : ', sem semântica'}): a 1ª faixa do seguinte '
        'em ≤ 60 quadros e o capítulo inteiro sem rolar',
        semanticsEnabled: semantics,
        (tester) async {
          // Aberto com a animação (o ocioso não põe o seguinte antes da
          // hora); sem animação, ela para já parado perto da borda.
          final r = await _Rig.open(
            tester,
            paragraphs: const [40, 200, 200],
            idle: false,
          );
          final paginator = readerEngineOf(r.controller).paginator!;
          await r.goTo(const DocumentPosition(0, 0, 0));
          final extent0 = paginator.scrollExtentOf(0)!;
          // O pé da vista a uma faixa (uma tela) do fim do capítulo 0.
          r.position.jumpTo(math.max(0, extent0 - 2 * _h));
          await r.frames(3);
          const next = 1;
          final pixels = r.position.pixels;
          expect(paginator.index.isComplete(next), isFalse);
          if (spin) {
            var frames = 0;
            while (frames < 600 && paginator.index.pageCountOf(next) == 0) {
              await r.frames(1);
              frames++;
            }
            // ignore: avoid_print
            print(
              'fluidez: parado a 1 faixa, com animação: 1ª faixa do '
              'seguinte em $frames quadros',
            );
            expect(frames, lessThanOrEqualTo(60));
            // Depois da 1ª faixa falta pouco (o fim do fluxo).
            for (var i = 0; i < 60 && !paginator.index.isComplete(next); i++) {
              await r.frames(1);
            }
          } else {
            await r.stopAnimation();
            // O quadro da troca da árvore e os que ele pediu.
            while (tester.binding.hasScheduledFrame) {
              await tester.pump();
            }
            // Laço de bateria: o tempo anda sem quadro; um quadro só quando
            // pedido. Sem semântica, um quadro por mudança de extensão (o
            // modelo da vista mudou), o C8. Com ela (o padrão do
            // `testWidgets`; no app, só com acessibilidade), cada quadro tem de
            // vir de uma mudança nas últimas 2 iterações: depois dela, a
            // notificação das métricas novas da rolagem e o texto do capítulo
            // chegando (semântica dos links) pedem mais 1 ou 2 quadros —
            // comportamento anterior a esta tarefa (ver PENDENCIAS). Nenhum
            // para adiantar trabalho.
            final binding = tester.binding;
            List<double> extents() {
              final m = r.sliver.strips!.model;
              return [for (var c = 0; c < m.chapterCount; c++) m.extentOf(c)];
            }

            var seen = extents();
            var frames = 0;
            var changes = 0;
            var unexplained = 0;
            var framesToExact = 0;
            var changesInFrame = 0;
            int? lastChange;
            int? firstFrame;
            int? firstChange;
            int? exactAt;
            var iterations = 0;
            for (; iterations < 3000; iterations++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 5)),
              );
              await binding.delayed(const Duration(milliseconds: 5));
              if (exactAt == null && paginator.scrollExtentOf(next) != null) {
                exactAt = iterations;
              }
              final now = extents();
              final changed = !listEquals(now, seen);
              if (changed) {
                changes++;
                firstChange ??= iterations;
                lastChange = iterations;
                seen = now;
              }
              if (binding.hasScheduledFrame) {
                frames++;
                firstFrame ??= iterations;
                // Até o seguinte ficar exato (o trabalho da demanda); depois,
                // é o ocioso pondo o resto do livro.
                final window = exactAt == null || iterations <= exactAt + 2;
                if (window) framesToExact++;
                if (window &&
                    (lastChange == null || iterations - lastChange > 2)) {
                  unexplained++;
                }
                await tester.pump();
                // Uma mudança durante o quadro (o modelo lido no layout).
                final after = extents();
                if (!listEquals(after, seen)) {
                  changes++;
                  changesInFrame++;
                  lastChange = iterations;
                  seen = after;
                }
              }
              if (exactAt != null &&
                  paginator.index.isComplete(next) &&
                  !binding.hasScheduledFrame &&
                  iterations > exactAt + 20) {
                break;
              }
            }
            // ignore: avoid_print
            print(
              'fluidez: parado a 1 faixa, sem animação'
              '${semantics ? '' : ', sem semântica'}: seguinte exato na '
              'iteração $exactAt (~${(exactAt ?? 0) * 10} ms), '
              'quadros=$frames (até o seguinte exato: $framesToExact) '
              'mudanças-de-extensão=$changes (no quadro: $changesInFrame) '
              'sem-mudança=$unexplained 1º quadro na iteração $firstFrame, '
              '1ª mudança na $firstChange',
            );
            expect(exactAt, isNotNull);
            expect(exactAt, lessThanOrEqualTo(60));
            expect(unexplained, 0, reason: 'quadro para adiantar trabalho');
            if (!semantics) {
              // Sem a semântica (produção sem acessibilidade), o C8 vale: um
              // quadro por mudança de extensão. Controle positivo: o laço vê
              // os quadros e as mudanças.
              expect(changes, greaterThan(0));
              expect(frames, greaterThan(0));
              expect(frames, lessThanOrEqualTo(changes));
            }
            if (firstFrame != null) {
              expect(firstChange, isNotNull);
              expect(firstFrame, greaterThanOrEqualTo(firstChange!));
            }
          }
          expect(paginator.index.isComplete(next), isTrue);
          expect(r.position.pixels, pixels, reason: 'sem rolar');
          await r.close();
        },
      );
    }
  });

  // O interruptor (Task 4.3), num cenário determinístico: a montagem dos
  // parágrafos de pintura fica segura durante o arremesso (as faixas novas
  // nunca ganham tinta), sem depender de a fronteira ainda deixar faixa sem
  // tinta. Desligado, a faixa sem tinta fica no fundo; ligado (controle),
  // em esqueleto.
  group('interruptor do esqueleto', () {
    for (final placeholders in const [false, true]) {
      testWidgets(
        placeholders
            ? 'interruptor ligado (controle): faixa sem tinta em esqueleto'
            : 'interruptor desligado: faixa sem tinta fica no fundo',
        (tester) async {
          final r = await _Rig.open(
            tester,
            paragraphs: const [20, 400, 20],
            idle: true,
            placeholders: placeholders,
          );
          final pages = readerEngineOf(r.controller).pages!;
          final paginator = readerEngineOf(r.controller).paginator!;
          await r.settle(() => paginator.complete);
          expect(paginator.complete, isTrue);
          await r.goTo(const DocumentPosition(1, 0, 0));
          pages.debugHoldBuilds = true;
          addTearDown(() => pages.debugHoldBuilds = false);
          final report = await r.fling(8000);
          // ignore: avoid_print
          print(
            'fluidez: montagem segura, esqueleto '
            '${placeholders ? 'ligado' : 'desligado'}: $report',
          );
          expect(report.travel, greaterThan(_h), reason: 'controle: $report');
          expect(report.inklessFrames, greaterThan(0), reason: '$report');
          if (placeholders) {
            expect(report.backgroundFrames, 0, reason: '$report');
            expect(report.skeletonFrames, greaterThan(0), reason: '$report');
          } else {
            expect(report.backgroundFrames, greaterThan(0), reason: '$report');
            expect(report.skeletonFrames, 0, reason: '$report');
          }
          pages.debugHoldBuilds = false;
          await r.close();
        },
      );
    }
  });

  // PR 7: o plano do arremesso sob interrupções.
  group('destino do arremesso (PR 7)', () {
    testWidgets('toque no meio do arremesso a 8.000 px/s: plano nulo e as '
        'visíveis com tinta em ≤ 2 quadros', (tester) async {
      final r = await openLong(tester);
      int? tapAt;
      final report = await r.fling(
        8000,
        after: 3,
        act: (frame) async {
          if (frame != 10) return;
          expect(r.session.flingTargets, isNotNull, reason: 'controle');
          expect(r.position.isScrollingNotifier.value, isTrue);
          await r.tap();
          tapAt = frame;
          // O toque solta o plano já no `pointer down`.
          expect(r.session.flingTargets, isNull);
        },
      );
      // ignore: avoid_print
      print('fluidez: toque no arremesso 8000 px/s no quadro $tapAt: $report');
      expect(tapAt, 10, reason: 'controle: o toque no meio da inércia');
      expect(report.travel, greaterThan(_h), reason: 'controle: $report');
      // Controle: até o toque, S em esqueleto.
      expect(report.skeletonFrames, greaterThan(0), reason: '$report');
      expect(report.backgroundFrames, 0, reason: '$report');
      expect(report.uncoveredFrames, 0, reason: '$report');
      // Sem plano, a visível sem tinta só no 1º quadro depois do toque.
      expect(
        report.inklessOutsideFlyingAt,
        everyElement(lessThan(tapAt! + 2)),
        reason: '$report',
      );
      expect(r.session.flingTargets, isNull);
      expect(r.sliver.debugStripPaint.values, everyElement(StripPaint.ink));
      await r.close();
    });

    testWidgets('re-arremesso: 8.000 px/s e, no quadro 10, 5.000 px/s: o '
        'plano refeito e o D novo com tinta ao chegar', (tester) async {
      final r = await openLong(tester);
      int? againAt;
      FlingTargets? first;
      FlingTargets? second;
      final report = await r.fling(
        8000,
        onFrame: (frame) {
          final t = r.session.flingTargets;
          if (againAt == null) {
            first ??= t;
          } else {
            second ??= t;
          }
        },
        act: (frame) async {
          if (frame != 10) return;
          expect(r.session.flingTargets, isNotNull, reason: 'controle');
          await r.drag(5000);
          againAt = frame;
          // O `pointer down` do 2º gesto soltou o plano do 1º.
          expect(r.session.flingTargets, isNull);
        },
      );
      // ignore: avoid_print
      print(
        'fluidez: re-arremesso 8000 → 5000 px/s no quadro $againAt: '
        '$report',
      );
      expect(againAt, 10, reason: 'controle: o 2º gesto no meio da inércia');
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(second!.destination, isNotEmpty);
      expect(second!.destination, isNot(equals(first!.destination)));
      expect(report.destination, second!.destination);
      expect(report.backgroundFrames, 0, reason: '$report');
      expect(report.inklessReadingFrames, 0, reason: '$report');
      // A faixa do S do 1º plano ainda na tela não entra no S do 2º: é
      // montada depois do D novo e fica em esqueleto até 2 quadros depois
      // do gesto (ainda acima da velocidade de leitura).
      expect(
        report.inklessOutsideFlyingAt,
        everyElement(inInclusiveRange(againAt! + 1, againAt! + 2)),
        reason: '$report',
      );
      expect(
        report.inklessOutsideFlying.difference(first!.flying),
        isEmpty,
        reason: '$report',
      );
      expect(report.inklessDestinationAt, isEmpty, reason: '$report');
      // Parou no D do 2º, com tinta.
      final s = r.sliver;
      expect(second!.destination.every(s.visibleStrips.contains), isTrue);
      expect(s.debugStripPaint.values, everyElement(StripPaint.ink));
      await r.close();
    });

    testWidgets('correção de extensão no arremesso a 8.000 px/s: o destino '
        'no capítulo estimado é refeito quando ele fica exato', (tester) async {
      final r = await _Rig.open(
        tester,
        paragraphs: const [40, 200, 200, 200],
        idle: false,
      );
      final paginator = readerEngineOf(r.controller).paginator!;
      // Longe da borda (~7,5 telas; a demanda de fundo do PR 6 só a 3), para
      // o capítulo 1 ainda estar estimado; o arremesso (~10 telas) para
      // nele.
      await r.goTo(const DocumentPosition(0, 0, 0));
      r.position.jumpTo(paginator.scrollExtentOf(0)! - 6000);
      await r.frames(5);
      expect(paginator.index.pageCountOf(1), 0, reason: 'controle');
      final report = await r.fling(8000);
      // ignore: avoid_print
      print('fluidez: correção de extensão 8000 px/s: $report');
      expect(report.travel, greaterThan(_h), reason: 'controle: $report');
      // O 1º plano mira o capítulo 1 ainda estimado: nenhuma faixa dele em
      // D (D vazio, ou só do capítulo 0).
      expect(report.firstPlan, isNotNull);
      expect(
        report.firstPlan!.destination.any((k) => k.spine == 1),
        isFalse,
        reason: '$report',
      );
      // O capítulo completou no meio: o plano foi refeito, com D nele.
      expect(paginator.index.isComplete(1), isTrue);
      expect(report.plans.length, greaterThan(1), reason: '$report');
      expect(report.destination, isNotEmpty, reason: '$report');
      expect(report.destination.every((k) => k.spine == 1), isTrue);
      expect(report.backgroundFrames, 0, reason: '$report');
      expect(report.inklessReadingFrames, 0, reason: '$report');
      expect(report.inklessDestinationAt, isEmpty, reason: '$report');
      // Parou no D refeito, com tinta.
      final s = r.sliver;
      expect(report.destination.every(s.visibleStrips.contains), isTrue);
      expect(s.debugStripPaint.values, everyElement(StripPaint.ink));
      await r.close();
    });
  });

  // Livelock (PR 1): a página pedida pela fatia urgente voltava do worker e
  // era descartada porque o relatório da rolagem já tinha trocado o foco.
  group('livelock (PR 1)', () {
    // Desde o PR 7, as faixas de S (voando) ficam em esqueleto de
    // propósito: nunca pintadas e fora dos atrasos.
    testWidgets('capítulo longo a 8.000 px/s: nenhuma faixa fora de S nunca '
        'pintada, pior atraso ≤ 4 quadros', (tester) async {
      final r = await _Rig.open(
        tester,
        paragraphs: const [20, 400, 20],
        idle: true,
      );
      final paginator = readerEngineOf(r.controller).paginator!;
      await r.settle(() => paginator.complete);
      expect(paginator.complete, isTrue);
      await r.goTo(const DocumentPosition(1, 0, 0));
      final report = await r.fling(8000);
      // ignore: avoid_print
      print('fluidez: livelock longo 8000 px/s: $report');
      expect(report.travel, greaterThan(_h), reason: 'controle: $report');
      expect(report.neverPainted, 0, reason: '$report');
      expect(report.worstLatency, lessThanOrEqualTo(4), reason: '$report');
      await r.close();
    });
  });
}

/// A fábrica de pintura de produção, [factor] vezes mais cara: monta o
/// parágrafo e espera ocupado (factor − 1) vezes o tempo medido.
final class _SlowPaintFactory implements PaintParagraphFactory {
  _SlowPaintFactory(this.factor);

  final int factor;

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    final watch = Stopwatch()..start();
    final paragraph = const FlutterPaintParagraphFactory().build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
    final spent = watch.elapsedMicroseconds;
    final until = spent * factor;
    while (watch.elapsedMicroseconds < until) {}
    return paragraph;
  }
}

/// Animação contínua do app: sempre há quadro pedido.
class _Spinner extends StatefulWidget {
  const _Spinner();

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 0,
    width: 4,
    height: 4,
    child: RotationTransition(turns: _turns, child: const SizedBox.expand()),
  );
}
