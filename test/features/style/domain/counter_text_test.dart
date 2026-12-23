import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/style/domain/counter_text.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

void main() {
  group('counterText', () {
    void check(int style, Map<int, String> expected) {
      expected.forEach((n, text) {
        expect(
          counterText(style, n),
          text,
          reason: '${CssKeywords.nameOf(style)} $n',
        );
      });
    }

    test('decimal, sem ponto', () {
      check(CssKeywords.decimal, {1: '1', 27: '27', 0: '0', -3: '-3'});
    });

    test('alfabético; fora da faixa, decimal', () {
      for (final style in [CssKeywords.lowerAlpha, CssKeywords.lowerLatin]) {
        check(style, {1: 'a', 26: 'z', 27: 'aa', 0: '0', -3: '-3'});
      }
      for (final style in [CssKeywords.upperAlpha, CssKeywords.upperLatin]) {
        check(style, {1: 'A', 27: 'AA', 0: '0', -3: '-3'});
      }
    });

    test('romano; fora da faixa, decimal', () {
      check(CssKeywords.upperRoman, {
        1: 'I',
        1999: 'MCMXCIX',
        3999: 'MMMCMXCIX',
        4000: '4000',
        0: '0',
        -3: '-3',
      });
      check(CssKeywords.lowerRoman, {4: 'iv', 4000: '4000', 0: '0'});
    });

    test('símbolos, none e estilos sem desenho próprio', () {
      check(CssKeywords.disc, {7: '•'});
      check(CssKeywords.circle, {7: '◦'});
      check(CssKeywords.square, {7: '▪'});
      check(CssKeywords.none, {7: ''});
      check(CssKeywords.hebrew, {7: '7'});
    });

    test('o maior valor de 32 bits', () {
      check(CssKeywords.decimal, {2147483647: '2147483647'});
      check(CssKeywords.upperRoman, {2147483647: '2147483647'});
      check(CssKeywords.lowerAlpha, {2147483647: 'fxshrxw'});
    });
  });
}
