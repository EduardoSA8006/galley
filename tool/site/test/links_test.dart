import 'package:site/site.dart';
import 'package:test/test.dart';

void main() {
  String rewrite(String href, {String lang = 'en', String from = 'a.md'}) =>
      rewriteHref(href, lang: lang, fromFile: from, commit: 'abc');

  group('guia da mesma língua', () {
    test('x.md → /docs/<lang>/x/', () {
      expect(rewrite('reading.md'), '/docs/en/reading/');
      expect(rewrite('./reading.md'), '/docs/en/reading/');
      expect(rewrite('leitura.md', lang: 'pt-BR'), '/docs/pt-BR/leitura/');
    });

    test('x.md#a → /docs/<lang>/x/#a', () {
      expect(rewrite('reading.md#pages'), '/docs/en/reading/#pages');
    });

    test('README.md → /docs/<lang>/', () {
      expect(rewrite('README.md'), '/docs/en/');
      expect(rewrite('README.md#guides'), '/docs/en/#guides');
    });

    test('de um guia numa subpasta', () {
      expect(rewrite('b.md', from: 'sub/a.md'), '/docs/en/sub/b/');
      expect(rewrite('../reading.md', from: 'sub/a.md'), '/docs/en/reading/');
      expect(rewrite('README.md', from: 'sub/a.md'), '/docs/en/sub/');
    });
  });

  group('entre línguas', () {
    test('../<outra>/x.md → /docs/<outra>/x/', () {
      expect(rewrite('../pt-BR/reading.md'), '/docs/pt-BR/reading/');
      expect(rewrite('../en/reading.md', lang: 'pt-BR'), '/docs/en/reading/');
    });

    test('a âncora vai junto', () {
      expect(
        rewrite('../pt-BR/reading.md#seleção-destaques-e-notas'),
        '/docs/pt-BR/reading/#seleção-destaques-e-notas',
      );
    });

    test('o README da outra língua vira o índice dela', () {
      expect(rewrite('../pt-BR/README.md'), '/docs/pt-BR/');
    });
  });

  test('../logo/f.png → /logo/f.png', () {
    expect(rewrite('../logo/galley-logo.svg'), '/logo/galley-logo.svg');
  });

  group('fora de doc/ → GitHub no commit', () {
    test('arquivo na raiz do repositório', () {
      expect(
        rewrite('../../benchmark/README.md'),
        'https://github.com/EduardoSA8006/galley/blob/abc/benchmark/README.md',
      );
    });

    test('mantém a âncora', () {
      expect(
        rewrite('../../benchmark/README.md#o-modo-wide'),
        'https://github.com/EduardoSA8006/galley/blob/abc/benchmark/README.md'
        '#o-modo-wide',
      );
    });

    test('pasta de doc/ que o site não publica (trechos)', () {
      expect(
        rewrite('../snippets/basic.dart'),
        'https://github.com/EduardoSA8006/galley/blob/abc/doc/snippets/basic.dart',
      );
    });

    test('pasta', () {
      expect(
        rewrite('../../example/'),
        'https://github.com/EduardoSA8006/galley/blob/abc/example/',
      );
    });
  });

  group('ficam como estão', () {
    test('âncora na mesma página', () {
      expect(rewrite('#pages'), '#pages');
    });

    test('URLs absolutas e esquemas', () {
      for (final href in [
        'https://pub.dev/packages/galley',
        'http://example.com/a.md',
        '//example.com/a.md',
        'mailto:someone@example.com',
      ]) {
        expect(rewrite(href), href);
      }
    });

    test('caminho absoluto e caminho que sai do repositório', () {
      expect(rewrite('/docs/en/'), '/docs/en/');
      expect(rewrite('../../../outside.md'), '../../../outside.md');
    });
  });
}
