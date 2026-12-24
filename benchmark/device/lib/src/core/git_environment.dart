/// O git sem a configuração da máquina.
library;

/// Ambiente de todo git do medidor: um ignore global ou um
/// `status.showUntrackedFiles` da pessoa não pode esconder arquivo.
const Map<String, String> gitEnvironment = {
  'GIT_CONFIG_GLOBAL': '/dev/null',
  'GIT_CONFIG_NOSYSTEM': '1',
};
