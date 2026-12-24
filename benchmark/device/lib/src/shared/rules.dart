/// Regras congeladas do medidor: mudar qualquer valor pede [rulesVersion]
/// nova, e resultados de versões diferentes não se misturam.
library;

/// Versão deste conjunto de regras.
const int rulesVersion = 1;

/// Aberturas quentes por execução.
const int warmOpens = 3;

/// Observação da página depois da marca, na abertura fria e na primeira
/// quente.
const Duration observation = Duration(seconds: 2);

/// Página vazia antes de cada abertura quente.
const Duration blankPage = Duration(milliseconds: 500);

/// Prazo para a página aparecer.
const Duration markDeadline = Duration(seconds: 20);

/// Versão da marca que o app de teste precisa ter (`open_mark.dart`).
const int expectedMarkVersion = 1;

/// Pares do perfil rápido.
const int quickPairs = 12;

/// Execuções descartadas antes de cada bloco; a referência de temperatura
/// sai das [warmupReference] últimas.
const int warmupRuns = 8;

/// Ver [warmupRuns].
const int warmupReference = 3;

/// Distância máxima, em °C, entre a referência e o começo de um par.
const double pairGateC = 2;

/// Distância máxima, em °C, entre as duas execuções de um par.
const double secondGateC = 1;

/// Quanto esperar pela temperatura no começo de um par; depois, bloco novo.
const Duration pairGateWait = Duration(minutes: 5);

/// Quanto esperar pela temperatura da segunda execução; depois, refaz o par.
const Duration secondGateWait = Duration(minutes: 2);

/// Repouso mínimo antes de cada execução.
const Duration minimumRest = Duration(seconds: 10);

/// Falhas seguidas do mesmo par antes de desistir.
const int pairAttempts = 3;

/// Quanto o resultado de uma execução pode demorar.
const Duration resultDeadline = Duration(seconds: 90);

/// Confiança de cada intervalo: 95% para as três medidas juntas.
const double confidence = 0.983;

/// Faixa da razão que conta como "sem diferença".
const ({double low, double high}) equivalence = (low: 0.95, high: 1.05);

/// Instalação sem resposta: quando avisar e quando desistir.
const Duration installWarning = Duration(seconds: 15);

/// Ver [installWarning].
const Duration installDeadline = Duration(minutes: 3);

/// Quanto esperar o cabo voltar ou a tela ser desbloqueada.
const Duration returnDeadline = Duration(minutes: 10);
