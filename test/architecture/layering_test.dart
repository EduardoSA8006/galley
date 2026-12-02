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

List<String> _uris(File f) => [
  for (final m in _directive.allMatches(f.readAsStringSync())) m.group(1)!,
];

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
