import 'package:site/site.dart';
import 'package:test/test.dart';

void main() {
  // Âncoras devolvidas pelo GitHub (sem o prefixo `user-content-`) para os
  // mesmos títulos, já como texto renderizado (código sem crases, texto do
  // link). Coletadas renderizando arquivos do repositório no GitHub
  // (`gh api repos/<dono>/<repo>/contents/<arquivo>` com
  // `Accept: application/vnd.github.html`): o `/markdown` da API não
  // devolve mais os `id` dos títulos.
  const github = <String, String>{
    'Getting started': 'getting-started',
    // README da raiz no GitHub.
    'Seleção, destaques e notas': 'seleção-destaques-e-notas',
    'Só o container': 'só-o-container',
    'Licença': 'licença',
    // `` `GalleyLayout` units `` renderizado: o texto do código sem crases,
    // como "O modo `wide`" → `o-modo-wide` no benchmark/README.md.
    'GalleyLayout units': 'galleylayout-units',
    'O modo wide': 'o-modo-wide',
    "What's new?": 'whats-new',
    // Pontuação some; espaços viram hífen, inclusive os vizinhos de "—".
    'CI (.github/workflows/)': 'ci-githubworkflows',
    'Espelho (corpus/tool/mirror.sh)': 'espelho-corpustoolmirrorsh',
    'W3C epub-tests — W3C Software and Document License':
        'w3c-epub-tests--w3c-software-and-document-license',
    'Task 4: Extração do <head>': 'task-4-extração-do-head',
    'Task 2: Índices de consulta (id, classe, nome, epub:type)':
        'task-2-índices-de-consulta-id-classe-nome-epubtype',
    'Propriedades: fração das declarações cobertas (média por livro / pior '
            'livro / percentil 5)':
        'propriedades-fração-das-declarações-cobertas-média-por-livro--pior-'
        'livro--percentil-5',
    '6. Benchmarks e CI (parte do projeto desde o dia 1)':
        '6-benchmarks-e-ci-parte-do-projeto-desde-o-dia-1',
    'snake_case stays': 'snake_case-stays',
  };

  for (final MapEntry(key: text, value: id) in github.entries) {
    test('"$text" → $id', () {
      expect(githubSlug(text, {}), id);
    });
  }

  test(
    'repetidos ganham -1, -2 (como "Fixed" no CHANGELOG do commander.js)',
    () {
      final seen = <String, int>{};
      expect(githubSlug('Example', seen), 'example');
      expect(githubSlug('Example', seen), 'example-1');
      expect(githubSlug('Example', seen), 'example-2');
      expect(githubSlug('Other', seen), 'other');
    },
  );

  test('a contagem é por documento: um mapa novo recomeça', () {
    expect(githubSlug('Example', {}), 'example');
    expect(githubSlug('Example', {}), 'example');
  });
}
