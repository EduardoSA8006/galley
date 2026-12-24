// O `reconcileSeries` contra uma cópia congelada da versão que comparava cada
// série com todas as outras, anterior a 2026-12-24.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/series_reconcile.dart';
import 'package:galley/src/features/container/domain/models/epub_series.dart';

final RegExp _spaces = RegExp(r'\s+');
final RegExp _trailingPunctuation = RegExp(r'[\s.,;:!?…]+$');

/// Forma de comparação de nomes: sem caixa, espaço colapsado e sem pontuação
/// final.
String _nameKey(String name) => name
    .trim()
    .toLowerCase()
    .replaceAll(_spaces, ' ')
    .replaceFirst(_trailingPunctuation, '');

EpubCollectionType _typeOf(String? raw) {
  switch (raw?.trim().toLowerCase()) {
    case 'series':
      return EpubCollectionType.series;
    case 'set':
      return EpubCollectionType.set;
    default:
      return EpubCollectionType.unspecified;
  }
}

/// `1.0` vira `1`; `1.5` fica `1.5`.
String _formatPosition(double p) =>
    p == p.truncateToDouble() && p.abs() < 1e15 ? p.toInt().toString() : '$p';

/// Posição numérica de [raw]; `NaN` e infinitos não valem (quebrariam `==`).
double? _position(String? raw) {
  final p = double.tryParse(raw?.trim() ?? '');
  return p != null && p.isFinite ? p : null;
}

EpubSeries _fromEpub3(EpubRawSeries r) {
  final label = r.rawPosition?.trim();
  return EpubSeries(
    name: r.name,
    position: _position(label),
    positionLabel: label == null || label.isEmpty ? null : label,
    type: _typeOf(r.rawType),
    source: EpubSeriesSource.epub3,
    id: r.id,
    parentId: r.parentId,
  );
}

EpubSeries _fromCalibre(EpubRawSeries r) {
  final position = _position(r.rawPosition);
  return EpubSeries(
    name: r.name,
    position: position,
    positionLabel: position == null ? null : _formatPosition(position),
    type: EpubCollectionType.series,
    source: EpubSeriesSource.calibre,
    id: r.id,
    parentId: r.parentId,
  );
}

/// Reconcilia as fontes cruas de série em coleções (spec §8.5, regras 1 a 4 e
/// 6).
///
/// Coleções EPUB 3 vêm primeiro; um `calibre:series` de mesmo nome (sem caixa,
/// com espaço colapsado e sem pontuação final) funde-se a uma delas (`series`
/// antes de `unspecified`; nunca a um `set`, que o faria herdar `set`), com o
/// nome e a posição do EPUB 3 (ou a do Calibre, se faltar). Dois
/// `calibre:series` de mesmo nome viram um. Nomes diferentes ficam os dois.
/// Título `collection` só vale sem nenhuma das duas fontes. Posições `NaN` ou
/// infinitas são descartadas (o rótulo do EPUB 3 fica).
///
/// `conflict` indica posições divergentes ou nomes diferentes entre EPUB 3 e
/// Calibre.
({List<EpubSeries> collections, bool conflict}) _legacyReconcile(
  List<EpubRawSeries> raw,
) {
  final epub3 = [
    for (final r in raw)
      if (r.source == EpubSeriesSource.epub3) _fromEpub3(r),
  ];
  final calibre = [
    for (final r in raw)
      if (r.source == EpubSeriesSource.calibre) _fromCalibre(r),
  ];

  if (epub3.isEmpty && calibre.isEmpty) {
    return (
      collections: List.unmodifiable([
        for (final r in raw)
          if (r.source == EpubSeriesSource.titleCollection)
            EpubSeries(
              name: r.name,
              type: EpubCollectionType.series,
              source: EpubSeriesSource.titleCollection,
              id: r.id,
              parentId: r.parentId,
            ),
      ]),
      conflict: false,
    );
  }

  var conflict = false;
  final merged = List<EpubSeries>.of(epub3);
  bool fromEpub3(EpubSeries e) =>
      e.source == EpubSeriesSource.epub3 ||
      e.source == EpubSeriesSource.epub3AndCalibre;
  int find(bool Function(EpubSeries e) test) => merged.indexWhere(test);

  for (final c in calibre) {
    final key = _nameKey(c.name);
    bool sameName(EpubSeries e) => _nameKey(e.name) == key;
    // Um `set` não recebe o Calibre: herdaria `set` e sumiria de `series`.
    var i = find(
      (e) => fromEpub3(e) && sameName(e) && e.type == EpubCollectionType.series,
    );
    if (i < 0) {
      i = find(
        (e) =>
            fromEpub3(e) &&
            sameName(e) &&
            e.type == EpubCollectionType.unspecified,
      );
    }
    if (i < 0) {
      // Calibre repetido com o mesmo nome: funde com o anterior.
      final j = find(
        (e) => e.source == EpubSeriesSource.calibre && sameName(e),
      );
      if (j >= 0) {
        final e = merged[j];
        if (e.positionLabel == null) {
          merged[j] = c;
        } else if (c.position != null && e.position != c.position) {
          conflict = true;
        }
        continue;
      }
      merged.add(c);
      final homonymSet = epub3.any(
        (e) => e.type == EpubCollectionType.set && sameName(e),
      );
      if (epub3.isNotEmpty && !homonymSet) conflict = true;
      continue;
    }
    final e = merged[i];
    final useCalibre = e.positionLabel == null;
    if (!useCalibre &&
        e.position != null &&
        c.position != null &&
        e.position != c.position) {
      conflict = true;
    }
    merged[i] = EpubSeries(
      name: e.name,
      position: useCalibre ? c.position : e.position,
      positionLabel: useCalibre ? c.positionLabel : e.positionLabel,
      type: e.type,
      source: EpubSeriesSource.epub3AndCalibre,
      id: e.id,
      parentId: e.parentId,
    );
  }
  return (collections: List.unmodifiable(merged), conflict: conflict);
}

void main() {
  test('séries sorteadas: mesmo resultado', () {
    const names = [
      'Saga',
      'saga',
      ' SAGA. ',
      'Saga  A',
      'saga\u00A0a!',
      'Outra',
      'outra…', //
      '', '...', 'a.b', 'a.b.', 'a . , b;', 'é?!', '\uFEFFSaga\u2003',
      'a\u0085', 'a\u0085.', 'İ.', 'a….:;', '. a',
    ];
    const alphabet = 'aB .,;:!?…\u00A0\u0085\n';
    const types = [null, 'series', 'set', ' SET ', 'Series', 'x', ''];
    const positions = [
      null, '1', '1.0', '2', ' 2 ', '1.5', 'NaN', 'Infinity', 'x', '', //
    ];
    final random = Random(1);
    T pick<T>(List<T> from) => from[random.nextInt(from.length)];
    var conflicts = 0;
    var merges = 0;
    for (var i = 0; i < 20000; i++) {
      final raw = [
        for (var n = random.nextInt(9); n > 0; n--)
          EpubRawSeries(
            source: random.nextInt(8) == 0
                ? EpubSeriesSource.titleCollection
                : pick([EpubSeriesSource.epub3, EpubSeriesSource.calibre]),
            name: random.nextInt(4) > 0
                ? pick(names)
                : [
                    for (var k = random.nextInt(6); k > 0; k--)
                      alphabet[random.nextInt(alphabet.length)],
                  ].join(),
            rawType: pick(types),
            rawPosition: pick(positions),
            id: pick([null, 'c1', 'c2']),
            parentId: pick([null, 'c1']),
          ),
      ];
      final expected = _legacyReconcile(raw);
      final actual = reconcileSeries(raw);
      expect(actual.conflict, expected.conflict, reason: '$raw');
      expect(actual.collections, expected.collections, reason: '$raw');
      expect('${actual.collections}', '${expected.collections}');
      if (expected.conflict) conflicts++;
      if (expected.collections.any(
        (e) => e.source == EpubSeriesSource.epub3AndCalibre,
      )) {
        merges++;
      }
    }
    expect(conflicts, greaterThan(2000));
    expect(merges, greaterThan(2000));
  });

  test('nome longo só de pontuação e espaço, com e sem letra no fim', () {
    for (final name in ['.' * 5000, '${'. ' * 2500}a', 'a${' .' * 2500}']) {
      final raw = [
        EpubRawSeries(source: EpubSeriesSource.epub3, name: name),
        EpubRawSeries(source: EpubSeriesSource.calibre, name: '$name!'),
      ];
      expect(
        reconcileSeries(raw).collections,
        _legacyReconcile(raw).collections,
      );
    }
  });
}
