import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/data/scheduler_frame_driver.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

void main() {
  testWidgets('urgente: uma fatia por quadro, até completar com false', (
    tester,
  ) async {
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    var runs = 0;
    driver.urgent((_) async => ++runs < 3);
    expect(SchedulerBinding.instance.hasScheduledFrame, isTrue);
    expect(runs, 0);
    await tester.pump();
    expect(runs, 1);
    await tester.pump();
    expect(runs, 2);
    await tester.pump();
    expect(runs, 3);
    await tester.pump();
    await tester.pump();
    expect(runs, 3);
    expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
  });

  testWidgets('ociosa: roda sem quadro novo', (tester) async {
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    var runs = 0;
    driver.idle((_) async => ++runs < 3);
    expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
    await tester.idle();
    expect(runs, 3);
    expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
  });

  testWidgets('uma fatia por vez: a seguinte espera o Future da anterior', (
    tester,
  ) async {
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    final gate = Completer<void>();
    var running = 0;
    var maxRunning = 0;
    var runs = 0;
    Future<bool> work(int _) async {
      runs++;
      running++;
      if (running > maxRunning) maxRunning = running;
      if (runs == 1) await gate.future;
      running--;
      return runs < 3;
    }

    driver.urgent(work);
    await tester.pump();
    expect(runs, 1);
    // Outra fila e outros quadros enquanto a primeira fatia espera.
    driver.idle(work);
    await tester.pump();
    await tester.idle();
    await tester.pump();
    expect(runs, 1);
    gate.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.idle();
    expect(maxRunning, 1);
    expect(runs, greaterThanOrEqualTo(3));
  });

  testWidgets('orçamento: min(4.000, 40% do quadro) pela refreshRate', (
    tester,
  ) async {
    addTearDown(tester.view.display.resetRefreshRate);
    final budgets = <int>[];
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    tester.view.display.refreshRate = 120;
    driver.urgent((b) async {
      budgets.add(b);
      return false;
    });
    await tester.pump();
    tester.view.display.refreshRate = 60;
    driver.urgent((b) async {
      budgets.add(b);
      return false;
    });
    await tester.pump();
    expect(budgets, [3333, kFrameBudgetMicros]);
  });

  testWidgets('cancel: nenhuma fatia nova', (tester) async {
    final driver = SchedulerFrameDriver();
    var runs = 0;
    driver
      ..urgent((_) async => ++runs < 10)
      ..idle((_) async => ++runs < 10)
      ..cancel();
    await tester.pump();
    await tester.idle();
    expect(runs, 0);
  });

  test('budgetFor: taxas degeneradas caem em kFrameBudgetMicros', () {
    expect(SchedulerFrameDriver.budgetFor(120), 3333);
    expect(SchedulerFrameDriver.budgetFor(60), kFrameBudgetMicros);
    expect(SchedulerFrameDriver.budgetFor(0), kFrameBudgetMicros);
    expect(SchedulerFrameDriver.budgetFor(double.nan), kFrameBudgetMicros);
    expect(SchedulerFrameDriver.budgetFor(-1), kFrameBudgetMicros);
    expect(SchedulerFrameDriver.budgetFor(double.infinity), kFrameBudgetMicros);
    expect(SchedulerFrameDriver.budgetFor(1000), 400);
  });

  testWidgets('throw síncrono numa fatia não trava o driver', (tester) async {
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    driver.urgent((_) => throw StateError('síncrono'));
    await tester.pump();
    expect(tester.takeException(), isA<StateError>());
    var runs = 0;
    driver.urgent((_) async => ++runs < 1);
    await tester.pump();
    expect(runs, 1);
  });

  testWidgets('ociosa cede a um quadro já pedido e volta depois dele', (
    tester,
  ) async {
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    var runs = 0;
    SchedulerBinding.instance.scheduleFrame();
    driver.idle((_) async => ++runs < 2);
    await tester.idle();
    expect(runs, 0, reason: 'quadro a caminho: cede');
    await tester.pump();
    await tester.idle();
    expect(runs, 2);
  });
}
