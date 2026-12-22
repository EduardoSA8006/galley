import 'dart:io';

import 'package:galley/galley.dart';
import 'package:flutter_test/flutter_test.dart';

/// Diretiva `import`/`export`/`part` com a URI entre aspas.
final _directive = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

Iterable<File> _dartFiles(String dir) {
  final root = Directory(dir);
  if (!root.existsSync()) return const [];
  return root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'));
}

List<String> _urisOf(String source) => [
  for (final m in _directive.allMatches(source)) m.group(1)!,
];

List<String> _uris(File f) => _urisOf(f.readAsStringSync());

bool _isFlutter(String uri) =>
    uri == 'dart:ui' || uri.startsWith('package:flutter/');

/// Resolve [uri] (relativa ou `package:galley/`) para um caminho em `lib/`,
/// ou `null` se for externa ao pacote.
String? _resolve(String fromPath, String uri) {
  if (uri.startsWith('package:galley/')) {
    return 'lib/${uri.substring('package:galley/'.length)}';
  }
  if (uri.contains(':')) return null;
  return File(fromPath).parent.uri
      .resolve(uri)
      .toFilePath()
      .replaceFirst('${Directory.current.path}/', '');
}

/// Exceção histórica (SP1): `EpubBook` é a fachada que orquestra a abertura
/// e por isso importa os parsers de `data/`; nenhum outro arquivo de
/// `domain/` pode repetir isso (pendência: virar injeção de dependência).
const _domainComDataPermitido = {
  'lib/src/features/container/domain/epub_book.dart',
};

/// Imports de [source] (o arquivo [path]) que levam a `features/reader/`.
/// Nada em `features/reading/` pode importar o `reader` (SP7).
List<String> _readerImports(String path, String source) => [
  for (final uri in _urisOf(source))
    if ((_resolve(path, uri) ?? uri).contains('features/reader/'))
      '$path -> $uri',
];

void main() {
  test(
    'domain/ de cada feature não importa Flutter, data/ nem presentation/',
    () {
      final offenders = <String>[];
      for (final f in _dartFiles('lib/src/features')) {
        if (!f.path.contains('/domain/')) continue;
        if (_domainComDataPermitido.contains(f.path)) continue;
        for (final uri in _uris(f)) {
          final resolved = _resolve(f.path, uri) ?? uri;
          if (_isFlutter(uri) ||
              resolved.contains('/data/') ||
              resolved.contains('/presentation/')) {
            offenders.add('${f.path} -> $uri');
          }
        }
      }
      expect(offenders, isEmpty);
    },
  );

  test('dart:ui e Flutter só aparecem nos arquivos permitidos', () {
    final allowed = [
      RegExp(r'^lib/src/features/layout/data/flutter_[a-z_]+\.dart$'),
      RegExp(r'^lib/src/features/reader/data/'),
      RegExp(r'^lib/src/features/reader/presentation/'),
      RegExp(r'^lib/src/features/reading/presentation/'),
      RegExp(r'^lib/galley\.dart$'),
    ];
    final offenders = <String>[];
    for (final f in _dartFiles('lib')) {
      final path = f.path;
      if (allowed.any((r) => r.hasMatch(path))) continue;
      if (_uris(f).any(_isFlutter)) offenders.add(path);
    }
    expect(offenders, isEmpty);
  });

  test('nada em features/reading/ importa features/reader/', () {
    final offenders = <String>[
      for (final f in _dartFiles('lib/src/features/reading'))
        ..._readerImports(f.path, f.readAsStringSync()),
    ];
    expect(offenders, isEmpty);
  });

  test('a regra reading ↛ reader reprova import do reader', () {
    const path = 'lib/src/features/reading/domain/x.dart';
    expect(
      _readerImports(
        path,
        "import 'package:galley/src/features/reader/domain/chapter_source.dart';",
      ),
      hasLength(1),
    );
    expect(
      _readerImports(path, "import '../../reader/presentation/y.dart';"),
      hasLength(1),
    );
    expect(
      _readerImports(
        path,
        "import '../../layout/domain/node_location.dart';\n"
        "import 'notes.dart';",
      ),
      isEmpty,
    );
  });

  test('o fecho de lib/src/engine.dart não contém Flutter nem reader/', () {
    final seen = <String>{};
    final pending = ['lib/src/engine.dart'];
    final offenders = <String>[];
    while (pending.isNotEmpty) {
      final path = pending.removeLast();
      if (!seen.add(path)) continue;
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: path);
      for (final uri in _uris(file)) {
        if (_isFlutter(uri) || uri.contains('features/reader/')) {
          offenders.add('$path -> $uri');
          continue;
        }
        final next = _resolve(path, uri);
        if (next == null) continue;
        if (next.contains('features/reader/')) {
          offenders.add('$path -> $uri');
          continue;
        }
        pending.add(next);
      }
    }
    expect(offenders, isEmpty);
    expect(seen.length, greaterThan(1));
  });

  test('códigos e exceções do leitor do SP6', () {
    expect(DiagnosticCodes.readerInvalidPreference, 'reader.invalidPreference');
    expect(DiagnosticCodes.readerPositionMismatch, 'reader.positionMismatch');
    expect(DiagnosticCodes.readerWorkerRestarted, 'reader.workerRestarted');
    expect(DiagnosticCodes.readerWorkerFailed, 'reader.workerFailed');
    expect(DiagnosticCodes.readerWorkerTimedOut, 'reader.workerTimedOut');
    expect(DiagnosticCodes.readerPaintFailed, 'reader.paintFailed');
    expect(DiagnosticCodes.readerJustifyFallback, 'reader.justifyFallback');
    expect(DiagnosticCodes.readerLayoutFailed, 'reader.layoutFailed');
    expect(
      DiagnosticCodes.readerHyphenationUnavailable,
      'reader.hyphenationUnavailable',
    );

    final e = WorkerFailedException('x');
    expect(e, isA<GalleyException>());
    expect(e.fatal, isTrue);
    expect(WorkerFailedException('x', fatal: false).fatal, isFalse);
    expect(e.message, contains('x'));
    expect(const InvalidPositionException('y'), isA<GalleyException>());
    expect(const InvalidPositionException('y').message, contains('y'));
  });
}
