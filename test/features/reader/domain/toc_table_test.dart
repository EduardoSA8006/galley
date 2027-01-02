// A tabela dos lugares do sumário: a entrada de uma posição e a primeira que
// começa num intervalo de páginas.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reader/domain/toc_table.dart';

NavPoint _p(
  String label,
  int spine, [
  String? fragment,
  List<NavPoint> children = const [],
]) => NavPoint(
  label: label,
  path: '$spine',
  fragment: fragment,
  children: children,
);

TocTable _table(List<NavPoint> toc) =>
    TocTable(TocEntries(toc, {for (var i = 0; i < 10; i++) '$i': i}));

/// Os lugares [nodes] de [spine], com as entradas a partir de [first].
TocPlaces _at(int spine, List<int> nodes, {int first = 0}) => (
  spine: spine,
  places: Int32List.fromList([
    for (final (i, n) in nodes.indexed) ...[n, first + i],
  ]),
);

void main() {
  String? at(TocTable t, int spine, int node) =>
      t.entryAt(DocumentPosition(spine, node, 0))?.label;

  final three = [_p('1', 0, 'a'), _p('2', 0, 'b'), _p('3', 0, 'c')];

  group('entryAt', () {
    test('a última entrada até a posição, e o arquivo sem entrada herda', () {
      final t = _table(three)..put(_at(0, [0, 40, 80]));
      expect(
        [
          for (final n in [0, 39, 40, 200]) at(t, 0, n),
        ],
        ['1', '1', '2', '3'],
      );
      expect(at(t, 1, 0), '3');
      expect(at(t, 9, 7), '3');
    });

    test('antes da primeira entrada do livro: null', () {
      final t = _table([_p('1', 2, 'a')])..put(_at(2, [10]));
      expect(at(t, 0, 5), isNull);
      expect(at(t, 2, 9), isNull);
      expect(at(t, 2, 10), '1');
    });

    test('texto antes da primeira entrada do arquivo: a do anterior', () {
      final t = _table([_p('1', 0), _p('2', 3, 'a')])
        ..put(_at(3, [10], first: 1));
      expect(at(t, 3, 9), '1');
      expect(at(t, 3, 10), '2');
    });

    test('arquivo por ler sem âncoras: a mais funda', () {
      final t = _table([
        _p('I', 3, null, [_p('I.1', 3), _p('I.2', 3)]),
      ]);
      expect(at(t, 3, 0), 'I.1');
      expect(at(t, 4, 0), 'I.1');
    });

    test('arquivo por ler com âncora: null até finish(); o lugar real que '
        'chega depois vale', () {
      final t = _table([
        _p('0', 0),
        _p('I', 3, 'a', [_p('I.1', 3, 'b'), _p('I.2', 3, 'c')]),
      ]);
      expect(at(t, 3, 50), isNull);
      // Herdado de um por ler: a última dele na ordem do sumário.
      expect(at(t, 4, 0), 'I.2');
      // Controle: os outros arquivos respondem.
      expect(at(t, 2, 0), '0');
      expect(t.finish(), isTrue);
      expect(at(t, 3, 50), 'I.1');
      expect(at(t, 4, 0), 'I.1');
      t.put(_at(3, [0, 40, 80], first: 1));
      expect([at(t, 3, 50), at(t, 3, 80), at(t, 4, 0)], ['I.1', 'I.2', 'I.2']);
      expect(at(t, 3, 0), 'I');
    });

    test('sem sumário: null', () {
      final t = _table(const []);
      expect(at(t, 0, 0), isNull);
      expect(t.finish(), isFalse);
      expect(at(t, 0, 0), isNull);
    });

    test('lugares de um arquivo sem entrada são ignorados', () {
      final t = _table([_p('1', 0)])..put(_at(1, [0]));
      expect(at(t, 1, 5), '1');
      expect(t.entryStartingIn(1, 0, 9, (_) => 0), isNull);
    });
  });

  group('finish', () {
    test('com todos os lugares já postos: true, pelos put; só uma vez', () {
      final t = _table(three)..put(_at(0, [0, 40, 80]));
      expect(t.finish(), isTrue);
      expect(t.finish(), isFalse);
      expect(at(t, 0, 40), '2');
    });

    test('livro sem âncoras: false', () {
      final t = _table([_p('1', 0), _p('2', 1)]);
      expect(t.finish(), isFalse);
    });
  });

  group('entryStartingIn', () {
    /// A consulta com a página de cada lugar dada por [pages], na ordem do
    /// texto (o nó é o índice).
    String? starting(List<int?> pages, int first, int last) {
      final t = _table([
        for (var i = 0; i < pages.length; i++) _p('$i', 0, 'x'),
      ])..put(_at(0, [for (var i = 0; i < pages.length; i++) i]));
      return t.entryStartingIn(0, first, last, (p) {
        expect((p.spineIndex, p.offset), (0, 0));
        return pages[p.node];
      })?.label;
    }

    test('a primeira que começa no intervalo; null sem nenhuma', () {
      expect(starting([5, 5, 6], 5, 5), '0');
      expect(starting([5, 5, 6], 6, 7), '2');
      expect(starting([5, 5, 6], 4, 6), '0');
      expect(starting([5, 5, 6], 7, 7), isNull);
      expect(starting([5, 5, 6], 0, 4), isNull);
    });

    test('células lado a lado: a página desce de um lugar para o seguinte', () {
      const pages = [0, 0, 1, 2, 0, 0, 1, 2];
      expect(starting(pages, 1, 1), '2');
      expect(starting(pages, 2, 2), '3');
      // A da segunda célula, se a primeira não tem nenhuma ali.
      expect(starting([0, 2, 1], 1, 1), '2');
    });

    test('lugar sem página conta como depois', () {
      expect(starting([5, null, null], 5, 5), '0');
      expect(starting([5, null, null], 6, 9), isNull);
    });

    test('arquivo sem entrada, ou por ler: null', () {
      final t = _table([_p('1', 0), _p('2', 1, 'a')]);
      expect(t.entryStartingIn(2, 0, 9, (_) => 0), isNull);
      expect(t.entryStartingIn(1, 0, 9, (_) => 0), isNull);
      // Sem âncora, está no começo mesmo por ler.
      expect(t.entryStartingIn(0, 0, 0, (_) => 0)?.label, '1');
    });

    test('100 mil entradas numa página: no máximo 40 consultas; com '
        '$kScannedPlaces, no máximo uma por lugar', () {
      int calls(int n, int first, int last, String? expected) {
        final t = _table([for (var i = 0; i < n; i++) _p('$i', 0, 'x')])
          ..put(_at(0, [for (var i = 0; i < n; i++) i]));
        var calls = 0;
        final found = t.entryStartingIn(0, first, last, (p) {
          calls++;
          return p.node < n - 1 ? 5 : null;
        });
        expect(found?.label, expected);
        return calls;
      }

      for (final (first, last, expected) in [
        (5, 5, '0'),
        (4, 9, '0'),
        (6, 6, null),
        (0, 4, null),
      ]) {
        expect(calls(100000, first, last, expected), lessThanOrEqualTo(40));
        expect(
          calls(kScannedPlaces, first, last, expected),
          lessThanOrEqualTo(kScannedPlaces),
        );
      }
    });

    test('acima de $kScannedPlaces lugares, a busca acha em cada página', () {
      // Duas entradas por página.
      final pages = [for (var i = 0; i < 1000; i++) i ~/ 2];
      for (final page in [0, 1, 250, 499]) {
        expect(starting(pages, page, page), '${page * 2}');
      }
      expect(starting(pages, 500, 600), isNull);
    });
  });
}
