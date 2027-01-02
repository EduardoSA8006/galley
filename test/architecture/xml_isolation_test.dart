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

/// O `package:xml` e o parser dele: só os testes usam, como oráculo.
bool _isPackageXml(String uri) =>
    uri.startsWith('package:xml/') || uri.startsWith('package:petitparser/');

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
        !RegExp(r'^\w+\.dart$').hasMatch(uri))
      '$path -> $uri',
];

void main() {
  test('core/xml só importa o permitido', () {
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
    for (final uri in [..._permitidos, 'xml_grammar.dart']) {
      expect(_offenders(path, "import '$uri';"), isEmpty, reason: uri);
    }
  });

  test('nada em lib/ importa o package:xml', () {
    final sources = _sources('lib');
    expect(sources, isNotEmpty);
    expect([
      for (final MapEntry(key: path, value: source) in sources.entries)
        if (_uris(source).any(_isPackageXml)) path,
    ], isEmpty);
  });

  test('o xml e o petitparser são dependências só dos testes', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final dev = pubspec.indexOf('\ndev_dependencies:');
    expect(dev, isPositive);
    for (final name in ['xml', 'petitparser']) {
      final uses = RegExp('^  $name:', multiLine: true).allMatches(pubspec);
      expect(uses, hasLength(1), reason: name);
      expect(uses.single.start, greaterThan(dev), reason: name);
    }
  });
}
