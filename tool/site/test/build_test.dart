import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:site/site.dart';
import 'package:test/test.dart';

/// Guia `en` com os casos do Review Focus: acento, código, pontuação,
/// repetidos, link no título e links de todos os tipos.
const _enGuide = '''
[Português](../pt-BR/getting-started.md)

# Getting started

## Seleção, destaques e notas

See [pages](reading.md#pages), the [index](README.md), the
[benchmarks](../../benchmark/README.md), the
[same guide in Portuguese](../pt-BR/getting-started.md#seleção-destaques-e-notas),
[pub.dev](https://pub.dev/packages/galley) and [below](#example-1).

![logo](../logo/logo.png)

<p align="center"><img src="../logo/logo.png" alt="Galley"></p>

## `GalleyLayout` units

```dart
final a = 1 < 2 && 3 > 2;
```

## Example

## Example

## What's new?

### [Linked](reading.md) *title* & more
''';

const _ptGuide = '''
[English](../en/getting-started.md)

# Primeiros passos

## Seleção, destaques e notas

Veja [páginas](reading.md#páginas) e o [índice](README.md).
''';

Map<String, String> _docTree() => {
  'en/README.md': '''
[Português](../pt-BR/README.md)

# Galley documentation

- [Getting started](getting-started.md)
- [Reading](reading.md)
''',
  'en/getting-started.md': _enGuide,
  'en/reading.md': '''
[Português](../pt-BR/reading.md)

# Reading

## Pages
''',
  'pt-BR/README.md': '''
[English](../en/README.md)

# Documentação do Galley

- [Primeiros passos](getting-started.md)
- [Leitura](reading.md)
''',
  'pt-BR/getting-started.md': _ptGuide,
  'pt-BR/reading.md': '''
[English](../en/reading.md)

# Leitura

## Páginas
''',
};

void main() {
  late Directory tmp;
  late Directory repo;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('site_build_');
    repo = Directory('${tmp.path}/repo');
    for (final MapEntry(key: path, value: text) in _docTree().entries) {
      File('${repo.path}/doc/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    File('${repo.path}/doc/logo/logo.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
    File('${repo.path}/doc/logo/gen.py')
      ..createSync(recursive: true)
      ..writeAsStringSync('print("gera o logo")\n');
    // Os testes rodam em tool/site: o template e a landing reais.
    for (final path in ['template.html', 'landing/index.html']) {
      File('${repo.path}/tool/site/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(File(path).readAsBytesSync());
    }
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<Directory> build(String name, {String commit = 'abc'}) async {
    final out = Directory('${tmp.path}/$name');
    await buildSite(repoRoot: repo, out: out, commit: commit);
    return out;
  }

  String read(Directory out, String path) =>
      File('${out.path}/$path').readAsStringSync();

  /// Caminhos de todos os arquivos de [dir], relativos a ele, em ordem.
  List<String> files(Directory dir) => [
    for (final entity in dir.listSync(recursive: true))
      if (entity is File) entity.path.substring(dir.path.length + 1),
  ]..sort();

  test(
    'as páginas e os arquivos do site existem nos caminhos da saída',
    () async {
      final out = await build('out');
      expect(files(out), [
        '404.html',
        'CNAME',
        'docs/en/getting-started/index.html',
        'docs/en/index.html',
        'docs/en/reading/index.html',
        'docs/manifest.json',
        'docs/pt-BR/getting-started/index.html',
        'docs/pt-BR/index.html',
        'docs/pt-BR/reading/index.html',
        'index.html',
        'logo/logo.png',
      ]);
      expect(File('${out.path}/logo/logo.png').readAsBytesSync(), [
        0x89,
        0x50,
        0x4E,
        0x47,
        1,
        2,
        3,
      ]);
    },
  );

  test('CNAME com o domínio do site', () async {
    final out = await build('out');
    expect(read(out, 'CNAME'), 'galley.eduardoalves.online\n');
  });

  test('manifesto igual ao do docs_check', () async {
    final out = await build('out');
    expect(
      read(out, 'docs/manifest.json'),
      encodeManifest(
        buildManifest(Directory('${repo.path}/doc'), commit: 'abc'),
      ),
    );
  });

  test('os href e src foram reescritos', () async {
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    expect(html, contains('href="/docs/en/reading/#pages"'));
    expect(html, contains('href="/docs/en/"'));
    expect(
      html,
      contains(
        'href="https://github.com/EduardoSA8006/galley/blob/abc/'
        'benchmark/README.md"',
      ),
    );
    expect(html, contains('href="/docs/pt-BR/getting-started/"'));
    // O markdown codifica o não ASCII do destino; o navegador decodifica a
    // âncora antes de procurar o id.
    expect(
      html,
      contains(
        'href="/docs/pt-BR/getting-started/'
        '#${Uri.encodeFull('seleção-destaques-e-notas')}"',
      ),
    );
    expect(html, contains('href="https://pub.dev/packages/galley"'));
    expect(html, contains('href="#example-1"'));
    expect(html, contains('src="/logo/logo.png" alt="logo"'));
    // HTML cru no Markdown também.
    expect(html, contains('<img src="/logo/logo.png" alt="Galley">'));
    expect(html, isNot(contains('../logo/')));
    // Nenhum `.md` sobra, fora os links para o GitHub.
    expect(
      html,
      isNot(contains(RegExp(r'href="(?!https://github\.com/)[^"]*\.md'))),
    );
  });

  test('o id dos títulos é o githubSlug do texto renderizado', () async {
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    final ids = [
      for (final m in RegExp(r'<h[1-6] id="([^"]*)"').allMatches(html)) m[1],
    ];
    final seen = <String, int>{};
    expect(ids, [
      for (final text in [
        'Getting started',
        'Seleção, destaques e notas',
        'GalleyLayout units',
        'Example',
        'Example',
        "What's new?",
        'Linked title & more',
      ])
        githubSlug(text, seen),
    ]);
    expect(ids, [
      'getting-started',
      'seleção-destaques-e-notas',
      'galleylayout-units',
      'example',
      'example-1',
      'whats-new',
      'linked-title--more',
    ]);
  });

  test('título, língua, troca de língua e índice no template', () async {
    final out = await build('out');
    final en = read(out, 'docs/en/getting-started/index.html');
    expect(en, contains('<html lang="en">'));
    expect(en, contains('<title>Getting started</title>'));
    expect(en, contains('href="/docs/pt-BR/getting-started/"'));
    expect(en, contains('href="/docs/en/"'));
    expect(en, isNot(contains('{{')));

    for (final path in [
      'docs/pt-BR/index.html',
      'docs/pt-BR/getting-started/index.html',
      'docs/pt-BR/reading/index.html',
    ]) {
      expect(read(out, path), contains('<html lang="pt-BR">'), reason: path);
    }
    final pt = read(out, 'docs/pt-BR/getting-started/index.html');
    expect(pt, contains('<title>Primeiros passos</title>'));
    expect(pt, contains('href="/docs/en/getting-started/"'));
    expect(pt, contains('href="/docs/pt-BR/"'));
  });

  test('código sem realce e com o texto escapado', () async {
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    expect(html, contains('final a = 1 &lt; 2 &amp;&amp; 3 &gt; 2;'));
    expect(html, isNot(contains('<script')));
  });

  test('landing provisória com os links e sem script', () async {
    final out = await build('out');
    final landing = read(out, 'index.html');
    expect(landing, contains('<html lang="en">'));
    for (final href in [
      '/docs/en/',
      '/docs/pt-BR/',
      'https://pub.dev/packages/galley',
      'https://github.com/EduardoSA8006/galley',
    ]) {
      expect(landing, contains('href="$href"'), reason: href);
    }
    expect(landing, isNot(contains('<script')));
    expect(landing, isNot(contains('{{')));
    expect(read(out, '404.html'), contains('href="/docs/en/"'));
  });

  test('determinismo: o mesmo commit dá os mesmos bytes', () async {
    final a = await build('a');
    final b = await build('b');
    expect(files(b), files(a));
    for (final path in files(a)) {
      expect(
        File('${b.path}/$path').readAsBytesSync(),
        File('${a.path}/$path').readAsBytesSync(),
        reason: path,
      );
    }
    // Regerar por cima da saída anterior também não deixa sobra.
    File('${a.path}/docs/en/old/index.html')
      ..createSync(recursive: true)
      ..writeAsStringSync('velho');
    await buildSite(repoRoot: repo, out: a, commit: 'abc');
    expect(files(a), files(b));
  });

  test('o commit entra no manifesto e nos links para o GitHub', () async {
    final out = await build('out', commit: 'f00d');
    final manifest =
        jsonDecode(read(out, 'docs/manifest.json')) as Map<String, Object?>;
    expect(manifest['commit'], 'f00d');
    expect(
      read(out, 'docs/en/getting-started/index.html'),
      contains('/galley/blob/f00d/benchmark/README.md'),
    );
  });

  test('recusa apagar uma pasta de saída que não é um site', () async {
    final out = Directory('${tmp.path}/other')..createSync();
    File('${out.path}/important.txt').writeAsStringSync('não apague');
    await expectLater(
      buildSite(repoRoot: repo, out: out, commit: 'abc'),
      throwsA(isA<StateError>()),
    );
    expect(File('${out.path}/important.txt').existsSync(), isTrue);
  });
}
