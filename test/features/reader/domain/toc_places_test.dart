// Onde começa cada entrada do sumário dentro do arquivo dela (funções puras).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/parsers/nav_parser.dart'
    show maxNavDepth;
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/container/domain/spine_content.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';

import '../../../support/epub_builder.dart';
import '../../../support/reader_fixture.dart' show readerChapter;
import '../../../support/time_guard.dart';

NavPoint _p(
  String label, [
  String? fragment,
  List<NavPoint> children = const [],
]) => NavPoint(
  label: label,
  path: 'a.xhtml',
  fragment: fragment,
  children: children,
);

DocumentTree _tree(String body) =>
    parseDocumentBytes(utf8.encode(readerChapter(body)), path: 'a.xhtml').tree;

/// Os pares como `(id do nó, nome da entrada)`; o nó 0 é `null`.
List<(String?, String)> _places(List<NavPoint> toc, DocumentTree? tree) {
  final entries = TocEntries(toc, const {'a.xhtml': 0});
  final places = placeToc(entries, 0, tree: tree);
  return [
    for (var i = 0; i < places.length; i += 2)
      (
        places[i] == 0 ? null : tree!.idOf(places[i]),
        entries.pointAt(places[i + 1]).label,
      ),
  ];
}

void main() {
  group('placeToc', () {
    final abc = [_p('1', 'a'), _p('2', 'b'), _p('3', 'c')];
    const three =
        '<h2 id="a">A</h2><p>x</p><h2 id="b">B</h2><p>y</p><h2 id="c">C</h2>';

    test('três títulos: o primeiro no começo, os outros nos nós dos id', () {
      expect(_places(abc, _tree(three)), [(null, '1'), ('b', '2'), ('c', '3')]);
    });

    test('texto antes do primeiro: ele fica no nó do id', () {
      expect(_places(abc, _tree('<p>texto</p>$three')), [
        ('a', '1'),
        ('b', '2'),
        ('c', '3'),
      ]);
    });

    test('nada que se veja antes do primeiro: ele fica no começo', () {
      for (final before in [
        '<p>&nbsp;</p>',
        '<p> \n </p>',
        '<a id="z"></a>',
        '<hr/>',
        '<style>p { color: red }</style>',
        '<script>var a = 1;</script>',
        '<p>&#x200B;&#xAD; </p>',
        '',
      ]) {
        expect(_places(abc, _tree('$before$three')).first, (
          null,
          '1',
        ), reason: before);
      }
    });

    test('imagem e afins antes do primeiro são conteúdo', () {
      for (final before in [
        '<img src="i.png" alt=""/>',
        '<svg xmlns="http://www.w3.org/2000/svg"><image/></svg>',
        '<math xmlns="http://www.w3.org/1998/Math/MathML"></math>',
        '<video></video>',
        '<audio></audio>',
        '<object></object>',
        '<embed/>',
        '<canvas></canvas>',
        '<iframe></iframe>',
      ]) {
        expect(_places(abc, _tree('$before$three')).first, (
          'a',
          '1',
        ), reason: before);
      }
    });

    test('o id da própria imagem é um lugar, e o que vem depois é outro', () {
      final tree = _tree('<img id="a" src="i.png" alt=""/><h2 id="b">B</h2>');
      expect(_places([_p('1', 'a'), _p('2', 'b')], tree), [
        (null, '1'),
        ('b', '2'),
      ]);
    });

    test('entrada sem âncora e entrada com âncora, com texto entre elas', () {
      final tree = _tree('<p>x</p><h2 id="a">A</h2>');
      expect(_places([_p('0'), _p('1', 'a')], tree), [(null, '0'), ('a', '1')]);
      expect(_places([_p('0', ''), _p('1', 'a')], tree), [
        (null, '0'),
        ('a', '1'),
      ]);
    });

    test('sem conteúdo entre elas: um par, na primeira âncora, com a mais '
        'funda', () {
      final nested = [
        _p('Parte I', 'p', [_p('Capítulo 1', 'c')]),
      ];
      expect(
        _places(nested, _tree('<p>x</p><a id="p"></a><h2 id="c">C</h2>')),
        [('p', 'Capítulo 1')],
      );
      // A âncora de dentro da outra.
      expect(
        _places(nested, _tree('<p>x</p><div id="p"><h2 id="c">C</h2></div>')),
        [('p', 'Capítulo 1')],
      );
    });

    test('no mesmo id: a mais funda e, em empate, a primeira', () {
      final tree = _tree('<p>x</p><h2 id="a">A</h2>');
      expect(
        _places([
          _p('Parte I', 'a', [_p('Capítulo 1', 'a')]),
        ], tree),
        [('a', 'Capítulo 1')],
      );
      expect(_places([_p('1', 'a'), _p('2', 'a')], tree), [('a', '1')]);
    });

    test('dois títulos seguidos são dois lugares', () {
      final tree = _tree('<h1 id="p">Parte I</h1><h2 id="c">Capítulo 1</h2>');
      expect(
        _places([
          _p('Parte I', 'p', [_p('Capítulo 1', 'c')]),
        ], tree),
        [(null, 'Parte I'), ('c', 'Capítulo 1')],
      );
    });

    test('âncora inexistente: some se há outra válida', () {
      final tree = _tree(three);
      expect(_places([_p('0', 'nada'), _p('2', 'b')], tree), [('b', '2')]);
      // A sem âncora conta como válida.
      expect(_places([_p('0', 'nada'), _p('1')], tree), [(null, '1')]);
    });

    test('todas inexistentes, ou sem árvore: uma só, no começo, com a mais '
        'funda', () {
      final toc = [
        _p('1', 'x'),
        _p('2', 'y', [_p('2.1', 'z'), _p('2.2', 'w')]),
      ];
      expect(_places(toc, _tree(three)), [(null, '2.1')]);
      expect(_places(toc, null), [(null, '2.1')]);
      expect(_places(abc, null), [(null, '1')]);
    });

    test('fora de ordem no sumário: em ordem de nó', () {
      expect(
        _places([_p('3', 'c'), _p('1', 'a'), _p('2', 'b')], _tree(three)),
        [(null, '1'), ('b', '2'), ('c', '3')],
      );
    });

    test('id no fim, sem nada depois: no nó dele', () {
      final tree = _tree('<p>x</p><a id="a"></a>');
      expect(_places([_p('1', 'a')], tree), [('a', '1')]);
    });

    test('id no body ou no html: o começo', () {
      final tree = parseDocumentBytes(
        utf8.encode(
          '<html xmlns="http://www.w3.org/1999/xhtml" id="h">'
          '<head><title>t</title></head><body id="b"><p>x</p></body></html>',
        ),
        path: 'a.xhtml',
      ).tree;
      expect(_places([_p('1', 'h')], tree), [(null, '1')]);
      expect(_places([_p('1', 'b')], tree), [(null, '1')]);
    });

    test('arquivo sem entrada, ou fora do spine: vazia', () {
      final entries = TocEntries(abc, const {'a.xhtml': 3});
      expect(placeToc(entries, 0, tree: _tree(three)), isEmpty);
      expect(placeToc(entries, -1), isEmpty);
      expect(placeToc(entries, 3, tree: _tree(three)), hasLength(6));
    });

    test('âncoras seguidas: trabalho linear', () {
      final cases = <int, (TocEntries, DocumentTree)>{
        for (final n in [5000, 40000])
          n: (
            TocEntries(
              [for (var i = 0; i < n; i++) _p('$i', 's$i')],
              const {'a.xhtml': 0},
            ),
            _tree(
              '<p>x</p>${[for (var i = 0; i < n; i++) '<a id="s$i"></a>'].join()}',
            ),
          ),
      };
      expectScalesLinearly(
        (n) {
          final (entries, tree) = cases[n]!;
          final Int32List places = placeToc(entries, 0, tree: tree);
          expect(places, hasLength(2));
        },
        small: 5000,
        big: 40000,
      );
    }, tags: 'timing');
  });

  group('TocEntries', () {
    test('em ordem de leitura, com o nível e agrupadas por arquivo', () {
      NavPoint q(String path, String label, [List<NavPoint> c = const []]) =>
          NavPoint(label: label, path: path, children: c);
      final entries = TocEntries(
        [
          q('b', 'I', [q('a', 'I.1'), q('b', 'I.2')]),
          q('a', 'II'),
        ],
        const {'a': 2, 'b': 5, 'c': 7},
      );
      expect(entries.spines, [2, 5]);
      expect(
        [for (final e in entries.entriesOf(5)) entries.pointAt(e).label],
        ['I', 'I.2'],
      );
      expect(
        [for (final e in entries.entriesOf(2)) entries.pointAt(e).label],
        ['I.1', 'II'],
      );
      expect(
        [for (final e in entries.entriesOf(2)) entries.depthOf(e)],
        [1, 0],
      );
      expect(entries.entriesOf(7), isEmpty);
      expect(entries.hasAnchors(2), isFalse);
    });

    test('fora: sem link, fora do spine, sem texto; os filhos delas ficam', () {
      final entries = TocEntries(
        [
          NavPoint(label: 'sem link', children: [_p('filho', 'f')]),
          NavPoint(label: 'fora', path: 'z.xhtml'),
          _p(' \u00A0\n', 'v'),
          _p('', 'w'),
          NavPoint(label: 'escondida', path: 'a.xhtml', hidden: true),
        ],
        const {'a.xhtml': 0},
      );
      expect(
        [for (final e in entries.entriesOf(0)) entries.pointAt(e).label],
        ['filho', 'escondida'],
      );
      expect(entries.hasAnchors(0), isTrue);
    });

    test('âncora só em entrada sem texto, ou vazia, não conta', () {
      final entries = TocEntries(
        [_p('', 'x'), _p('a', ''), _p('b')],
        const {'a.xhtml': 0},
      );
      expect(entries.hasAnchors(0), isFalse);
    });

    test(
      'o documento de fallback de um item é do arquivo desse item',
      () async {
        final book = await EpubBook.fromBytes(
          buildEpub({
            'OEBPS/a.xhtml': readerChapter('<p>a</p>'),
            'OEBPS/b.bin': [1, 2, 3],
            'OEBPS/b.xhtml': readerChapter('<p>b</p>'),
            'OEBPS/content.opf': opf3(
              manifest:
                  '<item id="a" href="a.xhtml" '
                  'media-type="application/xhtml+xml"/>'
                  '<item id="b" href="b.bin" media-type="application/x-b" '
                  'fallback="f"/>'
                  '<item id="f" href="b.xhtml" '
                  'media-type="application/xhtml+xml"/>',
              spine: '<itemref idref="a"/><itemref idref="b"/>',
            ),
          }),
        );
        addTearDown(book.close);
        final entries = TocEntries([
          NavPoint(label: 'B', path: 'OEBPS/b.xhtml'),
        ], spineIndexByPath(book.spine.items, book.manifest));
        expect(entries.spines, [1]);
        expect(entries.pointAt(entries.entriesOf(1).single).label, 'B');
      },
    );

    test('sumário de $maxNavDepth níveis entra inteiro', () {
      var point = _p('$maxNavDepth');
      for (var i = maxNavDepth - 1; i > 0; i--) {
        point = _p('$i', null, [point]);
      }
      final entries = TocEntries([point], const {'a.xhtml': 0});
      final all = entries.entriesOf(0);
      expect(all, hasLength(maxNavDepth));
      expect(entries.depthOf(all.last), maxNavDepth - 1);
      expect(entries.pointAt(all.last).label, '$maxNavDepth');
    });
  });
}
