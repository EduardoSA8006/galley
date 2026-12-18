/// Agendamento por quadro (spec §8.6, §8.14.4): o trabalho do leitor anda
/// em fatias de ~4 ms, urgentes (uma por quadro, logo depois dele), de
/// fundo (sem pedir quadro, nos quadros sem urgente) ou ociosas (quando não
/// há quadro a fazer). A interface mora no domain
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
/// **Uma fatia em andamento por vez**: a próxima (urgente, de fundo ou
/// ociosa) só começa depois de o `Future` da anterior completar, mesmo que
/// ele espere o worker. Entre as filas: urgente > fundo > ocioso.
abstract interface class FrameDriver {
  /// Roda [work] em fatias urgentes — uma por quadro, depois dele — até
  /// ela completar com `false`. Substitui o trabalho urgente anterior.
  void urgent(FrameWork work);

  /// Roda [work] em fatias de fundo até ela completar com `false`, enquanto
  /// não houver trabalho urgente. Nunca pede quadro: com um quadro a
  /// caminho, uma fatia logo depois dele, se nesse quadro não rodou
  /// urgente; sem quadro a caminho, por um `Timer`, como a ociosa (com o
  /// binding travado ou os quadros desligados com um callback de quadro
  /// pendente, espera como a ociosa). Substitui o trabalho de fundo
  /// anterior.
  void background(FrameWork work);

  /// Roda [work] em fatias ociosas (sem pedir quadro) até ela completar
  /// com `false`, enquanto não houver trabalho urgente nem de fundo.
  /// Substitui o trabalho ocioso anterior.
  void idle(FrameWork work);

  /// Esquece os trabalhos registrados (a fatia em andamento termina, mas
  /// nenhuma outra começa até um novo [urgent], [background] ou [idle]).
  void cancel();
}
