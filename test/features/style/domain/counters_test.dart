import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/counters.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/selector.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../../support/style_fixture.dart';

/// Os textos gerados de [s] (os não nulos), em ordem de documento; o do
/// `::before` antes do `::after` do mesmo elemento.
List<String> generatedOf(StyledDocument s) => [
  for (var n = 0; n < s.elementStyles.length; n++)
    for (final kind in const [PseudoElement.before, PseudoElement.after])
      ?s.generatedTextOf(n, kind),
];

List<String> _generated(
  String body, {
  required String css,
  bool defaultSheet = false,
}) => generatedOf(styleCss(body, css: css, defaultSheet: defaultSheet));

/// Casa [body] com os elementos de id em [hidden] fora do fluxo, como o
/// Galley faz com as notas.
MatchedDocument _hiding(List<String> hidden, String body, String css) {
  final document = parseDocumentBytes(
    Uint8List.fromList(
      utf8.encode(
        '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
        '<style>$css</style></head><body>$body</body></html>',
      ),
    ),
    path: 'OEBPS/ch.xhtml',
  );
  return checkedMatch(
    matchDocument(
      BookStyleContext(resolve: (_) => null, bookKey: 'livro'),
      document,
      testEnvironment,
      hiddenNodes: Int32List.fromList([
        for (final id in hidden) document.tree.elementById(id)!,
      ]),
    ),
  );
}

void main() {
  group('escopo', () {
    test('increment sem reset: o irmão continua, a lista seguinte '
        'recomeça', () {
      expect(
        _generated(
          '<ol><li>a</li><li>b</li></ol><ol><li>c</li></ol>',
          css:
              'li{counter-increment:n} '
              'li:before{content:"(" counter(n) ") "}',
        ),
        ['(1) ', '(2) ', '(1) '],
      );
    });

    test('reset no pai', () {
      expect(
        _generated(
          '<div><p>a</p><p>b</p></div><div><p>c</p></div>',
          css:
              'div{counter-reset:n 4} p{counter-increment:n} '
              'p::before{content:counter(n)}',
        ),
        ['5', '6', '5'],
      );
    });

    test('reset no irmão anterior: vale para os seguintes e os '
        'descendentes deles', () {
      expect(
        _generated(
          '<h2>A</h2><p>a</p><div><p>b</p></div><h2>B</h2><p>c</p>',
          css:
              'h2{counter-reset:n} p{counter-increment:n} '
              'p::before{content:counter(n)}',
        ),
        ['1', '2', '1'],
      );
    });

    test('reset no próprio elemento vem antes do increment', () {
      expect(
        _generated(
          '<p>a</p><p>b</p>',
          css:
              'p{counter-increment:n 2; counter-reset:n 10} '
              'p::before{content:counter(n)}',
        ),
        ['12', '12'],
      );
    });

    test('reset repetido entre irmãos não aninha', () {
      expect(
        _generated(
          '<h2>A</h2><h2>B</h2><p>x</p>',
          css: 'h2{counter-reset:n 3} p::before{content:counters(n, ".")}',
        ),
        ['3'],
      );
    });

    test('contador criado num descendente não sai para fora do pai dele', () {
      expect(
        _generated(
          '<div><p>a</p></div><b>x</b>',
          css: 'p{counter-increment:n} b::before{content:counter(n)}',
        ),
        ['0'],
      );
    });

    test('contador no ::before vale para os filhos, não para o irmão', () {
      expect(
        _generated(
          '<p><b>x</b></p><b>y</b>',
          css:
              'p::before{content:"";counter-reset:n 7} '
              'b::before{content:counter(n)}',
        ),
        ['', '7', '0'],
      );
    });

    test('o capítulo e a seção (dois contadores)', () {
      expect(
        _generated(
          '<h1>A</h1><h2>a</h2><h2>b</h2><h1>B</h1><h2>c</h2>',
          css:
              'body{counter-reset:c} '
              'h1{counter-increment:c;counter-reset:s} '
              'h2{counter-increment:s} '
              'h1::before{content:counter(c, upper-roman)} '
              'h2::before{content:counter(c) "." counter(s, lower-alpha)}',
        ),
        ['I', '1.a', '1.b', 'II', '2.a'],
      );
    });

    test('nomes diferenciam caixa', () {
      expect(
        _generated(
          '<p>a</p>',
          css: 'p{counter-reset:N 5} p::before{content:counter(n)}',
        ),
        ['0'],
      );
    });
  });

  group('counters()', () {
    const nested = '<ol><li>a<ol><li>b</li><li>c</li></ol></li><li>d</li></ol>';

    test('listas aninhadas', () {
      const css =
          'ol{counter-reset:n} li{counter-increment:n} '
          'li::before{content:counters(n, ".")}';
      expect(_generated(nested, css: css), ['1', '1.1', '1.2', '2']);
      expect(_generated(nested, css: css, defaultSheet: true), [
        '1',
        '1.1',
        '1.2',
        '2',
      ]);
    });

    test('com estilo; counter() dá só o mais interno', () {
      expect(
        _generated(
          nested,
          css:
              'ol{counter-reset:n} li{counter-increment:n} '
              'li::before{content:counters(n, "-", upper-roman) " " '
              'counter(n)}',
        ),
        ['I 1', 'I-I 1', 'I-II 2', 'II 2'],
      );
    });

    test('regras que só diferem no separador geram textos diferentes', () {
      expect(
        _generated(
          '<div><p class="a">x</p><p class="b">y</p></div>',
          css:
              'body,div{counter-reset:n 1} '
              '.a::before{content:counters(n, ".")} '
              '.b::before{content:counters(n, "-")}',
        ),
        ['1.1', '1-1'],
      );
    });
  });

  group('o que conta', () {
    const counting = 'p{counter-increment:n} p::before{content:counter(n)} ';

    test('display: none do livro não conta, nem os filhos', () {
      expect(
        _generated(
          '<p>a</p><div class="x"><p>b</p></div><p class="x">c</p><p>d</p>',
          css:
              'body{counter-reset:n} .x{display:none} '
              'p{counter-increment:n} '
              'p::after{content:counter(n)} .x p::after{content:none} '
              'p.x::after{content:none}',
        ),
        ['1', '2'],
      );
    });

    test('reset dentro de display: none não vaza', () {
      expect(
        _generated(
          '<p>a</p><div>b</div><p>c</p>',
          css: '$counting div{display:none;counter-reset:n 50}',
        ),
        ['1', '2'],
      );
    });

    test('nó que o Galley esconde conta', () {
      final s = restyleChecked(
        _hiding(['x'], '<div><p>a</p><p id="x">b</p><p>c</p></div>', counting),
        ReaderPreferences.none,
      );
      expect(generatedOf(s), ['1', '2', '3']);
    });

    test('nó que o Galley esconde e o livro também não conta', () {
      final s = restyleChecked(
        _hiding(
          ['x'],
          '<div><p>a</p><p id="x">b</p><p>c</p></div>',
          '$counting #x{display:none}',
        ),
        ReaderPreferences.none,
      );
      expect(generatedOf(s).last, '2');
    });

    test('conteúdo fora da tela conta', () {
      expect(
        _generated(
          '<p>a</p><p class="x">b</p><p>c</p>',
          css: '$counting .x{position:absolute;left:-999em}',
        ),
        ['1', '2', '3'],
      );
    });

    test('::before sem content ou com display: none não conta', () {
      const body = '<div><p>a</p><p>b</p></div>';
      String css(String before) =>
          'div{counter-reset:n} p::before{counter-increment:n;$before} '
          'p::after{content:counter(n)}';
      expect(_generated(body, css: css('content:none')), ['0', '0']);
      expect(_generated(body, css: css('')), ['0', '0']);
      expect(_generated(body, css: css('content:"x";display:none')), [
        'x',
        '0',
        'x',
        '0',
      ]);
      // Controle: com `content`, conta.
      expect(_generated(body, css: css('content:""')), ['', '1', '', '2']);
    });

    test('::after conta ao fechar o elemento, depois dos filhos', () {
      expect(
        _generated(
          '<div><b>x</b><b>y</b></div><p>z</p>',
          css:
              'body{counter-reset:n} b{counter-increment:n} '
              'div::after{counter-increment:n 10;content:counter(n)} '
              'p::before{content:counter(n)}',
        ),
        ['12', '12'],
      );
    });
  });

  group('valores', () {
    test('contador que não existe vale 0', () {
      expect(
        _generated(
          '<p>a</p>',
          css:
              'p::before{content:counter(x) "/" counters(x, ".") "/" '
              'counter(x, upper-roman)}',
        ),
        ['0/0/0'],
      );
    });

    test('negativos e fora da faixa do romano', () {
      expect(
        _generated(
          '<p>a</p><p>b</p>',
          css:
              'body{counter-reset:n 4001} p{counter-increment:n -2} '
              'p::before{content:counter(n, lower-roman)}'
              'p + p{counter-reset:n -1}',
        ),
        ['mmmcmxcix', '-3'],
      );
    });

    test('estilo desconhecido → decimal; none → vazio, com o resto', () {
      expect(
        _generated(
          '<p>a</p>',
          css:
              'p{counter-increment:n} '
              'p::before{content:"[" counter(n, thai) "|" counter(n, none) '
              '"|" counters(n, ".", none) "]"}',
        ),
        ['[1||]'],
      );
    });

    test('list-item: vazio, dentro e fora de lista, com o resto', () {
      expect(
        _generated(
          '<p>a</p><ol><li>b<ol><li>c</li></ol></li></ol>',
          css:
              'p::before,li::before{content:"(" counter(list-item) '
              'counters(list-item, ".") ")"}',
          defaultSheet: true,
        ),
        ['()', '()', '()'],
      );
    });
  });

  group('livro hostil', () {
    test('increment e reset nos extremos de 32 bits saturam', () {
      expect(
        _generated(
          '<p>a</p><p>b</p><i>c</i><i>d</i>',
          css:
              'p{counter-increment:a 2147483647} '
              'p::before{content:counter(a)} '
              'i{counter-increment:b -99999999999} '
              'i::before{content:counter(b)}',
        ),
        ['2147483647', '2147483647', '-2147483648', '-2147483648'],
      );
    });

    test('600 níveis de counters() → 1.000 caracteres', () {
      const depth = 600;
      final texts = _generated(
        '${'<div>' * depth}${'</div>' * depth}',
        css:
            'div{counter-reset:n 1} '
            'div::before{content:"[" counters(n, ".") "]"}',
      );
      expect(texts, hasLength(depth));
      expect(texts[1], '[1.1]');
      expect(texts[499], '[${List.filled(500, '1').join('.')}]');
      expect(texts[500], '[${List.filled(500, '1').join('.')}.]');
      expect(texts.last, hasLength(1002));
    });

    test('separador enorme é cortado sem partir um par substituto', () {
      final text = _generated(
        '<div><p>a</p></div>',
        css:
            'div,p{counter-reset:n 1} '
            'p::before{content:counters(n, "${'😀' * 5000}")}',
      ).single;
      expect(text, '1${'😀' * 499}');
    });

    test('20.000 elementos aninhados com contador, sem estourar a pilha', () {
      const depth = 20000;
      final texts = _generated(
        '${'<b>' * depth}x${'</b>' * depth}',
        css:
            'b{counter-reset:n;counter-increment:n} '
            'b::after{content:counters(n, "")}',
      );
      expect(texts, isNotEmpty);
      for (final t in texts) {
        expect(t.length, lessThanOrEqualTo(1000));
      }
    });
  });

  group('restilizar', () {
    test('fonte, tema e sem estilos da editora de volta: mesmo texto', () {
      final m = matchCss(
        '<ol><li>a<ol><li>b</li></ol></li><li>c</li></ol>',
        css:
            'ol{counter-reset:n} li{counter-increment:n;color:red} '
            'li::before{content:counters(n, ".") " "}',
        defaultSheet: true,
      );
      const expected = ['1 ', '1.1 ', '2 '];
      const theme = Preference(
        ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF80B0FF),
      );
      for (final prefs in const [
        ReaderPreferences.none,
        ReaderPreferences(theme: theme),
        ReaderPreferences(
          fontSize: Preference(2, policy: PreferencePolicy.force),
        ),
        ReaderPreferences(
          fontSize: Preference(1.5, policy: PreferencePolicy.force),
          theme: theme,
        ),
        ReaderPreferences.none,
      ]) {
        expect(generatedOf(restyleChecked(m, prefs)), expected);
      }
    });
  });

  group('custo', () {
    setUp(() => CounterState.debugCreated = 0);

    test('sem counter() em nenhum content, o estado não é criado', () {
      final body = '<ol><li>a</li></ol><p><q>b</q></p>' * 200;
      expect(
        _generated(
          body,
          css:
              'ol{counter-reset:n} li{counter-increment:n} '
              'li::before{content:"x"}',
          defaultSheet: true,
        ),
        hasLength(600),
      );
      expect(CounterState.debugCreated, 0);
      // Controle: um `counter()` basta para criá-lo, uma vez.
      _generated(
        body,
        css: 'li::before{content:counter(n)}',
        defaultSheet: true,
      );
      expect(CounterState.debugCreated, 1);
    });

    test('só list-item também não cria', () {
      _generated(
        '<ol><li>a</li></ol>',
        css: 'li::before{content:counter(list-item)}',
        defaultSheet: true,
      );
      expect(CounterState.debugCreated, 0);
    });
  });
}
