// A leitura de links mora no pacote de ferramenta `tool/docs_check`, que não
// é dependência da raiz: importar por caminho relativo é a forma de
// compartilhá-la sem mexer nas dependências do pacote publicado (D4 do plano
// da beta 0.1.0; o arquivo importado só usa `dart:`).
// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/docs_check/lib/src/files.dart';
import '../../tool/docs_check/lib/src/markdown_scan.dart';

const _site = 'https://galley.eduardoalves.online/docs';
const _github = 'https://github.com/EduardoSA8006/galley/blob/main';

/// Cópia local do padrão de referências internas da guarda dos dartdocs
/// (`tool/api_surface/test/support/public_docs.dart`, `docProblem`): o
/// pacote `api_surface` não é alcançável daqui. Mudou lá, muda aqui (A5).
final _internalCased = RegExp(r'\bSP\d|\b7a/7b\b|\bD\d+\b');
final _internalAnyCase = RegExp(
  r'\bTask \d|\bspec\b|\bruling\b|PENDENCIAS|§\s?\d|fix round|readlivra'
  r'|subprojeto|\.superpowers|\bdocs/',
  caseSensitive: false,
);

/// Como no `docProblem`: blocos cercados, trechos entre crases e URLs não
/// contam (sem isso, `…/docs/en/` casaria `\bdocs/`).
final _fenced = RegExp(r'```.*?```', dotAll: true);
final _inlineCode = RegExp('`[^`\n]*`');
final _url = RegExp(r'https?://\S+');

/// Primeira referência interna de [md], ou `null`.
String? _internalReference(String md) {
  final text = md
      .replaceAll(_fenced, ' ')
      .replaceAll(_inlineCode, ' ')
      .replaceAll(_url, ' ');
  return (_internalCased.firstMatch(text) ?? _internalAnyCase.firstMatch(text))
      ?.group(0);
}

/// Atributos `src`/`href` de HTML cru (`<img>`, `<a>`, `<source>`…), que o
/// `relativeLinksOf` não vê (só lê a sintaxe Markdown).
final _htmlUrlAttribute = RegExp(
  r'''\b(?:src|href|srcset)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  caseSensitive: false,
);
final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]*:');

/// Destinos relativos em `src`/`href` de HTML cru de [md], fora de blocos
/// cercados e de trechos entre crases (sem esquema, sem `//`, não só `#…`).
List<String> _relativeHtmlUrls(String md) {
  final text = md.replaceAll(_fenced, ' ').replaceAll(_inlineCode, ' ');
  return [
    for (final m in _htmlUrlAttribute.allMatches(text))
      if ((m[1] ?? m[2]!).trim() case final url
          when url.isNotEmpty &&
              !url.startsWith('#') &&
              !url.startsWith('//') &&
              !_scheme.hasMatch(url))
        url,
  ];
}

/// Links e imagens relativos de [md], em Markdown e em HTML cru.
List<String> _relativeUrls(String md) => [
  ...relativeLinksOf(md),
  ..._relativeHtmlUrls(md),
];

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('links absolutos (o pub.dev não leva docs/ nem benchmark/)', () {
    for (final path in [
      'README.md',
      'README.pt-BR.md',
      'example/README.md',
      'CHANGELOG.md',
    ]) {
      test('$path sem link ou imagem relativa', () {
        expect(_relativeUrls(_read(path)), isEmpty);
      });
    }

    test('pega link e imagem relativos em Markdown e em HTML', () {
      expect(_relativeUrls('[x](doc/en/README.md)'), ['doc/en/README.md']);
      expect(_relativeUrls('![logo](doc/logo/galley-logo.svg)'), [
        'doc/logo/galley-logo.svg',
      ]);
      expect(_relativeUrls('<img src="doc/logo/galley-logo.svg" alt="">'), [
        'doc/logo/galley-logo.svg',
      ]);
      expect(_relativeUrls("<a href='README.pt-BR.md'>Português</a>"), [
        'README.pt-BR.md',
      ]);
      expect(
        _relativeUrls(
          '<p><img src="https://example.com/a.svg"><a href="#top">x</a>'
          '<a href="//example.com/b">y</a></p>\n`<img src="code.svg">`',
        ),
        isEmpty,
      );
    });
  });

  test('README.md com no máximo 90 linhas', () {
    expect(markdownLines(_read('README.md')).length, lessThanOrEqualTo(90));
  });

  test('README.md aponta para os guias em inglês (site e GitHub)', () {
    final md = _read('README.md');
    expect(md, contains('$_site/en/'));
    expect(md, contains('$_github/doc/en/README.md'));
  });

  test('README.pt-BR.md aponta para os guias em português (site e GitHub)', () {
    final md = _read('README.pt-BR.md');
    expect(md, contains('$_site/pt-BR/'));
    expect(md, contains('$_github/doc/pt-BR/README.md'));
  });

  test('as 5 primeiras linhas de cada README ligam o outro', () {
    String top(String path) => markdownLines(_read(path)).take(5).join('\n');
    expect(top('README.md'), contains('$_github/README.pt-BR.md'));
    expect(top('README.pt-BR.md'), contains('$_github/README.md'));
  });

  for (final path in ['README.md', 'README.pt-BR.md']) {
    test('$path sem referências internas', () {
      expect(_internalReference(_read(path)), isNull);
    });

    test('$path cita o NOTICE', () {
      expect(_read(path), contains('NOTICE'));
    });
  }

  test('os READMEs entram na conferência dos trechos', () {
    final paths = [
      for (final file in docsMarkdownFiles(Directory.current))
        file.path.replaceAll(r'\', '/'),
    ];
    for (final readme in [
      'README.md',
      'README.pt-BR.md',
      'example/README.md',
    ]) {
      expect(paths, contains(endsWith('/$readme')));
    }
  });

  test('padrão local: pega referência interna e deixa passar URL', () {
    expect(_internalReference('See docs/PENDENCIAS.md.'), isNotNull);
    expect(_internalReference('Done in SP7.'), isNotNull);
    expect(_internalReference('Guides: $_site/en/'), isNull);
    expect(_internalReference('Run `dart run tool/docs/x.dart`.'), isNull);
  });
}
