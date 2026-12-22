// Palavra que não cabe na linha (issue 112), com o medidor real e as fontes
// de `test/fixtures/fonts/`: o motor a parte entre dois caracteres. Com
// padrões do idioma, a linha termina numa sílaba, com hífen, mesmo onde a
// hifenização normal não age (`hyphens: manual`, o inicial, como nos
// títulos); sem padrões, o corte por caractere não deixa letra sozinha.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/domain/page_semantics.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/paint_fixture.dart' show realPages;
import '../../../support/real_fonts.dart';

/// Páginas de [text] num [tag] de [width] px, corpo 29 px.
Future<List<PageContent>> _pages(
  String text, {
  String tag = 'h1',
  String lang = 'pt',
  double width = 125,
  String style = '',
}) => realPages(
  chapter(
    '<div lang="$lang"><$tag>$text</$tag></div>',
    css:
        'body{margin:0;font-family:"Serif"} div{width:${width}px} '
        'h1,p{margin:0;font-size:29px;font-weight:400;$style}',
  ),
);

/// As linhas pintadas, sem os U+00AD que não se veem nem o branco final.
List<String> _lines(List<PageContent> pages) => [
  for (final page in pages)
    for (final item in page.items.whereType<TextLinesItem>())
      for (var l = 0; l < item.lineCount; l++)
        () {
          final m = page.paragraphs[item.paragraph];
          final info = m.lineAt(item.firstLine + l);
          return m.spec.text
              .substring(info.start, info.end)
              .replaceAll('\u00AD', '')
              .trimRight();
        }(),
];

void main() {
  setUpAll(loadRealFonts);

  group('com padrões do idioma, quebra na sílaba com hífen', () {
    for (final tag in ['h1', 'p']) {
      test('$tag em português', () async {
        expect(_lines(await _pages('Correntes Quebradas', tag: tag)), [
          'Corren-',
          'tes Que-',
          'bradas',
        ]);
      });

      test('$tag em inglês', () async {
        expect(
          _lines(await _pages('Broken Understanding', tag: tag, lang: 'en')),
          ['Broken', 'Under-', 'standing'],
        );
      });

      test('$tag em alemão', () async {
        expect(
          _lines(
            await _pages(
              'Die Geschwindigkeitsbegrenzung',
              tag: tag,
              lang: 'de',
            ),
          ),
          ['Die Ge-', 'schwin-', 'digkeits-', 'begren-', 'zung'],
        );
      });
    }

    test('título centralizado', () async {
      expect(
        _lines(await _pages('Correntes Quebradas', style: 'text-align:center')),
        ['Corren-', 'tes Que-', 'bradas'],
      );
    });

    test('só a palavra que não cabe ganha hífen', () async {
      expect(_lines(await _pages('O Correntes foram sim quebradas')), [
        'O Cor-',
        'rentes',
        'foram',
        'sim que-',
        'bradas',
      ]);
    });

    // Decisão do mantenedor: `none` do livro vale para a palavra que cabe.
    test('hyphens: none do livro', () async {
      expect(
        _lines(await _pages('Correntes Quebradas', style: 'hyphens:none')),
        ['Corren-', 'tes Que-', 'bradas'],
      );
    });
  });

  group('sem padrões, nenhuma letra sozinha', () {
    for (final (name, lang) in [('sem idioma', ''), ('esperanto', 'eo')]) {
      for (final width in [125.0, 100.0]) {
        test('$name, ${width.toInt()} px', () async {
          final lines = _lines(
            await _pages('Correntes Quebradas', lang: lang, width: width),
          );
          expect(lines.join(), isNot(contains('-')));
          final words = lines.expand((l) => l.split(' '));
          expect(words.where((w) => w.length < 2), isEmpty, reason: '$lines');
        });
      }
    }
  });

  group('não muda', () {
    test('palavras que cabem', () async {
      expect(_lines(await _pages('Uma casa bem pequena', width: 140)), [
        'Uma casa',
        'bem',
        'pequena',
      ]);
    });

    test('hyphens: auto', () async {
      expect(
        _lines(await _pages('Correntes Quebradas', style: 'hyphens:auto')),
        ['Corren-', 'tes Que-', 'bradas'],
      );
    });

    test('hífen opcional do livro', () async {
      expect(_lines(await _pages('Corren&#173;tes')), ['Corren-', 'tes']);
    });

    test('japonês quebra entre ideogramas, sem hífen', () async {
      final lines = _lines(await _pages('吾輩猫名前無日本語文字', lang: 'ja'));
      expect(lines.length, greaterThan(1));
      expect(lines.join(), '吾輩猫名前無日本語文字');
    });

    // O hífen inserido não é texto do livro: um toque nele não pode valer a
    // primeira letra da linha seguinte.
    test(
      'toque longo em qualquer ponto nunca seleciona uma letra só',
      () async {
        final page = (await _pages('Correntes Quebradas')).single;
        final short = <String>{};
        for (final span in page.positions) {
          final y = span.rect.top + span.rect.height / 2;
          for (var x = span.rect.left; x < span.rect.right; x += 1) {
            final word = wordRangeAtPoint(page, x, y);
            if (word == null) continue;
            if (word.end.offset - word.start.offset < 2) short.add('$word');
          }
        }
        expect(short, isEmpty);
      },
    );

    for (final lang in ['pt', '']) {
      test('leitor de tela lê a palavra inteira (lang="$lang")', () async {
        final pages = await _pages('Correntes Quebradas', lang: lang);
        expect(
          semanticsText(pageSemanticsParts(pages.single)),
          'Correntes Quebradas',
        );
      });
    }
  });
}
