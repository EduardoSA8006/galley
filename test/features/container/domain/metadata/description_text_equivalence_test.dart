import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/description_text.dart';

import '../../../../support/xml_cases.dart';
import '../../../../support/xml_fragments.dart';
import '../../../../support/xml_samples.dart';
import 'description_text_legacy.dart';

/// A versão linear tem de dar exatamente o resultado da versão por regex
/// (congelada em description_text_legacy.dart) em entradas pequenas e
/// aleatórias, montadas com os pedaços que exercitam cada varredura.
void main() {
  const tokens = [
    '<',
    '>',
    '/',
    '!',
    '-',
    '--',
    '-->',
    '<!--',
    '<!-- x -->',
    '?',
    'p',
    'P',
    'pre',
    'br',
    'BR',
    'bR',
    'brx',
    'hr',
    'div',
    'DIV',
    'li',
    'h1',
    'H6',
    'h7',
    'h',
    'blockquote',
    'section',
    'script',
    'SCRIPT',
    'Style',
    'scripts',
    'img',
    'col',
    'colgroup',
    'input',
    'wbr',
    'base',
    '<p>',
    '</p>',
    '<br>',
    '<br/>',
    '<br />',
    '<BR >',
    '</div>',
    '<li>',
    '<script>',
    '</script>',
    '</SCRIPT >',
    '<style a="1">',
    '</style\n>',
    '<img src="a/">',
    '<hr/>',
    '<![CDATA[',
    ']]>',
    '<b>',
    '</b>',
    ' ',
    '  ',
    '\n',
    '\n\n',
    '\t',
    '\r',
    ' ',
    ' ',
    '　',
    '&',
    ';',
    'amp',
    '&amp;',
    '&amp;amp;',
    '&lt;',
    '&gt;',
    '&LT;',
    '&eacute;',
    '&nbsp;',
    '&#65;',
    '&#x41;',
    '&# 65;',
    '&#+65;',
    '&#;',
    '&;',
    '&lt',
    '&#1114112;',
    '#',
    'x',
    '41',
    'a',
    'b',
    'Z',
    '_',
    '=',
    '"',
    "'",
    '1',
    '-x',
    'ſ',
    'İ',
    '\u212a',
  ];

  test('igual à versão por regex em 30 000 entradas aleatórias', () {
    final random = Random(20261208);
    var checked = 0;
    for (var n = 0; n < 30000; n++) {
      final length = random.nextInt(24);
      final input = StringBuffer();
      for (var k = 0; k < length; k++) {
        input.write(tokens[random.nextInt(tokens.length)]);
      }
      final text = input.toString();
      expect(
        _outcome(() => descriptionToText(text)),
        _outcome(() => legacyDescriptionToText(text)),
        reason: 'entrada: ${_show(text)}',
      );
      checked++;
    }
    expect(checked, 30000);
  });

  test('igual à versão por regex nas sinopses malformadas médias', () {
    const units = [
      '&lt;p&gt;a &amp; b&lt;/p&gt;',
      '&lt;p&gt;a &amp; b&lt;/b&gt;',
      '&lt;p&gt;a &amp; b ',
      '<p>a &amp; b</b>',
      '<p>a < b ',
      '<p>a<br b ',
      '<p>a<!-- b ',
      '<p>a<script>b ',
      '&lt;p&gt;a &amp;amp b ',
      '<p>a & b</p>',
    ];
    for (final unit in units) {
      final input = unit * 200;
      expect(
        descriptionToText(input),
        legacyDescriptionToText(input),
        reason: unit,
      );
    }
  });

  // A referência é a cópia por regex, e não a versão anterior à troca do
  // leitor (a34bf954): as duas leem com o `XmlDocument.parse` e percorrem a
  // árvore do mesmo jeito. Diferem nas remoções de tags e no mapa de
  // entidades (`XmlDefaultEntityMapping.html5` aqui, `linearHtml5Entities`
  // lá), que decodificam igual (ver o recovery_test). Os testes deste grupo,
  // com as mesmas sementes, passaram na a34bf954 antes da troca: nestas
  // entradas, comparar com a cópia é comparar com ela.
  group('igual ao package:xml', () {
    void same(String text) => expect(
      _outcome(() => descriptionToText(text)),
      _outcome(() => legacyDescriptionToText(text)),
      reason: 'entrada: ${_show(text)}',
    );

    test('nos casos de XML', () {
      for (final xml in [
        for (final (_, xml, _) in xmlCases) xml,
        ...xmlDetails,
      ]) {
        same(xml);
        same('<p>Um</p>$xml<p>Dois</p>');
        // Escapado, como o Calibre grava.
        same(xml.replaceAll('&', '&amp;').replaceAll('<', '&lt;'));
      }
    });

    test('em marcação sorteada', () {
      final random = Random(6);
      for (var i = 0; i < 10000; i++) {
        same('<p>Um${randomMarkup(random, max: 5)}</p>');
      }
    });

    for (final (i, MapEntry(key: name, value: xml))
        in xmlSamples().entries.indexed) {
      test('na amostra $name e em mutações dela', () {
        same(xml);
        mutateXml(xml, seed: 6000 + i, count: 50).forEach(same);
      });
    }

    test('em mutações de uma sinopse', () {
      const text =
          '<p class="a" x:b=\'c\'>Um &amp; <b>dois</b>&nbsp;&eacute;</p>\r\n'
          '<!-- c --><x:div>tr&#234;s<br/>quatro</x:div><![CDATA[a <p> b]]>'
          '<?pi x?><svg:svg><svg:image xlink:href="c"/></svg:svg><li>&zz;</li>';
      same(text);
      mutateXml(text, seed: 60, count: 5000).forEach(same);
    });
  });
}

Object? _outcome(String? Function() body) {
  try {
    return body();
  } on Object catch (e) {
    return 'lançou ${e.runtimeType}';
  }
}

String _show(String s) =>
    s.replaceAll('\n', r'\n').replaceAll('\r', r'\r').replaceAll('\t', r'\t');
