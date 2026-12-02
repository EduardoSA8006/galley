import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/estimate_job.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

import '../../../support/scheduler_rig.dart';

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

  test('worker que morre duas vezes: a falha fatal chega ao onFatal e o '
      'agendamento termina', () async {
    rig = await Rig.open(lines: 20);
    rig.inner.crashForTest(duringRequest: true);
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.pump();
    rig.inner.crashForTest(duringRequest: true);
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
}
