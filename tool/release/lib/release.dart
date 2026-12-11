/// Conferências de lançamento do Galley: versão, seção do `CHANGELOG.md` e
/// notas do GitHub Release.
library;

export 'src/changelog.dart';
export 'src/ci_status.dart';
export 'src/cli.dart' show runRelease;
export 'src/git.dart' show isLatest;
export 'src/version.dart';
