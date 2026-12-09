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
        expect(relativeLinksOf(_read(path)), isEmpty);
      });
    }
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
