import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Camada de [path] (relativo a `lib/src`): `core`, `shared` ou
/// `features/<nome>`.
String layerOf(String path) {
  final parts = p.posix.split(path);
  return parts.first == 'features' ? parts.take(2).join('/') : parts.first;
}

/// Imports de [source] (arquivo [path], relativo a `lib/src`) que quebram
/// `core` ← `shared` ← `features`.
List<String> layerViolations(String path, String source) {
  final from = layerOf(path);
  final out = <String>[];
  final directives = RegExp(
    r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  for (final m in directives.allMatches(source)) {
    final uri = m[1]!;
    const own = 'package:galley_device_meter/src/';
    final String target;
    if (uri.startsWith(own)) {
      target = uri.substring(own.length);
    } else if (uri.contains(':')) {
      continue;
    } else {
      target = p.posix.normalize(p.posix.join(p.posix.dirname(path), uri));
    }
    final to = layerOf(target);
    final allowed =
        to == from ||
        to == 'core' ||
        (to == 'shared' && from.startsWith('features/'));
    if (!allowed) out.add('$path -> $target');
  }
  return out;
}

void main() {
  test('as camadas só importam para baixo', () {
    final root = Directory('lib/src');
    final files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty);
    expect([
      for (final f in files)
        ...layerViolations(
          p.posix.joinAll(p.split(p.relative(f.path, from: root.path))),
          f.readAsStringSync(),
        ),
    ], isEmpty);
  });

  test('controle: imports proibidos são acusados', () {
    const own = 'package:galley_device_meter/src';
    expect(layerViolations('core/a.dart', "import '../shared/b.dart';"), [
      'core/a.dart -> shared/b.dart',
    ]);
    expect(
      layerViolations('shared/a.dart', "import '$own/features/x/b.dart';"),
      hasLength(1),
    );
    expect(
      layerViolations('features/x/a.dart', "export '../y/b.dart';"),
      hasLength(1),
    );
    expect(
      layerViolations(
        'features/x/a.dart',
        "import 'b.dart';\nimport '$own/shared/c.dart';\nimport 'dart:io';",
      ),
      isEmpty,
    );
  });
}
