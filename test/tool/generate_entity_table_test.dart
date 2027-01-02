import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/html5_entity_table.dart';

import '../../tool/html5_entities/generate_entity_table.dart';

/// Trecho de `entities.json`, fora de ordem de propósito.
const String _json = r'''
{
  "&AMP;": { "codepoints": [38], "characters": "\u0026" },
  "&AElig;": { "codepoints": [198], "characters": "\u00C6" },
  "&AElig": { "codepoints": [198], "characters": "\u00C6" },
  "&Afr;": { "codepoints": [120068], "characters": "\uD835\uDD04" },
  "&bne;": { "codepoints": [61, 8421], "characters": "\u003D\u20E5" }
}
''';

void main() {
  test('só os nomes com ";", em ordem', () {
    final entities = readEntities(_json);
    expect(entities, {
      'AElig': '\u00C6',
      'AMP': '&',
      'Afr': '\uD835\uDD04',
      'bne': '=\u20E5',
    });
    expect(entities.keys, ['AElig', 'AMP', 'Afr', 'bne']);
  });

  test('nome fora do formato: falha', () {
    expect(
      () => readEntities('{"&a b;": {"characters": "1"}}'),
      throwsFormatException,
    );
  });

  final committed = File(entityTableOutputPath).readAsStringSync();

  test('renderização: estável e igual ao arquivo commitado', () {
    final sha1 = RegExp(
      r'^// ([0-9a-f]{40})\.$',
      multiLine: true,
    ).firstMatch(committed)![1]!;
    expect(
      renderEntityTableFile(entities: html5Entities, sourceSha1: sha1),
      committed,
    );
  });

  final source = Platform.environment['GALLEY_ENTITIES_JSON'];
  test(
    'regenerar da entrada reproduz o arquivo commitado',
    () =>
        expect(renderEntityTable(File(source!).readAsStringSync()), committed),
    skip: source == null ? 'sem GALLEY_ENTITIES_JSON' : false,
  );
}
