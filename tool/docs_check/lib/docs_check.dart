/// Paridade en × pt-BR dos guias de `doc/`, trechos de `doc/snippets/` e
/// manifesto do site. O gerador do site (`tool/site`) importa esta
/// biblioteca para escrever o manifesto com a mesma lógica do verificador.
library;

export 'src/at_commit.dart';
export 'src/cli.dart' show runDocsCheck;
export 'src/files.dart';
export 'src/manifest.dart';
export 'src/markdown_scan.dart';
export 'src/parity.dart';
export 'src/remote.dart';
export 'src/snippets.dart';
