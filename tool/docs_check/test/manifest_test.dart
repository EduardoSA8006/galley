import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:test/test.dart';

import 'support/doc_tree.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('docs_manifest_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Directory tree(String name, {bool crlf = false}) {
    final docRoot = Directory('${tmp.path}/$name/doc');
    writeDocTree(docRoot, validDocTree(), crlf: crlf);
    return docRoot;
  }

  test('a mesma árvore dá o mesmo encodeManifest duas vezes', () {
    final docRoot = tree('a');
    final first = encodeManifest(buildManifest(docRoot, commit: 'abc1234'));
    final second = encodeManifest(buildManifest(docRoot, commit: 'abc1234'));
    expect(second, first);
    expect(first, endsWith('}\n'));
    final decoded = jsonDecode(first) as Map<String, Object?>;
    expect(decoded.keys, ['commit', 'pages', 'v']);
    expect(decoded['v'], 1);
    final pages = decoded['pages']! as Map<String, Object?>;
    expect(pages.keys, ['en', 'pt-BR']);
    expect((pages['en']! as Map).keys, [
      'README.md',
      'getting-started.md',
      'reading.md',
    ]);
  });

  test('formato canônico: chaves em ordem, 2 espaços, \\n final', () {
    final docRoot = Directory('${tmp.path}/doc');
    writeDocTree(docRoot, {'en/a.md': '# A\n\nTexto.\n', 'pt-BR/a.md': 'x'});
    expect(encodeManifest(buildManifest(docRoot, commit: 'c0ffee')), '''
{
  "commit": "c0ffee",
  "pages": {
    "en": {
      "a.md": "9257cc30fb5c0cda19c5b23fd21fedc6a812b4724e2a5f1032cac91fc928ccee"
    },
    "pt-BR": {
      "a.md": "2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881"
    }
  },
  "v": 1
}
''');
  });

  test('o hash de a.md é o sha256 dos bytes LF, também vindo com CRLF', () {
    final docRoot = Directory('${tmp.path}/doc');
    writeDocTree(docRoot, {
      'en/a.md': '# A\n\nTexto.\n',
      'pt-BR/a.md': '# A\n\nTexto.\n',
    });
    writeDocTree(docRoot, {'pt-BR/a.md': '# A\n\nTexto.\n'}, crlf: true);
    final pages = buildManifest(docRoot, commit: 'c')['pages']! as Map;
    const lfSha256 =
        '9257cc30fb5c0cda19c5b23fd21fedc6a812b4724e2a5f1032cac91fc928ccee';
    expect((pages['en']! as Map)['a.md'], lfSha256);
    expect((pages['pt-BR']! as Map)['a.md'], lfSha256);
  });

  test('diffManifest acusa ausente, sobrando e diferente', () {
    Map<String, Object> manifest(Map<String, String> en) => {
      'v': 1,
      'commit': 'c',
      'pages': {'en': en, 'pt-BR': <String, String>{}},
    };
    final diff = diffManifest(
      manifest({'a.md': '1', 'b.md': '2', 'c.md': '3'}),
      manifest({'a.md': '1', 'b.md': 'x', 'd.md': '4'}),
    );
    expect(diff.missing, ['en/c.md']);
    expect(diff.extra, ['en/d.md']);
    expect(diff.changed, ['en/b.md']);
  });

  test('Review Focus 2: CRLF dá o mesmo manifesto, paridade e trechos', () {
    final lf = tree('lf');
    final crlf = tree('crlf', crlf: true);
    expect(
      File('${crlf.path}/en/reading.md').readAsStringSync(),
      contains('\r\n'),
    );

    expect(
      encodeManifest(buildManifest(crlf, commit: 'c')),
      encodeManifest(buildManifest(lf, commit: 'c')),
    );
    expect(checkParity(crlf), isEmpty);
    expect(checkParity(lf), isEmpty);

    List<File> markdownOf(Directory docRoot) => [
      for (final lang in ['en', 'pt-BR'])
        for (final name in ['README.md', 'getting-started.md', 'reading.md'])
          File('${docRoot.path}/$lang/$name'),
    ];
    expect(
      checkSnippets(Directory('${crlf.path}/snippets'), markdownOf(crlf)),
      isEmpty,
    );

    // A sincronização não estraga o CRLF nem acusa mudança.
    final reading = File('${crlf.path}/en/reading.md').readAsStringSync();
    expect(syncSnippets(reading, Directory('${crlf.path}/snippets')), reading);
  });
}
