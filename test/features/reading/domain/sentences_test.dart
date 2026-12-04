// Segmentação de frases por regras (Task 3 da 7b): terminadores,
// fechamentos, abreviações por idioma e partição das frases longas.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reading/domain/sentences.dart';

/// Laço de [nextSentence] devolvendo as substrings.
List<String> segment(
  String s,
  String? lang, {
  int maxChars = kMaxSentenceChars,
  bool Function(int offset)? isCloser,
}) => [
  for (final r in ranges(s, lang, maxChars: maxChars, isCloser: isCloser))
    s.substring(r.start, r.end),
];

List<({int start, int end})> ranges(
  String s,
  String? lang, {
  int maxChars = kMaxSentenceChars,
  bool Function(int offset)? isCloser,
}) {
  final out = <({int start, int end})>[];
  var from = 0;
  while (true) {
    final r = nextSentence(
      s,
      from,
      language: lang,
      maxChars: maxChars,
      isCloser: isCloser,
    );
    if (r == null) return out;
    expect(r.end, greaterThan(r.start));
    expect(r.start, greaterThanOrEqualTo(from));
    out.add(r);
    from = r.end;
  }
}

void main() {
  group('pt', () {
    test('abreviação não quebra', () {
      expect(segment('O Sr. Silva chegou. Ela saiu.', 'pt'), [
        'O Sr. Silva chegou.',
        'Ela saiu.',
      ]);
    });

    test('números e ordinais não quebram', () {
      final s = segment('Pi vale 3.14 e pronto. O 1.º lugar ficou. Fim.', 'pt');
      expect(s, hasLength(3));
      expect(s.first, 'Pi vale 3.14 e pronto.');
      expect(s[1], 'O 1.º lugar ficou.');
    });

    test('reticências seguidas de minúscula não quebram', () {
      expect(segment('Ele hesitou… e foi. Depois… Nada.', 'pt'), [
        'Ele hesitou… e foi.',
        'Depois…',
        'Nada.',
      ]);
    });

    test('reticências de três pontos', () {
      expect(segment('Ele hesitou... e foi. Depois... Nada.', 'pt-BR'), [
        'Ele hesitou... e foi.',
        'Depois...',
        'Nada.',
      ]);
    });
  });

  test('iniciais', () {
    expect(segment('J. R. R. Tolkien escreveu. Fim.', 'pt'), hasLength(2));
  });

  group('por idioma', () {
    test('en', () {
      expect(
        segment('I like fruit, e.g. apples. Next one.', 'en'),
        hasLength(2),
      );
    });
    test('de', () {
      expect(segment('Nr. 5 ist da. Gut.', 'de'), hasLength(2));
    });
    test('fr', () {
      expect(segment('M. Dupont est là. Oui.', 'fr'), hasLength(2));
    });
    test('es', () {
      expect(segment('La Dra. Ruiz llegó. Bien.', 'es'), hasLength(2));
    });
    test('subtag regional usa a lista do idioma', () {
      expect(segment('I like fruit, e.g. apples. Next.', 'en-US'), [
        'I like fruit, e.g. apples.',
        'Next.',
      ]);
    });
  });

  group('fechamentos', () {
    test('aspas', () {
      expect(segment('“Vem!” Ela veio.', 'pt'), ['“Vem!”', 'Ela veio.']);
    });
    test('parênteses', () {
      expect(segment('(Assim foi.) Depois.', 'pt'), [
        '(Assim foi.)',
        'Depois.',
      ]);
    });
    test('isCloser (chamada de nota)', () {
      const s = 'secou.1 Fim.';
      expect(segment(s, 'pt', isCloser: (o) => s[o] == '1'), [
        'secou.1',
        'Fim.',
      ]);
      expect(segment(s, 'pt'), hasLength(1));
    });
  });

  test('CJK quebra sem branco', () {
    expect(segment('今日は晴れ。明日は雨！本当？', 'ja'), ['今日は晴れ。', '明日は雨！', '本当？']);
  });

  test('árabe', () {
    expect(segment('هل أنت هنا؟ نعم۔ حسنا.', 'ar'), hasLength(3));
  });

  test('hebraico', () {
    expect(segment('שלום. מה נשמע?', 'he'), hasLength(2));
  });

  group('quebras e brancos', () {
    test('linha sempre quebra', () {
      expect(segment('Linha um\nLinha dois', 'pt'), ['Linha um', 'Linha dois']);
    });
    test('brancos iniciais e finais ficam de fora; null no fim', () {
      const s = '  \n Olá.   \n  ';
      expect(ranges(s, 'pt'), [(start: 4, end: 8)]);
      expect(nextSentence(s, 8), isNull);
      expect(nextSentence('', 0), isNull);
    });
  });

  group('partição', () {
    test('corta na última vírgula da janela', () {
      final s = 'palavra, ' * 40;
      expect(s.length, 360);
      final first = segment(s, 'pt').first;
      expect(first.length, inInclusiveRange(150, 300));
      expect(first, endsWith(','));
    });

    test('separador fora da janela não conta', () {
      final s = 'a; ${'b' * 400}';
      final first = ranges(s, 'pt').first;
      expect(first.end, isNot(2));
      expect(first, (start: 0, end: 300));
    });

    test('CJK sem separador corta em maxChars', () {
      final s = '漢' * 400;
      expect(ranges(s, 'zh'), [(start: 0, end: 300), (start: 300, end: 400)]);
    });

    test('não corta par substituto', () {
      final s = '${'a' * 299}\u{20000}${'a' * 100}';
      expect(s.codeUnitAt(299), 0xD840);
      final r = ranges(s, 'pt');
      expect(r.first, (start: 0, end: 299));
      expect(r[1].start, 299);
    });

    test('exatamente maxChars sem terminador, seguida de quebra', () {
      final body = '${'a ' * 149}ab';
      expect(body.length, 300);
      for (final br in ['\n', '\r', ' ', ' ', '  \n']) {
        expect(segment('$body${br}Fim.', 'pt'), [body, 'Fim.'], reason: br);
      }
      expect(segment(body, 'pt'), [body]);
      expect(segment('$body   ', 'pt'), [body]);
    });

    test('frase de exatamente maxChars não é partida', () {
      final s = '${'a ' * 149}a.\nFim.';
      expect(segment(s, 'pt'), [s.substring(0, 300), 'Fim.']);
    });
  });

  test('sem idioma usa a união das listas', () {
    expect(segment('O Sr. Silva chegou.', null), hasLength(1));
    expect(segment('O Sr. Silva chegou.', 'xx'), hasLength(1));
  });

  test('listas de abreviações', () {
    expect(
      kSentenceAbbreviations.keys,
      unorderedEquals(['pt', 'en', 'es', 'fr', 'de']),
    );
    expect(kSentenceAbbreviations['de'], contains('z.B'));
    expect(kMaxSentenceChars, 300);
  });
}
