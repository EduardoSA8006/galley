// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../../support/xml_cases.dart';
import '../../support/xml_fragments.dart';
import '../../support/xml_galley_reader.dart';
import '../../support/xml_oracle.dart';
import '../../support/xml_samples.dart';

/// A mesma árvore do `XmlDocument.parse` ou a mesma posição de erro.
void _same(String xml) {
  drainTokens(xml); // falha, em vez de travar, se o leitor não avança
  expect(galleyOutcome(xml), packageOutcome(xml), reason: jsonEncode(xml));
}

void main() {
  final count = int.parse(Platform.environment['GALLEY_XML_FUZZ'] ?? '200');

  for (final (name, xml, _) in xmlCases) {
    test(name, () => _same(xml));
  }

  test('detalhes', () => xmlDetails.forEach(_same));

  for (final (i, MapEntry(key: name, value: xml))
      in xmlSamples().entries.indexed) {
    test('amostra $name', () => _same(xml));
    test('fuzz de $name', () {
      // Sementes diferentes das do teste de referência.
      for (final m in mutateXml(xml, seed: 1000 + i, count: count)) {
        _same(m);
      }
    });
  }

  test('marcação sorteada em volta de uma raiz', () {
    // As regras de documento e de aninhamento: quase toda mutação das
    // amostras falha antes, na leitura do token.
    const parts = [
      '<?xml version="1.0"?>', '<!DOCTYPE a>', '<!DOCTYPE a [<!--]>-->]>', //
      '<a>', '</a>', '<a/>', '<p:b xmlns:p="u" p:c=\'"\'>', '</p:b>',
      '<p:d e="1"/>', 'x', '&lt;', '<!--c-->', '<?p q?>', '<![CDATA[<]]>',
      ' ', '\r', '<?xml?>',
      '\r\n', '\u007F\u009F\u000B\u000C', ']]>', '"\'&amp;&eacute;&#13;',
      '<q r="\'&quot;\u007F\r\n" s=\'"&apos;\u000B\t\'/>',
    ];
    final random = Random(2);
    var accepted = 0;
    final total = count * 50;
    for (var i = 0; i < total; i++) {
      final xml = [
        for (var n = 1 + random.nextInt(8); n > 0; n--)
          parts[random.nextInt(parts.length)],
        if (random.nextInt(10) == 0) randomMarkup(random, max: 3),
      ].join();
      _same(xml);
      if (packageOutcome(xml).accepted) accepted++;
    }
    expect(accepted, inInclusiveRange(total ~/ 50, total * 9 ~/ 10));
  });

  group(
    'corpus real',
    skip: hasCorpus ? false : 'sem GALLEY_PUBLIC_CORPUS',
    () {
      test('mesma árvore ou mesma posição de erro', () {
        var read = 0;
        var rejected = 0;
        for (final (name, xml) in corpusSamples()) {
          final expected = packageOutcome(xml);
          // Sem `expect` nas árvores: a falha imprimiria o livro.
          if (galleyOutcome(xml) != expected) fail('$name difere');
          read++;
          if (!expected.accepted) rejected++;
        }
        print('$read documentos, $rejected recusados pelos dois');
        expect(read, isPositive);
      }, timeout: const Timeout(Duration(minutes: 30)));
    },
  );
}
