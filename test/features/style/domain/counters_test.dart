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

  group('display: none da editora e o estado', () {
    test('vários filhos do escondido: o seguinte volta a contar', () {
      expect(
        _generated(
          '<p>a</p><div><b>x</b><b>y</b></div><p>c</p><p>d</p>',
          css:
              'div{display:none} p{counter-increment:n} '
              'b{counter-increment:n 10;counter-reset:n 90} '
              'p::before{content:counters(n, ".")}',
        ),
        ['1', '2', '3'],
      );
    });

    test('pseudo-elementos dentro do escondido não contam', () {
      expect(
        _generated(
          '<p>a</p><div><b>x</b></div><p>c</p>',
          css:
              'div{display:none} p{counter-increment:n} '
              'b::before,b::after,div::before,div::after'
              '{content:"";counter-increment:n 10} '
              'p::after{content:counter(n)}',
        ).where((t) => t.isNotEmpty),
        ['1', '2'],
      );
    });

    test('::after do pai e do filho: cada um com o seu display', () {
      String css(String hidden) =>
          'body{counter-reset:n} '
          'div::after,b::after{content:counter(n);counter-increment:n} '
          '$hidden::after{display:none}';
      // Em ordem de documento: o do pai e o do filho.
      const body = '<div><b>x</b></div><div><b>y</b></div>';
      expect(_generated(body, css: css('b')), ['1', '0', '2', '1']);
      expect(_generated(body, css: css('div')), ['1', '1', '2', '2']);
    });

    test('nível fechado some de counters()', () {
      expect(
        _generated(
          '<div><p>a</p></div><b>x</b>',
          css:
              'body{counter-reset:n 1} p{counter-reset:n 5} '
              'b::before{content:counters(n, ".")}',
        ),
        ['1'],
      );
    });
  });

  // CSS Lists 3 §4.5 (quem não gera caixa não muda contadores) e WPT
  // `css/css-lists/counter-*-display-contents.html`.
  group('display: contents', () {
    test('o próprio elemento não conta nem reinicia', () {
      expect(
        _generated(
          '<div><i class="r">a</i><i class="c z">b</i><i class="i">c</i></div>',
          css:
              '.r{counter-reset:x 6} .c{display:contents} '
              '.z{counter-reset:x 666;counter-increment:x} '
              '.i{counter-increment:x} .i::before{content:counter(x)}',
        ),
        ['7'],
      );
    });

    test('os filhos contam, no escopo do pai do elemento', () {
      const css =
          'section{display:contents} p{counter-increment:n} '
          'p::before{content:counter(n)}';
      const body =
          '<section><p>a</p></section><section><p>b</p></section><p>c</p>';
      expect(_generated(body, css: css), ['1', '2', '3']);
      // Controle: com caixa, cada `section` tem o seu escopo.
      expect(_generated(body, css: css.replaceFirst('contents', 'block')), [
        '1',
        '1',
        '1',
      ]);
    });

    test('::before dele conta para o irmão seguinte', () {
      expect(
        _generated(
          '<div>a</div><p>b</p>',
          css:
              'div{display:contents} p{counter-increment:n} '
              'div::before{counter-increment:n;content:counter(n)} '
              'p::before{content:counter(n)}',
        ),
        ['1', '2'],
      );
    });

    test('herdado, em nó que o Galley esconde e em pseudo-elemento', () {
      const css = 'p{counter-increment:n} p::after{content:counter(n)} ';
      expect(
        _generated(
          '<div><p>a</p></div><p>b</p>',
          css: 'div{display:contents} div p{display:inherit} $css',
        ),
        ['0', '1'],
      );
      final s = restyleChecked(
        _hiding(['x'], '<p id="x">a</p><p>b</p>', '$css #x{display:contents}'),
        ReaderPreferences.none,
      );
      expect(generatedOf(s).last, '1');
      expect(
        _generated(
          '<p>a</p>',
          css:
              '$css p::before{content:"";display:contents;'
              'counter-increment:n 10}',
        ),
        ['', '1'],
      );
    });

    test('na raiz vale como bloco: conta', () {
      expect(
        _generated(
          '<p>a</p>',
          css:
              'html{display:contents;counter-reset:n 4} '
              'p::before{content:counter(n)}',
        ),
        ['4'],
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

    test('counters() repetido no content: 1.000 na soma do elemento', () {
      const depth = 510;
      const k = 400;
      final texts = _generated(
        '${'<div>' * depth}${'<p></p>' * k}${'</div>' * depth}',
        css:
            'div{counter-reset:n 11} '
            'p::before{content:"[" ${'counters(n,"")' * k} "]"}',
      );
      expect(texts, hasLength(k));
      for (final t in texts) {
        expect(t, '[${'11' * 500}]');
      }
    });

    test('counter() e attr() repetidos entram na mesma soma', () {
      final title = 'y' * 1500;
      // Um atributo citado uma vez sai inteiro.
      expect(
        _generated(
          '<p title="$title">a</p>',
          css: 'p::before{content:attr(title) counter(n)}',
        ).single,
        '${title}0',
      );
      expect(
        _generated(
          '<p title="$title">a</p>',
          css:
              'p::before{content:${'counter(n)' * 10} '
              '${'attr(title)' * 300} "fim"}',
        ).single,
        '${'0' * 10}$title${'y' * 990}fim',
      );
    });

    test('aspas entram na mesma soma, sem partir um par substituto', () {
      final open = 'a${'😀' * 300}';
      final close = 'b${'😀' * 300}';
      final texts = _generated(
        '<p>x</p><p>y</p>',
        css:
            'p{quotes:"$open" "$close"} '
            'p::before{content:${'open-quote close-quote ' * 200} "fim"}',
      );
      // 601 da primeira e 399 da segunda, que cabem inteiros.
      final expected = '$open${'b${'😀' * 199}'}fim';
      expect(texts, [expected, expected]);
      // Deslocado em um: o corte cairia no meio do par.
      expect(
        _generated(
          '<p>x</p>',
          css:
              'p{quotes:"$open" "$close"} '
              'p::before{content:counter(n) open-quote close-quote}',
        ).single,
        '0$open${'b${'😀' * 198}'}',
      );
    });

    test('a profundidade das aspas anda mesmo com o texto cortado', () {
      final long = 'z' * 2000;
      expect(
        _generated(
          '<p>x</p><b>y</b><i>z</i>',
          css:
              'body{quotes:"$long" "$long" "<" ">" "[" "]"} '
              'p::before{content:open-quote open-quote} '
              'b::before{content:open-quote close-quote} '
              'i::before{content:close-quote close-quote open-quote}',
        ),
        ['z' * 1000, '[]', '>${'z' * 999}'],
      );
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
    test('com fonte e tema trocados: mesmo texto', () {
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

    test('nomes que nenhum content cita não custam por elemento', () {
      int changes(int names, int elements) {
        CounterState.debugChanges = 0;
        final list = [for (var i = 0; i < names; i++) 'c$i'].join(' ');
        final texts = _generated(
          '<p></p>' * elements,
          css:
              'p{counter-reset:$list;counter-increment:$list} '
              'p::before{content:counter(c0)}',
        );
        expect(texts, List.filled(elements, '1'));
        return CounterState.debugChanges;
      }

      // Cada lista é lida uma vez; por elemento, só as duas mudanças de `c0`.
      expect(changes(500, 1000), 2 * 500 + 2 * 1000);
      expect(changes(500, 2000), 2 * 500 + 2 * 2000);
    });

    test('nome repetido vale uma mudança; citados, até o limite', () {
      CounterState.debugChanges = 0;
      expect(
        _generated(
          '<p></p>' * 100,
          css:
              'p{counter-reset:n 1 n 5;counter-increment:${'n ' * 300}} '
              'p::before{content:counter(n)}',
        ),
        List.filled(100, '305'),
      );
      expect(CounterState.debugChanges, 302 + 2 * 100);

      CounterState.debugChanges = 0;
      final names = [for (var i = 0; i < 400; i++) 'c$i'];
      final texts = _generated(
        '${'<p></p>' * 100}<b></b>',
        css:
            'p{counter-reset:${names.join(' 7 ')} 7} '
            'b::before{content:${names.map((n) => 'counter($n)').join()}}',
      );
      expect(
        texts.single,
        '${'7' * kMaxCounters}${'0' * (400 - kMaxCounters)}',
      );
      expect(CounterState.debugChanges, 400 + kMaxCounters * 100);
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
