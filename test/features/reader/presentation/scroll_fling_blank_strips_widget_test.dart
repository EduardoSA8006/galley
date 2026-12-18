// Fluidez da rolagem contínua (medição, perf/fluidez-medicao): num
// arremesso rápido, a faixa que entra na tela aparece só com o fundo e o
// texto surge alguns quadros depois. O leitor de produção (worker em isolate
// e `SchedulerFrameDriver`) pela API pública, no molde do teste do #42: os
// quadros no relógio falso, o worker no tempo real.
//
// Meta: **0 quadros com faixa visível sem snapshot** (o `paint` só desenha o
// fundo) e nenhuma área visível sem faixa (capítulo ainda estimado). Hoje
// falha (medição em `.superpowers/fluidez/medicao-interna.md`): o
// `preparePage` da fatia urgente é descartado a cada quadro porque o
// relatório da rolagem refoca o agendador no meio dele; a faixa só monta
// depois de entrar na tela; e a fronteira espera o capítulo inteiro. Fica
// fora da execução padrão até a correção. Para rodar:
// `GALLEY_FLUIDEZ=1 flutter test --tags timing <este arquivo>` (o
// relatório de cada caso sai no stdout, na linha `fluidez:`). A tag `timing`
// tira o arquivo da execução padrão (roda em job próprio no CI).
@Tags(['timing'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart'
    show readerEngineOf;
import 'package:galley/src/features/reader/presentation/page/galley_page.dart'
    show PageKey;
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

  /// Quadros com alguma faixa visível sem snapshot (só o fundo).
  int blankStripFrames = 0;

  /// Quadros com parte da tela sem faixa nenhuma (capítulo estimado).
  int uncoveredFrames = 0;

  /// A maior área sem texto num quadro, em px.
  double maxBlankPx = 0;

  /// Faixas novas (entraram na tela durante o arremesso).
  int newStrips = 0;

  /// Por faixa nova: quadros entre entrar na tela e ter snapshot (0 = já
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
      'quadros-sem-faixa=$uncoveredFrames '
      'maior-vazio=${maxBlankPx.round()}px '
      'faixas-novas=$newStrips pintadas-atrasadas=$paintedLate '
      'nunca-pintadas=$neverPainted '
      'pior-atraso=${worstLatency}q '
      'montadas-max=$maxMounted montadas=$built desperdicadas=$wasted '
      'atrasos=${latencies.join(',')}';
}

final class _Rig {
  _Rig(this.tester, this.controller);

  final WidgetTester tester;
  final GalleyController controller;

  static Future<_Rig> open(
    WidgetTester tester, {
    required List<int> paragraphs,
    required bool idle,
  }) async {
    tester.view
      ..physicalSize = const Size(_w, _h)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final names = ['Um', 'Dois', 'Três', 'Quatro', 'Cinco', 'Seis'];
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: paragraphs.length,
        body: (i) => _body(names[i % names.length], paragraphs[i]),
      ),
    ))!;
    addTearDown(() => tester.runAsync(book.close));
    final controller = GalleyController()
      ..layout = const GalleyLayout(mode: ReadingMode.scroll);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            GalleyReader(controller: controller),
            // Sem ocioso (o livro só é posto até onde a vista pede): a
            // fronteira de capítulo logo depois de abrir.
            if (!idle) const _Spinner(),
          ],
        ),
      ),
    );
    final rig = _Rig(tester, controller);
    unawaited(controller.open(book));
    for (var i = 0; i < 800 && controller.value.status is! ReaderReady; i++) {
      await rig.frames(1);
    }
    expect(controller.value.status, isA<ReaderReady>());
    return rig;
  }

  /// O worker anda no tempo real; os quadros, no falso.
  Future<void> frames(int n) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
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

  /// Arremesso para baixo (o conteúdo sobe) a [speed] px/s: arraste de
  /// 120 px em 4 passos e soltura; depois, quadros até a inércia parar.
  Future<_Report> fling(double speed) async {
    final engine = readerEngineOf(controller);
    final report = _Report();
    final seen = <PageKey, int>{};
    final painted = <PageKey>{};
    final start = position.pixels;
    engine.pages!.debugBuiltKeys.clear();

    void observe() {
      report.maxMounted = math.max(
        report.maxMounted,
        engine.pages!.debugMounted,
      );
      final s = sliver;
      final strips = s.strips;
      if (strips == null) return;
      final top = s.layoutScrollOffset;
      final bottom = top + s.viewportExtent;
      var covered = 0.0;
      var blank = 0.0;
      var anyBlank = false;
      for (final k in s.visibleStrips) {
        final a = math.max(top, strips.topOf(k));
        final b = math.min(bottom, strips.topOf(k) + strips.heightOf(k));
        final part = math.max(0.0, b - a);
        covered += part;
        final has = engine.pages!.snapshotOf(k) != null;
        if (!seen.containsKey(k)) {
          seen[k] = report.frames;
          if (report.frames > 0) report.newStrips++;
        }
        if (has) {
          if (painted.add(k) && seen[k]! > 0) {
            report.latencies.add(report.frames - seen[k]!);
          }
        } else {
          anyBlank = true;
          blank += part;
        }
      }
      final uncovered = math.max(0.0, s.viewportExtent - covered);
      if (anyBlank) report.blankStripFrames++;
      if (uncovered > 0.5) report.uncoveredFrames++;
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

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  final skip = Platform.environment['GALLEY_FLUIDEZ'] == null
      ? 'esperado falhar até a correção da fluidez da rolagem '
            '(perf/fluidez-medicao); rode com GALLEY_FLUIDEZ=1'
      : null;

  group('arremesso na rolagem contínua: nenhuma faixa vazia', () {
    for (final speed in const [2000.0, 5000.0, 8000.0]) {
      testWidgets('capítulo longo, já posto, a ${speed.round()} px/s', (
        tester,
      ) async {
        final r = await _Rig.open(
          tester,
          paragraphs: const [20, 400, 20],
          idle: true,
        );
        final paginator = readerEngineOf(r.controller).paginator!;
        // O livro inteiro posto (o ocioso anda sem quadro pedido).
        await r.settle(() => paginator.complete);
        expect(paginator.complete, isTrue);
        await r.goTo(const DocumentPosition(1, 0, 0));
        final report = await r.fling(speed);
        // ignore: avoid_print
        print('fluidez: longo ${speed.round()} px/s: $report');
        expect(report.travel, greaterThan(_h), reason: 'controle: $report');
        expect(report.blankStripFrames, 0, reason: '$report');
        expect(report.uncoveredFrames, 0, reason: '$report');
        await r.close();
      });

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
        expect(report.blankStripFrames, 0, reason: '$report');
        expect(report.uncoveredFrames, 0, reason: '$report');
        await r.close();
      });
    }
  }, skip: skip);

  // Livelock (PR 1): a página pedida pela fatia urgente voltava do worker e
  // era descartada porque o relatório da rolagem já tinha trocado o foco.
  group('livelock (PR 1)', () {
    testWidgets('capítulo longo a 8.000 px/s: nenhuma faixa nunca pintada, '
        'pior atraso ≤ 4 quadros', (tester) async {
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
