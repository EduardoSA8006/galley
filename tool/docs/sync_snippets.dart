// `dart run tool/docs/sync_snippets.dart`, da raiz do repositório: reescreve
// os blocos ```dart dos guias a partir das regiões de doc/snippets/*.dart.
// Importa a lógica do pacote tool/docs_check por caminho relativo (só usa
// `dart:`), como os testes de test/docs/.
import 'dart:io';

import '../docs_check/lib/src/files.dart';
import '../docs_check/lib/src/snippets.dart';

void main() {
  final repo = Directory.current;
  final snippets = Directory('${repo.path}/doc/snippets');
  var changed = 0;
  for (final file in docsMarkdownFiles(repo)) {
    final before = file.readAsStringSync();
    final after = syncSnippets(before, snippets);
    if (after != before) {
      file.writeAsStringSync(after);
      stdout.writeln('atualizado: ${file.path}');
      changed++;
    }
  }
  stdout.writeln('sync_snippets: $changed arquivo(s) atualizado(s)');
  // Os problemas que a sincronização não resolve (região ausente, bloco sem
  // marcador) aparecem na conferência.
  final problems = checkSnippets(snippets, docsMarkdownFiles(repo));
  for (final problem in problems) {
    stderr.writeln(problem);
  }
  if (problems.isNotEmpty) exitCode = 1;
}
