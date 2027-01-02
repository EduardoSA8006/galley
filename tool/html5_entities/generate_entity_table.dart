/// Gerador da tabela de entidades HTML5 (referências nomeadas de caractere).
///
/// Uso: `dart run tool/html5_entities/generate_entity_table.dart <arquivo>`,
/// onde `<arquivo>` é o `https://html.spec.whatwg.org/entities.json`. Grava
/// `lib/src/core/xml/html5_entity_table.dart`, com o SHA-1 da entrada no
/// cabeçalho. Só entram os nomes com `;`: os outros são a tolerância do HTML
/// antigo, que o XML não tem.
///
/// A tabela é um `Map` const, em ordem de nome, com os valores em `\u`.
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

final RegExp _name = RegExp(r'^[A-Za-z][A-Za-z0-9]*$');

/// Nome (sem `&` nem `;`) → caracteres, dos nomes com `;` de [entitiesJson],
/// em ordem de nome.
Map<String, String> readEntities(String entitiesJson) {
  final json = jsonDecode(entitiesJson) as Map<String, Object?>;
  final entities = <String, String>{
    for (final MapEntry(:key, :value) in json.entries)
      if (key.endsWith(';'))
        key.substring(1, key.length - 1):
            (value! as Map<String, Object?>)['characters']! as String,
  };
  for (final MapEntry(key: name, value: characters) in entities.entries) {
    if (!_name.hasMatch(name) || characters.isEmpty) {
      throw FormatException('entidade fora do formato: $name');
    }
  }
  return {
    for (final name in entities.keys.toList()..sort()) name: entities[name]!,
  };
}

/// O arquivo Dart com a tabela [entities], já no formato do `dart format`.
String renderEntityTableFile({
  required Map<String, String> entities,
  required String sourceSha1,
}) {
  String escaped(String value) => [
    for (final unit in value.codeUnits)
      '\\u${unit.toRadixString(16).toUpperCase().padLeft(4, '0')}',
  ].join();
  return '// GERADO por tool/html5_entities/generate_entity_table.dart — não '
      'editar.\n'
      '// SHA-1 da entrada, https://html.spec.whatwg.org/entities.json:\n'
      '// $sourceSha1.\n'
      '// Licença em core/licenses/third_party_notices.dart.\n'
      '\n'
      '/// As entidades HTML5 com `;`: nome → caracteres.\n'
      'const Map<String, String> html5Entities = {\n'
      '${[for (final MapEntry(:key, :value) in entities.entries) "  '$key': '${escaped(value)}',\n"].join()}'
      '};\n';
}

/// O arquivo gerado de [entitiesJson], o texto integral da entrada.
String renderEntityTable(String entitiesJson) => renderEntityTableFile(
  entities: readEntities(entitiesJson),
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
