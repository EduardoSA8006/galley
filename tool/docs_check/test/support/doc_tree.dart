// Árvore `doc/` mínima e válida para os testes: índice e dois guias nas duas
// línguas, com trechos de `snippets/basic.dart`. Só `dart:io`, porque os
// testes da raiz (`test/docs/`) também a importam por caminho relativo.
import 'dart:io';

/// Conteúdo de cada arquivo, com caminho relativo à pasta `doc/`.
Map<String, String> validDocTree() => {
  'en/README.md': '''
[Português](../pt-BR/README.md)

# Galley documentation

- [Getting started](getting-started.md): install and open a book.
- [Reading](reading.md): pages and scrolling.
''',
  'en/getting-started.md': '''
[Português](../pt-BR/getting-started.md)

# Getting started

## Install

<!-- snippet: basic.dart#open -->
```dart
final controller = GalleyController();
```

See [pages](reading.md#pages) and the ![logo](../logo/logo.png).

## Close

Call `dispose`.
''',
  'en/reading.md': '''
[Português](../pt-BR/reading.md)

# Reading

## Pages

### Double page

<!-- snippet: basic.dart#show -->
```dart
print('show');
print('page');
```

Back to [the index](README.md).
''',
  'pt-BR/README.md': '''
[English](../en/README.md)

# Documentação do Galley

- [Primeiros passos](getting-started.md): instalar e abrir um livro.
- [Leitura](reading.md): páginas e rolagem.
''',
  'pt-BR/getting-started.md': '''
[English](../en/getting-started.md)

# Primeiros passos

## Instalar

<!-- snippet: basic.dart#open -->
```dart
final controller = GalleyController();
```

Veja [páginas](reading.md#páginas) e o ![logo](../logo/logo.png).

## Fechar

Chame `dispose`.
''',
  'pt-BR/reading.md': '''
[English](../en/reading.md)

# Leitura

## Páginas

### Página dupla

<!-- snippet: basic.dart#show -->
```dart
print('show');
print('page');
```

De volta ao [índice](README.md).
''',
  'snippets/basic.dart': '''
// #docregion open
final controller = GalleyController();
// #enddocregion open

void show() {
    // #docregion show
    print('show');
    print('page');
    // #enddocregion show
}
''',
  'logo/logo.png': 'png',
};

/// Grava [files] dentro de [docRoot]; com [crlf], os fins de linha viram
/// CRLF (clone no Windows com `core.autocrlf`).
void writeDocTree(
  Directory docRoot,
  Map<String, String> files, {
  bool crlf = false,
}) {
  for (final MapEntry(:key, :value) in files.entries) {
    final file = File('${docRoot.path}/$key');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(crlf ? value.replaceAll('\n', '\r\n') : value);
  }
}
