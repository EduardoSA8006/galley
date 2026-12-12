// Repositório de teste comum aos testes do gerador: a árvore `doc/` de
// teste, o template e a pasta `landing/` reais, a versão e o quick start.
import 'dart:io';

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

/// Versão do `pubspec.yaml` do repositório de teste.
const String fixtureVersion = '9.8.7-test';

/// Trecho `quick-start` do repositório de teste: `<`, `>`, `&`, aspas e
/// barra de propósito.
const String fixtureQuickStart = '''
// Fora da região.
// #docregion quick-start
final a = <int>[1] && b;
final s = "it's" / 2;
// #enddocregion quick-start
''';

/// Cria em [tmp]/repo um repositório de teste e o devolve.
///
/// Os testes rodam em `tool/site`: `template.html` e a pasta `landing/`
/// (recursiva) vêm do repositório real.
Directory createFixtureRepo(Directory tmp) {
  final repo = Directory('${tmp.path}/repo');
  for (final MapEntry(key: path, value: text) in _docTree().entries) {
    _writeText(repo, 'doc/$path', text);
  }
  File('${repo.path}/doc/logo/logo.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
  _writeText(repo, 'doc/logo/gen.py', 'print("gera o logo")\n');
  _writeText(repo, 'doc/snippets/quick_start.dart', fixtureQuickStart);
  _writeText(
    repo,
    'pubspec.yaml',
    'name: galley\ndescription: teste\nversion: $fixtureVersion\n',
  );
  File('${repo.path}/tool/site/template.html')
    ..createSync(recursive: true)
    ..writeAsBytesSync(File('template.html').readAsBytesSync());
  final landing = Directory('landing');
  for (final entity in landing.listSync(recursive: true, followLinks: false)) {
    if (entity is File) {
      final relative = entity.path.substring(landing.path.length + 1);
      File('${repo.path}/tool/site/landing/$relative')
        ..createSync(recursive: true)
        ..writeAsBytesSync(entity.readAsBytesSync());
    }
  }
  final icons = Directory('icons');
  for (final entity in icons.listSync(recursive: true, followLinks: false)) {
    if (entity is File) {
      final relative = entity.path.substring(icons.path.length + 1);
      File('${repo.path}/tool/site/icons/$relative')
        ..createSync(recursive: true)
        ..writeAsBytesSync(entity.readAsBytesSync());
    }
  }
  return repo;
}

void _writeText(Directory repo, String path, String text) {
  File('${repo.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
}

/// Números de desempenho no texto visível de [html] (e nos atributos de
/// texto `content`, `alt`, `title` e `aria-label`), fora de código, de
/// `<script>` e de números de versão.
List<String> performanceFigures(String html) {
  final attributes = [
    for (final m in RegExp(
      r'''\b(?:content|alt|title|aria-label)="([^"]*)"''',
    ).allMatches(html))
      m[1]!,
  ];
  final body = html
      .replaceAll(RegExp(r'<pre\b[\s\S]*?</pre>'), ' ')
      .replaceAll(RegExp(r'<code\b[\s\S]*?</code>'), ' ')
      .replaceAll(RegExp(r'<script\b[\s\S]*?</script>'), ' ')
      .replaceAll(RegExp('<[^>]*>'), ' ');
  final text = decodeEntities([body, ...attributes].join(' '))
      .replaceAll(RegExp(r'\b\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?'), ' ');
  return [
    for (final m in RegExp(
      r'\d+(?:[.,]\d+)*\s*(?:×|x\b|%|ms\b|s\b|fps\b|[KM]i?B\b)',
    ).allMatches(text))
      m[0]!,
  ];
}

/// [text] com as entidades de HTML decodificadas (numéricas e as comuns).
String decodeEntities(String text) => text.replaceAllMapped(
  RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);'),
  (m) {
    final entity = m[1]!;
    if (entity.startsWith('#')) {
      final code = entity[1] == 'x' || entity[1] == 'X'
          ? int.parse(entity.substring(2), radix: 16)
          : int.parse(entity.substring(1));
      return String.fromCharCode(code);
    }
    return const {
          'amp': '&',
          'lt': '<',
          'gt': '>',
          'quot': '"',
          'apos': "'",
          'nbsp': ' ',
        }[entity] ??
        m[0]!;
  },
);

/// O que está entre `<script>` e `</script>` em cada script sem `src` de
/// [html], na ordem.
List<String> inlineScripts(String html) => [
  for (final m in RegExp(
    r'<script(?![^>]*\ssrc=)[^>]*>([\s\S]*?)</script>',
  ).allMatches(html))
    m[1]!,
];

/// Exige que [html] tenha como scripts só o do tema (inline, o texto exato
/// de `partials/theme-init.html`) e o `copy.js` (o único externo, `defer`).
void expectOnlyThemeAndCopyScripts(String html, {String? reason}) {
  final themeInit = RegExp(
    r'<script>([\s\S]*?)</script>',
  ).firstMatch(File('landing/partials/theme-init.html').readAsStringSync())![1];
  expect(inlineScripts(html), [themeInit], reason: reason);
  expect(
    RegExp(r'<script\b[^>]*\ssrc=[^>]*>').allMatches(html).map((m) => m[0]),
    ['<script src="/landing-assets/copy.js" defer>'],
    reason: reason,
  );
}
