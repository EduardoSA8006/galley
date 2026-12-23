import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/xml_exception.dart';
import 'package:galley/src/core/xml/xml_tokenizer.dart';
import 'package:petitparser/petitparser.dart';

import '../../support/xml_cases.dart';
import '../../support/xml_fragments.dart';
import '../../support/xml_galley_reader.dart';
import '../../support/xml_samples.dart';

/// A mesma sequência de tokens e erros, com as mesmas posições, do
/// `parseEvents`.
void _same(String xml) =>
    expect(drainTokens(xml), packageEvents(xml), reason: jsonEncode(xml));

void main() {
  test('cada tipo de token, com os limites do trecho original', () {
    const parts = [
      '<?xml version="1.0"?>',
      '<!DOCTYPE a [<!ENTITY x "]>">]>',
      "<a b='1' c=d e>",
      't&amp;',
      '<![CDATA[&]]>',
      '<!--c-->',
      '<?p  z?>',
      '</a>',
      '<b/>',
    ];
    final t = XmlTokenizer(parts.join());
    final read = <Object?>[];
    final spans = <String>[];
    drain(
      t,
      onToken: () {
        spans.add(t.source.substring(t.start, t.end));
        read.add([
          t.kind,
          t.name,
          t.value,
          [for (final a in t.attributes) (a.name, a.value, a.singleQuoted)],
          t.isSelfClosing,
        ]);
      },
      onError: (e) => fail('$e'),
    );
    expect(spans, parts);
    expect(read, [
      [
        XmlTokenKind.declaration,
        '',
        '',
        [('version', '1.0', false)],
        false,
      ],
      [XmlTokenKind.doctype, 'a', '', <Object>[], false],
      [
        XmlTokenKind.startElement,
        'a',
        '',
        [('b', '1', true), ('c', 'd', false), ('e', '', false)],
        false,
      ],
      [XmlTokenKind.text, '', 't&', <Object>[], false],
      [XmlTokenKind.cdata, '', '&', <Object>[], false],
      [XmlTokenKind.comment, '', 'c', <Object>[], false],
      [XmlTokenKind.processing, 'p', 'z', <Object>[], false],
      [XmlTokenKind.endElement, 'a', '', <Object>[], false],
      [XmlTokenKind.startElement, 'b', '', <Object>[], true],
    ]);
    expect(t.moveNext(), isFalse);
  });

  group('igual ao parseEvents, erros e retomada incluídos:', () {
    test('casos', () {
      for (final (_, xml, _) in xmlCases) {
        _same(xml);
      }
    });

    test('detalhes', () => xmlDetails.forEach(_same));

    test('amostras e mutações delas', () {
      for (final (i, xml) in xmlSamples().values.indexed) {
        _same(xml);
        for (final m in mutateXml(xml, seed: i, count: 40)) {
          _same(m);
        }
      }
    });

    test('marcação sorteada', () {
      final count = int.parse(
        Platform.environment['GALLEY_XML_FUZZ'] ?? '4000',
      );
      final random = Random(count);
      for (var i = 0; i < count; i++) {
        _same(randomMarkup(random, max: 24));
      }
    });

    test('subconjunto do doctype', () {
      for (final xml in [
        // Dentro da declaração o `<!--` não abre comentário.
        '<!DOCTYPE a [<!ELEMENT <!-- > -->]>',
        // Aspa sem par vale como qualquer caractere; com par, esconde o `>`.
        '<!DOCTYPE a [<!ENTITY x "y>]>',
        "<!DOCTYPE a [<!ENTITY x '\"' >]>",
        // `-->` colado na abertura não fecha o comentário.
        '<!DOCTYPE a [<!-->]>-->]>',
        // Alvo inválido: a PI não esconde o `]`.
        '<!DOCTYPE a [<?1 ]>?>]>',
        '<!DOCTYPE a [<?p ]>?>] >',
        '<!DOCTYPE a [<?p?>]\n\n>',
        // Falha do primeiro, e o de dentro lido na retomada.
        '<!DOCTYPE a [<!DOCTYPE b [<!--]> --> ] x>',
        '<!DOCTYPE a SYSTEM "u" [ ] >',
        '<!DOCTYPE a PUBLIC "p" \'u\'[]>',
      ]) {
        _same(xml);
      }
    });
  });

  test('offset: os tokens do resto do texto, deslocados', () {
    for (final (_, xml, _) in xmlCases) {
      for (var k = 0; k <= xml.length; k++) {
        expect(
          drainTokens(xml, offset: k),
          drainTokens(xml.substring(k)),
          reason: '${jsonEncode(xml)} a partir de $k',
        );
      }
    }
  });

  group('XmlException', () {
    test('linha e coluna do petitparser em todo deslocamento', () {
      for (final source in ['a\rb\r\nc\nd', '\r\n\r\r\n\n', '']) {
        for (var i = 0; i <= source.length; i++) {
          final e = XmlException('x', source: source, offset: i);
          // O substituto (`locationAt`) só existe a partir do petitparser 7.3,
          // que o Flutter mínimo do CI não resolve.
          // ignore: deprecated_member_use
          final [line, column] = Token.lineAndColumnOf(source, i);
          expect((e.line, e.column), (line, column), reason: '$i');
        }
      }
    });

    test('sem posição, linha e coluna nulas', () {
      final e = XmlException('bad', source: 'x');
      expect((e.line, e.column, e.offset), (null, null, null));
      expect('$e', 'XmlException: bad');
      expect(
        '${XmlException('bad', source: 'a\nbc', offset: 3)}',
        'XmlException: bad at 2:2',
      );
    });
  });
}
