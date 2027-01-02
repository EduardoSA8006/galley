/// Gerador da tabela de entidades HTML5 (referências nomeadas de caractere).
///
/// Uso: `dart run tool/html5_entities/generate_entity_table.dart <arquivo>`,
/// onde `<arquivo>` é o `https://html.spec.whatwg.org/entities.json`. Grava
/// `lib/src/core/xml/html5_entity_table.dart`, com o SHA-1 da entrada no
/// cabeçalho. Só entram os nomes com `;`: os outros são a tolerância do HTML
/// antigo, que o XML não tem.
///
/// Cada entrada é uma letra com quantos caracteres do nome anterior aproveitar
/// (`a` = 0), o resto do nome e os code units em hexadecimal, separados por
/// espaço; as entradas vêm em ordem de nome, separadas por `;`. Ex.:
/// `aAElig c6;bMP 26` é `AElig` e `AMP`.
///
/// O arquivo sai já formatado; o teste `test/tool/generate_entity_table_test`
/// confere que renderizar de novo os dados commitados o reproduz e, com
/// `GALLEY_ENTITIES_JSON` apontando para a entrada, que regenerar também.
///
/// Fica fora do pacote publicado (`.pubignore`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:galley/src/features/container/data/crypto/sha1.dart';

/// Caminho do arquivo gerado, relativo à raiz do pacote.
const String entityTableOutputPath = 'lib/src/core/xml/html5_entity_table.dart';

/// Quantos caracteres do nome anterior cabem na letra (`a` a `z`).
const int _maxShared = 25;

final RegExp _name = RegExp(r'^[A-Za-z][A-Za-z0-9]*$');

/// Os nomes com `;` de [entitiesJson] (sem `&` nem `;`), compactados.
String packEntities(String entitiesJson) {
  final json = jsonDecode(entitiesJson) as Map<String, Object?>;
  final entities = <String, String>{
    for (final MapEntry(:key, :value) in json.entries)
      if (key.endsWith(';'))
        key.substring(1, key.length - 1):
            (value! as Map<String, Object?>)['characters']! as String,
  };
  final out = <String>[];
  var previous = '';
  for (final name in entities.keys.toList()..sort()) {
    final characters = entities[name]!;
    if (!_name.hasMatch(name) || characters.isEmpty) {
      throw FormatException('entidade fora do formato: $name');
    }
    var shared = 0;
    while (shared < _maxShared &&
        shared < previous.length &&
        shared < name.length &&
        previous.codeUnitAt(shared) == name.codeUnitAt(shared)) {
      shared++;
    }
    out.add(
      '${String.fromCharCode(0x61 + shared)}${name.substring(shared)} '
      '${[for (final u in characters.codeUnits) u.toRadixString(16)].join(' ')}',
    );
    previous = name;
  }
  return out.join(';');
}

/// Colunas de conteúdo por linha do literal (80 − recuo de 4 − aspas).
const int _literalWidth = 74;

/// O arquivo Dart com a tabela [packed], já no formato do `dart format`.
String renderEntityTableFile({
  required String packed,
  required String sourceSha1,
}) {
  final lines = [
    for (var i = 0; i < packed.length; i += _literalWidth)
      "    '${packed.substring(i, (i + _literalWidth).clamp(0, packed.length))}'",
  ];
  return '// GERADO por tool/html5_entities/generate_entity_table.dart — não '
      'editar.\n'
      '// SHA-1 da entrada, https://html.spec.whatwg.org/entities.json:\n'
      '// $sourceSha1.\n'
      '// Licença em core/licenses/third_party_notices.dart.\n'
      '\n'
      '/// As entidades HTML5 com `;`, compactadas (formato no gerador).\n'
      'const String packedHtml5Entities =\n'
      '${lines.join('\n')};\n';
}

/// O arquivo gerado de [entitiesJson], o texto integral da entrada.
String renderEntityTable(String entitiesJson) => renderEntityTableFile(
  packed: packEntities(entitiesJson),
  sourceSha1: [
    for (final b in sha1(utf8.encode(entitiesJson)))
      b.toRadixString(16).padLeft(2, '0'),
  ].join(),
);

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
      'uso: dart run tool/html5_entities/generate_entity_table.dart '
      '<entities.json>',
    );
    exitCode = 64;
    return;
  }
  final out = File(
    entityTableOutputPath,
  )..writeAsStringSync(renderEntityTable(File(args.single).readAsStringSync()));
  stdout.writeln('${out.path}: ${out.lengthSync()} bytes');
}
