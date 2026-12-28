import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/data/scheduler_frame_driver.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';

import '../../../support/spin_guard.dart';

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

  // Sem `pump`/`idle` depois do `cancel`: drená-los escondia o timer da
  // ociosa que sobrevivia ao cancel (#36).
  testWidgets('cancel: a ociosa agendada não deixa timer pendente (#36)', (
    tester,
  ) async {
    final driver = SchedulerFrameDriver();
    var ran = false;
    driver.idle((_) async {
      ran = true;
      return false;
    });
    driver.cancel();
    expect(ran, isFalse);
    // O teste só termina limpo se não restou timer (invariante do flutter_test).
  });

  testWidgets('cancel: a ociosa que cedeu ao quadro não roda depois (#36)', (
    tester,
  ) async {
    final driver = SchedulerFrameDriver();
    var ran = false;
    // Um quadro pedido faz a ociosa ceder e esperar o pós-quadro.
    SchedulerBinding.instance.scheduleFrame();
    driver.idle((_) async {
      ran = true;
      return false;
    });
    await tester.idle();
    expect(ran, isFalse);
    driver.cancel();
    await tester.pump();
    await tester.idle();
    expect(ran, isFalse);
  });

  testWidgets('idle depois de cancel agenda de novo (#36)', (tester) async {
    final driver = SchedulerFrameDriver();
    addTearDown(driver.cancel);
    var runs = 0;
    driver.idle((_) async => ++runs < 10);
    driver.cancel();
    driver.idle((_) async => ++runs < 3);
    await tester.idle();
    expect(runs, 3);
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

  // Defeito 4 (vitrine da landing): com um callback de quadro pendente
  // (`transientCallbackCount > 0`: um `Ticker`, ou o `LayoutBuilder` que
  // adia a reconstrução pedida fora do quadro), a estratégia padrão do
  // Flutter recusa tarefas `Priority.idle`, e a fila de tarefas do
  // `SchedulerBinding` volta a tentar com `Timer.run` até o próximo quadro.
  // No app é um laço ocupado; no relógio falso, `pump` nunca volta.
  group('ociosa com callback de quadro pendente', () {
    testWidgets(
      'setState sob LayoutBuilder numa fatia ociosa: sem laço, uma fatia '
      'por quadro até acabar',
      (tester) async {
        final spin = SpinGuard();
        final counter = GlobalKey<_CounterState>();
        await tester.pumpWidget(
          LayoutBuilder(builder: (_, _) => _Counter(key: counter)),
        );
        final driver = SchedulerFrameDriver();
        addTearDown(driver.cancel);
        var runs = 0;
        driver.idle((_) async {
          runs++;
          counter.currentState!.bump();
          return runs < 3;
        });
        await tester.pump(const Duration(milliseconds: 16));
        expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
        expect(runs, 1, reason: 'a fatia pediu quadro: a seguinte espera');
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        expect(runs, 3);
        expect(
          counter.currentState!.builds,
          1 + 3,
          reason: 'a inicial e uma por fatia',
        );
        expect(spin.refusals, lessThan(kSpinCap));
      },
    );

    testWidgets('callback de quadro pendente: espera o quadro e segue', (
      tester,
    ) async {
      final spin = SpinGuard();
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var runs = 0;
      SchedulerBinding.instance.scheduleFrameCallback((_) {});
      driver.idle((_) async => ++runs < 2);
      await tester.pump(const Duration(milliseconds: 16));
      expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
      await tester.idle();
      expect(runs, 2, reason: 'depois do quadro, a ociosa volta');
      expect(spin.refusals, lessThan(kSpinCap));
    });

    // #51: um callback registrado com `scheduleNewFrame: false` (o
    // flutter_riverpod 3.2/3.3, o `OverlayPortal`) deixa
    // `transientCallbackCount > 0` sem quadro pedido. A estratégia padrão
    // recusa a ociosa e nenhum quadro vem limpar o callback: a ociosa
    // tentava de novo a cada 16 ms, para sempre, sem rodar.
    testWidgets('callback pendente sem quadro pedido: a ociosa roda, sem '
        'pedir quadro nem tentar de novo a cada 16 ms (#51)', (tester) async {
      final spin = SpinGuard();
      final binding = SchedulerBinding.instance;
      final id = binding.scheduleFrameCallback((_) {}, scheduleNewFrame: false);
      addTearDown(() => binding.cancelFrameCallbackWithId(id));
      expect(binding.transientCallbackCount, 1);
      expect(binding.hasScheduledFrame, isFalse);
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var runs = 0;
      driver.idle((_) async => ++runs < 3);
      await tester.idle();
      expect(runs, 3, reason: 'nenhum quadro a disputar: a ociosa roda');
      expect(spin.refusals, 3, reason: 'uma consulta por fatia, sem retry');
      expect(binding.hasScheduledFrame, isFalse, reason: 'sem pedir quadro');
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(runs, 3);
      expect(spin.refusals, 3, reason: 'terminada a ociosa, nada sonda');
    });

    testWidgets('callback pendente sem quadro pedido: cancel no meio da '
        'fatia descarta o resto (#51)', (tester) async {
      final spin = SpinGuard();
      final binding = SchedulerBinding.instance;
      final id = binding.scheduleFrameCallback((_) {}, scheduleNewFrame: false);
      addTearDown(() => binding.cancelFrameCallbackWithId(id));
      final driver = SchedulerFrameDriver();
      final gate = Completer<void>();
      var runs = 0;
      driver.idle((_) async {
        runs++;
        await gate.future;
        return true;
      });
      await tester.idle();
      expect(runs, 1, reason: 'controle: a ociosa começou por esse ramo');
      driver.cancel();
      gate.complete();
      // O teste falha sozinho se um timer ficar pendente no fim.
      await tester.pump(const Duration(milliseconds: 100));
      expect(runs, 1);
      expect(spin.refusals, 1);
    });

    testWidgets('callback sem quadro pedido e animação em curso: a ociosa '
        'continua cedendo à animação (#51)', (tester) async {
      final spin = SpinGuard();
      final binding = SchedulerBinding.instance;
      final id = binding.scheduleFrameCallback((_) {}, scheduleNewFrame: false);
      addTearDown(() => binding.cancelFrameCallbackWithId(id));
      final ticker = Ticker((_) {});
      addTearDown(ticker.dispose);
      unawaited(ticker.start());
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var runs = 0;
      driver.idle((_) async => ++runs < 2);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(runs, 0, reason: 'a animação tem a vez');
      ticker.stop();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.idle();
      expect(runs, 2, reason: 'controle: sem a animação, a ociosa roda');
      expect(spin.refusals, lessThan(kSpinCap));
    });

    testWidgets('animação em curso: nenhuma fatia ociosa nem laço; volta '
        'depois dela', (tester) async {
      final spin = SpinGuard();
      final ticker = Ticker((_) {});
      addTearDown(ticker.dispose);
      unawaited(ticker.start());
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var runs = 0;
      driver.idle((_) async => ++runs < 2);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(runs, 0, reason: 'a animação tem a vez');
      expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
      ticker.stop();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.idle();
      expect(runs, 2);
    });

    testWidgets(
      'estratégia do app que recusa sem quadro pedido: tenta de novo com '
      'espera, não a tempo zero',
      (tester) async {
        var allow = false;
        var asked = 0;
        final binding = SchedulerBinding.instance;
        binding.schedulingStrategy =
            ({required int priority, required SchedulerBinding scheduler}) {
              if (priority >= Priority.animation.value || allow) return true;
              // Corta o laço de hoje (senão `pump` não volta).
              return ++asked >= kSpinCap;
            };
        addTearDown(
          () => binding.schedulingStrategy = defaultSchedulingStrategy,
        );
        final driver = SchedulerFrameDriver();
        addTearDown(driver.cancel);
        var runs = 0;
        driver.idle((_) async => ++runs < 2);
        await tester.pump(const Duration(milliseconds: 100));
        expect(binding.hasScheduledFrame, isFalse);
        expect(runs, 0);
        expect(asked, lessThan(20), reason: 'tentativas com espera');
        allow = true;
        await tester.pump(const Duration(milliseconds: 100));
        expect(runs, 2);
      },
    );

    testWidgets('cancel durante a espera do quadro: nada roda depois', (
      tester,
    ) async {
      final spin = SpinGuard();
      final driver = SchedulerFrameDriver();
      var runs = 0;
      SchedulerBinding.instance.scheduleFrameCallback((_) {});
      driver.idle((_) async => ++runs < 5);
      await tester.pump(const Duration(milliseconds: 16));
      driver.cancel();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.idle();
      expect(runs, 0);
      expect(spin.refusals, lessThan(kSpinCap));
    });

    testWidgets('cancel durante a espera por estratégia: nenhum timer fica', (
      tester,
    ) async {
      final binding = SchedulerBinding.instance;
      var asked = 0;
      binding.schedulingStrategy = ({
        required int priority,
        required SchedulerBinding scheduler,
      }) => priority >= Priority.animation.value || ++asked >= kSpinCap;
      addTearDown(() => binding.schedulingStrategy = defaultSchedulingStrategy);
      final driver = SchedulerFrameDriver();
      var runs = 0;
      driver.idle((_) async => ++runs < 5);
      await tester.pump(const Duration(milliseconds: 40));
      driver.cancel();
      // O teste falha sozinho se um timer ficar pendente no fim.
      binding.schedulingStrategy = defaultSchedulingStrategy;
      await tester.pump(const Duration(milliseconds: 100));
      expect(runs, 0);
    });

    testWidgets('urgente chega enquanto a ociosa espera o quadro: a urgente '
        'roda no quadro e a ociosa depois', (tester) async {
      final spin = SpinGuard();
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      final order = <String>[];
      SchedulerBinding.instance.scheduleFrameCallback((_) {});
      driver.idle((_) async {
        order.add('ociosa');
        return false;
      });
      await tester.idle();
      driver.urgent((_) async {
        order.add('urgente');
        return false;
      });
      await tester.pump(const Duration(milliseconds: 16));
      await tester.idle();
      expect(order, ['urgente', 'ociosa']);
      expect(spin.refusals, lessThan(kSpinCap));
    });

    testWidgets('fatia que espera um Future (o worker) enquanto um quadro '
        'é pedido: a seguinte espera o quadro, sem laço', (tester) async {
      final spin = SpinGuard();
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      final gate = Completer<void>();
      var runs = 0;
      driver.idle((_) async {
        runs++;
        if (runs == 1) await gate.future;
        return runs < 3;
      });
      await tester.idle();
      expect(runs, 1);
      SchedulerBinding.instance.scheduleFrameCallback((_) {});
      gate.complete();
      await tester.idle();
      expect(spin.refusals, lessThan(kSpinCap), reason: 'laço na fila');
      expect(runs, 1, reason: 'quadro pendente: a seguinte espera');
      await tester.pump(const Duration(milliseconds: 16));
      await tester.idle();
      expect(runs, 3);
    });

    testWidgets('binding travado (aquecimento, reassemble): a ociosa espera '
        'o destravamento', (tester) async {
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      final release = Completer<void>();
      // O `lockEvents` do `scheduleWarmUpFrame` e do `reassemble`.
      // ignore: invalid_use_of_protected_member
      final locked = tester.binding.lockEvents(() => release.future);
      var runs = 0;
      driver.idle((_) async => ++runs < 2);
      await tester.idle();
      await tester.pump(const Duration(milliseconds: 50));
      expect(runs, 0, reason: 'binding travado: nenhuma fatia');
      release.complete();
      await locked;
      await tester.pump(const Duration(milliseconds: 50));
      await tester.idle();
      expect(runs, 2);
    });

    testWidgets('app oculto com Ticker vivo (estratégia padrão): a ociosa '
        'espera os quadros voltarem, sem tentar a cada 16 ms', (tester) async {
      final spin = SpinGuard();
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(binding.framesEnabled, isFalse);
      final ticker = Ticker((_) {});
      addTearDown(ticker.dispose);
      unawaited(ticker.start());
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var runs = 0;
      driver.idle((_) async => ++runs < 2);
      await tester.idle();
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(runs, 0, reason: 'Ticker vivo: a ociosa não roda');
      expect(spin.refusals, lessThan(5), reason: 'sem sondar a 60 Hz');
      ticker.stop();
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.idle();
      expect(runs, 2, reason: 'quadros de volta: a ociosa retoma');
    });

    testWidgets('terminada a ociosa, nada fica agendado', (tester) async {
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var runs = 0;
      driver.idle((_) async => ++runs < 2);
      await tester.idle();
      expect(runs, 2);
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(runs, 2);
    });
  });

  // Faixa de fundo (fluidez da rolagem, Task 2.1): nunca pede quadro; com
  // quadro a caminho, uma fatia logo depois dele se nesse quadro não rodou
  // urgente; sem quadro, por `Timer`, como a ociosa.
  group('fundo', () {
    testWidgets('com um Ticker pedindo quadro, uma fatia por quadro, sem '
        'scheduleFrame; a ociosa fica parada', (tester) async {
      final ticker = Ticker((_) {});
      addTearDown(ticker.dispose);
      unawaited(ticker.start());
      var fundo = 0;
      var ociosa = 0;
      final driver = SchedulerFrameDriver()
        ..background((_) async {
          fundo++;
          return true;
        })
        ..idle((_) async {
          ociosa++;
          return true;
        });
      addTearDown(driver.cancel);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(fundo, inInclusiveRange(19, 21));
      expect(ociosa, 0, reason: 'com fundo registrado, a ociosa espera');
      ticker.stop();
      driver.cancel();
    });

    testWidgets('sem quadro a caminho, roda por Timer e não pede quadro', (
      tester,
    ) async {
      var fundo = 0;
      final driver = SchedulerFrameDriver()
        ..background((_) async => ++fundo < 5);
      addTearDown(driver.cancel);
      expect(tester.binding.hasScheduledFrame, isFalse);
      for (var i = 0; i < 10; i++) {
        await tester.idle();
        expect(tester.binding.hasScheduledFrame, isFalse);
      }
      expect(fundo, 5, reason: 'controle: as fatias rodaram');
    });

    testWidgets('urgente tem a vez; nenhum quadro roda urgente e fundo', (
      tester,
    ) async {
      final ticker = Ticker((_) {});
      addTearDown(ticker.dispose);
      unawaited(ticker.start());
      final log = <(Duration, String)>[];
      Duration stamp() => SchedulerBinding.instance.currentFrameTimeStamp;
      var u = 0;
      var f = 0;
      // O fundo é registrado antes: o callback dele vem antes do da urgente
      // no 1º quadro, e mesmo assim cede.
      final driver = SchedulerFrameDriver()
        ..background((_) async {
          log.add((stamp(), 'f'));
          return ++f < 3;
        })
        ..urgent((_) async {
          log.add((stamp(), 'u'));
          return ++u < 5;
        });
      addTearDown(driver.cancel);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final kinds = [for (final (_, k) in log) k];
      expect(kinds, ['u', 'u', 'u', 'u', 'u', 'f', 'f', 'f']);
      final stamps = [for (final (s, _) in log) s];
      expect(
        stamps.toSet().length,
        stamps.length,
        reason: 'uma fatia por quadro: nenhum carimbo com u e f',
      );
      ticker.stop();
    });

    testWidgets('app oculto com callback de quadro pendente: espera sem '
        'Timer em laço e volta com os quadros', (tester) async {
      final spin = SpinGuard();
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(binding.framesEnabled, isFalse);
      final ticker = Ticker((_) {});
      addTearDown(ticker.dispose);
      unawaited(ticker.start());
      var fundo = 0;
      late final SchedulerFrameDriver driver;
      final timers = _countTimers(() {
        driver = SchedulerFrameDriver()
          ..background((_) async {
            fundo++;
            return true;
          });
      });
      addTearDown(driver.cancel);
      await tester.idle();
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(fundo, 0, reason: 'quadros desligados com Ticker vivo');
      expect(timers.count, lessThan(5), reason: 'sem Timer em laço');
      expect(spin.refusals, lessThan(5), reason: 'sem sondar a estratégia');
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(fundo, greaterThan(0), reason: 'quadros de volta: o fundo anda');
      ticker.stop();
      driver.cancel();
    });

    testWidgets('app oculto sem callback de quadro pendente: roda por Timer', (
      tester,
    ) async {
      final binding = tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      addTearDown(
        () => binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      var fundo = 0;
      final driver = SchedulerFrameDriver()
        ..background((_) async => ++fundo < 3);
      addTearDown(driver.cancel);
      await tester.idle();
      expect(fundo, 3);
      expect(binding.hasScheduledFrame, isFalse);
    });

    testWidgets('binding travado: o fundo espera o destravamento', (
      tester,
    ) async {
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      final release = Completer<void>();
      // ignore: invalid_use_of_protected_member
      final locked = tester.binding.lockEvents(() => release.future);
      var fundo = 0;
      driver.background((_) async => ++fundo < 2);
      await tester.idle();
      await tester.binding.delayed(const Duration(milliseconds: 50));
      expect(fundo, 0, reason: 'binding travado: nenhuma fatia');
      release.complete();
      await locked;
      await tester.binding.delayed(const Duration(milliseconds: 50));
      await tester.idle();
      expect(fundo, 2);
    });

    testWidgets('cancel esquece o fundo; background depois agenda de novo', (
      tester,
    ) async {
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      var fundo = 0;
      driver
        ..background((_) async => ++fundo < 3)
        ..cancel();
      await tester.idle();
      await tester.pump(const Duration(milliseconds: 16));
      expect(fundo, 0);
      driver.background((_) async => ++fundo < 3);
      await tester.idle();
      expect(fundo, 3);
    });

    testWidgets('a ociosa roda depois que o fundo acaba', (tester) async {
      final order = <String>[];
      var f = 0;
      var o = 0;
      final driver = SchedulerFrameDriver()
        ..idle((_) async {
          order.add('o');
          return ++o < 2;
        })
        ..background((_) async {
          order.add('f');
          return ++f < 2;
        });
      addTearDown(driver.cancel);
      await tester.idle();
      expect(order, ['f', 'f', 'o', 'o']);
    });
  });

  // Num Galaxy A13 sem toque na tela, os quadros de uma animação saíam a cada
  // ~380 ms: com uma fatia por quadro, um salto para o fim de um capítulo
  // longo não terminava.
  group('quadro pedido que demora', () {
    /// [seconds] segundos com um `Ticker` do app e um quadro a cada [every].
    Future<void> animate(
      WidgetTester tester, {
      required Duration every,
      int seconds = 2,
    }) async {
      final binding = tester.binding as AutomatedTestWidgetsFlutterBinding;
      final frames =
          Duration(seconds: seconds).inMicroseconds ~/ every.inMicroseconds;
      for (var i = 0; i < frames; i++) {
        await binding.delayed(every);
        await tester.pump();
      }
    }

    /// [body] com a animação do app em curso.
    void testAnimated(String name, Future<void> Function(WidgetTester) body) {
      testWidgets(name, (tester) async {
        final ticker = tester.createTicker((_) {});
        unawaited(ticker.start());
        await tester.pump();
        try {
          await body(tester);
        } finally {
          ticker.dispose();
        }
      });
    }

    for (final lane in ['urgente', 'fundo']) {
      SchedulerFrameDriver running(void Function() onRun) {
        final driver = SchedulerFrameDriver();
        addTearDown(driver.cancel);
        Future<bool> work(int _) async {
          onRun();
          return true;
        }

        lane == 'urgente' ? driver.urgent(work) : driver.background(work);
        return driver;
      }

      testAnimated('$lane: anda entre os quadros', (tester) async {
        var runs = 0;
        final driver = running(() => runs++);
        await animate(tester, every: const Duration(milliseconds: 380));
        // Metade do ritmo de 60 quadros por segundo, no mínimo.
        expect(runs, greaterThanOrEqualTo(60));
        // E nunca mais que ele: sobra tempo para o toque e o quadro.
        expect(runs, lessThanOrEqualTo(120));
        driver.cancel();
      });

      for (final hz in [120, 60, 30]) {
        testAnimated('$lane: a $hz quadros por segundo, uma por quadro', (
          tester,
        ) async {
          var runs = 0;
          final driver = running(() => runs++);
          final every = Duration(microseconds: 1000000 ~/ hz);
          await animate(tester, every: every);
          expect(runs, closeTo(2 * hz, 1));
          driver.cancel();
        });
      }

      testAnimated('$lane: cancel durante a espera não deixa timer', (
        tester,
      ) async {
        var runs = 0;
        final driver = running(() => runs++);
        final binding = tester.binding as AutomatedTestWidgetsFlutterBinding;
        await binding.delayed(const Duration(milliseconds: 200));
        final before = runs;
        driver.cancel();
        await binding.delayed(const Duration(seconds: 1));
        await tester.pump();
        expect(runs, before);
      });

      testAnimated('$lane: com o app oculto, espera os quadros voltarem', (
        tester,
      ) async {
        var runs = 0;
        final driver = running(() => runs++);
        final binding = tester.binding as AutomatedTestWidgetsFlutterBinding;
        addTearDown(
          () =>
              binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
        );
        binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await binding.delayed(const Duration(seconds: 2));
        expect(runs, 0);
        binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(runs, 1);
        driver.cancel();
      });
    }

    testAnimated('a fatia que espera o worker não ganha outra por cima', (
      tester,
    ) async {
      final driver = SchedulerFrameDriver();
      addTearDown(driver.cancel);
      final gate = Completer<void>();
      var runs = 0;
      driver.urgent((_) async {
        runs++;
        if (runs == 1) await gate.future;
        return true;
      });
      final binding = tester.binding as AutomatedTestWidgetsFlutterBinding;
      await binding.delayed(const Duration(seconds: 1));
      expect(runs, 1);
      gate.complete();
      await binding.delayed(const Duration(milliseconds: 200));
      expect(runs, greaterThan(1));
      driver.cancel();
    });
  });
}

/// Conta os `Timer` criados na zona de [body] (e nas dos callbacks deles).
_TimerCount _countTimers(void Function() body) {
  final count = _TimerCount();
  runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, f) {
        count.count++;
        return parent.createTimer(zone, duration, f);
      },
    ),
  );
  return count;
}

final class _TimerCount {
  int count = 0;
}

/// Conta as próprias construções; [bump] pede outra.
class _Counter extends StatefulWidget {
  const _Counter({super.key});

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int builds = 0;

  void bump() => setState(() {});

  @override
  Widget build(BuildContext context) {
    builds++;
    return const SizedBox();
  }
}
