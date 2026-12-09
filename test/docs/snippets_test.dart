// A lógica dos trechos mora no pacote de ferramenta `tool/docs_check`, que
// não é dependência da raiz: importar por caminho relativo é a forma de
// compartilhá-la sem mexer nas dependências do pacote publicado (D4 do plano
// da beta 0.1.0; os arquivos importados só usam `dart:`).
// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/docs_check/lib/src/files.dart';
import '../../tool/docs_check/lib/src/snippets.dart';
import '../../tool/docs_check/test/support/doc_tree.dart';

void main() {
  test('doc/ do repositório: blocos iguais às regiões de doc/snippets/', () {
    final markdown = docsMarkdownFiles(Directory.current);
    expect(markdown, isNotEmpty);
    expect(checkSnippets(Directory('doc/snippets'), markdown), isEmpty);
  });

  test('região com indentação de 4 espaços sai sem ela', () {
    const source = '''
void main() {
    // #docregion corpo
    if (true) {
      print('a');
    }

    print('b');
    // #enddocregion corpo
}
''';
    expect(regionsOf(source), {
      'corpo': "if (true) {\n  print('a');\n}\n\nprint('b');\n",
    });
  });

  group('árvore temporária', () {
    late Directory tmp;
    late Directory docRoot;
    late Directory snippetsDir;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('docs_snippets_');
      docRoot = Directory('${tmp.path}/doc');
      snippetsDir = Directory('${docRoot.path}/snippets');
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    File mdFile(String path) => File('${docRoot.path}/$path');

    List<String> snippetsWith(void Function(Map<String, String> files) change) {
      final files = validDocTree();
      change(files);
      writeDocTree(docRoot, files);
      return checkSnippets(snippetsDir, [
        for (final path in files.keys)
          if (path.endsWith('.md')) mdFile(path),
      ]);
    }

    void replaceIn(
      Map<String, String> files,
      String path,
      String from,
      String to,
    ) {
      final text = files[path]!;
      expect(text, contains(from), reason: 'fixture mudou: $path');
      files[path] = text.replaceFirst(from, to);
    }

    test('blocos iguais às regiões: ok', () {
      expect(snippetsWith((_) {}), isEmpty);
    });

    test('um caractere diferente: problema', () {
      final problems = snippetsWith((files) {
        replaceIn(
          files,
          'pt-BR/reading.md',
          "print('page');",
          "print('pagE');",
        );
      });
      expect(problems, hasLength(1), reason: problems.join('\n'));
      expect(problems.single, contains('pt-BR/reading.md'));
      expect(problems.single, contains('basic.dart#show'));
    });

    test('região ausente: problema', () {
      final problems = snippetsWith((files) {
        replaceIn(files, 'en/reading.md', 'basic.dart#show', 'basic.dart#nada');
      });
      expect(problems, hasLength(1), reason: problems.join('\n'));
      expect(problems.single, contains('en/reading.md'));
      expect(problems.single, contains('basic.dart#nada'));
    });

    test('arquivo de trechos ausente: problema', () {
      final problems = snippetsWith((files) {
        replaceIn(files, 'en/reading.md', 'basic.dart#show', 'outro.dart#show');
      });
      expect(problems, hasLength(1), reason: problems.join('\n'));
      expect(problems.single, contains('outro.dart'));
    });

    test('bloco ```dart sem marcador: problema', () {
      final problems = snippetsWith((files) {
        replaceIn(
          files,
          'en/getting-started.md',
          '## Close\n',
          '## Close\n\n```dart\nvoid solto() {}\n```\n',
        );
      });
      expect(problems, hasLength(1), reason: problems.join('\n'));
      expect(problems.single, contains('en/getting-started.md'));
    });

    test('marcador sem bloco ```dart: problema', () {
      final problems = snippetsWith((files) {
        replaceIn(
          files,
          'en/getting-started.md',
          '## Close\n',
          '## Close\n\n<!-- snippet: basic.dart#open -->\n\nText.\n',
        );
      });
      expect(problems, hasLength(1), reason: problems.join('\n'));
      expect(problems.single, contains('en/getting-started.md'));
    });

    test('syncSnippets corrige o bloco e é idempotente', () {
      final files = validDocTree();
      writeDocTree(docRoot, files);
      final original = files['en/reading.md']!;
      final broken = original.replaceFirst(
        "print('show');\nprint('page');\n",
        "print('velho');\n",
      );
      expect(broken, isNot(original));

      final synced = syncSnippets(broken, snippetsDir);
      expect(synced, original);
      expect(syncSnippets(synced, snippetsDir), synced);
      expect(syncSnippets(original, snippetsDir), original);
    });
  });
}
