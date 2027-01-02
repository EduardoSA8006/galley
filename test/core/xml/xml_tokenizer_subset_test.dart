import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/xml_exception.dart';
import 'package:galley/src/core/xml/xml_tokenizer.dart';

import '../../support/frozen_xml_tokenizer.dart' as frozen;
import '../../support/xml_galley_reader.dart';

const List<String> _parts = [
  '<!DOCTYPE x [', '<!DOCTYPE x SYSTEM "a" [', ']>', ']', '>', //
  '<!ENTITY a "', '<!ENTITY', '<!ELEMENT', '"', "'", '<!--', '-->', '<?a ',
  '<?', '?>', 'x', ' ', '<a>', '<',
];

/// Os tokens e erros de [next], que lança no erro; `null` no fim.
List<String> _read(String? Function() next, int Function() start) {
  final out = <String>[];
  while (true) {
    try {
      final token = next();
      if (token == null) return out;
      out.add(token);
    } on XmlException catch (e) {
      out.add('erro em ${start()}: ${e.offset} ${e.message}');
    }
  }
}

List<String> _tokens(String xml) {
  final t = XmlTokenizer(xml);
  return _read(
    () => t.moveNext()
        ? '${t.kind.name} ${t.start} ${t.end} ${t.name}|${t.value}'
        : null,
    () => t.start,
  );
}

List<String> _frozenTokens(String xml) {
  final t = frozen.XmlTokenizer(xml);
  return _read(
    () => t.moveNext()
        ? '${t.kind.name} ${t.start} ${t.end} ${t.name}|${t.value}'
        : null,
    () => t.start,
  );
}

/// Subconjuntos forjados, de tamanho perto de n.
final Map<String, String Function(int)> _hostile = {
  'sem fim': (n) => '<!DOCTYPE html [${'x' * n}',
  'doctypes': (n) => '<!DOCTYPE x [' * (n ~/ 13),
  'declarações': (n) => '<!DOCTYPE x [${'<!ENTITY' * (n ~/ 8)}',
  'declarações, com fim entre aspas': (n) =>
      '<!DOCTYPE x [${'<!ENTITY' * (n ~/ 8)}">"',
  'declarações, com um fim só': (n) => '<!DOCTYPE x [${'<!ENTITY' * (n ~/ 8)}>',
  'doctypes e declarações': (n) =>
      '${'<!DOCTYPE x [' * (n ~/ 26)}${'<!ENTITY' * (n ~/ 16)}',
  'doctypes e declarações, com fim': (n) =>
      '${'<!DOCTYPE x [' * (n ~/ 26)}${'<!ENTITY' * (n ~/ 16)}>] x',
  'nome longo': (n) => '${'<!DOCTYPE x [' * (n ~/ 26)}<?${'a' * (n ~/ 2)}!?>',
  'espaços longos': (n) => '${'<!DOCTYPE x [' * (n ~/ 26)}]${' ' * (n ~/ 2)}',
  'aspas': (n) => '<!DOCTYPE x [<!ENTITY "' * (n ~/ 23),
  'aspa longa': (n) =>
      '${'<!DOCTYPE x [<!ENTITY ' * (n ~/ 44)}"${'a' * (n ~/ 2)}"',
  'comentários': (n) => '${'<!DOCTYPE x [<!--' * (n ~/ 17)}-->',
};

void main() {
  test('mesmos tokens e erros da versão com lista por caractere', () {
    final random = Random(7);
    for (var i = 0; i < 20000; i++) {
      final xml = [
        for (var n = 1 + random.nextInt(i % 20 == 0 ? 200 : 20); n > 0; n--)
          random.nextInt(_parts.length + 1) == 0
              ? 'y' * 80
              : _parts[random.nextInt(_parts.length)],
      ].join();
      expect(_tokens(xml), _frozenTokens(xml), reason: jsonEncode(xml));
    }
  });

  group('trabalho linear e poucas posições guardadas', () {
    for (final MapEntry(key: name, value: build) in _hostile.entries) {
      test(name, () {
        for (final n in [4000, 64000]) {
          final t = XmlTokenizer(build(n));
          drain(t);
          final size = t.source.length;
          expect(t.debugSteps / size, lessThanOrEqualTo(12), reason: '$n');
          expect(t.debugMarks / size, lessThanOrEqualTo(0.1), reason: '$n');
        }
      });
    }
  });
}
