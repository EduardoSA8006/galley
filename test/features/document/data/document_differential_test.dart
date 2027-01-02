// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/svg_size.dart';

import '../../../support/broken_xhtml.dart';
import '../../../support/document_differential.dart';
import '../../../support/frozen_document_reader/parse_document.dart';
import '../../../support/xml_samples.dart';

const List<String> _types = ['application/xhtml+xml', 'text/html'];
const String _svgType = 'image/svg+xml';

/// O `_svg` de `image_header.dart`, sobre a leitura congelada.
ImageSize? _frozenSvgSize(Uint8List bytes) {
  final tree = frozenParseDocumentBytes(
    bytes,
    path: 'image.svg',
    mediaType: _svgType,
  ).tree;
  for (final c in tree.childrenOf(tree.documentNode)) {
    if (tree.kindOf(c) == NodeKind.element) return svgElementSize(tree, c);
  }
  return null;
}

/// [count] sequências de marcações completas, nos três tipos.
void _completeMarkup({required int seed, required int count}) {
  var strict = 0;
  for (final (i, xml) in completeMarkup(seed: seed, count: count).indexed) {
    final bytes = markupBytes(xml);
    expectSameDocument(
      'completas $i',
      bytes,
      mediaType: const [..._types, _svgType][i % 3],
    );
    if (!parseDocumentBytes(bytes, path: 'x').recovered) strict++;
  }
  // O caminho estrito é exercitado.
  expect(strict, greaterThan(count ~/ 100));
}

/// [count] estragos de cada caso da coleção, nos dois tipos.
void _brokenCollection({required int seed, required int count}) {
  var recovered = 0;
  for (final (i, c) in brokenCases().indexed) {
    final texts = mutateXml(utf8.decode(c.bytes), seed: seed + i, count: count);
    for (final (k, text) in texts.indexed) {
      final bytes = utf8.encode(text);
      expectSameDocument('${c.id} $k', bytes, mediaType: _types[k % 2]);
      if (parseDocumentBytes(bytes, path: 'x').recovered) recovered++;
    }
  }
  expect(recovered, greaterThan(100 * count ~/ 2));
}

void main() {
  // Os sorteios grandes são `heavy`; os da suíte comum são uma amostra deles.
  final count = int.parse(Platform.environment['GALLEY_XML_FUZZ'] ?? '1000');

  for (final c in [...brokenCases(), ...encodingCases()]) {
    test('${c.id}: nos dois tipos', () {
      for (final t in _types) {
        expectSameDocument(c.id, c.bytes, mediaType: t);
      }
    });
  }

  for (final (name, xml, location) in orderCases) {
    test('ordem: $name', () {
      final bytes = utf8.encode(xml);
      for (final t in [..._types, _svgType]) {
        expectSameDocument(name, bytes, mediaType: t);
      }
      final recovered = parseDocumentBytes(
        bytes,
        path: 'x',
      ).diagnostics.where((e) => e.code == DiagnosticCodes.recovered);
      expect(recovered.map((e) => e.location), [?location]);
    });
  }

  for (final (name, xml) in detailCases) {
    test('detalhe: $name', () {
      for (final t in [..._types, _svgType]) {
        expectSameDocument(name, markupBytes(xml), mediaType: t);
      }
    });
  }

  test('teto de nós: as duas leituras param no mesmo ponto', () {
    for (final c in brokenCases()) {
      for (final maxNodes in [1, 3, 5, 8]) {
        expectSameDocument(
          '${c.id} $maxNodes',
          c.bytes,
          mediaType: _types.first,
          maxNodes: maxNodes,
        );
      }
    }
  });

  test('SVG: capítulo e imagem', () {
    const ns = 'xmlns="http://www.w3.org/2000/svg"';
    for (final xml in [
      '<svg $ns width="10" height="20"><g><path d="M0 0"/></g></svg>',
      '<?xml version="1.0"?><!DOCTYPE svg PUBLIC "a" "b">'
          '<svg $ns viewBox="0 0 3 4"/>',
      '<svg width="10"><linearGradient id="a"/>', // sem xmlns e sem fim
      '<svg $ns width=10 height=20>',
      '<svg $ns><!DOCTYPE svg></svg>',
      '<svg $ns width="10" height="20"><text>cortado no me',
      '<html><svg $ns width="1" height="1"/></html>',
    ]) {
      final bytes = utf8.encode(xml);
      expectSameDocument(xml, bytes, mediaType: _svgType);
      expect(
        readImageSize(bytes, mediaType: _svgType),
        _frozenSvgSize(bytes),
        reason: xml,
      );
    }
  });

  test('marcações completas sorteadas', () {
    _completeMarkup(seed: 11, count: 2000);
  });

  test('coleção estragada por sorteio', () {
    _brokenCollection(seed: 4000, count: 10);
  });

  test('marcações completas sorteadas, sorteio grande', () {
    _completeMarkup(seed: 12, count: count * 100);
  }, tags: 'heavy');

  test('coleção estragada por sorteio, sorteio grande', () {
    _brokenCollection(seed: 5000, count: count);
  }, tags: 'heavy');

  group(
    'corpus real',
    skip: hasCorpus ? false : 'sem GALLEY_PUBLIC_CORPUS',
    () {
      test('inteiro e estragado', () {
        var read = 0;
        var mutated = 0;
        for (final (name, type, bytes) in corpusChapters()) {
          expectSameDocument(name, bytes, mediaType: type, show: false);
          read++;
          if (bytes.length > 60000) continue;
          final text = utf8.decode(bytes, allowMalformed: true);
          for (final m in mutateXml(text, seed: read, count: 2)) {
            expectSameDocument(
              '$name estragado',
              utf8.encode(m),
              mediaType: type,
              show: false,
            );
            mutated++;
          }
        }
        print('$read capítulos e $mutated estragados');
        expect(read, isPositive);
      }, timeout: const Timeout(Duration(minutes: 30)));
    },
  );
}
