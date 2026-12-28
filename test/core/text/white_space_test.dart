import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/text/white_space.dart';

void main() {
  for (final (name, isSpace, collapse, split, one, many) in [
    (
      r'\s do RegExp',
      isRegExpSpace,
      collapseRegExpSpace,
      splitRegExpSpace,
      RegExp(r'\s'),
      RegExp(r'\s+'),
    ),
    (
      'espaço do HTML',
      isHtmlSpace,
      collapseHtmlSpace,
      splitHtmlSpace,
      RegExp(r'[ \t\r\n\f]'),
      RegExp(r'[ \t\r\n\f]+'),
    ),
  ]) {
    group(name, () {
      void same(String s) {
        final reason = s.length < 100 ? jsonEncode(s) : '${s.length} unidades';
        expect(collapse(s) == s.replaceAll(many, ' '), isTrue, reason: reason);
        expect(split(s), [
          for (final t in s.split(many))
            if (t.isNotEmpty) t,
        ], reason: reason);
      }

      test('todas as unidades UTF-16', () {
        for (var c = 0; c <= 0xFFFF; c++) {
          final s = String.fromCharCode(c);
          if (isSpace(c) != one.hasMatch(s)) fail('U+${c.toRadixString(16)}');
        }
      });

      test('casos', () {
        for (final s in [
          '', ' ', '  ', 'a', ' a', 'a ', 'a b', 'a  b', '\ta\n', '\uFEFF', //
          '\uFEFFa\uFEFF', 'A\u00A0 B', '\u{1F600} \u{1F600}', '\uD800 \uDC00',
          'a' * 100000, ' ' * 100000, 'a ' * 50000, 'a\t\u2003' * 50000,
        ]) {
          same(s);
        }
      });

      test('sorteados', () {
        const alphabet =
            '  \t\n\r\f\v\u0085\u00A0\u2003\u2028\u3000\uFEFF\u180E\u200BabZé';
        final random = Random(1);
        for (var i = 0; i < 20000; i++) {
          same(
            [
              for (var n = random.nextInt(12); n > 0; n--)
                alphabet[random.nextInt(alphabet.length)],
            ].join(),
          );
        }
      });
    });
  }
}
