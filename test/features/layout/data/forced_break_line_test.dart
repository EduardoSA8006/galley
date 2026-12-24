// Depois de uma quebra forçada (`<br/>`, fim de linha em `white-space: pre`)
// a palavra seguinte começa a linha dela, qualquer que seja o primeiro
// caractere: nada foi partido e nenhuma linha em branco aparece.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_text_measurer.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/overflow_word.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

import '../../../support/blank_lines.dart';
import '../../../support/layout_fixture.dart';
import '../../../support/real_fonts.dart';

const String _css =
    'body{margin:0;font-family:Serif,ArabicF,CJKF;font-size:16px} p{margin:0}';

/// Os que nunca começam linha, os que se colam à palavra antes ou depois,
/// uma marca que se combina e o U+2060 do próprio livro.
const List<String> _starts = [
  ')', ']', '}', '!', '?', '.', ',', ':', ';', '/', '’', '”', //
  '“', '«', '»', '‹', '›', '…', '‐', '–', '—', '-', '·', '%', '\u0301', //
  '\u2060',
];

void main() {
  setUpAll(loadRealFonts);

  for (final (name, measurer) in <(String, TextMeasurer)>[
    ('medidor de testes', FakeTextMeasurer()),
    ('motor real', const FlutterTextMeasurer()),
  ]) {
    group(name, () {
      List<String> lines(String body, [double width = 276]) => laidTexts(
        paragraphOf(body, css: _css, containingWidth: width),
        measurer,
        width,
      );

      for (final (kind, style, before, after) in [
        ('comum', '', 'aa bb', 'cc dd'),
        ('justificado', 'text-align:justify', 'aa bb', 'cc dd'),
        ('da direita para a esquerda', 'direction:rtl', 'אב גד', 'הו זח'),
      ]) {
        test('<br/> antes de cada caractere, $kind', () {
          for (final c in _starts) {
            // Com vírgula, letra e nada de especial antes da quebra.
            for (final end in ['', ',', '”']) {
              expect(lines('<p style="$style">$before$end<br/>$c$after</p>'), [
                '$before$end\n',
                '$c$after',
              ], reason: 'U+${c.codeUnitAt(0).toRadixString(16)} "$end"');
            }
          }
        });
      }

      test('<br/> seguidos: só as linhas em branco do livro', () {
        for (final c in _starts) {
          expect(lines('<p>aa<br/><br/>${c}bb<br/><br/><br/>${c}cc</p>'), [
            'aa\n',
            '\n',
            '${c}bb\n',
            '\n',
            '\n',
            '${c}cc',
          ], reason: 'U+${c.codeUnitAt(0).toRadixString(16)}');
        }
      });

      test('white-space: pre e pre-wrap', () {
        for (final mode in ['pre', 'pre-wrap', 'pre-line']) {
          for (final c in _starts) {
            expect(
              lines('<p style="white-space:$mode">aa\n${c}bb\n\n${c}cc</p>'),
              ['aa\n', '${c}bb\n', '\n', '${c}cc'],
              reason: '$mode U+${c.codeUnitAt(0).toRadixString(16)}',
            );
          }
        }
      });

      test('a palavra partida de verdade continua tratada', () {
        // Não cabe na linha: nenhuma letra ou pontuação sozinha.
        for (final body in [
          '<p>aa<br/>’aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!</p>',
          '<p>aa<br/>aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa’</p>',
        ]) {
          for (var width = 60.0; width < 140; width += 4) {
            final out = lines(body, width);
            expect(out.first, 'aa\n');
            expect(out.length, greaterThan(2));
            expect(out[1].length, greaterThan(2), reason: '$width $out');
            expect(out.last, isNot(anyOf('!', '’', 'a')), reason: '$out');
          }
        }
      });
    });
  }

  test('a quebra forçada não parte palavra', () {
    for (final c in _starts) {
      expect(cutsWord('aa\n${c}bb', 3), isFalse, reason: c);
    }
    // Sem ela, parte.
    expect(cutsWord('aa’bb', 2), isTrue);
    expect(cutsWord('aa,’bb', 3), isTrue);
    expect(cutsWord('aabb', 2), isTrue);
  });
}
