import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/estimate_job.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

import '../../../support/layout_fixture.dart' show wordsForLines;
import '../../../support/scheduler_rig.dart';
import '../../../support/worker_faults.dart';

void main() {
  late Rig rig;

  tearDown(() async => rig.close());

  test('focus(início): fatias urgentes ≤ 4.000 µs até o alvo; depois só '
      'ociosas (≤ 4.000 µs) até completar', () async {
    rig = await Rig.open();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    expect(rig.driver.urgentMicros, isNotEmpty);
    expect(
      rig.driver.urgentMicros.every((m) => m <= 4000),
      isTrue,
      reason: '${rig.driver.urgentMicros}',
    );
    expect(rig.paginator.complete, isFalse);
    final urgent = rig.driver.urgentSlices;
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    expect(rig.driver.urgentSlices, urgent, reason: 'depois do alvo, só idle');
    expect(rig.driver.idleSlices, greaterThan(0));
    expect(
      rig.driver.idleMicros.every((m) => m <= 4000),
      isTrue,
      reason: '${rig.driver.idleMicros}',
    );
    expect(rig.driver.maxInFlight, 1);
    expect(rig.changes, greaterThan(0));
    expect(
      rig.scheduler.readyPage(
        rig.paginator.pageOf(const DocumentPosition(0, 0, 0))!,
      ),
      isNotNull,
    );
  });

  test('focus no meio do capítulo 4: a página dele fica pronta antes de o '
      '3 terminar; source.focus({4, 5})', () async {
    rig = await Rig.open(chapters: 6);
    final node = await longestTextNode(rig.inner, 4);
    final target = DocumentPosition(4, node, 7500);
    rig.scheduler.focus(target);
    expect(rig.source.focusCalls.last, {4, 5});
    await rig.untilTargetReady();
    final page = rig.paginator.pageOf(target);
    expect(page, isNotNull);
    expect(rig.scheduler.readyPage(page!), isNotNull);
    expect(rig.paginator.index.isComplete(3), isFalse);
    expect(rig.driver.urgentMicros.every((m) => m <= 4000), isTrue);
    expect(rig.scheduler.priorityOf(4), ChapterPriority.target);
    expect(rig.scheduler.priorityOf(5), ChapterPriority.prefetch);
    expect(rig.scheduler.priorityOf(3), ChapterPriority.background);
  });

  test('wantPages fora da janela: a página fica pronta em fatias '
      '≤ 4.000 µs e presa', () async {
    rig = await Rig.open();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    final first3 = rig.paginator.index.firstPageOfChapter(3);
    final n = first3 + rig.paginator.index.pageCountOf(3) ~/ 2;
    expect(rig.paginator.pageIfReady(n), isNull, reason: 'fora da janela');
    rig.driver.urgentMicros.clear();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0), wantPages: [n]);
    expect(rig.scheduler.targetReady, isFalse);
    await rig.untilTargetReady();
    expect(
      rig.driver.urgentMicros.length,
      greaterThan(1),
      reason: 'o refazer do capítulo leva mais de uma fatia',
    );
    expect(
      rig.driver.urgentMicros.every((m) => m <= 4000),
      isTrue,
      reason: '${rig.driver.urgentMicros}',
    );
    final page = rig.scheduler.readyPage(n);
    expect(page, isNotNull);
    expect(rig.paginator.positionOf(n), page!.start);
    // Presa: continua viva depois de outros passos.
    rig.scheduler.addIdleWork((_) async => false);
    await rig.driver.drain();
    expect(rig.paginator.memory.livePages, contains(same(page)));
  });

  test('interação mais rápida que o layout: vale o último pedido e a '
      'página do pedido anterior é solta', () async {
    rig = await Rig.open();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    final idx = rig.paginator.index;
    final x = idx.firstPageOfChapter(2) + idx.pageCountOf(2) ~/ 2;
    final y = idx.firstPageOfChapter(3) + idx.pageCountOf(3) ~/ 2;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0), wantPages: [x]);
    await rig.untilTargetReady();
    final px = rig.scheduler.readyPage(x)!;
    // Outro pedido, e logo outro, antes de terminar.
    rig.scheduler.focus(const DocumentPosition(0, 0, 0), wantPages: [x + 1]);
    await rig.driver.pump();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0), wantPages: [y]);
    await rig.driver.drain();
    expect(rig.scheduler.readyPage(y), isNotNull);
    expect(rig.scheduler.readyPage(x), isNull);
    expect(rig.scheduler.readyPage(x + 1), isNull);
    expect(rig.paginator.memory.livePages, isNot(contains(same(px))));
  });

  test(
    'prioridade e pré-busca: alvo no 2 → o 2 como target, o 3 como '
    'prefetch antes de o paginador pedir o 3; ociosos em background',
    () async {
      rig = await Rig.open();
      rig.scheduler.focus(const DocumentPosition(2, 0, 0));
      await rig.untilTargetReady();
      final calls = rig.source.chapterCalls;
      expect(calls[0], (spine: 2, priority: ChapterPriority.target));
      expect(calls[1], (spine: 3, priority: ChapterPriority.prefetch));
      await rig.driver.drain();
      expect(rig.paginator.complete, isTrue);
      expect(calls.where((c) => c.spine == 3), hasLength(1));
      expect(
        calls.skip(2).every((c) => c.priority == ChapterPriority.background),
        isTrue,
        reason: '$calls',
      );
      expect(calls.map((c) => c.spine).toSet(), {0, 1, 2, 3, 4});
    },
  );

  test('uma fatia que espera o worker: nenhuma outra começa antes de ela '
      'completar', () async {
    rig = await Rig.open();
    final hold = Completer<void>();
    rig.source.holdChapter[0] = hold;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    final first = rig.driver.pump();
    await pumpEventQueue();
    expect(rig.driver.urgentSlices, 1);
    expect(rig.driver.inFlight, 1);
    // Outro foco e outro quadro enquanto a fatia espera.
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    final second = rig.driver.pump();
    await pumpEventQueue();
    expect(rig.driver.urgentSlices, 1);
    hold.complete();
    await first;
    await second;
    expect(rig.driver.urgentSlices, 2);
    expect(rig.driver.maxInFlight, 1);
  });

  // Na rolagem, todo quadro reporta um foco, quase sempre na mesma página:
  // rearmar o step a cada um fazia o agendador voltar a pedir fatias
  // urgentes (e mexer na janela) sem nada novo para montar.
  test('_stepReady: focus na mesma página do alvo não rearma o step', () async {
    rig = await Rig.open(chapters: 6);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    expect(rig.paginator.complete, isFalse);
    final p = rig.paginator.positionOf(0);
    final same = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
    expect(rig.paginator.pageOf(same), 0);
    rig.scheduler.focus(same);
    expect(rig.scheduler.targetReady, isTrue);
    final pages = rig.paginator.index.length;
    await rig.driver.urgentUpTo(1);
    expect(rig.paginator.index.length, pages);
    expect(rig.paginator.memory.current, 0);
    rig.scheduler.focus(rig.paginator.positionOf(3));
    expect(rig.scheduler.targetReady, isFalse, reason: 'controle positivo');
  });

  // PR 6: o capítulo seguinte vem da demanda (ChapterDemand), não do
  // rearme do step. A rolagem segue a regra geral: o foco na mesma página
  // não rearma o step (antes da Task 6.2 rearmava, a exceção da Task 1.3).
  test('rolagem: focus na mesma página do alvo não rearma o step', () async {
    rig = await Rig.open(chapters: 6, config: _scroll);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    expect(rig.paginator.complete, isFalse);
    final p = rig.paginator.positionOf(0);
    final same = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
    expect(rig.paginator.pageOf(same), 0);
    rig.scheduler.focus(same);
    expect(rig.scheduler.targetReady, isTrue);
    // A fatia urgente seguinte não mede texto (nada a adiantar).
    final before = rig.clock.elapsedMicros;
    await rig.driver.urgentUpTo(1);
    expect(rig.clock.elapsedMicros, before);
    // Controle: outro capítulo (ainda não posto) rearma.
    rig.scheduler.focus(const DocumentPosition(3, 0, 0));
    expect(rig.scheduler.targetReady, isFalse, reason: 'controle positivo');
  });

  // E a fase 3, com a janela do alvo pronta, só mira o paginador
  // (`retarget`, sem layout), como no paginado (antes: `step`, a exceção da
  // Task 2.2).
  test('rolagem: alvo noutra página com a janela pronta → retarget, sem '
      'medir texto', () async {
    rig = await Rig.open(chapters: 4, config: _scroll);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    expect(rig.paginator.index.pageCountOf(0), greaterThan(2));
    final p1 = rig.paginator.positionOf(1);
    // As duas páginas pedidas e presas: o foco seguinte não as refaz.
    rig.scheduler.focus(p1, wantPages: const [0, 1]);
    await rig.untilTargetReady();
    expect(rig.paginator.complete, isFalse);
    // A página 0 e a janela dela já estão postas.
    rig.scheduler.focus(rig.paginator.positionOf(0), wantPages: const [0, 1]);
    expect(rig.scheduler.targetReady, isFalse);
    final before = rig.clock.elapsedMicros;
    final pages = rig.paginator.index.length;
    // Só urgentes (o `pump` rodaria o ocioso depois).
    await rig.driver.urgentOnly();
    expect(rig.scheduler.targetReady, isTrue);
    expect(rig.clock.elapsedMicros, before, reason: 'retarget, sem step');
    expect(rig.paginator.index.length, pages);
    expect(rig.paginator.memory.current, 0);
  });

  // Livelock da rolagem: no arremesso, cada quadro reporta a rolagem (foco
  // novo, geração nova) enquanto a fatia espera o worker; a página que
  // voltava era descartada como velha mesmo ainda pedida, quadro após quadro.
  test('livelock: com preparePage em voo, um focus noutra posição da mesma '
      'página e o mesmo pedido; a página volta presa e emitida', () async {
    rig = await Rig.open(chapters: 6);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    // A primeira página do capítulo: refazê-la cabe numa fatia (uma página
    // adiante precisaria de duas, e o preparePage voltaria null).
    final n = rig.paginator.index.firstPageOfChapter(4);
    expect(rig.paginator.pageIfReady(n), isNull);
    final p = rig.paginator.positionOf(n);
    final q = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
    expect(rig.paginator.pageOf(q), n);
    rig.source.holdChapter[4] = Completer<void>();
    rig.scheduler.focus(p, wantPages: [n]);
    final slice = rig.driver.pump();
    await pumpEventQueue();
    expect(rig.driver.inFlight, 1, reason: 'a fatia espera');
    expect(rig.source.chapterCalls.last.spine, 4);
    rig.scheduler.focus(q, wantPages: [n]);
    final before = rig.changes;
    rig.source.holdChapter.remove(4)!.complete();
    await slice;
    expect(rig.scheduler.heldPages, hasLength(1));
    expect(rig.changes, greaterThan(before));
  });

  // Guarda da outra metade da correção do livelock: com o foco novo noutro
  // capítulo, a página em voo que saiu do pedido continua descartada (nem
  // presa, nem emitida, nem depois). Passava antes da correção e falha se o
  // agendador prender sempre. O controle positivo é o mesmo cenário com o
  // foco ainda pedindo a página: ela é presa.
  for (final stillWanted in [false, true]) {
    test(
      'guarda do livelock: com preparePage em voo, um focus '
      '${stillWanted ? 'que ainda pede a página a prende (controle)' : 'noutro capítulo a descarta'}',
      () async {
        rig = await Rig.open(chapters: 6);
        rig.scheduler.focus(const DocumentPosition(0, 0, 0));
        await rig.driver.drain();
        final n = rig.paginator.index.firstPageOfChapter(4);
        expect(rig.paginator.pageIfReady(n), isNull);
        final p = rig.paginator.positionOf(n);
        rig.source.holdChapter[4] = Completer<void>();
        rig.scheduler.focus(p, wantPages: [n]);
        final slice = rig.driver.pump();
        await pumpEventQueue();
        expect(rig.driver.inFlight, 1, reason: 'a fatia espera');
        expect(rig.source.chapterCalls.last.spine, 4);
        if (stillWanted) {
          rig.scheduler.focus(p, wantPages: [n]);
        } else {
          rig.scheduler.focus(const DocumentPosition(0, 0, 0), wantPages: [0]);
        }
        final before = rig.changes;
        rig.source.holdChapter.remove(4)!.complete();
        await slice;
        // A fatia de fato voltou com a página (fica na memória até o próximo
        // foco): o descarte não é por falta dela.
        final page = rig.paginator.pageIfReady(n);
        expect(page, isNotNull);
        if (stillWanted) {
          expect(rig.scheduler.heldPages.contains(page), isTrue);
          expect(rig.changes, greaterThan(before));
          return;
        }
        expect(rig.scheduler.heldPages.contains(page), isFalse);
        expect(rig.changes, before, reason: 'página descartada não emite');
        // Nem depois: as fatias seguintes prendem só o que o foco pede.
        await rig.driver.drain();
        expect(rig.scheduler.heldPages.contains(page), isFalse);
        expect(rig.scheduler.heldPages, hasLength(1));
      },
    );
  }

  test('addUrgentWork: roda na fatia urgente antes do step, no mesmo '
      'orçamento', () async {
    rig = await Rig.open();
    final budgets = <int>[];
    var stepsBefore = -1;
    rig.scheduler.addUrgentWork((budget) async {
      budgets.add(budget);
      stepsBefore = rig.source.chapterCalls.length;
      rig.clock.advance(1500);
      return false;
    });
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.pump();
    expect(budgets, [kFrameBudgetMicros]);
    expect(stepsBefore, 0, reason: 'o trabalho roda antes do step');
    expect(rig.driver.urgentMicros.single, lessThanOrEqualTo(4000));
    expect(
      rig.driver.urgentMicros.single,
      greaterThan(1500),
      reason: 'o step usou o resto do orçamento',
    );
    await rig.driver.pump();
    expect(budgets, hasLength(1), reason: 'false → sai da lista');
  });

  test('Fix round 1 (Task 25): trabalho que lança vira um '
      'reader.layoutFailed (error) e sai; o agendador segue', () async {
    rig = await Rig.open(lines: 20);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    var later = 0;
    rig.scheduler
      ..addUrgentWork((_) async => throw StateError('urgente'))
      ..addIdleWork((_) async => throw StateError('ocioso'));
    await rig.driver.drain();
    final failures = rig.sink.diagnostics
        .where((d) => d.code == DiagnosticCodes.readerLayoutFailed)
        .toList();
    expect(failures, hasLength(2));
    expect(
      failures.every((d) => d.severity == DiagnosticSeverity.error),
      isTrue,
    );
    expect(failures.first.message, contains('urgente'));
    rig.scheduler.addUrgentWork((_) async => ++later < 2);
    await rig.driver.drain();
    expect(later, 2);
  });

  test(
    'addUrgentWork sozinho (alvo pronto) também pede fatia urgente',
    () async {
      rig = await Rig.open(lines: 20);
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      var runs = 0;
      rig.scheduler.addUrgentWork((_) async => ++runs < 3);
      final before = rig.driver.urgentSlices;
      await rig.driver.drain();
      expect(runs, 3);
      expect(rig.driver.urgentSlices - before, 3);
    },
  );

  test('worker que esgota o orçamento: a falha fatal chega ao onFatal e o '
      'agendamento termina', () async {
    rig = await Rig.open(lines: 20);
    // Queda durante o pedido: repetido, não fatal.
    rig.inner.crashForTest(duringRequest: true);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.pump();
    await spendBlamelessBudget(rig.inner, pumpEventQueue);
    expect(rig.fatal, isEmpty);
    crashBlamelessNext(rig.inner);
    await rig.driver.drain();
    expect(rig.fatal, hasLength(1));
    expect(rig.fatal.single.fatal, isTrue);
    expect(rig.paginator.complete, isTrue);
  });

  test('tela degenerada (30 × 30): termina, fatias no orçamento', () async {
    rig = await Rig.open(
      lines: 5,
      config: const LayoutConfig(
        viewportWidth: 30,
        viewportHeight: 30,
        margins: PageInsets.all(24),
      ),
    );
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    expect(rig.paginator.index.length, greaterThan(0));
    expect(rig.scheduler.targetReady, isTrue);
    final all = [...rig.driver.urgentMicros, ...rig.driver.idleMicros];
    expect(all.every((m) => m <= 4000), isTrue, reason: '$all');
  });

  test(
    'totalSliceMicros soma as fatias; debugResetSliceStats zera o máximo',
    () async {
      rig = await Rig.open();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      final all = [...rig.driver.urgentMicros, ...rig.driver.idleMicros];
      expect(rig.scheduler.totalSliceMicros, all.fold(0, (a, b) => a + b));
      expect(rig.scheduler.maxSliceMicros, all.reduce(math.max));
      rig.scheduler.debugResetSliceStats();
      expect(rig.scheduler.maxSliceMicros, 0);
      expect(rig.scheduler.sliceOverruns, 0);
    },
  );

  test('priorityOf antes do primeiro focus: background', () async {
    rig = await Rig.open(lines: 5);
    expect(rig.scheduler.priorityOf(0), ChapterPriority.background);
  });

  test('dispose: para de agendar e solta as páginas presas', () async {
    rig = await Rig.open();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    final idx = rig.paginator.index;
    final x = idx.firstPageOfChapter(3) + 2;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0), wantPages: [x]);
    await rig.untilTargetReady();
    final px = rig.scheduler.readyPage(x)!;
    rig.scheduler.dispose();
    expect(rig.driver.hasUrgent || rig.driver.hasIdle, isFalse);
    // Solta: o próximo foco do paginador a descarta (estava fora da janela).
    await rig.paginator.step(target: const DocumentPosition(0, 0, 0));
    expect(rig.paginator.memory.livePages, isNot(contains(same(px))));
    rig.scheduler.focus(const DocumentPosition(1, 0, 0));
    expect(rig.driver.hasUrgent, isFalse);
  });

  test('wantPages além do índice: a chave (capítulo, local) fica fixa na '
      'primeira conversão', () async {
    rig = await Rig.open();
    rig.scheduler.focus(const DocumentPosition(2, 0, 0), wantPages: [3]);
    await rig.untilTargetReady();
    final before = rig.scheduler.heldPages.toList();
    expect(before, hasLength(2), reason: 'a do alvo e a pedida');
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    // Os capítulos 0 e 1 terminaram e os números globais andaram; as
    // páginas presas são as mesmas.
    final after = rig.scheduler.heldPages.toList();
    expect(after, hasLength(2));
    for (final p in before) {
      expect(after, contains(same(p)));
    }
  });

  test('janela pendente com o alvo pronto: nenhuma fatia urgente chama '
      'step', () async {
    rig = await Rig.open(chapters: 6);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    final last = rig.paginator.index.length - 1;
    final ahead = [last, last - 1]; // longe do alvo
    expect(rig.paginator.pageIfReady(last), isNull, reason: 'fora da memória');
    rig.scheduler.focus(rig.paginator.positionOf(1), aheadPages: ahead);
    final pages = rig.paginator.index.length;
    while (rig.driver.hasUrgent) {
      await rig.driver.urgentUpTo(1);
      if (!rig.paginator.complete) expect(rig.paginator.index.length, pages);
    }
    expect(rig.scheduler.heldPages.length, 1 + ahead.length); // alvo + janela
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue); // controle
  });

  test('10 viradas com o livro completo: memory.current acompanha o '
      'alvo', () async {
    rig = await Rig.open(); // kRigConfig: paginado
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    for (var i = 1; i <= 10; i++) {
      final target = rig.paginator.positionOf(i * 3);
      rig.scheduler.focus(target, wantPages: [i * 3]);
      await rig.untilTargetReady();
      expect(rig.paginator.memory.current, i * 3, reason: 'virada $i');
    }
  });

  test('rolagem, capítulo de 2.500 parágrafos: memory.current acompanha 10 '
      'focos distantes', () async {
    rig = await Rig.open(
      chapters: 3,
      config: const LayoutConfig(
        viewportWidth: 448,
        viewportHeight: 624,
        mode: ReadingMode.scroll,
      ),
      body: (spine) => spine == 1
          ? [for (var k = 0; k < 2500; k++) '<p>parágrafo $k</p>'].join()
          : '<p>${wordsForLines(20)}</p>',
    );
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    final tree = (await rig.source.chapter(1)).document.tree;
    final texts = [
      for (var n = 0; n < tree.nodeCount; n++)
        if (tree.kindOf(n) == NodeKind.text) n,
    ];
    expect(texts.length, greaterThanOrEqualTo(2500));
    for (var i = 1; i <= 10; i++) {
      // Focos distantes no capítulo longo, alternando com o curto (na
      // rolagem a página é o capítulo: alternar é o que muda a página).
      final target = i.isEven
          ? const DocumentPosition(0, 0, 0)
          : DocumentPosition(1, texts[(i * 20 * 12) % texts.length], 0);
      rig.scheduler.focus(target, wantPages: [rig.paginator.pageOf(target)!]);
      await rig.untilTargetReady();
      expect(
        rig.paginator.memory.current,
        rig.paginator.pageOf(target),
        reason: 'foco $i',
      );
    }
  });

  test('ordem da fatia: vista, pintura dela, depois a janela', () async {
    final log = <String>[];
    rig = await Rig.open();
    rig.scheduler.focus(const DocumentPosition(0, 0, 0), aheadPages: [1, 2]);
    rig.scheduler
      ..addUrgentWork((_) async {
        log.add('vista');
        return false;
      })
      ..addUrgentWork((_) async {
        log.add('janela');
        return false;
      }, ahead: true);
    await rig.untilTargetReady();
    await rig.driver.urgentOnly();
    expect(log, ['vista', 'janela']);
  });

  // No arremesso, o relatório da rolagem (um callback pós-quadro, como a
  // fatia urgente) refoca o agendador a cada quadro, enquanto a fatia
  // espera: a geração muda no meio dela. Com o livro completo, a janela à
  // frente ainda tem a vez (antes, o foco novo zerava o `_stepReady` e a
  // fase 4 da fatia era descartada como velha, quadro após quadro).
  test('rolagem com o livro completo: o focus de cada quadro, no meio da '
      'fatia, não tira a vez da janela à frente', () async {
    rig = await Rig.open(
      chapters: 2,
      config: const LayoutConfig(
        viewportWidth: 448,
        viewportHeight: 624,
        mode: ReadingMode.scroll,
      ),
      body: (spine) => '<p>${wordsForLines(400)}</p>',
    );
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    expect(rig.paginator.index.pageCountOf(0), greaterThan(5));
    const view = 2;
    final p = rig.paginator.positionOf(view);
    var moves = 0;
    void report() => rig.scheduler.focus(
      DocumentPosition(p.spineIndex, p.node, p.offset + moves++),
      wantPages: const [view],
      aheadPages: const [view + 1, view + 2, view + 3],
    );
    report();
    var ahead = 0;
    rig.scheduler
      // A pintura da vista em andamento; o relatório do quadro chega
      // durante a espera dela.
      ..addUrgentWork((_) async {
        await Future<void>.delayed(Duration.zero);
        report();
        return true;
      })
      ..addUrgentWork((_) async {
        ahead++;
        return true;
      }, ahead: true);
    await rig.driver.urgentUpTo(6);
    expect(moves, greaterThan(5), reason: 'controle: o foco andou');
    expect(ahead, greaterThan(0));
    expect(rig.scheduler.heldPages, hasLength(4));
  });

  // Ordem com o foco trocando no meio da fatia: a pintura da vista do foco
  // novo (fase 2) antes da janela dele (fase 4), na mesma fatia.
  test('rolagem com o livro completo: foco novo no meio da fatia pinta a '
      'vista nova antes da janela', () async {
    rig = await Rig.open(
      chapters: 2,
      config: const LayoutConfig(
        viewportWidth: 448,
        viewportHeight: 624,
        mode: ReadingMode.scroll,
      ),
      body: (spine) => '<p>${wordsForLines(400)}</p>',
    );
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    void focusAt(int view) => rig.scheduler.focus(
      rig.paginator.positionOf(view),
      wantPages: [view],
      aheadPages: [view + 1, view + 2],
    );
    focusAt(2);
    await rig.driver.urgentOnly();
    final log = <String>[];
    var moved = false;
    rig.scheduler
      ..addUrgentWork((_) async {
        log.add('vista');
        if (moved) return false;
        moved = true;
        // O relatório do quadro chega durante a espera da pintura, e a
        // vista nova ainda tem o que pintar.
        await Future<void>.delayed(Duration.zero);
        focusAt(3);
        return true;
      })
      ..addUrgentWork((_) async {
        log.add('janela');
        return false;
      }, ahead: true);
    await rig.driver.urgentUpTo(1);
    expect(moved, isTrue, reason: 'controle: o foco trocou na fatia');
    expect(log, ['vista', 'vista', 'janela']);
  });

  test('addBackgroundWork roda só em fatias de fundo', () async {
    rig = await Rig.open();
    var runs = 0;
    rig.scheduler.addBackgroundWork((_) async {
      runs++;
      return runs < 3;
    });
    await rig.driver.urgentOnly();
    expect(runs, 0);
    await rig.driver.drain();
    expect(runs, 3);
    expect(rig.driver.backgroundSlices, greaterThanOrEqualTo(3));
  });

  group('fatias fora do orçamento', () {
    test('trabalho síncrono além do orçamento conta em sliceOverruns e '
        'maxSliceMicros', () async {
      rig = await Rig.open(lines: 20);
      rig.scheduler.addUrgentWork((_) async {
        rig.clock.advance(6000);
        return false;
      });
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.pump();
      expect(rig.scheduler.sliceOverruns, 1);
      expect(rig.scheduler.maxSliceMicros, greaterThanOrEqualTo(6000));
    });

    test('o trecho em andamento quando o corpo termina conta: a última '
        'continuação síncrona além do orçamento', () async {
      rig = await Rig.open(lines: 20);
      rig.scheduler.addUrgentWork((_) async {
        await Future<void>.value();
        // Roda na continuação final: o corpo termina dentro dela.
        rig.clock.advance(6000);
        return false;
      });
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.pump();
      expect(rig.scheduler.sliceOverruns, 1);
      expect(rig.scheduler.maxSliceMicros, greaterThanOrEqualTo(6000));
    });

    test(
      'a 1ª fatia urgente (abertura do capítulo) conta o layout dela',
      () async {
        rig = await Rig.open();
        rig.scheduler.focus(const DocumentPosition(0, 0, 0));
        await rig.driver.urgentUpTo(1);
        final measured = rig.driver.urgentMicros.single;
        expect(measured, greaterThan(0));
        expect(rig.scheduler.maxSliceMicros, measured);
      },
    );

    test('a espera pelo worker não conta', () async {
      rig = await Rig.open();
      final hold = Completer<void>();
      rig.source.holdChapter[0] = hold;
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      final slice = rig.driver.pump();
      await pumpEventQueue();
      // O tempo passa fora da fatia (o worker trabalhando).
      rig.clock.advance(10000);
      hold.complete();
      await slice;
      expect(rig.driver.urgentMicros.single, greaterThan(10000));
      expect(rig.scheduler.sliceOverruns, 0);
      expect(rig.scheduler.maxSliceMicros, lessThanOrEqualTo(4000));
      await rig.driver.drain();
      expect(rig.scheduler.sliceOverruns, 0);
    });
  });

  test('changes emite com estimativa nova (start e calibração)', () async {
    rig = await Rig.open();
    final job = EstimateJob(
      source: rig.source,
      paginator: rig.paginator,
      measurer: rig.measurer,
      config: () => rig.paginator.config,
      fonts: () => const FontContext(),
      schedule: rig.scheduler.addIdleWork,
      onEstimate: rig.scheduler.estimatesChanged,
    );
    expect(rig.changes, 0);
    await job.start();
    expect(rig.changes, 1, reason: 'a primeira estimativa');
    await job.calibrationSlice(4000);
    expect(rig.changes, 2, reason: 'a calibração refez a estimativa');
    job.restart(recollectStats: false);
    expect(rig.changes, 3);
  });

  group('#37: changes emite quando o livro fica completo', () {
    /// Capítulos curtos (3 parágrafos de uma linha): a última página do
    /// último capítulo deixa a janela do alvo pronta, e o `FlowEnd` dele
    /// fica para o passo seguinte, que não acrescenta página.
    String short(int spine) =>
        [for (var i = 0; i < 3; i++) '<p>p $spine $i</p>'].join();

    /// Liga em [rig] o registro de `paginator.complete` a cada emissão.
    List<bool> record() {
      final seen = <bool>[];
      rig.scheduler.changes.listen((_) => seen.add(rig.paginator.complete));
      return seen;
    }

    test('fatia ociosa que só termina o último capítulo: emite com o livro '
        'completo', () async {
      rig = await Rig.open(chapters: 3, body: short);
      final seen = record();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.urgentOnly();
      expect(rig.scheduler.targetReady, isTrue);
      expect(rig.paginator.complete, isFalse, reason: 'o FlowEnd ficou');
      final length = rig.paginator.index.length;
      final before = seen.length;
      expect(before, greaterThan(0), reason: 'controle: o alvo emitiu');
      await rig.driver.idleOnly();
      expect(rig.paginator.complete, isTrue);
      expect(rig.paginator.index.length, length, reason: 'sem página nova');
      expect(seen.skip(before), [true]);
      // Nada mais a fazer: sem emissão repetida.
      await rig.driver.drain();
      expect(seen.length, before + 1);
    });

    test('foco que chega durante o passo urgente que termina o livro: emite '
        'com o livro completo na mesma fatia', () async {
      rig = await Rig.open(chapters: 3, body: short);
      final seen = record();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.urgentOnly();
      expect(rig.paginator.complete, isFalse, reason: 'o FlowEnd ficou');
      final length = rig.paginator.index.length;
      // Um foco novo (noutra página: na mesma, o passo pronto não é
      // rearmado) e, antes do passo da fatia, outro (o trabalho urgente o
      // pede): o passo roda numa geração velha.
      expect(length, greaterThan(1));
      final other = rig.paginator.positionOf(1);
      rig.scheduler.focus(other);
      var ran = false;
      rig.scheduler.addUrgentWork((_) async {
        if (!ran) rig.scheduler.focus(other);
        ran = true;
        return false;
      });
      final before = seen.length;
      await rig.driver.pump();
      expect(ran, isTrue);
      expect(rig.driver.idleSlices, 0, reason: 'só a fatia urgente rodou');
      expect(rig.paginator.complete, isTrue);
      expect(rig.paginator.index.length, length, reason: 'sem página nova');
      expect(seen.skip(before), contains(true));
    });

    test('livro de um capítulo curto: a última emissão vê o livro '
        'completo', () async {
      rig = await Rig.open(chapters: 1, body: short);
      final seen = record();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      expect(rig.paginator.complete, isTrue);
      expect(seen.last, isTrue, reason: '$seen');
    });

    test('rolagem contínua, capítulos curtos: a última emissão vê o livro '
        'completo', () async {
      rig = await Rig.open(
        chapters: 3,
        body: short,
        config: const LayoutConfig(
          viewportWidth: 448,
          viewportHeight: 624,
          mode: ReadingMode.scroll,
        ),
      );
      final seen = record();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      expect(rig.paginator.complete, isTrue);
      expect(seen.last, isTrue, reason: '$seen');
    });

    test('último capítulo longo: a última emissão vê o livro completo, '
        'uma vez só', () async {
      rig = await Rig.open(
        chapters: 3,
        body: (s) => s == 2
            ? [for (var i = 0; i < 200; i++) '<p>linha $i</p>'].join()
            : short(s),
      );
      final seen = record();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      expect(rig.paginator.complete, isTrue);
      expect(rig.paginator.index.pageCountOf(2), greaterThan(1));
      expect(seen.last, isTrue, reason: '$seen');
      expect(seen.where((c) => c), hasLength(1), reason: '$seen');
    });

    test('livro completo: nova drenagem não emite; novo foco emite (com '
        'complete)', () async {
      rig = await Rig.open(chapters: 3, body: short);
      final seen = record();
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      final n = seen.length;
      await rig.driver.drain();
      await rig.driver.pump(frames: 3);
      expect(seen, hasLength(n), reason: 'sem trabalho, sem emissão');
      // Controle positivo: o canal ainda emite.
      rig.scheduler.focus(const DocumentPosition(1, 0, 0));
      await rig.driver.drain();
      expect(seen.length, greaterThan(n));
      expect(seen.skip(n).every((c) => c), isTrue);
    });
  });

  // Task 6.2: o capítulo vizinho com prazo (ChapterDemand).
  group('demanda de capítulo', () {
    Future<void> openReady() async {
      rig = await Rig.open(chapters: 4, config: _scroll);
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.untilTargetReady();
      await rig.driver.urgentOnly();
      expect(rig.paginator.index.isStarted(3), isFalse);
    }

    for (final before in const [true, false]) {
      test('urgente ${before ? 'com' : 'sem'} beforeWindow: o capítulo '
          '${before ? 'antes' : 'depois'} da janela', () async {
        await openReady();
        final log = <bool>[];
        rig.scheduler
          ..addUrgentWork((_) async {
            log.add(rig.paginator.index.isStarted(3));
            return false;
          }, ahead: true)
          ..demandChapters([(spine: 3, urgent: true, beforeWindow: before)]);
        await rig.driver.urgentUpTo(3);
        // O que a janela viu: o capítulo já começado (ele antes) ou não.
        expect(log.first, before);
        expect(rig.paginator.index.isStarted(3), isTrue);
        // A janela do alvo não andou: o alvo e a memória continuam.
        expect(rig.paginator.memory.current, 0);
        await rig.driver.urgentOnly();
        expect(rig.paginator.index.isComplete(3), isTrue);
      });
    }

    // No arremesso, cada quadro foca uma faixa nova e o relatório dele chega
    // outra vez no meio da fatia. A espera da fatia não pode tirar a vez do
    // capítulo pedido: conta por fatias, sem tempo.
    for (final refocus in const [false, true]) {
      test('urgente, foco novo a cada quadro'
          '${refocus ? ' e outro na mesma faixa no meio da fatia' : ''}: o '
          'capítulo pedido começa na 1ª fatia', () async {
        rig = await Rig.open(
          chapters: 4,
          config: _scroll,
          body: (spine) => '<p>${wordsForLines(400)}</p>',
        );
        rig.scheduler.focus(const DocumentPosition(0, 0, 0));
        await rig.untilTargetReady();
        await rig.driver.urgentOnly();
        final index = rig.paginator.index;
        // O resto do capítulo na tela, que as fatias urgentes não montam.
        rig.scheduler.demandRest(0, urgent: false);
        for (var i = 0; i < 100 && !index.isComplete(0); i++) {
          await rig.driver.backgroundOnly();
        }
        rig.scheduler.demandRest(null, urgent: false);
        const frames = 5;
        // A janela do alvo não chega ao capítulo 3 em nenhum dos quadros.
        expect(index.isComplete(0), isTrue);
        expect(index.pageCountOf(0), greaterThan(frames + 4));
        expect(index.isStarted(3), isFalse);

        late DocumentPosition at;
        void report(int offset) => rig.scheduler.focus(
          DocumentPosition(at.spineIndex, at.node, at.offset + offset),
        );
        var reports = 0;
        // A pintura da vista em andamento: o relatório chega na espera dela.
        rig.scheduler.addUrgentWork((_) async {
          await Future<void>.delayed(Duration.zero);
          if (refocus) {
            report(1);
            reports++;
          }
          return true;
        });
        rig.scheduler.demandChapters([
          (spine: 3, urgent: true, beforeWindow: false),
        ]);
        var slices = 0;
        while (!index.isStarted(3) && slices < frames) {
          at = rig.paginator.positionOf(slices + 1);
          report(0);
          expect(rig.scheduler.targetReady, isFalse, reason: 'faixa nova');
          await rig.driver.urgentUpTo(1);
          slices++;
        }
        // Dois por fatia: com o foco trocado no meio dela, a fase 4 roda a
        // pintura da vista outra vez.
        if (refocus) expect(reports, 2 * slices, reason: 'controle');
        expect(index.isStarted(3), isTrue, reason: '$slices fatias sem ele');
        expect(slices, 1);
      });
    }

    // O foco (ou a repaginação) chega enquanto o `retarget` da fatia espera a
    // vez no paginador, ocupado com outra operação. O pronto dele só vale se
    // nada repaginou e o alvo segue na mesma página.
    for (final (name, accepted) in const [
      ('foco na mesma página', true),
      ('foco noutra página', false),
      ('foco noutro capítulo', false),
      ('vai a outra página e volta', true),
      ('invalidatePages', false),
      ('invalidatePages e foco na mesma página', false),
      ('dispose', false),
    ]) {
      test('retarget em espera, $name: o pronto dele '
          '${accepted ? 'vale' : 'não vale'}', () async {
        rig = await Rig.open(
          chapters: 4,
          config: _scroll,
          body: (spine) => '<p>${wordsForLines(400)}</p>',
        );
        final s = rig.scheduler;
        const pages = [1, 2, 3];
        s.focus(const DocumentPosition(0, 0, 0), wantPages: pages);
        await rig.untilTargetReady();
        await rig.driver.urgentOnly();
        final index = rig.paginator.index;
        expect(rig.paginator.complete, isFalse);
        expect(index.isStarted(3), isFalse);

        // O paginador fica ocupado com o capítulo 2, seguro.
        final hold = rig.source.holdChapter[2] = Completer<void>();
        final busy = rig.paginator.stepChapter(2, budgetMicros: 1);
        // O alvo e as páginas pedidas já estão presas: falta só o retarget.
        final at = rig.paginator.positionOf(1);
        final same = DocumentPosition(at.spineIndex, at.node, at.offset + 1);
        s
          ..focus(at, wantPages: pages)
          ..demandChapters([(spine: 3, urgent: true, beforeWindow: false)]);
        expect(s.targetReady, isFalse);
        final slice = rig.driver.urgentUpTo(1);
        await pumpEventQueue();
        expect(rig.driver.inFlight, 1, reason: 'controle: a fatia espera');

        switch (name) {
          case 'foco na mesma página':
            s.focus(same, wantPages: pages);
          case 'foco noutra página':
            s.focus(rig.paginator.positionOf(3), wantPages: pages);
          case 'foco noutro capítulo':
            s.focus(const DocumentPosition(2, 0, 0), wantPages: pages);
          case 'vai a outra página e volta':
            s
              ..focus(rig.paginator.positionOf(3), wantPages: pages)
              ..focus(same, wantPages: pages);
          case 'invalidatePages':
            s.invalidatePages();
          case 'invalidatePages e foco na mesma página':
            s
              ..invalidatePages()
              ..focus(same, wantPages: pages);
          case 'dispose':
            s.dispose();
        }
        final changes = rig.changes;
        hold.complete();
        await busy;
        await slice;
        if (accepted) {
          expect(s.targetReady, isTrue);
          expect(index.isStarted(3), isTrue, reason: 'a fase 4 teve a vez');
          return;
        }
        // O pronto aceito emitiria; e a fase 4 não roda por ele.
        expect(rig.changes, changes);
        expect(s.targetReady, isFalse);
        expect(index.isStarted(3), isFalse);
        if (name == 'dispose') return;
        // As fatias seguintes trabalham no pedido novo até o fim.
        await rig.driver.urgentOnly();
        expect(s.targetReady, isTrue);
        expect(index.isComplete(3), isTrue);
      });
    }

    // O mesmo no `step`, com o capítulo do alvo ainda por chegar.
    for (final (name, accepted) in const [
      ('foco na mesma página', true),
      ('foco noutro capítulo', false),
      ('invalidatePages', false),
    ]) {
      test('step em espera, $name: o pronto dele '
          '${accepted ? 'vale' : 'não vale'}', () async {
        rig = await Rig.open(
          chapters: 6,
          config: _scroll,
          body: (spine) => '<p>${wordsForLines(4)}</p>',
        );
        final s = rig.scheduler;
        final hold = rig.source.holdChapter[3] = Completer<void>();
        s.focus(const DocumentPosition(3, 0, 0));
        final slice = rig.driver.urgentUpTo(1);
        await pumpEventQueue();
        expect(rig.driver.inFlight, 1, reason: 'controle: a fatia espera');
        switch (name) {
          case 'foco na mesma página':
            s.focus(const DocumentPosition(3, 0, 1));
          case 'foco noutro capítulo':
            s.focus(const DocumentPosition(5, 0, 0));
          case 'invalidatePages':
            s.invalidatePages();
        }
        hold.complete();
        await slice;
        expect(
          rig.paginator.pageOf(const DocumentPosition(3, 0, 0)),
          isNotNull,
          reason: 'controle: o passo pôs o capítulo do alvo mirado',
        );
        final before = rig.changes;
        await rig.driver.urgentUpTo(1);
        // Com o pronto aceito, a fatia seguinte só prende a página do alvo;
        // sem ele, mira de novo e emite também o pronto.
        expect(rig.changes - before, accepted ? 1 : greaterThan(1));
        await rig.driver.urgentOnly();
        expect(s.targetReady, isTrue);
      });
    }

    // Sem página nenhuma, `pageOf` não responde: o pronto vale por ser o
    // mesmo alvo.
    test('livro sem páginas: o alvo fica pronto e as fatias acabam', () async {
      rig = await Rig.open(chapters: 2, config: _scroll, body: (_) => '');
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.urgentUpTo(20);
      expect(rig.paginator.index.length, 0, reason: 'controle');
      expect(rig.scheduler.targetReady, isTrue);
      expect(rig.driver.hasUrgent, isFalse);
    });

    test('de fundo: só em fatias de fundo, nenhuma urgente', () async {
      await openReady();
      rig.scheduler.demandChapters([
        (spine: 3, urgent: false, beforeWindow: false),
      ]);
      expect(rig.driver.hasUrgent, isFalse, reason: 'nenhum quadro pedido');
      await rig.driver.urgentOnly();
      expect(rig.paginator.index.isStarted(3), isFalse);
      final idle = rig.driver.idleSlices;
      await rig.driver.backgroundOnly(slices: 10000);
      expect(rig.paginator.index.isComplete(3), isTrue);
      expect(rig.driver.idleSlices, idle, reason: 'sem o ocioso');
      expect(rig.driver.hasBackground, isFalse, reason: 'parou ao completar');
      expect(
        rig.driver.backgroundMicros.every((m) => m <= 8000),
        isTrue,
        reason: '${rig.driver.backgroundMicros}',
      );
    });

    test('demanda que cai solta o capítulo', () async {
      await openReady();
      rig.scheduler.demandChapters([
        (spine: 3, urgent: true, beforeWindow: false),
      ]);
      expect(rig.scheduler.debugDemands, hasLength(1));
      await rig.driver.urgentUpTo(1);
      expect(rig.paginator.index.isStarted(3), isTrue);
      expect(rig.paginator.index.isComplete(3), isFalse);
      expect(rig.paginator.debugKeptChapters, {3});
      // Controle: com a demanda de pé, o passo do alvo não o descarta.
      await rig.paginator.retarget(const DocumentPosition(0, 0, 0));
      expect(rig.paginator.index.isStarted(3), isTrue);
      rig.scheduler.demandChapters(const []);
      expect(rig.scheduler.debugDemands, isEmpty);
      expect(rig.paginator.debugKeptChapters, isEmpty);
      await rig.paginator.retarget(const DocumentPosition(0, 0, 0));
      expect(rig.paginator.index.isStarted(3), isFalse);
    });

    test('source.focus inclui os capítulos pedidos', () async {
      await openReady();
      rig.scheduler.demandChapters([
        (spine: 3, urgent: false, beforeWindow: false),
      ]);
      expect(rig.source.focusCalls.last, contains(3));
      rig.scheduler.focus(const DocumentPosition(0, 0, 1));
      expect(rig.source.focusCalls.last, contains(3));
      expect(rig.scheduler.priorityOf(3), ChapterPriority.prefetch);
      rig.scheduler.demandChapters(const []);
      expect(rig.source.focusCalls.last, isNot(contains(3)));
    });

    test('dispose zera as demandas', () async {
      await openReady();
      rig.scheduler.demandChapters([
        (spine: 3, urgent: true, beforeWindow: false),
      ]);
      rig.scheduler.dispose();
      expect(rig.scheduler.debugDemands, isEmpty);
      expect(rig.paginator.debugKeptChapters, isEmpty);
    });
  });

  // Rolagem que publica em partes: o resto do capítulo na tela.
  group('rolagem em partes', () {
    String paragraphs(int n) => '<p>${wordsForLines(1)}</p>' * n;

    Future<void> open(List<int> sizes, {LayoutConfig config = _scroll}) async {
      rig = await Rig.open(
        chapters: sizes.length,
        config: config,
        body: (s) => paragraphs(sizes[s]),
      );
    }

    test(
      'alvo no começo: o anterior não atrasa o alvo; depois os dois '
      'crescem a cada par de fatias de fundo, e o do alvo acaba antes',
      () async {
        Future<int> chars(int previous) async {
          await open([previous, 800, 5]);
          rig.scheduler.focus(const DocumentPosition(1, 0, 0));
          await rig.untilTargetReady();
          return rig.clock.elapsedMicros;
        }

        final short = await chars(5);
        await rig.close();
        expect(await chars(3000), short);

        final index = rig.paginator.index;
        expect(index.isComplete(1), isFalse);
        final idle = rig.driver.idleSlices;
        rig.scheduler
          ..demandChapters([(spine: 0, urgent: false, beforeWindow: false)])
          ..demandRest(1, urgent: false);
        while (!index.isComplete(1)) {
          final before = (index.pageCountOf(0), index.pageCountOf(1));
          await rig.driver.backgroundOnly(slices: 2);
          expect(index.pageCountOf(1), greaterThan(before.$2));
          // As duas primeiras telas ainda não publicam.
          if (before.$1 > 0) {
            expect(index.pageCountOf(0), greaterThan(before.$1));
          }
        }
        expect(index.isStarted(0), isTrue);
        expect(index.pageCountOf(0), greaterThan(0));
        expect(index.isComplete(0), isFalse);
        expect(rig.driver.idleSlices, idle);
        // O anterior segue até o fim com todas as fatias de fundo.
        while (rig.driver.hasBackground) {
          await rig.driver.backgroundOnly();
        }
        expect(index.isComplete(0), isTrue);
      },
    );

    test('sem vizinho pedido, as fatias de fundo completam o capítulo sem '
        'fatia ociosa', () async {
      await open([800, 800]);
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.untilTargetReady();
      await rig.driver.urgentOnly();
      final index = rig.paginator.index;
      final idle = rig.driver.idleSlices;
      rig.scheduler.demandRest(0, urgent: false);
      expect(rig.driver.hasUrgent, isFalse);
      while (rig.driver.hasBackground) {
        final before = index.pageCountOf(0);
        await rig.driver.backgroundOnly();
        expect(index.pageCountOf(0), greaterThan(before));
      }
      expect(index.isComplete(0), isTrue);
      expect(index.isStarted(1), isFalse);
      expect(rig.driver.idleSlices, idle);
    });

    test('resto urgente: antes do vizinho urgente; sem urgência, o vizinho '
        'começa na 1ª fatia', () async {
      for (final urgent in const [true, false]) {
        await open([800, 800, 5]);
        rig.scheduler.focus(const DocumentPosition(0, 0, 0));
        await rig.untilTargetReady();
        await rig.driver.urgentOnly();
        final index = rig.paginator.index;
        final before = index.pageCountOf(0);
        rig.scheduler
          ..demandRest(0, urgent: urgent)
          ..demandChapters([(spine: 1, urgent: true, beforeWindow: true)]);
        await rig.driver.urgentUpTo(1);
        // No resto do orçamento, o vizinho ainda pode ser carregado.
        if (urgent) {
          expect(index.pageCountOf(1), 0);
        } else {
          expect(index.isStarted(1), isTrue);
        }
        expect(index.pageCountOf(0) > before, urgent);
        if (urgent) await rig.close();
      }
    });

    test('resto urgente com outro capítulo na tela sem faixa: alternam até '
        'ele ter a primeira; depois, só o resto', () async {
      await open([800, 800, 5]);
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.untilTargetReady();
      await rig.driver.urgentOnly();
      final index = rig.paginator.index;
      rig.scheduler.demandRest(0, urgent: true, beside: 1);
      var slices = 0;
      while (index.pageCountOf(1) == 0) {
        final before = index.pageCountOf(0);
        await rig.driver.urgentUpTo(2);
        slices += 2;
        expect(index.pageCountOf(0), greaterThan(before));
      }
      expect(slices, lessThanOrEqualTo(4));
      final first = index.pageCountOf(1);
      await rig.driver.urgentOnly();
      expect(index.isComplete(0), isTrue);
      expect(index.pageCountOf(1), first);
    });

    test('com a janela pronta, a fase urgente não adianta o livro; a ociosa '
        'o termina, a partir do capítulo do alvo', () async {
      await open([300, 300, 300]);
      rig.scheduler.focus(const DocumentPosition(1, 0, 0));
      await rig.untilTargetReady();
      final index = rig.paginator.index;
      final pages = index.length;
      rig.scheduler.focus(rig.paginator.positionOf(1));
      await rig.driver.urgentOnly();
      expect(index.length, pages);
      while (!index.isComplete(1)) {
        expect(index.isStarted(0), isFalse);
        await rig.driver.idleOnly();
      }
      await rig.driver.drain();
      expect(rig.paginator.complete, isTrue);
      expect(rig.driver.hasIdle, isFalse);
      expect(rig.driver.hasUrgent, isFalse);
    });

    test('dois vizinhos pedidos não largam o capítulo com faixa na tela, '
        'que também não é o do alvo', () async {
      await open([5, 800, 800, 800, 5]);
      final index = rig.paginator.index;
      rig.scheduler.focus(const DocumentPosition(1, 0, 0));
      await rig.untilTargetReady();
      final shown = index.firstPageOfChapter(1) + 1;
      rig.scheduler
        ..demandRest(1, urgent: false)
        ..demandChapters([
          (spine: 2, urgent: false, beforeWindow: false),
          (spine: 0, urgent: false, beforeWindow: false),
        ]);
      await rig.driver.backgroundOnly(slices: 4);
      final count = index.pageCountOf(1);
      // O alvo passa ao 2; o 1 ainda aparece no alto da tela.
      rig.scheduler
        ..focus(const DocumentPosition(2, 0, 0), wantPages: [shown])
        ..demandRest(2, urgent: false)
        ..demandChapters([
          (spine: 3, urgent: false, beforeWindow: false),
          (spine: 1, urgent: false, beforeWindow: false),
        ]);
      await rig.untilTargetReady();
      await rig.driver.urgentOnly();
      expect(index.pageCountOf(1), greaterThanOrEqualTo(count));
      rig.scheduler.demandChapters([
        (spine: 3, urgent: false, beforeWindow: false),
        (spine: 0, urgent: false, beforeWindow: false),
      ]);
      await rig.untilTargetReady();
      await rig.driver.backgroundOnly(slices: 4);
      expect(index.pageCountOf(1), greaterThanOrEqualTo(count));
      expect(rig.scheduler.readyPage(shown), isNotNull);
    });

    test('demandRest(null) e dispose param o fundo', () async {
      await open([800, 5]);
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.untilTargetReady();
      rig.scheduler
        ..demandRest(0, urgent: false)
        ..demandRest(null, urgent: false);
      final pages = rig.paginator.index.length;
      await rig.driver.backgroundOnly(slices: 5);
      expect(rig.paginator.index.length, pages);
      expect(rig.driver.hasBackground, isFalse);
    });

    test(
      'modo de páginas (controle): a janela tem a página anterior',
      () async {
        await open([20, 800], config: kRigConfig);
        rig.scheduler.focus(const DocumentPosition(1, 0, 0));
        await rig.untilTargetReady();
        expect(rig.paginator.index.isComplete(0), isTrue);
      },
    );
  });
}

const LayoutConfig _scroll = LayoutConfig(
  viewportWidth: 448,
  viewportHeight: 624,
  mode: ReadingMode.scroll,
);
