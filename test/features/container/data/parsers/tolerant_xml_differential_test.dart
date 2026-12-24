// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:galley/src/core/xml/xml_exception.dart' as galley;
import 'package:galley/src/core/xml/xml_parser.dart';
import 'package:galley/src/features/container/data/parsers/tolerant_xml.dart';
import 'package:xml/xml.dart';

import '../../../../support/xml_cases.dart';
import '../../../../support/xml_fragments.dart';
import '../../../../support/xml_galley_reader.dart';
import '../../../../support/xml_oracle.dart';
import '../../../../support/xml_samples.dart';
import 'tolerant_xml_legacy.dart';

typedef _Config = ({Set<String> leaves, Set<String> siblings});

/// As configurações com que os parsers chamam o modo tolerante.
const Map<String, _Config> _configs = {
  'opf': (
    leaves: {'item', 'itemref', 'reference', 'meta', 'link'},
    siblings: {},
  ),
  'container': (leaves: {'rootfile'}, siblings: {}),
  'ncx': (leaves: {'content', 'text'}, siblings: {}),
  'nav': (leaves: htmlVoidElements, siblings: {'li'}),
};

/// Se os dois modos tolerantes dão a mesma árvore (ou os dois, `null`).
bool _sameTree(String xml, _Config c) {
  final ours = parseTolerantXml(xml, leaves: c.leaves, siblings: c.siblings);
  final theirs = legacyParseTolerantXml(
    xml,
    leaves: c.leaves,
    siblings: c.siblings,
  );
  return (ours == null ? null : galleyTree(ours)) ==
      (theirs == null ? null : packageTree(theirs));
}

/// O diagnóstico de recuperação sem a mensagem; `null` se o estrito aceita.
String? _ourDiagnostic(String xml) {
  try {
    parseXml(xml);
    return null;
  } on galley.XmlException catch (e) {
    final d = recoveredDiagnostic(e, 'p');
    return '${d.code}|${d.severity.name}|${d.location}';
  }
}

/// O mesmo, pela posição do erro do `package:xml`.
String? _theirDiagnostic(String xml) {
  try {
    XmlDocument.parse(xml, entityMapping: linearHtml5Entities);
    return null;
  } on XmlException catch (e) {
    final line = switch (e) {
      XmlFormatException(buffer: _?, position: _?, :final line) => line,
      _ => null,
    };
    return 'document.recovered|warning|${line == null ? 'p' : 'p:$line'}';
  }
}

void _same(String xml) {
  for (final MapEntry(key: name, value: config) in _configs.entries) {
    if (!_sameTree(xml, config)) fail('$name difere: ${jsonEncode(xml)}');
  }
  expect(_ourDiagnostic(xml), _theirDiagnostic(xml), reason: jsonEncode(xml));
}

void main() {
  final count = int.parse(Platform.environment['GALLEY_XML_FUZZ'] ?? '100');

  test('casos', () {
    for (final (_, xml, _) in xmlCases) {
      _same(xml);
    }
    xmlDetails.forEach(_same);
  });

  test('entradas patológicas', () {
    for (final build in tolerantPathological.values) {
      _same(build(50));
    }
    for (final MapEntry(value: xml) in tolerantCrossProduct(3)) {
      _same(xml);
    }
  });

  for (final (i, MapEntry(key: name, value: xml))
      in xmlSamples().entries.indexed) {
    test('amostra e fuzz de $name', () {
      _same(xml);
      mutateXml(xml, seed: 2000 + i, count: count).forEach(_same);
    });
  }

  test('marcação sorteada: aninhamento, folhas, irmãos e caixa', () {
    const parts = [
      '<a>', '</a>', '</A>', '<a/>', '<li>', '</li>', '<LI>', '<br>', //
      '</br>', '<item id="1">', '<item>', '</item>', '<meta a=1 a=2>',
      '<p:text>', '<content src="x>', '<p:li xmlns:p="u" p:a=\'"\'>',
      '</p:li>', '<rootfile xmlns="v" b>', 'x', '&amp;', '&lt', ' ', '\r\n',
      '<![CDATA[<]]>', '<!--c-->', '<?p q?>', '<?xml?>', '<', '>', '"', "'",
    ];
    final random = Random(3);
    for (var i = 0; i < count * 50; i++) {
      _same(
        [
          for (var n = 1 + random.nextInt(12); n > 0; n--)
            parts[random.nextInt(parts.length)],
          if (random.nextInt(4) == 0) randomMarkup(random, max: 4),
        ].join(),
      );
    }
  });

  group(
    'corpus real',
    skip: hasCorpus ? false : 'sem GALLEY_PUBLIC_CORPUS',
    () {
      test('mesma árvore e mesmo diagnóstico', () {
        var documents = 0;
        var variations = 0;
        var rejected = 0;
        for (final (i, (name, xml)) in corpusSamples().indexed) {
          // O encryption.xml não tem modo tolerante; vale uma configuração
          // qualquer.
          final config = _configs[name.split(' ').last] ?? _configs['opf']!;
          for (final (n, text) in [
            xml,
            ...mutateXml(xml, seed: i, count: 3),
          ].indexed) {
            // Sem `expect` nas árvores: a falha imprimiria o livro.
            if (!_sameTree(text, config)) fail('$name, variação $n: árvore');
            final diagnostic = _ourDiagnostic(text);
            if (diagnostic != _theirDiagnostic(text)) {
              fail('$name, variação $n: diagnóstico');
            }
            if (diagnostic != null) rejected++;
            n == 0 ? documents++ : variations++;
          }
        }
        print(
          '$documents documentos, $variations variações, '
          '$rejected recusados pelos dois estritos',
        );
        expect(documents, isPositive);
      }, timeout: const Timeout(Duration(minutes: 30)));
    },
  );
}
