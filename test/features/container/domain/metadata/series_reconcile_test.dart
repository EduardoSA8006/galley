import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/series_reconcile.dart';
import 'package:galley/src/features/container/domain/models/epub_series.dart';

EpubRawSeries _e3(
  String name, {
  String? pos,
  String? type,
  String? id,
  String? parentId,
}) => EpubRawSeries(
  source: EpubSeriesSource.epub3,
  name: name,
  rawType: type,
  rawPosition: pos,
  id: id,
  parentId: parentId,
);

EpubRawSeries _cal(String name, String? pos) => EpubRawSeries(
  source: EpubSeriesSource.calibre,
  name: name,
  rawPosition: pos,
);

void main() {
  group('reconcileSeries', () {
    test('sem fontes: vazio', () {
      final r = reconcileSeries(const []);
      expect(r.collections, isEmpty);
      expect(r.conflict, isFalse);
    });

    test('só EPUB 3', () {
      final r = reconcileSeries([_e3('Saga', pos: ' 11 ', type: 'series')]);
      final s = r.collections.single;
      expect(s.positionLabel, '11');
      expect(s.position, 11);
      expect(s.source, EpubSeriesSource.epub3);
      expect(s.type, EpubCollectionType.series);
      expect(r.conflict, isFalse);
    });

    test('collection-type ausente ou desconhecido: unspecified', () {
      expect(
        reconcileSeries([_e3('a')]).collections.single.type,
        EpubCollectionType.unspecified,
      );
      expect(
        reconcileSeries([_e3('a', type: 'foo')]).collections.single.type,
        EpubCollectionType.unspecified,
      );
      expect(
        reconcileSeries([_e3('a', type: ' SET ')]).collections.single.type,
        EpubCollectionType.set,
      );
    });

    test('EPUB 3 com rótulo não numérico: rótulo fica, position nula', () {
      final s = reconcileSeries([_e3('a', pos: 'II')]).collections.single;
      expect(s.positionLabel, 'II');
      expect(s.position, isNull);
    });

    test('só Calibre 1.5', () {
      final s = reconcileSeries([_cal('Saga', '1.5')]).collections.single;
      expect(s.position, 1.5);
      expect(s.positionLabel, '1.5');
      expect(s.source, EpubSeriesSource.calibre);
      expect(s.type, EpubCollectionType.series);
    });

    test('Calibre 1.0 vira rótulo 1', () {
      final s = reconcileSeries([_cal('Saga', '1.0')]).collections.single;
      expect(s.position, 1);
      expect(s.positionLabel, '1');
    });

    test('Calibre sem índice legível: sem posição', () {
      final s = reconcileSeries([_cal('Saga', 'x')]).collections.single;
      expect(s.position, isNull);
      expect(s.positionLabel, isNull);
    });

    test('Shadow Slave duplicado: uma série só', () {
      final r = reconcileSeries([
        _e3('Shadow Slave', pos: '2'),
        _cal('shadow slave.', '2.0'),
      ]);
      final s = r.collections.single;
      expect(s.name, 'Shadow Slave');
      expect(s.source, EpubSeriesSource.epub3AndCalibre);
      expect(s.positionLabel, '2');
      expect(s.position, 2);
      expect(r.conflict, isFalse);
    });

    test('nomes iguais com espaço colapsado e pontuação final', () {
      final r = reconcileSeries([
        _e3('A  Saga', pos: '1'),
        _cal(' a saga ?!', '1'),
      ]);
      expect(r.collections, hasLength(1));
      expect(r.conflict, isFalse);
    });

    test('EPUB 3 sem posição: usa a do Calibre', () {
      final r = reconcileSeries([_e3('Saga'), _cal('Saga', '3')]);
      final s = r.collections.single;
      expect(s.position, 3);
      expect(s.positionLabel, '3');
      expect(s.source, EpubSeriesSource.epub3AndCalibre);
      expect(r.conflict, isFalse);
    });

    test('posições divergentes: vale a do EPUB 3 e há conflito', () {
      final r = reconcileSeries([_e3('Saga', pos: '2'), _cal('Saga', '3')]);
      expect(r.collections.single.positionLabel, '2');
      expect(r.collections.single.position, 2);
      expect(r.conflict, isTrue);
    });

    test('nomes diferentes: duas coleções, EPUB 3 primeiro, com conflito', () {
      final r = reconcileSeries([_cal('Outra', '1'), _e3('Saga', pos: '2')]);
      expect(r.collections.map((c) => c.name), ['Saga', 'Outra']);
      expect(r.collections.first.source, EpubSeriesSource.epub3);
      expect(r.collections.last.source, EpubSeriesSource.calibre);
      expect(r.conflict, isTrue);
    });

    test('só titleCollection: série sem posição', () {
      final r = reconcileSeries([
        const EpubRawSeries(
          source: EpubSeriesSource.titleCollection,
          name: 'Coleção',
        ),
      ]);
      final s = r.collections.single;
      expect(s.source, EpubSeriesSource.titleCollection);
      expect(s.position, isNull);
      expect(s.positionLabel, isNull);
      expect(r.conflict, isFalse);
    });

    test('titleCollection com Calibre: só a do Calibre', () {
      final r = reconcileSeries([
        const EpubRawSeries(
          source: EpubSeriesSource.titleCollection,
          name: 'Coleção',
        ),
        _cal('Saga', '1'),
      ]);
      expect(r.collections.single.source, EpubSeriesSource.calibre);
      expect(r.collections.single.name, 'Saga');
    });

    test('o resultado não é modificável', () {
      final r = reconcileSeries([_e3('a')]);
      expect(
        () => r.collections.add(r.collections.first),
        throwsUnsupportedError,
      );
    });
  });

  group('pickSeries', () {
    test('set + series: devolve a series', () {
      final c = reconcileSeries([
        _e3('Box', type: 'set'),
        _e3('Saga', type: 'series'),
      ]).collections;
      expect(pickSeries(c)?.name, 'Saga');
    });

    test('só set: nulo', () {
      final c = reconcileSeries([_e3('Box', type: 'set')]).collections;
      expect(pickSeries(c), isNull);
    });

    test('unspecified aninhada e outra de topo: a de topo', () {
      final c = reconcileSeries([
        _e3('Interna', id: 'c2', parentId: 'c1'),
        _e3('Topo', id: 'c1'),
      ]).collections;
      expect(pickSeries(c)?.name, 'Topo');
    });

    test('só unspecified aninhada: nulo', () {
      final c = reconcileSeries([_e3('Interna', id: 'c2', parentId: 'c1')])
          .collections;
      expect(pickSeries(c), isNull);
    });

    test('lista vazia: nulo', () {
      expect(pickSeries(const []), isNull);
    });
  });
}
