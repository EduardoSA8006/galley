import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/html5_entity_table.dart';
import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:xml/xml.dart';

const _package = XmlDefaultEntityMapping.html5();

/// Os nomes de [packedHtml5Entities], na ordem.
List<String> _entityNames() {
  final names = <String>[];
  for (final entry in packedHtml5Entities.split(';')) {
    final shared = entry.codeUnitAt(0) - 0x61;
    final rest = entry.substring(1, entry.indexOf(' '));
    names.add((shared == 0 ? '' : names.last.substring(0, shared)) + rest);
  }
  return names;
}

void main() {
  test('as 2.125 entidades, iguais às do package:xml', () {
    final names = _entityNames();
    expect(names, hasLength(2125));
    expect(names.toSet(), _package.entities.keys.toSet());
    for (final n in names) {
      expect(
        linearHtml5Entities.decodeEntity(n),
        _package.decodeEntity(n)!,
        reason: n,
      );
    }
  });

  test('numéricas, inválidas e desconhecidas', () {
    for (final n in [
      '#65', '#x41', '#X41', '#0', '#xD800', '#x10FFFF', '#x110000', //
      '#xFFFFFFFF', '#-5', '#+5', '# 5', '#5 ', '#', '#x', '#xg', '#0x41',
      '#x-1', '#99999999999999999999', '', 'zz', 'AMP', 'Amp', 'bne', 'Afr',
      'eacute', 'amp ', 'a;b',
    ]) {
      expect(
        linearHtml5Entities.decodeEntity(n),
        _package.decodeEntity(n),
        reason: '"$n"',
      );
    }
  });

  test('decode em texto sorteado', () {
    final random = Random(3);
    const parts = [
      '&', ';', '#', 'x', 'amp', '&lt;', '&eacute;', '&bne;', '&#65;', //
      '&#x1F600;', 'a', ' ', '\u0001',
    ];
    for (var i = 0; i < 20000; i++) {
      final s = [
        for (var n = random.nextInt(9); n > 0; n--)
          parts[random.nextInt(parts.length)],
      ].join();
      expect(
        linearHtml5Entities.decode(s),
        _package.decode(s),
        reason: jsonEncode(s),
      );
    }
  });

  test('escape igual ao do XmlWriter, em todo code unit até U+00FF', () {
    final samples = [
      for (var c = 0; c <= 0xFF; c++) 'a${String.fromCharCode(c)}b',
      '', ']]>', ']>', ']]]>>', ']]>]]>', '<&>"\'', '\r\n\t', '\u{1F600}', //
      '\uD800', '\uFFFE', 'nada a escapar',
    ];
    for (final s in samples) {
      expect(encodeXmlText(s), _package.encodeText(s), reason: jsonEncode(s));
      for (final single in [true, false]) {
        expect(
          encodeXmlAttribute(s, singleQuoted: single),
          _package.encodeAttributeValueWithQuotes(
            s,
            single
                ? XmlAttributeType.SINGLE_QUOTE
                : XmlAttributeType.DOUBLE_QUOTE,
          ),
          reason: jsonEncode(s),
        );
      }
    }
  });
}
