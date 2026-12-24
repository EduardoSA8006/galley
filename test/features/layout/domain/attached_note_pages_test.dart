// A nota colada à palavra (`palavra<sup>1</sup>`) no capítulo inteiro: a
// mesma quebra na página, na rolagem e em qualquer divisão do trabalho, sem
// perda de texto; toque, seleção e posição na linha refeita; tabela e float.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css =
    'body{margin:0} p{margin:0} sup{font-size:12px;vertical-align:super} '
    'td{padding:0}';

typedef _Span = ({int node, int start, int end, double left, double top});

List<_Span> _spans(PageContent page) => [
  for (final s in page.positions)
    (
      node: s.node,
      start: s.start,
      end: s.end,
      left: s.rect.left,
      top: s.rect.top,
    ),
];

String _show(List<PageContent> pages) => [
  for (final page in pages)
    [
      for (final s in _spans(page))
        '${s.node}:${s.start}-${s.end}@'
            '${(s.left * 4).round()},${(s.top * 4).round()}',
    ].join(' '),
].join('\n');

/// O nó do texto [text] de [c].
int _nodeOf(TestChapter c, String text) {
  final tree = c.document.tree;
  final at = tree.text.lastIndexOf(text);
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text &&
        tree.textStartOf(n) <= at &&
        at < tree.textEndOf(n)) {
      return n;
    }
  }
  throw StateError('sem "$text"');
}

void main() {
  test('sorteio: nada se perde e o pedaço não muda as quebras', () {
    for (var seed = 0; seed < 60; seed++) {
      final body = _chapter(Random(seed));
      final c = chapter(body, css: _css);
      for (final height in [300.0, double.infinity]) {
        final ref = paginate(
          c.document,
          c.styled,
          width: 180,
          height: height,
          chunkChars: 6000,
        );
        expectConserved(
          conservationOf(c, ref.pages, ref.diagnostics),
          context: 'semente $seed: $body',
        );
        for (final chunk in [1500, 200, 30]) {
          final other = paginate(
            c.document,
            c.styled,
            width: 180,
            height: height,
            chunkChars: chunk,
          );
          expect(
            _show(other.pages),
            _show(ref.pages),
            reason: 'semente $seed, pedaço $chunk: $body',
          );
        }
      }
    }
  });

  test('toque, seleção e posição na nota que desceu com a palavra', () {
    final c = chapter(
      '<p>aaaa bbbb palavra<a href="#n"><sup>12</sup></a>. cccc</p>',
      css: _css,
    );
    final word = _nodeOf(c, 'palavra');
    final note = _nodeOf(c, '12');
    // Cabem 17 letras: a palavra, mas não a nota.
    final page = paginate(c.document, c.styled, width: 138).pages.single;
    LayoutPoint center(int node, int from, int to) {
      final r = rectsForRange(
        page,
        DocumentPosition(0, node, from),
        DocumentPosition(0, node, to),
      ).single;
      return (x: r.left + r.width / 2, y: r.top + r.height / 2, left: r.left);
    }

    final w = center(word, 10, 17);
    final n = center(note, 0, 2);
    expect(w.left, 0);
    expect(w.y, greaterThan(19));
    expect(n.left, closeTo(7 * 8, 0.01));
    expect(positionAtPoint(page, n.x - 1, n.y)?.node, note);
    expect(positionAtPoint(page, w.x, w.y), DocumentPosition(0, word, 13));

    // O toque na nota é o do link; o da palavra, não.
    final links = linkPass(c.document.tree, path: c.document.path);
    final entry = links.linkAt(positionAtPoint(page, n.x - 1, n.y)!.node);
    expect(entry, same(links.entries.single));
    expect(links.linkAt(word), isNull);

    // A busca acha a palavra na linha para onde ela desceu.
    final reading = buildReadingText(0, c.document.tree, c.styled, links);
    List<LayoutRect> found(String query) {
      final match = searchChapter(
        reading,
        normalizeForSearch(
          reading.text,
          kFoldTable,
          foldCase: true,
          foldDiacritics: true,
          isBlockBreak: reading.isBlockBreak,
        ),
        normalizeQuery(query, kFoldTable, foldCase: true, foldDiacritics: true),
        limit: 10,
      ).matches.single;
      return rectsForRange(page, match.start, match.end);
    }

    final alone = found('palavra').single;
    expect((alone.left, alone.width), (0, 56));
    expect(alone.top, greaterThan(19));
    final across = found('bbbb palavra');
    expect(across.map((r) => r.top < 19), [true, false]);
  });

  test('coluna de tabela: a palavra e a nota cabem juntas', () {
    final c = chapter(
      '<table style="border-spacing:0"><tr>'
      '<td>palavra<sup>1</sup> um dois</td>'
      '<td>${'texto comprido ' * 12}</td></tr></table>',
      css: _css,
    );
    final page = paginate(c.document, c.styled, width: 200).pages.single;
    final spans = _spans(page);
    final word = spans.firstWhere((s) => s.node == _nodeOf(c, 'palavra'));
    final note = spans.firstWhere((s) => s.node == _nodeOf(c, '1'));
    final next = spans.firstWhere((s) => s.node == _nodeOf(c, 'texto'));
    expect((word.start, word.end), (0, 7));
    expect(note.left, closeTo(56, 0.01));
    expect((note.top - word.top).abs(), lessThan(19));
    expect(next.left, greaterThanOrEqualTo(62));
  });

  test('coluna com inline-block: a palavra e a nota cabem juntas', () {
    final c = chapter(
      '<table style="border-spacing:0"><tr>'
      '<td><span style="display:inline-block">oi</span> palavra<sup>1</sup></td>'
      '<td>${'texto comprido ' * 12}</td></tr></table>',
      css: _css,
    );
    final page = paginate(c.document, c.styled, width: 200).pages.single;
    final spans = _spans(page);
    final word = spans.lastWhere((s) => s.node == _nodeOf(c, 'palavra'));
    final next = spans.firstWhere((s) => s.node == _nodeOf(c, 'texto'));
    expect(word.end, 8);
    expect(next.left, greaterThanOrEqualTo(62));
  });

  test('ao lado de um float, na segunda linha: nota no meio da palavra', () {
    final c = chapter(
      '<div style="float:left;width:140px;height:60px"></div>'
      '<p>um pa<sup>1</sup>lavras</p>',
      css: _css,
    );
    // Cabem 60 px ao lado do float; `pa1lavras` tem 70.
    final page = paginate(c.document, c.styled, width: 200).pages.single;
    final spans = _spans(page);
    final rest = spans.where((s) => s.node == _nodeOf(c, 'lavras'));
    expect(rest.single.top, greaterThanOrEqualTo(60));
    expect((rest.single.start, rest.single.end), (0, 6));
  });

  test('ao lado de um float a palavra desce inteira com a nota', () {
    final c = chapter(
      '<div style="float:left;width:140px;height:40px"></div>'
      '<p>palavra<sup>1</sup> um</p>',
      css: _css,
    );
    // Ao lado do float cabe a palavra (56), mas não com a nota (62).
    final page = paginate(c.document, c.styled, width: 200).pages.single;
    final spans = _spans(page);
    final word = spans.firstWhere((s) => s.node == _nodeOf(c, 'palavra'));
    final note = spans.firstWhere((s) => s.node == _nodeOf(c, '1'));
    expect(word.top, greaterThanOrEqualTo(40));
    expect(word.end, 7);
    expect(note.left, closeTo(56, 0.01));
  });
}

typedef LayoutPoint = ({double x, double y, double left});

String _words(Random r, int count) {
  final b = StringBuffer();
  for (var i = 0; i < count; i++) {
    b
      ..write(const ['', '', '', '“', '('][r.nextInt(5)])
      ..write(
        'abcdefghijklmnopqrstuvwxyzabcdef'.substring(
          0,
          r.nextInt(15) == 0 ? 20 + r.nextInt(12) : 1 + r.nextInt(9),
        ),
      );
    if (r.nextInt(3) == 0) {
      b.write(
        const [
          '<sup>1</sup>',
          '<sup>[12]</sup>',
          '<a href="#x"><sup>3</sup></a>',
          '<sup><a href="#x">4</a></sup><sup>5</sup>',
          '<a href="#x" style="padding:0 4px"><sup>6</sup></a>',
        ][r.nextInt(5)],
      );
    }
    b
      ..write(const ['', '', '.', ',', '”', 'de'][r.nextInt(6)])
      ..write(' ');
  }
  return '$b';
}

String _chapter(Random r) {
  final align = r.nextBool() ? 'justify' : 'left';
  final indent = r.nextInt(3) * 10;
  return '<p style="text-align:$align;text-indent:${indent}px">'
      '${_words(r, 60)}</p>'
      '<div style="float:left;width:${40 + r.nextInt(60)}px;height:70px"></div>'
      '<p>${_words(r, 40)}</p>'
      '<table><tr><td>${_words(r, 5)}</td><td>${_words(r, 8)}</td></tr></table>'
      '<p dir="rtl">${_words(r, 20)}</p>';
}
