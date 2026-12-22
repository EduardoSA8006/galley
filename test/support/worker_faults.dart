/// Quedas do worker para os testes dos consumidores da `ChapterSource`
/// (controller, agendador, âncoras): como levar a supervisão à falha fatal
/// pelas regras de hoje (quedas sem culpado acima do orçamento).
library;

export 'package:galley/src/features/reader/data/chapter_supervisor.dart'
    show kSessionDeathBudget;

import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import 'layout_fixture.dart' show kLayoutTestEnvironment;

/// Esperas zeradas entre recriações: as fontes dos testes as usam para não
/// esperar 3,25 s de relógio real (as esperas reais são do teste do vigia).
const List<Duration> kNoRespawnWaits = [
  Duration.zero,
  Duration.zero,
  Duration.zero,
  Duration.zero,
];

/// Derruba o worker de [source] até a supervisão falhar (no máximo 60
/// vezes), com [settle] depois de cada queda, e devolve quantas quedas
/// foram. Uma queda com pedido em voo é atribuída ao capítulo e não gasta o
/// orçamento; as ociosas gastam: com o leitor parado entre elas, são
/// `kSessionDeathBudget + 1` menos as que já houve.
Future<int> crashUntilFailed(
  SupervisedChapterSource source,
  Future<void> Function() settle,
) async {
  var crashes = 0;
  while (crashes < 60 && !source.debugFailed) {
    source.crashForTest();
    crashes++;
    await settle();
  }
  if (!source.debugFailed) {
    throw StateError('a supervisão não falhou depois de 60 quedas');
  }
  return crashes;
}

/// Gasta o orçamento de quedas sem culpado de [source] (ociosas, com
/// [settle] depois de cada uma): a próxima sem culpado é fatal.
Future<void> spendBlamelessBudget(
  SupervisedChapterSource source,
  Future<void> Function() settle,
) async {
  for (var i = 0; i < kSessionDeathBudget; i++) {
    source.crashForTest();
    await settle();
  }
}

/// Arma a próxima queda sem culpado: um `restyle` (sem capítulo) que
/// derruba o worker ao chegar. Com o orçamento gasto, é fatal; os pedidos
/// na fila falham com `fatal: true`.
void crashBlamelessNext(SupervisedChapterSource source) {
  source.crashForTest(duringRequest: true);
  source.restyle(ReaderPreferences.none, kLayoutTestEnvironment).ignore();
}
