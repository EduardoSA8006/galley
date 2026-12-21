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
import 'package:galley/src/features/reader/domain/chapter_demand.dart'
    show ChapterDemand;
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

  /// Cada faixa visível sem tinta fora de S do plano do quadro.
  final List<_Inkless> inklessOutside = [];

  /// Faixas cujo builder começou num quadro em que estavam no S do plano
  /// do quadro (spec D6: S nunca montada enquanto o plano vale).
  final Set<PageKey> builtInFlying = {};

  /// As faixas na tela no quadro 0 (antes do 1º quadro do arremesso).
  Set<PageKey> visibleAtStart = const {};

  /// Por faixa montada no arremesso, o porquê: `D`, `T` (de algum plano),
  /// `visível` (esteve na tela), `atrás` (a vizinha antes da 1ª faixa na
  /// tela no quadro 0, a "1 atrás" da janela) ou `frente` (as 2 depois da
  /// última que esteve na tela: abaixo de L o plano fica com D e T vazios
  /// e a janela da D2 à frente volta, só fora de S); `?` se nenhum.
  final Map<PageKey, String> builtAs = {};

  Iterable<PageKey> builtAsWhat(String what) => [
    for (final MapEntry(:key, :value) in builtAs.entries)
      if (value == what) key,
  ];

  /// Quadros em que uma faixa visível já pintada perdeu a tinta.
  final List<int> lostInkAt = [];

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
      'D-sem-tinta-em=${inklessDestinationAt.join(',')} '
      'perdeu-tinta-em=${lostInkAt.join(',')} '
      'fora-de-S=[${inklessOutside.join('; ')}] '
      'montadas-em-S=${_keys(builtInFlying)} '
      'montadas-por=[${[for (final MapEntry(:key, :value) in builtAs.entries) '${_key(key)}:$value'].join(' ')}]';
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
    // Uma asserção que falha antes do [close] não deixa o controller vivo:
    // o agendador dele seguiria no teste seguinte, e o Timer dele apareceria
    // pendente no fim de outro teste (rodada 2 da Task 7.3).
    addTearDown(rig.close);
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

  /// Quadros ([frames]) até [done], no máximo [max]: o estado que o caso
  /// pressupõe antes do gesto, sem depender de quantos quadros o worker
  /// (em tempo real) leva. Estourado o prazo, falha dizendo o que não
  /// ficou pronto ([what] e o [diagnosis] de agora).
  Future<void> waitFor(
    bool Function() done,
    String what, {
    required String Function() diagnosis,
    int max = 1200,
  }) async {
    for (var i = 0; i < max && !done(); i++) {
      await frames(1);
    }
    expect(
      done(),
      isTrue,
      reason: 'não ficou pronto em $max quadros: $what (${diagnosis()})',
    );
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
    // Por faixa, o 1º quadro em que esteve na tela fora do S do plano do
    // quadro (em S, o esqueleto é de propósito).
    final exposed = <PageKey, int>{};
    final start = position.pixels;
    var last = start;
    final frameSeconds = frame.inMicroseconds / 1e6;
    final reading = readingSpeedFor(_h);
    engine.pages!.debugBuiltKeys.clear();
    final builtSeen = <PageKey>{};

    // Os builders novos desde a última olhada, contra o S do plano de
    // agora (no quadro e logo depois de cada ação, que pode trocar o plano
    // fora de quadro: o `pointer down` solta o plano já).
    void syncBuilt(FlingTargets? plan) {
      for (final k in engine.pages!.debugBuiltKeys) {
        if (builtSeen.add(k) && (plan?.flying.contains(k) ?? false)) {
          report.builtInFlying.add(k);
        }
      }
    }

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
      // O S dos planos até o quadro anterior.
      final flyingBefore = Set.of(report.flying);
      syncBuilt(plan);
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
        if (!(plan?.flying.contains(k) ?? false)) {
          exposed.putIfAbsent(k, () => report.frames);
        }
        if (kind == StripPaint.ink) {
          if (painted.add(k) && seen[k]! > 0) {
            latencyOf[k] = report.frames - (exposed[k] ?? report.frames);
          }
        } else {
          blank += part;
          if (painted.contains(k)) report.lostInkAt.add(report.frames);
          if (!(plan?.flying.contains(k) ?? false)) {
            outsideFlying = true;
            report.inklessOutsideFlying.add(k);
            report.inklessOutside.add(
              _Inkless(
                frame: report.frames,
                key: k,
                paint: kind,
                paintedBefore: painted.contains(k),
                flyingBefore: flyingBefore.contains(k),
                snapshot: engine.pages!.snapshotOf(k) != null,
                plan: plan,
                velocity: velocity,
              ),
            );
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

    report.visibleAtStart = sliver.visibleStrips.toSet();
    await drag(speed);
    observe();
    var still = 0;
    for (var i = 0; i < 600; i++) {
      await frames(1);
      report.frames++;
      observe();
      if (!position.isScrollingNotifier.value && still++ >= after) break;
      if (act != null) {
        await act(report.frames);
        syncBuilt(session.flingTargets);
      }
    }
    // Faixas novas que nunca chegaram a ser pintadas na tela: as que
    // estiveram na tela fora de S, e à parte as que só passaram em S.
    final unpainted = [
      for (final k in seen.keys)
        if (seen[k]! > 0 && !painted.contains(k)) k,
    ];
    report
      ..neverPainted = unpainted.where(exposed.containsKey).length
      ..neverPaintedFlying = unpainted
          .where((k) => !exposed.containsKey(k))
          .length
      ..travel = position.pixels - start
      ..built = engine.pages!.debugBuiltKeys.length
      ..wasted = [
        for (final k in engine.pages!.debugBuiltKeys)
          if (!seen.containsKey(k)) k,
      ].length;
    report.latencies.addAll(latencyOf.values);
    // O porquê de cada faixa montada.
    final plans = report.plans;
    final behind = _before(report.visibleAtStart);
    final ahead = _after(seen.keys, 2);
    for (final k in engine.pages!.debugBuiltKeys) {
      report.builtAs[k] = plans.any((p) => p.destination.contains(k))
          ? 'D'
          : plans.any((p) => p.tail.contains(k))
          ? 'T'
          : seen.containsKey(k)
          ? 'visível'
          : k == behind
          ? 'atrás'
          : ahead.contains(k)
          ? 'frente'
          : '?';
    }
    return report;
  }

  /// A faixa antes da 1ª de [visible] na ordem do livro.
  PageKey? _before(Set<PageKey> visible) {
    if (visible.isEmpty) return null;
    final first = visible.reduce(
      (a, b) => a.spine < b.spine || (a.spine == b.spine && a.local < b.local)
          ? a
          : b,
    );
    if (first.local > 0) {
      return PageKey(first.spine, first.local - 1, first.generation);
    }
    if (first.spine == 0) return null;
    final index = readerEngineOf(controller).paginator!.index;
    final count = index.pageCountOf(first.spine - 1);
    if (count == 0) return null;
    return PageKey(first.spine - 1, count - 1, first.generation);
  }

  /// As [n] faixas depois da última de [keys] na ordem do livro.
  List<PageKey> _after(Iterable<PageKey> keys, int n) {
    if (keys.isEmpty) return const [];
    var k = keys.reduce(
      (a, b) => a.spine > b.spine || (a.spine == b.spine && a.local > b.local)
          ? a
          : b,
    );
    final index = readerEngineOf(controller).paginator!.index;
    final out = <PageKey>[];
    while (out.length < n) {
      if (k.local + 1 < index.pageCountOf(k.spine)) {
        k = PageKey(k.spine, k.local + 1, k.generation);
      } else if (k.spine + 1 < index.chapterCount &&
          index.pageCountOf(k.spine + 1) > 0) {
        k = PageKey(k.spine + 1, 0, k.generation);
      } else {
        break;
      }
      out.add(k);
    }
    return out;
  }

  static bool _samePlan(FlingTargets a, FlingTargets b) =>
      listEquals(a.destination, b.destination) &&
      listEquals(a.tail, b.tail) &&
      setEquals(a.flying, b.flying);

  bool _closed = false;

  /// Desmonta o leitor e descarta o controller (uma vez só; também no
  /// `tearDown`, se o teste falhou antes).
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      // Mesmo se desmontar lançar, o controller (e o agendador dele) sai.
      controller.dispose();
    }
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

  /// I1 e I2 (revisão da 7.3), em todo caso com plano: nenhum builder
  /// começou com a faixa no S do plano de então; nenhuma faixa na tela
  /// perdeu a tinta; e toda faixa montada tem nome (D, T, visível, atrás
  /// ou frente; ver [_Report.builtAs]).
  ///
  /// Sem [named], só o que não depende do tempo do worker (arremesso rumo a
  /// um capítulo ainda não posto: o que entra na montagem depende de
  /// quando as páginas dele chegam).
  void expectMounts(_Report report, {bool named = true}) {
    expect(report.builtInFlying, isEmpty, reason: 'montada em S: $report');
    expect(report.lostInkAt, isEmpty, reason: 'perdeu a tinta: $report');
    if (named) {
      expect(report.builtAsWhat('?'), isEmpty, reason: 'montada sem nome');
    }
  }

  /// Replanejamento (re-arremesso, correção de extensão): o `classifyFling`
  /// põe em `skip` as faixas na tela no início da simulação nova (supõe que
  /// já estão montadas), e as do S do plano anterior voltam à `current`.
  /// Ficam em esqueleto até a montagem do zero terminar. A exceção à regra
  /// "tinta faltando só em S": só faixas que estavam em S antes, nunca
  /// pintadas (não é tinta perdida), em ≤ 2 quadros cada.
  void expectReplanSkeleton(_Report report) {
    for (final e in report.inklessOutside) {
      expect(e.flyingBefore, isTrue, reason: '$e; $report');
      expect(e.paintedBefore, isFalse, reason: '$e; $report');
    }
    final perKey = <PageKey, int>{};
    for (final e in report.inklessOutside) {
      perKey[e.key] = (perKey[e.key] ?? 0) + 1;
    }
    expect(
      perKey.values,
      everyElement(lessThanOrEqualTo(2)),
      reason: '$report',
    );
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
    expectMounts(report);
    // Com um plano só (sem toque nem replanejamento), nenhuma faixa de S
    // foi montada em momento nenhum.
    expect(
      report.builtAs.keys.toSet().intersection(report.flying),
      isEmpty,
      reason: '$report',
    );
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
    if (speed >= 5000) {
      // Monta só D e T (do 1º quadro com plano) e as até 2 à frente do fim
      // (abaixo de L o plano fica com D e T vazios e a janela da D2 volta,
      // fora de S). Com o PR 2, a 8.000, eram ~14 montadas.
      final plan = report.firstPlan!;
      expect(
        report.builtAsWhat('D').toSet(),
        plan.destination.toSet(),
        reason: '$report',
      );
      expect(
        report.builtAsWhat('T').toSet(),
        plan.tail.toSet(),
        reason: '$report',
      );
      expect(
        report.builtAs.values.toSet().difference({'D', 'T', 'frente'}),
        isEmpty,
        reason: '$report',
      );
    }
    if (speed >= 8000) {
      final plan = report.firstPlan!;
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
      testWidgets('cruzando a fronteira de capítulo, com o seguinte posto '
          'pela demanda em repouso, a ${speed.round()} px/s', (tester) async {
        final r = await _Rig.open(
          tester,
          paragraphs: const [40, 200, 200, 200],
          idle: false,
        );
        // Perto do fim do capítulo 0, com a animação do app (o ocioso não
        // anda). Parado a ≤ 3 telas da borda, a demanda de fundo do PR 6
        // põe o capítulo 1; o caso espera esse estado de forma explícita
        // antes do gesto (antes, 20 quadros fixos: com o worker lento, uma
        // corrida). O arremesso rumo a um capítulo ainda não posto é o da
        // "borda" e o da "correção de extensão".
        await r.goTo(const DocumentPosition(0, 70, 0));
        final engine = readerEngineOf(r.controller);
        final index = engine.paginator!.index;
        await r.waitFor(
          () => index.isComplete(1),
          'o capítulo 1 posto pela demanda em repouso',
          diagnosis: () =>
              'páginas do 1: ${index.pageCountOf(1)}, '
              'demandas: ${engine.session!.debugDemands}',
        );
        final report = await r.fling(speed);
        // ignore: avoid_print
        print('fluidez: fronteira ${speed.round()} px/s: $report');
        expect(report.travel, greaterThan(_h), reason: 'controle: $report');
        expect(report.uncoveredFrames, 0, reason: '$report');
        expect(report.backgroundFrames, 0, reason: '$report');
        if (speed >= 5000) expectMounts(report);
        await r.close();
      });
    }

    for (final speed in const [5000.0, 8000.0]) {
      testWidgets('arremesso em direção à borda: o seguinte pedido como '
          'urgente até a borda entrar na tela, a ${speed.round()} px/s', (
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
        // Os quadros do arremesso, até a borda, em que o seguinte, ainda
        // não posto, não estava pedido como urgente.
        final unurged = <int>[];
        final report = await r.fling(
          speed,
          onFrame: (frame) {
            if (borderFrame != null) return;
            if (frame > 0 &&
                !index.isComplete(next) &&
                !r.session.debugDemands.any(
                  (d) => d.spine == next && d.urgent,
                )) {
              unurged.add(frame);
            }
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
        // Se a 1ª faixa do seguinte chega antes da borda depende de quanto o
        // worker (em tempo real) anda por quadro: só sai no relatório. O que
        // não depende: do 1º quadro do arremesso até a borda, o seguinte
        // (enquanto não posto) está pedido como urgente, e nenhum quadro
        // pinta só o fundo.
        expect(unurged, isEmpty, reason: 'sem demanda urgente: $report');
        expect(report.backgroundFrames, 0, reason: '$report');
        expectMounts(report, named: false);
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
          // Pré-condição: sem semântica de fato. O `testWidgets` só descarta
          // o `SemanticsHandle` de um teste se o corpo dele termina sem
          // lançar; uma falha antes, no mesmo arquivo, deixa a semântica
          // ligada, e os quadros dela (ver PENDENCIAS) somam-se aqui.
          if (!semantics) {
            expect(
              tester.binding.semanticsEnabled,
              isFalse,
              reason:
                  'semântica ligada por um teste anterior que falhou (o '
                  'SemanticsHandle dele não foi descartado)',
            );
          }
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
      // Antes do toque, nada sem tinta fora de S; sem plano, a visível (do
      // S de antes) sem tinta só no 1º quadro depois do toque.
      expect(
        report.inklessOutsideFlyingAt,
        everyElement(tapAt! + 1),
        reason: '$report',
      );
      for (final e in report.inklessOutside) {
        expect(e.flyingBefore, isTrue, reason: '$e');
        expect(e.paintedBefore, isFalse, reason: '$e');
      }
      expectMounts(report);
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
      // A faixa do S do 1º plano ainda na tela não entra no S do 2º
      // (`skip` do `classifyFling`); volta à `current` desde o `pointer
      // down` e fica em esqueleto até 2 quadros depois do gesto, ainda
      // acima da velocidade de leitura (ver PENDENCIAS).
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
      expectReplanSkeleton(report);
      expectMounts(report);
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
      // Pré-condição: o capítulo 1 sem nenhuma página (longe da borda,
      // nada o pede; a animação segura o ocioso).
      expect(paginator.index.pageCountOf(1), 0, reason: 'controle');
      List<ChapterDemand>? demandsAtPlan;
      int? completeAt;
      // Por quadro: as páginas do capítulo 1 e a velocidade (para o
      // pressuposto do replanejamento, abaixo).
      final pagesOf1 = <int>[];
      final speeds = <double>[];
      var lastPixels = r.position.pixels;
      final frameSeconds = r.frame.inMicroseconds / 1e6;
      final report = await r.fling(
        8000,
        onFrame: (frame) {
          if (demandsAtPlan == null && r.session.flingTargets != null) {
            demandsAtPlan = r.session.debugDemands;
          }
          if (completeAt == null && paginator.index.isComplete(1)) {
            completeAt = frame;
          }
          final pixels = r.position.pixels;
          pagesOf1.add(paginator.index.pageCountOf(1));
          speeds.add(
            frame == 0 ? 8000 : (pixels - lastPixels).abs() / frameSeconds,
          );
          lastPixels = pixels;
        },
      );
      // ignore: avoid_print
      print(
        'fluidez: correção de extensão 8000 px/s: capítulo 1 exato no '
        'quadro $completeAt; $report',
      );
      expect(report.travel, greaterThan(_h), reason: 'controle: $report');
      // Controles: há plano desde o começo, e o 1º não tem faixa do
      // capítulo 1 em D (ele ainda não tem faixas).
      expect(report.firstPlan, isNotNull);
      expect(
        report.firstPlan!.destination.any((k) => k.spine == 1),
        isFalse,
        reason: '$report',
      );
      // Spec D5: o destino no capítulo estimado é pedido como urgente,
      // antes da janela, já no quadro do 1º plano.
      expect(
        demandsAtPlan,
        contains((spine: 1, urgent: true, beforeWindow: true)),
        reason: '$report',
      );
      expect(report.backgroundFrames, 0, reason: '$report');
      // Tinta faltando só em S, com a exceção do replanejamento: ao cruzar
      // a borda, cada mudança de extensão do capítulo 1 cria uma simulação
      // nova (`applyNewDimensions`); o plano novo põe em `skip` as faixas
      // na tela (as últimas do capítulo 0, do S de antes) e, com D, T e S
      // na área estimada, vem vazio (a sessão o vê `null`). Elas voltam à
      // `current` e ficam 1 quadro em esqueleto.
      expectReplanSkeleton(report);
      expectMounts(report, named: false);
      // O replanejamento depende de o worker (em tempo real) pôr o capítulo
      // 1 a tempo. O pressuposto, medido sem olhar o plano: num quadro f o
      // capítulo 1 já tem páginas até as faixas onde o arremesso parou, e
      // em f + 1 (o relatório que replaneja) a inércia ainda está acima de
      // L. Então o plano tem de ter sido refeito com D: todo do capítulo 1,
      // com tinta ao chegar e onde parou. Sem o pressuposto (worker lento
      // demais), só o relatório diz.
      final s = r.sliver;
      final stopLocal = s.visibleStrips
          .where((k) => k.spine == 1)
          .fold(-1, (m, k) => math.max(m, k.local));
      final reading = readingSpeedFor(_h);
      int? presumedAt;
      for (var f = 0; f + 1 < speeds.length; f++) {
        if (stopLocal >= 0 &&
            pagesOf1[f] > stopLocal &&
            speeds[f + 1] >= reading) {
          presumedAt = f;
          break;
        }
      }
      // ignore: avoid_print
      print(
        'fluidez: correção de extensão: pressuposto no quadro $presumedAt '
        '(parou na faixa 1.$stopLocal)',
      );
      if (presumedAt != null) {
        expect(
          report.destination,
          isNotEmpty,
          reason:
              'o capítulo 1 tinha as faixas da parada no quadro $presumedAt, '
              'acima de L, e o plano não foi refeito com D: $report',
        );
        expect(
          report.destination.every((k) => k.spine == 1),
          isTrue,
          reason: '$report',
        );
        expect(report.inklessDestinationAt, isEmpty, reason: '$report');
        expect(report.inklessReadingFrames, 0, reason: '$report');
        expect(report.destination.every(s.visibleStrips.contains), isTrue);
      }
      // Em repouso, com o capítulo posto, a tela fica com tinta (espera
      // explícita, com prazo).
      await r.waitFor(
        () =>
            paginator.index.isComplete(1) &&
            s.visibleStrips.isNotEmpty &&
            s.visibleStrips.every(
              (k) => s.debugStripPaint[k] == StripPaint.ink,
            ),
        'o capítulo 1 posto e a tela com tinta, em repouso',
        diagnosis: () =>
            'páginas do 1: ${paginator.index.pageCountOf(1)}, '
            'na tela: ${_keys(s.visibleStrips)} '
            '${s.debugStripPaint.values.map((p) => p.name).toList()}',
      );
      await r.close();
    });
  });

  // Livelock (PR 1): a página pedida pela fatia urgente voltava do worker e
  // era descartada porque o relatório da rolagem já tinha trocado o foco.
  group('livelock (PR 1)', () {
    // Desde o PR 7, as faixas de S (voando) ficam em esqueleto de
    // propósito: os atrasos e as nunca pintadas contam só desde que a
    // faixa esteve na tela fora do S do plano do quadro.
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
      expectMounts(report);
      expect(
        report.builtAs.keys.toSet().intersection(report.flying),
        isEmpty,
        reason: '$report',
      );
      await r.close();
    });
  });
}

String _key(PageKey k) => '${k.spine}.${k.local}';

String _keys(Iterable<PageKey> ks) => '[${ks.map(_key).join(' ')}]';

/// Uma faixa visível sem tinta fora do S do plano do quadro.
final class _Inkless {
  _Inkless({
    required this.frame,
    required this.key,
    required this.paint,
    required this.paintedBefore,
    required this.flyingBefore,
    required this.snapshot,
    required this.plan,
    required this.velocity,
  });

  final int frame;
  final PageKey key;
  final StripPaint paint;

  /// Já tinha sido pintada com tinta num quadro anterior (perdeu a tinta).
  final bool paintedBefore;

  /// Estava no S de algum plano até o quadro anterior: saiu de S num
  /// replanejamento (re-arremesso, correção de extensão ou toque).
  final bool flyingBefore;

  final bool snapshot;
  final FlingTargets? plan;
  final double velocity;

  @override
  String toString() =>
      'q$frame ${_key(key)} ${paint.name} pintada-antes=$paintedBefore '
      'S-antes=$flyingBefore snapshot=$snapshot '
      'plano=${plan == null ? 'nulo' : 'D${_keys(plan!.destination)} '
                'T${_keys(plan!.tail)} S${_keys(plan!.flying)}'} '
      'v=${velocity.round()}';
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
