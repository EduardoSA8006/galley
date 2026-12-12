import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';

Map<String, Object?> _example() => {
  'href': '/chapter1.xhtml',
  'type': 'application/xhtml+xml',
  'title': 'Chapter 1',
  'locations': {
    'fragments': ['p=4'],
    'progression': 0.32,
    'position': 5,
    'totalProgression': 0.15,
    'cssSelector': 'p:nth-child(4)',
  },
  'text': {
    'before': 'The adventure began ',
    'highlight': 'on a rainy night',
    'after': ' in the old town.',
  },
  'extra': 1,
};

void main() {
  group('fromReadiumLocator', () {
    test('Locator de exemplo do Readium → TextAnchor', () {
      final a = TextAnchor.fromReadiumLocator(_example());
      expect(
        a.quote,
        TextQuote(
          'on a rainy night',
          prefix: 'The adventure began ',
          suffix: ' in the old town.',
        ),
      );
      expect(a.href, '/chapter1.xhtml');
      expect(a.progression, 0.32);
      expect(a.start, isNull);
      expect(a.end, isNull);
      expect(a.spineIndex, isNull);
    });

    test('campos desconhecidos são ignorados; before/after ausentes', () {
      final a = TextAnchor.fromReadiumLocator({
        'href': 'c.xhtml',
        'type': 'text/html',
        'zzz': [1],
        'text': {'highlight': 'x', 'other': 2},
      });
      expect(a.quote, TextQuote('x'));
      expect(a.progression, isNull);
    });

    test('progression inteira (0 e 1) é aceita', () {
      final a = TextAnchor.fromReadiumLocator({
        'href': 'c.xhtml',
        'locations': {'progression': 1},
        'text': {'highlight': 'x'},
      });
      expect(a.progression, 1.0);
    });

    test('tira o #fragmento do href', () {
      final a = TextAnchor.fromReadiumLocator({
        'href': 'c.xhtml#p4',
        'text': {'highlight': 'x'},
      });
      expect(a.href, 'c.xhtml');
    });

    test('rejeita entradas inválidas com InvalidPositionException', () {
      Map<String, Object?> base() => {
        'href': 'c.xhtml',
        'text': {'highlight': 'x'},
      };
      final bad = <String, Object?>{
        'não é mapa': 'texto',
        'null': null,
        'sem href': (base()..remove('href')),
        'href vazio': (base()..['href'] = ''),
        'só fragmento': (base()..['href'] = '#a'),
        'href de tipo errado': (base()..['href'] = 3),
        'sem text': (base()..remove('text')),
        'text de tipo errado': (base()..['text'] = 'x'),
        'sem highlight': (base()..['text'] = <String, Object?>{}),
        'highlight vazio': (base()..['text'] = {'highlight': ''}),
        'highlight de tipo errado': (base()..['text'] = {'highlight': 1}),
        'before de tipo errado': (base()
          ..['text'] = {'highlight': 'x', 'before': 1}),
        'progression 2': (base()..['locations'] = {'progression': 2}),
        'progression negativa': (base()..['locations'] = {'progression': -1}),
        'progression NaN': (base()
          ..['locations'] = {'progression': double.nan}),
        'progression de tipo errado': (base()
          ..['locations'] = {'progression': '0.5'}),
        'locations de tipo errado': (base()..['locations'] = 3),
      };
      for (final e in bad.entries) {
        expect(
          () => TextAnchor.fromReadiumLocator(e.value),
          throwsA(isA<InvalidPositionException>()),
          reason: e.key,
        );
      }
    });
  });

  group('toReadiumLocator', () {
    final anchor = TextAnchor.fromQuote(
      TextQuote('alvo', prefix: 'antes ', suffix: ' depois'),
      href: 'c1.xhtml',
      progression: 0.5,
    );

    test('formato completo', () {
      expect(anchor.toReadiumLocator(title: 'Cap 1', totalProgression: 0.25), {
        'href': 'c1.xhtml',
        'type': 'application/xhtml+xml',
        'title': 'Cap 1',
        'locations': {'progression': 0.5, 'totalProgression': 0.25},
        'text': {'before': 'antes ', 'highlight': 'alvo', 'after': ' depois'},
      });
    });

    test('omite nulos, before/after vazios e locations vazio', () {
      final a = TextAnchor.fromQuote(TextQuote('alvo'), href: 'c1.xhtml');
      expect(a.toReadiumLocator(), {
        'href': 'c1.xhtml',
        'type': 'application/xhtml+xml',
        'text': {'highlight': 'alvo'},
      });
    });

    test('sem href lança StateError', () {
      expect(
        () => TextAnchor.fromQuote(TextQuote('a')).toReadiumLocator(),
        throwsStateError,
      );
    });

    test('href vazio lança StateError, como href nulo', () {
      expect(
        () => TextAnchor.fromQuote(TextQuote('a'), href: '').toReadiumLocator(),
        throwsStateError,
      );
    });

    test(
      'totalProgression fora de [0, 1] ou type vazio lança ArgumentError',
      () {
        for (final v in [-0.1, 1.5, double.nan, double.infinity]) {
          expect(
            () => anchor.toReadiumLocator(totalProgression: v),
            throwsArgumentError,
            reason: '$v',
          );
        }
        expect(() => anchor.toReadiumLocator(type: ''), throwsArgumentError);
        expect(
          anchor.toReadiumLocator(totalProgression: 0),
          isA<Map<String, Object?>>(),
        );
        expect(
          anchor.toReadiumLocator(totalProgression: 1),
          isA<Map<String, Object?>>(),
        );
      },
    );

    test('ida e volta', () {
      final withPos = TextAnchor(
        start: const DocumentPosition(1, 2, 3, href: 'c1.xhtml'),
        end: const DocumentPosition(1, 2, 7),
        quote: TextQuote('alvo', prefix: 'a ', suffix: ' b'),
        progression: 0.5,
      );
      for (final a in [anchor, withPos]) {
        final back = TextAnchor.fromReadiumLocator(a.toReadiumLocator());
        expect(back.quote, a.quote);
        expect(back.href, a.href);
        expect(back.progression, a.progression);
        expect(back.start, isNull);
        expect(back.end, isNull);
      }
    });
  });

  group('Web Annotation', () {
    // Exemplo 23 do W3C Web Annotation Data Model (§4.2.4), dentro de um alvo.
    Map<String, Object?> w3c() => {
      'source': 'http://example.org/page1',
      'selector': {
        'type': 'TextQuoteSelector',
        'exact': 'anotation',
        'prefix': 'this is an ',
        'suffix': ' that has some',
      },
    };

    final anchor = TextAnchor.fromQuote(
      TextQuote('alvo', prefix: 'a ', suffix: ' b'),
      href: 'c1.xhtml',
      progression: 0.4,
    );

    test('exemplo do W3C Web Annotation Data Model §4.2.4', () {
      final a = TextAnchor.fromWebAnnotationTarget(w3c());
      expect(
        a.quote,
        TextQuote('anotation', prefix: 'this is an ', suffix: ' that has some'),
      );
      expect(a.start, isNull);
      expect(a.end, isNull);
      expect(a.href, isNull);
      expect(a.spineIndex, isNull);
      expect(a.progression, isNull);
    });

    test('selector em lista com TextPositionSelector antes', () {
      final target = w3c();
      final quote = target['selector']! as Map<String, Object?>;
      target['selector'] = [
        {'type': 'TextPositionSelector', 'start': 10, 'end': 19},
        quote,
        {'type': 'TextQuoteSelector', 'exact': 'outro'},
      ];
      expect(
        TextAnchor.fromWebAnnotationTarget(target).quote.exact,
        'anotation',
      );
    });

    test('refinedBy é ignorado', () {
      final target = {
        'source': 'http://example.org/page1',
        'selector': {
          'type': 'CssSelector',
          'value': '#a',
          'refinedBy': {'type': 'TextQuoteSelector', 'exact': 'interno'},
        },
      };
      expect(
        () => TextAnchor.fromWebAnnotationTarget(target),
        throwsA(isA<InvalidPositionException>()),
      );
      final ok = {
        'source': 'x',
        'selector': {
          'type': 'TextQuoteSelector',
          'exact': 'fora',
          'refinedBy': {'type': 'TextQuoteSelector', 'exact': 'interno'},
        },
      };
      expect(TextAnchor.fromWebAnnotationTarget(ok).quote.exact, 'fora');
    });

    test('sem TextQuoteSelector lança', () {
      final bad = <Object?>[
        null,
        'http://example.org/page1',
        42,
        <Object?>[],
        <String, Object?>{'source': 'x'},
        {'source': 'x', 'selector': <Object?>[]},
        {'source': 'x', 'selector': 'TextQuoteSelector'},
        {
          'source': 'x',
          'selector': {'type': 'TextPositionSelector', 'start': 1, 'end': 2},
        },
        {
          'source': 'x',
          'selector': [
            {'type': 'TextPositionSelector', 'start': 1, 'end': 2},
            'lixo',
          ],
        },
        // A anotação inteira, não o alvo.
        {
          'type': 'Annotation',
          'target': {'source': 'x', 'selector': <String, Object?>{}},
        },
        {
          'source': 'x',
          'selector': {'type': 'TextQuoteSelector', 'exact': ''},
        },
        {
          'source': 'x',
          'selector': {'type': 'TextQuoteSelector'},
        },
        {
          'source': 'x',
          'selector': {'type': 'TextQuoteSelector', 'exact': 5},
        },
        {
          'source': 'x',
          'selector': {'type': 'TextQuoteSelector', 'exact': 'a', 'prefix': 3},
        },
        {
          'source': 'x',
          'selector': {
            'type': 'TextQuoteSelector',
            'exact': 'a',
            'suffix': <Object?>[],
          },
        },
      ];
      for (final json in bad) {
        expect(
          () => TextAnchor.fromWebAnnotationTarget(json),
          throwsA(isA<InvalidPositionException>()),
          reason: '$json',
        );
      }
    });

    test('toWebAnnotationTarget não emite TextPositionSelector nem chaves '
        'vazias', () {
      final bare = TextAnchor.fromQuote(TextQuote('so'));
      expect(bare.toWebAnnotationTarget(source: 's'), {
        'source': 's',
        'selector': {'type': 'TextQuoteSelector', 'exact': 'so'},
      });
      final full = anchor.toWebAnnotationTarget(source: 'http://x/c1');
      expect(full, {
        'source': 'http://x/c1',
        'selector': {
          'type': 'TextQuoteSelector',
          'exact': 'alvo',
          'prefix': 'a ',
          'suffix': ' b',
        },
      });
      expect(full.containsKey('type'), isFalse);
      final only = TextAnchor.fromQuote(TextQuote('so', suffix: 'x'));
      final sel =
          only.toWebAnnotationTarget(source: 's')['selector']!
              as Map<String, Object?>;
      expect(sel.keys, ['type', 'exact', 'suffix']);
      expect(
        () => anchor.toWebAnnotationTarget(source: ''),
        throwsArgumentError,
      );
    });

    test('ida e volta', () {
      final withPos = TextAnchor(
        start: const DocumentPosition(1, 2, 3, href: 'c1.xhtml'),
        end: const DocumentPosition(1, 2, 7),
        quote: TextQuote('alvo', prefix: 'a ', suffix: ' b'),
      );
      for (final a in [anchor, withPos]) {
        final back = TextAnchor.fromWebAnnotationTarget(
          a.toWebAnnotationTarget(source: 'http://x/c1'),
        );
        expect(back.quote, a.quote);
        expect(back.start, isNull);
        expect(back.href, isNull);
      }
      expect(
        TextAnchor.fromWebAnnotationTarget(
          TextAnchor.fromWebAnnotationTarget(w3c())
              .toWebAnnotationTarget(source: 'http://example.org/page1'),
        ).quote,
        TextAnchor.fromWebAnnotationTarget(w3c()).quote,
      );
    });
  });
}
