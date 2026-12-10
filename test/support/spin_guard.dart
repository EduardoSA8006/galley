/// Conta as recusas da `schedulingStrategy` do `SchedulerBinding` nos
/// testes de agendamento (defeito 4): a fila de tarefas do Flutter tenta de
/// novo a tempo zero uma tarefa recusada, o que no relógio falso do
/// `testWidgets` nunca acaba; o guarda corta esse laço e o teste falha pela
/// contagem em vez de travar.
library;

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

/// Recusas a partir das quais o [SpinGuard] passa a aceitar (corta o laço
/// da fila de tarefas).
const int kSpinCap = 1000;

/// Troca a estratégia do binding pela padrão, contando as recusas em
/// [refusals]; com [kSpinCap] recusas, passa a aceitar. Volta à padrão no
/// fim do teste.
final class SpinGuard {
  /// Instala o guarda (dentro de um teste: registra o `addTearDown`).
  SpinGuard() {
    final binding = SchedulerBinding.instance;
    binding.schedulingStrategy =
        ({required int priority, required SchedulerBinding scheduler}) {
          if (defaultSchedulingStrategy(
            priority: priority,
            scheduler: scheduler,
          )) {
            return true;
          }
          return ++refusals >= kSpinCap;
        };
    addTearDown(() => binding.schedulingStrategy = defaultSchedulingStrategy);
  }

  /// Recusas desde a instalação.
  int refusals = 0;
}
