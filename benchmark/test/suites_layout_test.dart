import 'dart:io';

import 'package:galley_benchmark/src/catalog.dart';
import 'package:galley_benchmark/src/suites/document_suites.dart';
import 'package:galley_benchmark/src/suites/layout_suites.dart';
import 'package:test/test.dart';

/// Formato dos ids do catálogo (o mesmo que o `bench-pr-upload` valida).
final _idFormat = RegExp(r'^[a-z0-9][a-z0-9/._-]{0,127}$');

void main() {
  final ids = <String>[
    'layout/chapter-large-256kib',
    'layout/repaginate-font-size',
    'layout/fragment-many-breaks',
    'layout/table-large',
    'layout/hyphenate-long-text',
    for (final b in kHandmadeSpineBooks)
      b == 'notes' ? 'layout/spine-hm-notes-v2' : 'layout/spine-hm-$b',
    'layout/steps-4ms',
  ];

  test('os ids de layout existem no catálogo, são únicos e bem formados', () {
    final all = [for (final b in Catalog.all()) b.id];
    // As notas de rodapé referidas saem do fluxo (SP7, Task 7): carga nova.
    expect(all, isNot(contains('layout/spine-hm-notes')));
    expect(all.toSet().length, all.length);
    expect(all, containsAll(ids));
    for (final id in ids) {
      expect(_idFormat.hasMatch(id), isTrue, reason: id);
    }
    expect(ids.toSet().length, ids.length);
  });

  for (final id in ids) {
    test('$id: 2 execuções dão o mesmo checksum diferente de 0', () async {
      final bench = Catalog.byId(id);
      await bench.setUp();
      try {
        final first = await bench.run();
        final second = await bench.run();
        expect(second, first);
        expect(first, isNot(0));
      } finally {
        await bench.tearDown();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('repaginate-font-size repagina pelo reconfigure: 16 → 20 → 16 px dá '
      'as mesmas páginas de paginadores novos', () async {
    final r = await repaginateFontSizePages(bytes: 16 * 1024);
    expect(r.reconfigured, hasLength(3));
    expect(r.reconfigured, r.fresh);
    expect(r.reconfigured[1], greaterThan(r.reconfigured[0]));
    expect(r.reconfigured[2], r.reconfigured[0]);
    // A volta a 16 px sai do cache por capítulo, sem medir de novo.
    expect(r.measuredOnReturn, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('o benchmark não importa os arquivos data/flutter_* (dart:ui)', () {
    // F-11: vale para lib, bin e tool do benchmark (o app Flutter da Task 19
    // importa esses arquivos; o benchmark, Dart puro, não pode).
    final flutterImport = RegExp(
      r'''^\s*(import|export)\s+['"][^'"]*data/flutter_[a-z_]+\.dart['"]''',
      multiLine: true,
    );
    final offenders = <String>[];
    for (final dir in ['lib', 'bin', 'tool']) {
      final root = Directory(dir);
      if (!root.existsSync()) continue;
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        if (flutterImport.hasMatch(f.readAsStringSync())) {
          offenders.add(f.path);
        }
      }
    }
    expect(offenders, isEmpty);
  });

  test('o benchmark não importa galley.dart, Flutter, dart:ui nem reader/', () {
    // O `galley.dart` exporta widgets (Flutter); o benchmark, Dart puro,
    // usa o `lib/src/engine.dart`. Ficam de fora `flutter_layout/` e `size/`.
    // Única exceção: `reader/data/chapter_pipeline.dart`, o worker sem
    // isolate (Dart puro), que o `reading/worker-stats-hm` mede de verdade.
    final forbidden = RegExp(
      r'''^\s*(import|export)\s+['"](package:galley/galley\.dart|package:flutter/[^'"]*|dart:ui|[^'"]*features/reader/(?!data/chapter_pipeline\.dart)[^'"]*)['"]''',
      multiLine: true,
    );
    final offenders = <String>[];
    for (final f in Directory(
      '.',
    ).listSync(recursive: true).whereType<File>()) {
      final p = f.path;
      if (!p.endsWith('.dart')) continue;
      if (p.contains('/.dart_tool/') ||
          p.startsWith('./flutter_layout/') ||
          p.startsWith('./size/')) {
        continue;
      }
      if (forbidden.hasMatch(f.readAsStringSync())) offenders.add(p);
    }
    expect(offenders, isEmpty);
  });
}
