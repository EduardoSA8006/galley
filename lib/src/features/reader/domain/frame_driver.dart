/// Agendamento por quadro (spec §8.6, §8.14.4): o trabalho do leitor anda
/// em fatias de ~4 ms, urgentes (uma por quadro, logo depois dele) ou
/// ociosas (quando não há quadro a fazer). A interface mora no domain
/// (Dart puro); a de produção, sobre o `SchedulerBinding`, fica em `data`.
library;

/// Orçamento de uma fatia, em µs (o driver real o limita a 40% do
/// intervalo de quadro da tela).
const int kFrameBudgetMicros = 4000;

/// Uma fatia de trabalho com [budgetMicros] µs de orçamento. Completa com
/// `true` se ainda há trabalho (o driver a chama de novo numa próxima
/// fatia) e `false` quando acabou. Não deve lançar.
typedef FrameWork = Future<bool> Function(int budgetMicros);

/// Roda [FrameWork]s em fatias.
///
/// **Uma fatia em andamento por vez**: a próxima (urgente ou ociosa) só
/// começa depois de o `Future` da anterior completar, mesmo que ele
/// espere o worker. Entre as duas filas, a urgente tem a vez.
abstract interface class FrameDriver {
  /// Roda [work] em fatias urgentes — uma por quadro, depois dele — até
  /// ela completar com `false`. Substitui o trabalho urgente anterior.
  void urgent(FrameWork work);

  /// Roda [work] em fatias ociosas (sem pedir quadro) até ela completar
  /// com `false`, enquanto não houver trabalho urgente. Substitui o
  /// trabalho ocioso anterior.
  void idle(FrameWork work);

  /// Esquece os trabalhos registrados (a fatia em andamento termina, mas
  /// nenhuma outra começa até um novo [urgent] ou [idle]).
  void cancel();
}
