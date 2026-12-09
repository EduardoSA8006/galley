// A lógica de paridade mora no pacote de ferramenta `tool/docs_check`, que
// não é dependência da raiz: importar por caminho relativo é a forma de
// compartilhá-la sem mexer nas dependências do pacote publicado (D4 do plano
// da beta 0.1.0; os arquivos importados só usam `dart:`).
// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/docs_check/lib/src/parity.dart';
import '../../tool/docs_check/test/support/doc_tree.dart';

void main() {
  test('doc/ do repositório: en e pt-BR em paridade', () {
    expect(checkParity(Directory('doc')), isEmpty);
  });

  group('árvore temporária', () {
    late Directory tmp;
    late Directory docRoot;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('docs_parity_');
      docRoot = Directory('${tmp.path}/doc');
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    /// Grava a árvore válida com [change] aplicado e devolve os problemas.
    List<String> parityWith(void Function(Map<String, String> files) change) {
      final files = validDocTree();
      change(files);
      writeDocTree(docRoot, files);
      return checkParity(docRoot);
    }

    void expectSingleProblem(List<String> problems, String file) {
      expect(problems, hasLength(1), reason: problems.join('\n'));
      expect(problems.single, contains(file));
    }

    String edit(
      Map<String, String> files,
      String path,
      String from,
      String to,
    ) {
      final text = files[path]!;
      expect(text, contains(from), reason: 'fixture mudou: $path');
      return files[path] = text.replaceFirst(from, to);
    }

    test('árvore válida: nenhum problema', () {
      expect(parityWith((_) {}), isEmpty);
    });

    test('arquivo a mais em pt-BR/', () {
      final problems = parityWith((files) {
        files['pt-BR/extra.md'] = '[English](../en/extra.md)\n\n# Extra\n';
      });
      expectSingleProblem(problems, 'pt-BR/extra.md');
    });

    test('título a menos', () {
      final problems = parityWith((files) {
        edit(files, 'pt-BR/getting-started.md', '## Fechar\n', '');
      });
      expectSingleProblem(problems, 'getting-started.md');
    });

    test('## trocado por ###', () {
      final problems = parityWith((files) {
        edit(files, 'pt-BR/reading.md', '## Páginas', '### Páginas');
      });
      expectSingleProblem(problems, 'reading.md');
    });

    test('região de trecho diferente', () {
      final problems = parityWith((files) {
        edit(files, 'pt-BR/reading.md', 'basic.dart#show', 'basic.dart#open');
      });
      expectSingleProblem(problems, 'reading.md');
    });

    test('sem link de troca na primeira linha', () {
      final problems = parityWith((files) {
        edit(files, 'pt-BR/reading.md', '[English](../en/reading.md)\n\n', '');
      });
      expectSingleProblem(problems, 'pt-BR/reading.md');
    });

    test('link de troca para o arquivo errado', () {
      final problems = parityWith((files) {
        edit(
          files,
          'en/reading.md',
          '(../pt-BR/reading.md)',
          '(../pt-BR/README.md)',
        );
      });
      expectSingleProblem(problems, 'en/reading.md');
    });

    test('link relativo para naoexiste.md', () {
      final problems = parityWith((files) {
        edit(
          files,
          'en/reading.md',
          'Back to',
          'See [nothing](naoexiste.md). Back to',
        );
      });
      expectSingleProblem(problems, 'en/reading.md');
      expect(problems.single, contains('naoexiste.md'));
    });

    test('índice sem um guia', () {
      final problems = parityWith((files) {
        edit(
          files,
          'pt-BR/README.md',
          '- [Leitura](reading.md): páginas e rolagem.\n',
          '',
        );
      });
      expectSingleProblem(problems, 'pt-BR/README.md');
      expect(problems.single, contains('reading.md'));
    });

    test('título e link dentro de bloco cercado não contam', () {
      final problems = parityWith((files) {
        edit(
          files,
          'en/getting-started.md',
          '## Close\n',
          '## Close\n\n```text\n# not a heading\n[x](naoexiste.md)\n```\n',
        );
      });
      expect(problems, isEmpty);
    });
  });
}
