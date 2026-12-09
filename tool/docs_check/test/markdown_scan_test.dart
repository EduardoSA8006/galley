import 'dart:io';

import 'package:docs_check/src/markdown_scan.dart';
import 'package:test/test.dart';

void main() {
  test(
    'D4: os quatro arquivos compartilhados com a raiz só importam dart:',
    () {
      for (final name in ['markdown_scan', 'parity', 'snippets', 'files']) {
        final source = File('lib/src/$name.dart').readAsStringSync();
        final directives = RegExp(
          r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
          multiLine: true,
        ).allMatches(source).map((m) => m.group(1)!);
        for (final uri in directives) {
          final local = !uri.contains(':') && !uri.contains('/');
          expect(
            uri.startsWith('dart:') || local,
            isTrue,
            reason: '$name.dart importa $uri',
          );
        }
      }
    },
  );

  group('headingsOf', () {
    test('títulos ATX fora de blocos cercados', () {
      const md = '''
# Um
Texto # não é título
##   Dois ##
    # indentado demais (código)
```
# dentro do bloco
```
~~~~dart
## também dentro
~~~~
### Três
#semespaco
''';
      expect(headingsOf(md), [
        (level: 1, text: 'Um'),
        (level: 2, text: 'Dois'),
        (level: 3, text: 'Três'),
      ]);
    });

    test('CRLF é LF', () {
      expect(headingsOf('# A\r\n\r\n## B\r\n'), [
        (level: 1, text: 'A'),
        (level: 2, text: 'B'),
      ]);
    });
  });

  group('snippetRefsOf', () {
    test('marcador seguido de bloco dart', () {
      const md = '''
<!-- snippet: a.dart#um -->
```dart
x();
  y();
```

<!-- snippet: b.dart#dois -->

```dart
```
''';
      expect(snippetRefsOf(md), [
        (file: 'a.dart', region: 'um', code: 'x();\n  y();\n'),
        (file: 'b.dart', region: 'dois', code: ''),
      ]);
    });

    test('CRLF: o código sai com LF', () {
      const md = '<!-- snippet: a.dart#um -->\r\n```dart\r\nx();\r\n```\r\n';
      expect(snippetRefsOf(md).single.code, 'x();\n');
    });
  });

  test('dartBlocksWithoutMarker', () {
    const md = '''
```dart
solto();
```

<!-- snippet: a.dart#um -->
```dart
marcado();
```

```yaml
a: 1
```
''';
    expect(dartBlocksWithoutMarker(md), ['solto();\n']);
  });

  test('relativeLinksOf', () {
    const md = '''
[Português](../pt-BR/a.md)
See [b](b.md#section), ![img](../logo/x.png "title"), [ext](https://x.dev),
[mail](mailto:a@b.c), [proto](//cdn.x/y), [anchor](#top), <https://auto.link>,
[angle](<c d.md>) and `[code](not-a-link.md)`.

[ref]: refs/def.md#x

```md
[fenced](fenced.md)
```
''';
    expect(relativeLinksOf(md), [
      '../pt-BR/a.md',
      'b.md',
      '../logo/x.png',
      'c d.md',
      'refs/def.md',
    ]);
  });

  test('firstLine', () {
    expect(firstLine('a\r\nb'), 'a');
    expect(firstLine('﻿a\nb'), 'a');
    expect(firstLine(''), isNull);
  });
}
