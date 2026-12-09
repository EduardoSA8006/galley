// Listagem dos `.md` dos guias. Só `dart:` (D4).
import 'dart:io';

/// Pastas de língua de `doc/`: a fonte (`en`) e o espelho (`pt-BR`).
const List<String> docLanguages = ['en', 'pt-BR'];

/// Caminhos dos `.md` dentro de [dir] (recursivo), relativos a ele, com `/`
/// como separador e em ordem; vazio se [dir] não existe.
List<String> markdownPathsIn(Directory dir) {
  if (!dir.existsSync()) return const [];
  final prefix = dir.path.length + 1;
  return [
    for (final entity in dir.listSync(recursive: true, followLinks: false))
      if (entity is File && entity.path.endsWith('.md'))
        entity.path.substring(prefix).replaceAll(r'\', '/'),
  ]..sort();
}

/// READMEs com blocos ```` ```dart ```` vindos de `doc/snippets/`, relativos
/// à raiz. Ficam fora do manifesto e da paridade (A7): só os trechos os
/// conferem.
const List<String> readmePaths = [
  'README.md',
  'README.pt-BR.md',
  'example/README.md',
];

/// Todos os `.md` de `doc/en/` e `doc/pt-BR/` de [repoRoot], em ordem
/// (primeiro `en`, depois `pt-BR`), seguidos dos [readmePaths] que existem.
/// É a lista dos trechos (`checkSnippets`, `sync_snippets`); o manifesto e a
/// paridade listam só as pastas de língua.
List<File> docsMarkdownFiles(Directory repoRoot) => [
  for (final lang in docLanguages)
    for (final path in markdownPathsIn(Directory('${repoRoot.path}/doc/$lang')))
      File('${repoRoot.path}/doc/$lang/$path'),
  for (final path in readmePaths)
    if (File('${repoRoot.path}/$path').existsSync())
      File('${repoRoot.path}/$path'),
];
