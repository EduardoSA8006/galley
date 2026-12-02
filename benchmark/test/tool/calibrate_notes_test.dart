// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:io';

import 'package:galley/src/engine.dart';
import 'package:test/test.dart';

import '../../tool/calibrate_notes.dart';
import '../support/mini_epub.dart';

const _head =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>t</title></head>'
    '<body><h1 id="t1">Titulo zebra</h1>';

const _chapter =
    '$_head'
    '<p>Um paragrafo zebra<sup><a id="r1" epub:type="noteref" href="#n1">1</a>'
    '</sup> com chamada.</p>'
    '<p>Outro<sup><a id="r2" epub:type="noteref" href="#n2">2</a></sup>.</p>'
    '<p><a href="#t1">volta ao titulo zebra</a></p>'
    '<aside id="n1" epub:type="footnote"><p>Nota zebra um. '
    '<a href="#r1">↩</a></p></aside>'
    '<aside id="n2" epub:type="footnote"><p>Nota zebra dois. '
    '<a href="#r2">↩</a></p></aside>'
    '</body></html>';

void main() {
  test(
    'o relatório tem só agregados, sem caminhos nem texto do livro',
    () async {
      final book = await EpubBook.fromBytes(
        buildMiniEpub([_chapter, _chapter]),
      );
      final Map<String, Object> report;
      try {
        report = await calibrate([book]);
      } finally {
        await book.close();
      }

      expect(
        report.keys,
        containsAll(['books', 'positives', 'negatives', 'grid']),
      );
      expect(report['books'], 1);
      expect(report['positives'], 4);
      expect(report['negatives'], 2);
      final grid = report['grid']! as List;
      expect(
        grid,
        hasLength(calibrationRefChars.length * calibrationTargetChars.length),
      );
      // Sobrescrito + alvo pequeno: acerta todas as chamadas semânticas.
      final first = grid.first as Map<String, Object>;
      expect(first['recall'], 1.0);
      expect(first['precision'], 1.0);

      final text = jsonEncode(report) + formatReport(report);
      for (final forbidden in ['.xhtml', '.epub', 'zebra', 'Mini', 'c0']) {
        expect(text, isNot(contains(forbidden)));
      }
    },
  );

  test('sem chamadas positivas não escolhe limiares', () async {
    final book = await EpubBook.fromBytes(
      buildMiniEpub(['$_head<p>Sem notas.</p></body></html>']),
    );
    final Map<String, Object> report;
    try {
      report = await calibrate([book]);
    } finally {
      await book.close();
    }
    expect(report['positives'], 0);
    expect(report.containsKey('best'), isFalse);
    expect(formatReport(report), contains('não calibrados'));
  });

  test('sem GALLEY_PRIVATE_CORPUS o script sai com 2 e uma mensagem', () async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['run', 'tool/calibrate_notes.dart'],
      includeParentEnvironment: false,
      environment: {
        'PATH': Platform.environment['PATH'] ?? '',
        'HOME': Platform.environment['HOME'] ?? '',
        'PUB_CACHE': ?Platform.environment['PUB_CACHE'],
      },
    );
    expect(result.exitCode, 2);
    expect(result.stderr as String, contains('GALLEY_PRIVATE_CORPUS'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
