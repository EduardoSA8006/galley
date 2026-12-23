/// Regras congeladas do medidor: mudar qualquer valor pede [rulesVersion]
/// nova, e resultados de versões diferentes não se misturam.
library;

/// Versão deste conjunto de regras.
const int rulesVersion = 1;

/// Pares do perfil rápido.
const int quickPairs = 12;

/// Pares do perfil completo.
const int fullPairs = 30;

/// Aberturas quentes por execução.
const int warmOpens = 3;

/// Observação da página depois da marca, na abertura fria e na primeira
/// quente.
const Duration observation = Duration(seconds: 2);

/// Página vazia antes de cada abertura quente.
const Duration blankPage = Duration(milliseconds: 500);

/// Fração das execuções válidas de um lado, a partir da qual se diz que ele
/// "trocou a página" depois da marca.
const double changedPageShare = 0.5;

/// Instalação parada: quando avisar a pessoa.
const Duration installWarnAfter = Duration(seconds: 15);

/// Instalação parada: quando desistir.
const Duration installGiveUpAfter = Duration(minutes: 3);

/// Prazo para a página aparecer.
const Duration markDeadline = Duration(seconds: 20);

/// Execuções de aquecimento.
const int warmupRuns = 8;

/// Portão térmico: distância máxima da referência da sessão, em °C.
const double thermalGateCelsius = 2;

/// Diferença máxima entre as duas execuções de um par, em °C.
const double pairMaxDeltaCelsius = 1;

/// Espera máxima para o par ficar dentro de [pairMaxDeltaCelsius].
const Duration pairMaxWait = Duration(minutes: 2);

/// Parada a partir da qual começa um bloco novo.
const Duration newBlockAfter = Duration(minutes: 5);

/// Repouso mínimo entre execuções.
const Duration minRest = Duration(seconds: 10);

/// Confiança de cada intervalo (95% para o conjunto das três medidas).
const double confidence = 0.983;

/// Limite inferior da razão B/A para "sem diferença".
const double equivalenceLow = 0.95;

/// Limite superior de "sem diferença".
const double equivalenceHigh = 1.05;

/// Espera do cabo solto.
const Duration cableWait = Duration(minutes: 10);
