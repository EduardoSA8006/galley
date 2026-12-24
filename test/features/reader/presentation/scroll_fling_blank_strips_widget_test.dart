// Fluidez da rolagem contínua (medição, perf/fluidez-medicao): num
// arremesso rápido, a faixa que entra na tela aparece só com o fundo e o
// texto surge alguns quadros depois. O leitor de produção pela API pública,
// no molde do teste do #42, com os quadros no relógio falso.
//
// Por padrão, o orçamento das fatias é contado em trabalho (caracteres
// medidos e montados) e o worker roda no próprio isolate
// (`workClockController`): quantos quadros cada coisa leva não depende da
// máquina. Só três casos usam o tempo real e o worker em isolate: o teto de
// 8 ms de uma fatia e os quadros até a 1ª faixa de um capítulo por pôr (o
// custo real de CPU, com repetição) e o livelock (a corrida com a resposta
// do worker).
//
// Meta: **0 quadros com faixa visível sem snapshot** (o `paint` só desenha o
// fundo) e nenhuma área visível sem faixa (capítulo ainda estimado). O que
// cada quadro mostrou vem do próprio sliver (`debugStripPaint` e
// `debugUncoveredPaint`): tinta, esqueleto ou só o fundo. Os
// casos "longo" (capítulo já posto) valem desde o PR 2: a vista mede a
// velocidade e a sessão monta a janela à frente. Os "fronteira" (capítulo
// ainda não posto) valem desde o PR 6 (demanda de capítulo). O relatório de
// cada caso sai no stdout, na linha `fluidez:`. A tag `timing` tira o
// arquivo da execução padrão (roda em job próprio no CI).
@Tags(['timing'])
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show debugGalleyController, readerEngineOf;
import 'package:galley/src/features/layout/domain/book_paginator.dart'
    show ChapterInput;
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart'
    show ParagraphSpec;
import 'package:galley/src/features/reader/domain/chapter_source.dart'
    show ChapterPriority;
import 'package:galley/src/features/reader/domain/scroll_window.dart'
    show readingSpeedFor;
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/scroll/galley_scroll_view.dart';

import '../../../support/isolated_test_widgets.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/work_clock.dart';
import '../data/support/fault_worker.dart';
import '../data/support/manual_supervisor_clock.dart';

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

  /// Faixas que saíram sem nunca terem sido pintadas.
  int neverPainted = 0;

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
      'pior-atraso=${worstLatency}q '
      'montadas-max=$maxMounted montadas=$built desperdicadas=$wasted '
      'atrasos=${latencies.join(',')}';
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
  /// tela (e o passo dos quadros); [controller]: um controller próprio (sem
  /// ele, o do relógio de trabalho; `GalleyController()`, o tempo real); [placeholders]: o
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
    final c = (controller ?? workClockController())
      ..layout = const GalleyLayout(mode: ReadingMode.scroll);
    final rig = _Rig._(tester, c, frame, placeholders);
    // Uma asserção que falha antes do [close] não deixa o controller vivo:
    // o agendador dele seguiria no teste seguinte, e o Timer dele apareceria
    // pendente no fim de outro teste.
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

  /// Arremesso para baixo (o conteúdo sobe) a [speed] px/s: arraste de
  /// 120 px em 4 passos e soltura; depois, quadros até a inércia parar.
  Future<_Report> fling(
    double speed, {
    void Function(int frame)? onFrame,
  }) async {
    final engine = readerEngineOf(controller);
    final report = _Report();
    final seen = <PageKey, int>{};
    final painted = <PageKey>{};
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
            report.latencies.add(report.frames - seen[k]!);
          }
        } else {
          blank += part;
        }
      }
      final uncovered = uncoveredPaint == null
          ? 0.0
          : math.max(0.0, s.viewportExtent - covered);
      if (anyBlank) report.blankStripFrames++;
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
    observe();
    for (var i = 0; i < 600; i++) {
      await frames(1);
      report.frames++;
      observe();
      if (!position.isScrollingNotifier.value) break;
    }
    // Faixas novas que nunca chegaram a ser pintadas na tela.
    report
      ..neverPainted = [
        for (final k in seen.keys)
          if (seen[k]! > 0 && !painted.contains(k)) k,
      ].length
      ..travel = position.pixels - start
      ..built = engine.pages!.debugBuiltKeys.length
      ..wasted = [
        for (final k in engine.pages!.debugBuiltKeys)
          if (!seen.containsKey(k)) k,
      ].length;
    return report;
  }

  bool _closed = false;

  /// Desmonta o leitor e descarta o controller (uma vez só; também no
  /// `tearDown`, se o teste falhou antes).
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  /// Capítulo longo já posto, do começo dele: arremesso a [speed] px/s, num
  /// leitor novo (o de [controller]). Devolve a maior fatia, em µs.
  Future<int> longRound(
    WidgetTester tester,
    double speed, {
    required String label,
    required double refreshRate,
    required GalleyController? controller,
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
    final scheduler = readerEngineOf(r.controller).scheduler!
      ..debugResetSliceStats();
    final report = await r.fling(speed);
    final slice = scheduler.maxSliceMicros;
    // ignore: avoid_print
    print(
      'fluidez: longo ${speed.round()} px/s$label: $report '
      'maior-fatia=$sliceµs',
    );
    expect(report.travel, greaterThan(_h), reason: 'controle: $report');
    expect(report.backgroundFrames, 0, reason: '$report');
    expect(report.blankStripFrames, 0, reason: '$report');
    expect(report.uncoveredFrames, 0, reason: '$report');
    expect(report.maxMounted, lessThanOrEqualTo(8), reason: '$report');
    await r.close();
    return slice;
  }

  /// [longRound] com o teto [maxSliceMicros] da maior fatia (sem ele, só o
  /// arremesso). Com [sliceRounds], repete enquanto ela passa do teto, e
  /// vale a menor.
  Future<void> long(
    WidgetTester tester,
    double speed, {
    String label = '',
    double refreshRate = 60,
    GalleyController Function()? controller,
    int? maxSliceMicros,
    int sliceRounds = 1,
  }) async {
    Future<int> round() => longRound(
      tester,
      speed,
      label: label,
      refreshRate: refreshRate,
      controller: controller?.call(),
    );
    final first = await round();
    if (maxSliceMicros == null) return;
    await _expectBestRound(
      'maior fatia, em µs$label',
      first: first,
      limit: maxSliceMicros,
      rounds: sliceRounds,
      again: round,
    );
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

    // A montagem cara não estoura o quadro: a fatia é cortada no orçamento
    // (4 ms, literais de propósito). Contado em trabalho, com custo constante
    // por caractere, a previsão acerta e nenhuma fatia passa dele: um corte
    // que deixe de valer (uma faixa inteira custa ~4,5 ms) ou um orçamento
    // maior falha em qualquer máquina.
    testWidgets(
      'capítulo longo a 8.000 px/s, montagem 5× mais cara: a fatia é cortada '
      'no orçamento',
      (tester) => long(
        tester,
        8000,
        label: ' com montagem 5×, em trabalho',
        controller: () => workClockController(paintFactor: 5),
        maxSliceMicros: 4000,
      ),
    );

    // O mesmo no tempo real, com o worker em isolate: o que o relógio de
    // trabalho não vê (custo fora do medidor e da pintura) também não pode
    // passar dos 8 ms da spec. Medido: ~4 ms, mas uma preempção do runner no
    // meio de uma fatia soma o tempo dela (23 ms numa máquina carregada). O
    // ruído só soma e raramente pega todas as rodadas; uma fatia cara de
    // fato está em todas: vale o menor máximo de até 5, cada uma num leitor
    // novo (o já usado não paga de novo o custo da 1ª montagem).
    testWidgets(
      'capítulo longo a 8.000 px/s, montagem 5× mais cara, no tempo real',
      (tester) => long(
        tester,
        8000,
        label: ' com montagem 5×',
        controller: () =>
            debugGalleyController(paintFactory: _SlowPaintFactory(5)),
        maxSliceMicros: 8000,
        sliceRounds: 5,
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
        // "borda".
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
          paragraphs: const [40, 680, 200, 200],
          idle: false,
        );
        final index = readerEngineOf(r.controller).paginator!.index;
        // A mais de 3 telas da borda: o repouso não pede o seguinte.
        await r.goTo(const DocumentPosition(0, 62, 0));
        const next = 1;
        // Controle: o repouso do `goTo` não pôs o capítulo sozinho (ele é
        // maior que o dos outros casos por isso); falta trabalho do gesto.
        expect(index.pageCountOf(next), 0, reason: 'controle: ainda não posto');
        // O 1º quadro em que o pé da vista alcança o começo do seguinte.
        int? borderFrame;
        var faixaNaBorda = false;
        int? firstStrip;
        final report = await r.fling(
          speed,
          onFrame: (frame) {
            if (index.pageCountOf(next) > 0) firstStrip ??= frame;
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
          '$borderFrame, faixa do seguinte: $faixaNaBorda '
          '(quadro $firstStrip); $report',
        );
        expect(report.travel, greaterThan(_h), reason: 'controle: $report');
        expect(borderFrame, isNotNull, reason: 'a borda entrou na tela');
        expect(faixaNaBorda, isTrue, reason: 'quadro $borderFrame: $report');
        await r.close();
      });
    }
  });

  // O capítulo seguinte falha com a área dele já na tela, no meio do
  // arremesso: o esqueleto acaba no bloco de aviso. A entrega do capítulo
  // fica segura até a área estimada aparecer; daí em diante, o caso espera
  // cada estado, sem contar quadros.
  testWidgets('capítulo seguinte falha durante o arremesso: bloco, não '
      'esqueleto', (tester) async {
    final gate = Completer<void>();
    late final FaultChapterSource faults;
    final r = await _Rig.open(
      tester,
      paragraphs: const [40, 200, 20],
      idle: false,
      controller: debugGalleyController(
        sourceFactory: (book, _, _) async {
          faults = await FaultChapterSource.open(
            book,
            FaultPlan()..crashOn(1, times: 2),
            ManualSupervisorClock(),
          );
          return _GatedSource(faults, 1, gate);
        },
      ),
    );
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final events = <ReaderEvent>[];
    final sub = r.controller.events.listen(events.add);
    addTearDown(sub.cancel);
    final engine = readerEngineOf(r.controller);
    final paginator = engine.paginator!;
    await r.goTo(const DocumentPosition(0, 70, 0));
    expect(paginator.scrollExtentOf(1), isNull, reason: 'capítulo 1 seguro');
    events.clear();

    var movingAtFailure = false;
    final report = await r.fling(
      8000,
      onFrame: (_) {
        if (gate.isCompleted ||
            r.sliver.debugUncoveredPaint != StripPaint.genericSkeleton) {
          return;
        }
        movingAtFailure = r.position.isScrollingNotifier.value;
        gate.complete();
      },
    );
    // ignore: avoid_print
    print('fluidez: falha no arremesso: $report');
    expect(gate.isCompleted, isTrue, reason: 'controle: esqueleto na tela');
    expect(movingAtFailure, isTrue, reason: 'controle: no arremesso');

    String diagnosis() =>
        'extensão do 1: ${paginator.scrollExtentOf(1)}, '
        'envenenados: ${faults.debugPoisoned}, '
        'faixas: ${r.sliver.debugStripPaint}, '
        'sem faixa: ${r.sliver.debugUncoveredPaint}, '
        'estado: ${r.controller.value.status}';
    bool allInk() =>
        r.sliver.debugUncoveredPaint == null &&
        r.sliver.debugStripPaint.isNotEmpty &&
        r.sliver.debugStripPaint.values.every((p) => p == StripPaint.ink);
    await r.waitFor(
      () => paginator.scrollExtentOf(1) != null && allInk(),
      'a tela com tinta depois da falha',
      diagnosis: diagnosis,
    );
    expect(faults.debugPoisoned, {1});
    expect(paginator.scrollExtentOf(1), _h);
    expect(paginator.index.pageCountOf(1), 1);
    await r.waitFor(
      () => events.whereType<PositionSettled>().isNotEmpty,
      'o repouso depois do arremesso',
      diagnosis: diagnosis,
    );
    expect(events.whereType<PositionSettled>(), hasLength(1));

    // O bloco na tela, com tinta.
    await r.goTo(const DocumentPosition(1, 0, 0));
    final block = PageKey(1, 0, engine.session!.generation);
    await r.waitFor(
      () => r.sliver.debugStripPaint[block] == StripPaint.ink && allInk(),
      'o bloco de aviso na tela',
      diagnosis: diagnosis,
    );
    expect(engine.pages!.snapshotOf(block)!.content.unavailableSpine, 1);
    expect(r.controller.value.status, isA<ReaderReady>());
    await r.close();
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
          // Pré-condição: sem semântica de fato (os quadros dela, ver
          // PENDENCIAS, somariam-se aqui). O `testWidgets` deste arquivo a
          // descarta mesmo quando o caso anterior falha.
          if (!semantics) {
            expect(
              tester.binding.semanticsEnabled,
              isFalse,
              reason:
                  'semântica ligada por fora do `testWidgets` deste arquivo',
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

  // O custo real de CPU de pôr um capítulo, que o relógio de trabalho não vê
  // (ele só cobra texto medido e montado): o leitor de produção parado perto
  // da borda, com animação, até a 1ª faixa do seguinte. As faixas saem todas
  // com o capítulo inteiro medido, então conta cada unidade do paginador.
  // Mede a soma das fatias, não os quadros: sob carga, um pico encarece a
  // previsão do paginador e ele passa a fazer um parágrafo por quadro (36 a
  // 238 quadros para o mesmo trabalho). Medido: 0,1 a 1 s, conforme a
  // carga; com 2 ms a mais por unidade, 4 s.
  testWidgets('no tempo real, parado a 1 faixa da borda: a 1ª faixa do '
      'seguinte em ≤ ${_realFirstStripMicros ~/ 1000} ms de fatias', (
    tester,
  ) async {
    Future<int> round() async {
      final r = await _Rig.open(
        tester,
        paragraphs: const [40, 200, 200],
        idle: false,
        controller: GalleyController(),
      );
      final paginator = readerEngineOf(r.controller).paginator!;
      await r.goTo(const DocumentPosition(0, 0, 0));
      final extent0 = paginator.scrollExtentOf(0)!;
      r.position.jumpTo(math.max(0, extent0 - 2 * _h));
      const next = 1;
      expect(paginator.index.pageCountOf(next), 0, reason: 'controle');
      final scheduler = readerEngineOf(r.controller).scheduler!;
      final before = scheduler.totalSliceMicros;
      int spent() => scheduler.totalSliceMicros - before;
      var frames = 0;
      while (frames < 3000 &&
          spent() <= _realFirstStripMicros &&
          paginator.index.pageCountOf(next) == 0) {
        await r.frames(1);
        frames++;
      }
      final micros = spent();
      final ready = paginator.index.pageCountOf(next) > 0;
      // ignore: avoid_print
      print(
        'fluidez: tempo real, 1ª faixa do seguinte: $ready em $frames '
        'quadros, fatias=$microsµs',
      );
      // Passar do teto encerra a medida; aquém dele, a faixa tem de sair.
      expect(ready || micros > _realFirstStripMicros, isTrue);
      await r.close();
      return micros;
    }

    await _expectBestRound(
      'µs de fatias até a 1ª faixa do seguinte',
      first: await round(),
      limit: _realFirstStripMicros,
      rounds: 3,
      again: round,
    );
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

  // Livelock (PR 1): a página pedida pela fatia urgente voltava do worker e
  // era descartada porque o relatório da rolagem já tinha trocado o foco.
  group('livelock (PR 1)', () {
    testWidgets('capítulo longo a 8.000 px/s: nenhuma faixa nunca pintada, '
        'pior atraso ≤ 4 quadros', (tester) async {
      final r = await _Rig.open(
        tester,
        paragraphs: const [20, 400, 20],
        idle: true,
        controller: GalleyController(),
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

/// Só entrega o capítulo [held] à fonte de baixo depois de [gate].
final class _GatedSource extends ProbeChapterSource {
  _GatedSource(super.inner, this.held, this.gate);

  final int held;
  final Completer<void> gate;

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) async {
    if (spine == held) await gate.future;
    return super.chapter(spine, priority: priority);
  }
}

/// O teto do caso de tempo real com o capítulo seguinte por pôr.
const int _realFirstStripMicros = 2500000;

/// Confere que [first] não passa de [limit]; se passa, mede de novo com
/// [again] até somar [rounds] rodadas, e vale a menor (a carga da máquina
/// só soma tempo). Com mais de uma rodada, os valores de todas vão ao
/// stdout, também quando passa: uma regressão intermitente deixa rastro.
Future<void> _expectBestRound(
  String what, {
  required int first,
  required int limit,
  required int rounds,
  required Future<int> Function() again,
}) async {
  final values = [first];
  while (values.last > limit && values.length < rounds) {
    values.add(await again());
  }
  if (values.length > 1) {
    // ignore: avoid_print
    print('fluidez: REPETIDO $what (teto $limit), por rodada: $values');
  }
  expect(
    values.reduce(math.min),
    lessThanOrEqualTo(limit),
    reason: '$what, por rodada: $values',
  );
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
