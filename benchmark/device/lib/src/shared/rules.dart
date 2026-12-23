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
