import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Diretiva `import`/`export`/`part` com a URI entre aspas.
final _directive = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

List<String> _uris(String source) => [
  for (final m in _directive.allMatches(source)) m.group(1)!,
];

Map<String, String> _sources(String dir) => {
  for (final f in Directory(dir).listSync(recursive: true).whereType<File>())
    if (f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
};

bool _isPackageXml(String uri) => uri.startsWith('package:xml/');

/// O único arquivo de `core/xml` que importa o `package:xml`: a tabela de
/// entidades HTML5, que não monta o parser dele.
const _entities = 'lib/src/core/xml/linear_html5_entities.dart';

/// Os arquivos do container ainda no `package:xml`. Encolhe a cada parser
/// migrado, até sumir.
const _pendentes = {
  'lib/src/features/container/data/cover/cover_page_scanner.dart',
  'lib/src/features/container/data/parsers/container_xml_parser.dart',
  'lib/src/features/container/data/parsers/encryption_parser.dart',
  'lib/src/features/container/data/parsers/nav_parser.dart',
  'lib/src/features/container/data/parsers/ncx_parser.dart',
  'lib/src/features/container/data/parsers/opf_metadata_parser.dart',
  'lib/src/features/container/data/parsers/opf_parser.dart',
  'lib/src/features/container/data/parsers/opf_xml.dart',
  'lib/src/features/container/data/parsers/tolerant_xml.dart',
  'lib/src/features/container/domain/metadata/description_text.dart',
};

/// Tudo o que `core/xml` pode importar, além dos arquivos dele.
const _permitidos = {
  'dart:collection',
  'dart:typed_data',
  'package:meta/meta.dart',
};

/// Os imports de [source], o arquivo [path] de `core/xml`, fora do permitido.
List<String> _offenders(String path, String source) => [
  for (final uri in _uris(source))
    if (!_permitidos.contains(uri) &&
        // Um vizinho: só o nome do arquivo.
        !RegExp(r'^\w+\.dart$').hasMatch(uri) &&
        !(path == _entities && _isPackageXml(uri)))
      '$path -> $uri',
];

void main() {
  test('core/xml só importa o permitido, e o package:xml só nas entidades', () {
    final sources = _sources('lib/src/core/xml');
    expect(sources.keys, contains('lib/src/core/xml/xml_tokenizer.dart'));
    expect([
      for (final MapEntry(key: path, value: source) in sources.entries)
        ..._offenders(path, source),
    ], isEmpty);
  });

  test('a regra reprova os imports proibidos', () {
    const path = 'lib/src/core/xml/x.dart';
    for (final uri in [
      '../../features/container/domain/x.dart',
      'package:galley/src/features/container/domain/x.dart',
      'package:xml/xml.dart',
      'package:xml/xml_events.dart',
      'package:galley/galley.dart',
      '../../../galley.dart',
      'package:petitparser/petitparser.dart',
      'package:flutter/foundation.dart',
      'dart:io',
      'dart:ui',
    ]) {
      expect(_offenders(path, "import '$uri';"), hasLength(1), reason: uri);
    }
    expect(_offenders(_entities, "import 'package:xml/xml.dart';"), isEmpty);
    for (final uri in [..._permitidos, 'xml_grammar.dart']) {
      expect(_offenders(path, "import '$uri';"), isEmpty, reason: uri);
    }
  });

  test('no container, o package:xml só nos parsers ainda não migrados', () {
    expect({
      for (final MapEntry(key: path, value: source) in _sources(
        'lib/src/features/container',
      ).entries)
        if (_uris(source).any(_isPackageXml)) path,
    }, _pendentes);
  });
}
