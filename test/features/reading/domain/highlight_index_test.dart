// `HighlightIndex` (Task 12, decisão I5): marcações por capítulo,
// ordenadas por início, com busca binária e o maior fim acumulado; corte por
// spine na hora e ajuste ao texto quando o capítulo chega.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/style_fixture.dart';
import '../../../support/time_guard.dart';

const _style = HighlightStyle.background(0x66FFEB3B);

Highlight _h(String id, DocumentPosition a, DocumentPosition b) =>
    Highlight(id: id, start: a, end: b, style: _style);

/// O filtro ingênuo: as marcações de [spine] (ordenadas, fim em outro
/// capítulo cortado) não vazias que cruzam `[from, to)`, na ordem da lista.
List<String> _naive(
  List<Highlight> all,
  int spine,
  DocumentPosition from,
  DocumentPosition to,
) {
  final out = <String>[];
  for (final h in all) {
    var a = h.start;
    var b = h.end;
    if (a > b) (a, b) = (b, a);
    if (a.spineIndex != spine) continue;
    if (b.spineIndex != spine) b = DocumentPosition(spine, 1 << 30, 0);
    if (a < b && a < to && b > from) out.add(h.id);
  }
  return out;
}

({DocumentTree tree, ReadingText text}) _build(int spine, String body) {
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>n</title></head><body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return (
    tree: matched.tree,
    text: buildReadingText(spine, matched.tree, styled, links),
  );
}

int _textNode(DocumentTree tree, String prefix) {
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) == NodeKind.text && tree.textOf(n).startsWith(prefix)) {
      return n;
    }
  }
  throw StateError('nó não encontrado: $prefix');
}

void main() {
  test('5.000 marcações em 3 capítulos: crossing = filtro ingênuo em 200 '
      'janelas; construção em tempo linear', () {
    final r = Random(7);
    DocumentPosition pos(int spine) =>
        DocumentPosition(spine, r.nextInt(400), r.nextInt(50));
    final all = <Highlight>[];
    for (var i = 0; i < 5000; i++) {
      final spine = r.nextInt(3);
      final a = pos(spine);
      // Alguns invertidos, alguns vazios, alguns terminando no capítulo
      // seguinte.
      final DocumentPosition b = switch (r.nextInt(20)) {
        0 => DocumentPosition(spine + 1, r.nextInt(10), 0),
        1 => a,
        _ => pos(spine),
      };
      all.add(_h('h$i', a, b));
    }
    // Razão entre 10.000 e 80.000 marcações (antes: teto de 50 ms numa
    // execução só, que falhava com a CPU disputada). Tamanhos maiores que
    // os da checagem acima para o termo da razão (4 × 8 × t(10.000), na
    // ordem de 150 ms) dominar o piso de 20 ms; com 625/5.000, t(625) ≈ 1 ms
    // e o piso de 100 ms dominava: um quadrático de ~60 ms passava. Folga 4
    // e melhor de 5: a ordenação é n log n e, com dezenas de milhares de
    // entradas, a cache e o GC levam o linear a 14–26× sob carga (load ~15).
    // Ainda reprova um termo quadrático que, com 80.000, passe de ~1× o
    // custo linear (com 5.000, 1/256 disso). Gerador próprio: não mexe na
    // sequência de `r` das janelas.
    final g = Random(11);
    final many = <Highlight>[
      for (var i = 0; i < 80000; i++)
        () {
          final spine = g.nextInt(3);
          final a = DocumentPosition(spine, g.nextInt(400), g.nextInt(50));
          final b = DocumentPosition(spine, g.nextInt(400), g.nextInt(50));
          return _h('m$i', a, b);
        }(),
    ];
    final sizes = {10000: many.sublist(0, 10000), 80000: many};
    expectScalesLinearly(
      (n) => HighlightIndex(sizes[n]!),
      small: 10000,
      big: 80000,
      slack: 4,
      floor: const Duration(milliseconds: 20),
      runs: 5,
    );
    final index = HighlightIndex(all);

    for (var w = 0; w < 200; w++) {
      final spine = r.nextInt(3);
      var from = pos(spine);
      var to = pos(spine);
      if (from > to) (from, to) = (to, from);
      final got = [for (final h in index.crossing(spine, from, to)) h.id];
      expect(got, _naive(all, spine, from, to), reason: 'janela $w');
    }
  });

  test('corte por spine na hora: fim em outro capítulo vira o fim '
      'desconhecido do capítulo do início; pontas trocadas se ordenam', () {
    const a = DocumentPosition(1, 5, 2);
    final index = HighlightIndex([
      _h('x', a, const DocumentPosition(2, 3, 0)),
      _h('y', const DocumentPosition(1, 9, 0), const DocumentPosition(1, 7, 1)),
    ]);
    expect(index.hasSpine(1), isTrue);
    expect(index.hasSpine(2), isFalse);
    expect(index.isAdjusted(1), isFalse);
    final got = index.crossing(
      1,
      const DocumentPosition(1, 0, 0),
      const DocumentPosition(1, 1 << 30, 1),
    );
    expect(got.map((h) => h.id), ['x', 'y']);
    expect(got[0].end, const DocumentPosition(1, kUnknownChapterEnd, 0));
    expect(got[1].start, const DocumentPosition(1, 7, 1));
    expect(got[1].end, const DocumentPosition(1, 9, 0));
  });

  group('adjust', () {
    const spine = 1;
    final built = _build(
      spine,
      '<p>Primeiro bloco</p>'
      '<aside style="display: none">oculto aqui</aside>'
      '<p>um<br/>dois</p>',
    );
    final tree = built.tree;
    final text = built.text;
    final first = _textNode(tree, 'Primeiro');
    final hidden = _textNode(tree, 'oculto');
    final um = _textNode(tree, 'um');
    final dois = _textNode(tree, 'dois');
    DocumentPosition p(int node, int offset) =>
        DocumentPosition(spine, node, offset);
    final everything = [p(0, 0), const DocumentPosition(spine, 1 << 30, 1)];

    test('fim no capítulo seguinte → até text.end, com aviso', () {
      final index = HighlightIndex([
        _h('a', p(first, 2), const DocumentPosition(spine + 1, 0, 0)),
      ]);
      final warned = <String>[];
      index.adjust(spine, text, (h) => warned.add(h.id));
      expect(index.isAdjusted(spine), isTrue);
      final h = index.crossing(spine, everything[0], everything[1]).single;
      expect(h.start, p(first, 2));
      expect(h.end, text.end);
      expect(warned, ['a']);
    });

    test('início no aside oculto → ajustado ao próximo ponto visível, um '
        'aviso; start == end → nada, sem aviso; válida → a mesma', () {
      final ok = _h('ok', p(first, 0), p(first, 8));
      final index = HighlightIndex([
        _h('oculto', p(hidden, 2), p(dois, 2)),
        _h('vazio', p(um, 1), p(um, 1)),
        ok,
      ]);
      final warned = <String>[];
      index.adjust(spine, text, (h) => warned.add(h.id));
      final got = index.crossing(spine, everything[0], everything[1]);
      expect(got.map((h) => h.id), ['oculto', 'ok']);
      expect(got[0].start, p(um, 0));
      expect(got[0].end, p(dois, 2));
      expect(got[1], same(ok));
      expect(warned, ['oculto']);
    });

    test('um aviso por id na vida do índice, mesmo com outro texto', () {
      final index = HighlightIndex([_h('n', p(um, 0), p(99999, 0))]);
      final warned = <String>[];
      index.adjust(spine, text, (h) => warned.add(h.id));
      index.adjust(spine, text, (h) => warned.add(h.id));
      final again = _build(
        spine,
        '<p>Primeiro bloco</p>'
        '<aside style="display: none">oculto aqui</aside>'
        '<p>um<br/>dois</p>',
      ).text;
      index.adjust(spine, again, (h) => warned.add(h.id));
      expect(warned, ['n']);
      final h = index.crossing(spine, everything[0], everything[1]).single;
      expect(h.end, again.end);
      // Um índice novo (lista nova) avisa de novo.
      final fresh = HighlightIndex(index.all);
      fresh.adjust(spine, text, (h) => warned.add(h.id));
      expect(warned, ['n', 'n']);
    });

    test('(br, 1) vira (br, 0) sem aviso', () {
      final br = [
        for (var n = 0; n < tree.nodeCount; n++)
          if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == 'br')
            n,
      ].single;
      final index = HighlightIndex([_h('br', p(br, 1), p(dois, 3))]);
      final warned = <String>[];
      index.adjust(spine, text, (h) => warned.add(h.id));
      final h = index.crossing(spine, everything[0], everything[1]).single;
      expect(h.start, p(br, 0));
      expect(warned, isEmpty);
    });

    test('texto de outro capítulo não ajusta', () {
      final index = HighlightIndex([_h('z', p(um, 0), p(um, 2))]);
      index.adjust(spine + 1, text, (_) => fail('sem aviso'));
      expect(index.isAdjusted(spine), isFalse);
    });
  });
}
