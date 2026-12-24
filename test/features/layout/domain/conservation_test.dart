// Testes do verificador de conservação de elementos (Task 21): casos que
// devem acusar falha (com `PageContent` sintético, tirando itens das
// páginas de um layout real) e casos que não devem; e (Task 21b) as perdas
// corrigidas no layout (F1–F4) e a conferência por nó (P1, P2).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';

/// [p] com os itens e posições filtrados.
PageContent _copy(
  PageContent p, {
  bool Function(PaintItem)? keepItem,
  bool Function(PositionSpan)? keepPosition,
  List<PositionSpan> extraPositions = const [],
  List<PaintItem> extraItems = const [],
}) => PageContent(
  paragraphs: p.paragraphs,
  items: [
    for (final i in p.items)
      if (keepItem?.call(i) ?? true) i,
    ...extraItems,
  ],
  positions: [
    for (final s in p.positions)
      if (keepPosition?.call(s) ?? true) s,
    ...extraPositions,
  ],
  clip: p.clip,
  styleEpoch: p.styleEpoch,
  start: p.start,
);

/// Layout real de [body] e o verificador sobre [pages] (padrão: as do
/// layout).
({TestChapter c, PaginatedChapter out}) _layout(String body) {
  final c = chapter(body, css: _css);
  return (c: c, out: paginate(c.document, c.styled));
}

ConservationReport _check(
  TestChapter c,
  List<PageContent> pages, [
  List<Diagnostic> diagnostics = const [],
]) => conservationOf(c, pages, diagnostics);

int _textNode(TestChapter c, String text) {
  final t = c.document.tree;
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) == NodeKind.text && t.textOf(n) == text) return n;
  }
  throw StateError('sem nó "$text"');
}

int _element(TestChapter c, String name) {
  final t = c.document.tree;
  for (var n = 0; n < t.nodeCount; n++) {
    if (t.kindOf(n) == NodeKind.element && t.localNameOf(n) == name) return n;
  }
  throw StateError('sem <$name>');
}

/// [r] inteiro em [clip] na horizontal (folga de arredondamento).
void _expectInside(LayoutRect r, LayoutRect clip, String reason) {
  expect(r.left, greaterThanOrEqualTo(clip.left - 0.5), reason: reason);
  expect(r.right, lessThanOrEqualTo(clip.right + 0.5), reason: reason);
}

/// Se a posição (nó, deslocamento) está sob um `layout.oversizedContent` de
/// [diagnostics]: na faixa dele (Ruling r7) ou, sem faixa, no próprio nó.
bool Function(int node, int offset) _cutBy(
  TestChapter c,
  List<Diagnostic> diagnostics,
) {
  final nodes = <int>{};
  final ranges = <NodeRange>[];
  for (final d in diagnostics) {
    if (d.code != DiagnosticCodes.layoutOversizedContent) continue;
    final range = rangeOfLocation(d.location);
    if (range != null) {
      ranges.add(range);
    } else if (nodeOfLocation(d.location) case final n?) {
      nodes.add(n);
    }
  }
  return (node, offset) {
    if (ranges.any((r) => rangeContains(r, node, offset))) return true;
    return nodes.contains(node);
  };
}

List<int> _elements(TestChapter c, String name) {
  final t = c.document.tree;
  return [
    for (var n = 0; n < t.nodeCount; n++)
      if (t.kindOf(n) == NodeKind.element && t.localNameOf(n) == name) n,
  ];
}

List<ConservationKind> _kinds(ConservationReport r) =>
    r.violations.map((v) => v.kind).toSet().toList();

const String _rich =
    '<p>um texto</p>'
    '<hr/>'
    '<table><tr><td style="border:1px solid"></td>'
    '<td style="border:1px solid"></td></tr></table>'
    '<p><img src="a.png"/></p>'
    '<ul><li>item</li></ul>'
    '<p class="g">fim</p>'
    '<div style="background-color:#ff0;height:10px"></div>';

void main() {
  group('sem falha', () {
    test('layout real de um capítulo variado', () {
      final (:c, :out) = _layout(
        '<style>.g::before{content:"Nota "}</style>$_rich',
      );
      final r = _check(c, out.pages, out.diagnostics);
      expect(r.violations, isEmpty, reason: r.describe());
      expect(r.generatedChecked, isTrue);
    });

    test('display:none não é cobrado', () {
      final (:c, :out) = _layout(
        '<p>visível</p><p style="display:none">oculto</p>'
        '<div style="display:none;border:1px solid"><img src="a.png"/></div>',
      );
      final r = _check(c, out.pages);
      expect(r.violations, isEmpty, reason: r.describe());
    });

    test('visibility:hidden não é cobrado (mesmo sem nada na página)', () {
      final (:c, :out) = _layout(
        '<p>visível</p><p style="visibility:hidden;border:1px solid">'
        'oculto</p>',
      );
      final hidden = _textNode(c, 'oculto');
      final pages = [
        for (final p in out.pages)
          _copy(
            p,
            keepPosition: (s) => s.node != hidden,
            keepItem: (i) => i is! BoxDecorationItem,
          ),
      ];
      final r = _check(c, pages);
      expect(r.violations, isEmpty, reason: r.describe());
    });

    test('caixa de tamanho zero por estilo não é cobrada', () {
      final (:c, :out) = _layout(
        '<p>visível</p><div style="height:0;overflow:hidden"><p>dentro</p>'
        '</div><p style="font-size:0">zero</p>',
      );
      final inside = _textNode(c, 'dentro');
      final zero = _textNode(c, 'zero');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepPosition: (s) => s.node != inside && s.node != zero),
      ];
      expect(_check(c, pages).violations, isEmpty);
    });

    test('falta na subárvore do layout.oversizedContent com a faixa dela '
        'vira exceção com o motivo; sem faixa, só o nó', () {
      final (:c, :out) = _layout('<p>um texto</p><div><p>outro</p></div>');
      final node = _textNode(c, 'outro');
      final div = _element(c, 'div');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepPosition: (s) => s.node != node),
      ];
      Diagnostic cut({NodeRange? range}) => Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'linha de tabela mais alta que 10 páginas: limitada',
        location: nodeLocation(c.document.path, div, range: range),
      );
      // A subárvore do div: do próprio div até o fim do documento (ele é
      // o último filho do body).
      final r = _check(c, pages, [
        cut(
          range: (
            fromNode: div,
            fromOffset: 0,
            toNode: c.document.tree.nodeCount,
            toOffset: 0,
          ),
        ),
      ]);
      expect(r.violations, isEmpty);
      expect(r.exceptions, hasLength(1));
      expect(r.exceptions.single.node, node);
      expect(r.exceptions.single.reason, contains('limitada'));
      // Sem faixa: só o próprio div; o texto de dentro é cobrado.
      final bare = _check(c, pages, [cut()]);
      expect(bare.violations.map((v) => v.node), [node]);
    });

    test('imagem ilegível vale pelo alt', () {
      final c = chapter('<p><img src="x.png" alt="figura"/></p>', css: _css);
      final out = paginate(c.document, c.styled, imageSizes: const {});
      final r = _check(c, out.pages, out.diagnostics);
      expect(r.violations, isEmpty, reason: r.describe());
    });
  });

  group('acusa falha', () {
    test('layout.oversizedContent de outro nó (ou sem nó) não vale para a '
        'falta', () {
      final (:c, :out) = _layout('<p>um texto</p><div><p>outro</p></div>');
      final node = _textNode(c, 'outro');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepPosition: (s) => s.node != node),
      ];
      Diagnostic cut(String? location) => Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'linha mais alta que a página: recortada',
        location: location,
      );
      final r = _check(c, pages, [
        cut(nodeLocation(c.document.path, _element(c, 'p'))),
        cut(c.document.path),
        cut(null),
      ]);
      expect(_kinds(r), [ConservationKind.textHole]);
      expect(r.exceptions, isEmpty);
    });

    test('página filtrada apagando tabela de células vazias', () {
      // Sozinha no capítulo, a página só tem bordas: o filtro de páginas
      // "só com decoração" de `_emitPage` a descartava (nenhuma página).
      final c = chapter(
        '<table><tr><td style="border:1px solid"></td></tr></table>',
        css: _css,
      );
      final r = _check(c, const []);
      expect(_kinds(r), [ConservationKind.decorationMissing]);
      expect(r.violations.single.reason, contains('<td>'));
    });

    test('células vazias somem de uma página com texto', () {
      final (:c, :out) = _layout(_rich);
      final pages = [
        for (final p in out.pages)
          _copy(
            p,
            keepItem: (i) => !(i is BoxDecorationItem && i.sides[3].width == 1),
          ),
      ];
      expect(_kinds(_check(c, pages)), [ConservationKind.decorationMissing]);
    });

    test('<hr> sumido', () {
      final (:c, :out) = _layout('<p>a</p><hr/><p>b</p>');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepItem: (i) => i is! BoxDecorationItem),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.decorationMissing]);
      expect(r.violations.single.reason, contains('<hr>'));
    });

    test('div decorada vazia sumida', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="background-color:#ff0;height:10px"></div>',
      );
      final pages = [
        for (final p in out.pages)
          _copy(p, keepItem: (i) => i is! BoxDecorationItem),
      ];
      expect(_kinds(_check(c, pages)), [ConservationKind.decorationMissing]);
    });

    test('imagem sumida (sem ImageItem, ou sem posição)', () {
      final (:c, :out) = _layout('<p>a</p><p><img src="a.png"/></p>');
      final img = _element(c, 'img');
      final noItem = [
        for (final p in out.pages) _copy(p, keepItem: (i) => i is! ImageItem),
      ];
      final r1 = _check(c, noItem);
      expect(_kinds(r1), [ConservationKind.imageMissing]);
      expect(r1.violations.single.node, img);
      final nothing = [
        for (final p in out.pages)
          _copy(
            p,
            keepItem: (i) => i is! ImageItem,
            keepPosition: (s) => s.node != img,
          ),
      ];
      expect(_kinds(_check(c, nothing)), [ConservationKind.imageMissing]);
    });

    test('texto pulado', () {
      final (:c, :out) = _layout('<p>um texto</p><p>outro</p>');
      final node = _textNode(c, 'outro');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepPosition: (s) => s.node != node),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.textHole]);
      expect(r.violations.single.node, node);
    });

    test('texto duplicado (em outra página)', () {
      final (:c, :out) = _layout('<p>um texto</p><p>outro</p>');
      final node = _textNode(c, 'outro');
      final first = out.pages.first;
      final span = first.positions.firstWhere((s) => s.node == node);
      final line = first.items.whereType<TextLinesItem>().last;
      final pages = [
        ...out.pages,
        _copy(
          first,
          keepItem: (i) => identical(i, line),
          keepPosition: (_) => false,
          extraPositions: [span],
        ),
      ];
      final r = _check(c, pages);
      // O trecho e a linha pintada, ambos repetidos.
      expect(_kinds(r), [ConservationKind.textRepeated]);
      expect(r.violations.map((v) => v.node).toSet(), {node});
    });

    test('marcador de lista sumido', () {
      final (:c, :out) = _layout('<ul><li>item</li></ul>');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepItem: (i) => i is! ListMarkerItem),
      ];
      expect(_kinds(_check(c, pages)), [ConservationKind.markerMissing]);
    });

    test('texto gerado sumido', () {
      final (:c, :out) = _layout(
        '<style>p::after{content:"[fim]"}</style><p>a</p>',
      );
      final pages = [
        for (final p in out.pages)
          _copy(p, keepItem: (i) => i is! TextLinesItem),
      ];
      final r = _check(c, pages);
      // Sem as linhas, o texto do documento também não é pintado.
      expect(_kinds(r), contains(ConservationKind.generatedMissing));
      expect(
        r.violations
            .singleWhere((v) => v.kind == ConservationKind.generatedMissing)
            .reason,
        contains('[fim]'),
      );
    });

    // Sondas da revisão da Task 21: o texto conferido só pelas posições
    // não via o que de fato é desenhado.
    test('uma linha a menos pintada (TextLinesItem com lineCount − 1)', () {
      final (:c, :out) = _layout('<p>${wordsForLines(3)}</p>');
      final pages = [
        for (final p in out.pages)
          PageContent(
            paragraphs: p.paragraphs,
            items: [
              for (final i in p.items)
                if (i is TextLinesItem)
                  TextLinesItem(
                    i.paragraph,
                    i.firstLine,
                    i.lineCount - 1,
                    i.dx,
                    i.dy,
                  )
                else
                  i,
            ],
            positions: p.positions,
            clip: p.clip,
            styleEpoch: p.styleEpoch,
            start: p.start,
          ),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.textUnpainted]);
    });

    test('nenhum TextLinesItem (texto não pintado)', () {
      final (:c, :out) = _layout('<p>abc</p>');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepItem: (i) => i is! TextLinesItem),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.textUnpainted]);
      expect(r.violations.single.node, _textNode(c, 'abc'));
    });

    test('a mesma linha pintada duas vezes', () {
      final (:c, :out) = _layout('<p>abc</p>');
      final p = out.pages.single;
      final t = p.items.whereType<TextLinesItem>().single;
      final pages = [
        PageContent(
          paragraphs: p.paragraphs,
          items: [
            ...p.items,
            TextLinesItem(t.paragraph, t.firstLine, t.lineCount, t.dx, 100),
          ],
          positions: p.positions,
          clip: p.clip,
          styleEpoch: p.styleEpoch,
          start: p.start,
        ),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.textRepeated]);
      expect(r.violations.single.node, _textNode(c, 'abc'));
    });

    test('decoração de célula com a mesma borda da tabela: acusa o nó '
        'exato', () {
      final (:c, :out) = _layout(
        '<table style="border:1px solid"><tr>'
        '<td style="border:1px solid">a</td></tr></table>',
      );
      final p = out.pages.single;
      final last = p.items.whereType<BoxDecorationItem>().last;
      final pages = [_copy(p, keepItem: (i) => !identical(i, last))];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.decorationMissing]);
      expect(r.violations.single.node, _element(c, 'td'));
    });
  });

  group('Task 21b: perdas corrigidas (layout real, sem tolerância)', () {
    test('F1: texto de sup/sub e base de ruby têm PositionSpan', () {
      final (:c, :out) = _layout(
        '<p>x<sup>2</sup> <sub>3</sub> <ruby>a<rt>b</rt></ruby></p>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final page = out.pages.single;
      for (final t in ['2', '3', 'a']) {
        final n = _textNode(c, t);
        final span = page.positions.where((s) => s.node == n).single;
        expect((span.start, span.end), (0, 1), reason: t);
        // A caixa é a do texto deslocado pintado, não a da linha inteira.
        expect(span.rect.width, lessThan(20), reason: t);
      }
    });

    test('F1: imagem e ruby dentro de sup são pintados e mapeados', () {
      final (:c, :out) = _layout(
        '<p>a<sup>x<img src="a.png"/>y</sup> '
        '<sup><ruby>b<rt>c</rt></ruby></sup> '
        '<ruby>d<img src="b.png"/><rt>e</rt></ruby></p>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final page = out.pages.single;
      expect(page.items.whereType<ImageItem>(), hasLength(2));
      for (final t in ['x', 'y', 'b', 'd']) {
        final n = _textNode(c, t);
        expect(page.positions.where((s) => s.node == n), hasLength(1));
      }
    });

    test('F2: fundo e borda da tabela com borda + border-spacing maior que '
        'a página', () {
      final c = chapter(
        '<p>a</p><table style="border-spacing:400px;border-top:44px solid;'
        'background-color:#eee"><tr><td>b</td></tr></table>',
        css: _css,
      );
      final out = paginate(c.document, c.styled, height: 326);
      expectConserved(conservationOf(c, out.pages, out.diagnostics));
      final table = _element(c, 'table');
      final decos = [
        for (final p in out.pages)
          ...p.items.whereType<BoxDecorationItem>().where(
            (d) => d.node == table,
          ),
      ];
      expect(decos.first.sides[0].width, 44);
      expect(decos.first.hasBackground, isTrue);
      expect(
        ChapterColors.of(
          c.styled,
          tree: c.document.tree,
        ).background(decos.first.styleRef),
        0xFFEEEEEE,
      );
    });

    // Com tema o fundo da caixa fica transparente, mas o item dela continua
    // na página (é o que a troca de tema recolore).
    test('com tema: caixa com fundo do livro sem o item é acusada', () {
      const css =
          '$_css html{background:#fff} .f,body,td,.c{background:#dde} '
          '.c{border-collapse:collapse}';
      final c = chapter(
        '<div class="f"><p>a</p></div><table class="c"><tr><td>b</td></tr>'
        '</table>',
        css: css,
        prefs: const ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF000000,
              text: 0xFFEEEEEE,
              link: 0xFF88AAFF,
            ),
          ),
        ),
      );
      final out = paginate(c.document, c.styled);
      expectConserved(_check(c, out.pages, out.diagnostics));
      for (final name in ['body', 'div', 'td', 'table']) {
        final node = _element(c, name);
        final r = _check(c, [
          for (final p in out.pages)
            _copy(
              p,
              keepItem: (i) => i is! BoxDecorationItem || i.node != node,
            ),
        ]);
        expect(r.violations.map((v) => (v.kind, v.node)), [
          (ConservationKind.decorationMissing, node),
        ], reason: name);
      }
    });

    test('F3: linha de baixo de tabela colapsada no fim do capítulo', () {
      final (:c, :out) = _layout(
        '<p>a</p><table style="border-collapse:collapse"><tr>'
        '<td style="height:575px;border:1px solid black">c</td></tr></table>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final table = _element(c, 'table');
      expect(
        out.pages.last.items.whereType<BoxDecorationItem>().any(
          (d) => d.node == table && d.sides[2].width == 1,
        ),
        isTrue,
      );
      // Sem a última página (o filtro antigo a descartava), a linha de
      // baixo some e o verificador acusa a tabela.
      final r = _check(
        c,
        out.pages.sublist(0, out.pages.length - 1),
        out.diagnostics,
      );
      expect(r.violations.map((v) => (v.kind, v.node)), [
        (ConservationKind.decorationMissing, table),
      ]);
    });

    test('F4: padding-bottom maior que a página é fragmentado e a borda de '
        'baixo aparece', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="padding-bottom:600px;border-bottom:4px solid red;'
        'background-color:#eee"><p>x</p></div>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      expect(out.pages, hasLength(2));
      final div = _element(c, 'div');
      final end = out.pages.last.items.whereType<BoxDecorationItem>().single;
      expect(end.node, div);
      expect(end.sides[2].width, 4);
      expect(end.rect.bottom, lessThanOrEqualTo(out.pages.last.clip.bottom));
      // Uma só caixa passando da página (como antes): a borda de baixo fica
      // fora do recorte e o verificador acusa.
      final first = out.pages.first;
      final start = first.items.whereType<BoxDecorationItem>().single;
      final whole = BoxDecorationItem(
        LayoutRect(
          start.rect.left,
          start.rect.top,
          start.rect.width,
          start.rect.height + end.rect.height,
        ),
        start.hasBackground,
        [start.sides[0], start.sides[1], end.sides[2], start.sides[3]],
        start.radii,
        node: div,
        styleRef: start.styleRef,
      );
      final pages = [
        PageContent(
          paragraphs: first.paragraphs,
          items: [
            for (final i in first.items) i is BoxDecorationItem ? whole : i,
          ],
          positions: first.positions,
          clip: first.clip,
          styleEpoch: first.styleEpoch,
          start: first.start,
        ),
      ];
      final r = _check(c, pages, out.diagnostics);
      expect(r.violations.map((v) => (v.kind, v.node)).toSet(), {
        (ConservationKind.decorationMissing, div),
      });
    });

    test('P1: BoxDecorationItem traz o nó de origem', () {
      final (:c, :out) = _layout(
        '<div style="border:1px solid"><img src="a.png" '
        'style="display:block;border:1px solid"/></div>'
        '<table style="background-color:#eee"><tr style="background-color:'
        '#ddd"><td style="background-color:#ccc">a</td></tr></table>'
        '<table style="border-collapse:collapse"><tr>'
        '<td style="border:1px solid">b</td></tr></table>',
      );
      final nodes = {
        for (final d in out.pages.single.items.whereType<BoxDecorationItem>())
          d.node,
      };
      final tables = _elements(c, 'table');
      expect(nodes, {
        _element(c, 'div'),
        _element(c, 'img'),
        tables[0],
        _element(c, 'tr'),
        _element(c, 'td'),
        // Os trechos das bordas colapsadas são da tabela.
        tables[1],
      });
    });

    test('P2: layout.oversizedContent aponta o nó cortado', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="font-size:700px">x</div>',
      );
      final cut = out.diagnostics
          .where((d) => d.code == DiagnosticCodes.layoutOversizedContent)
          .toList();
      expect(cut, isNotEmpty);
      expect(cut.map((d) => nodeOfLocation(d.location)).toSet(), {
        _element(c, 'div'),
      });
    });
  });

  group('Task 21b: verificador exato por nó', () {
    test('fragmento do meio de uma caixa partida que some', () {
      final (:c, :out) = _layout(
        '<div style="background-color:#eee">'
        '${'<p>${wordsForLines(1)}</p>' * 70}</div>',
      );
      expect(out.pages.length, greaterThanOrEqualTo(3));
      final div = _element(c, 'div');
      final pages = [
        for (var i = 0; i < out.pages.length; i++)
          i == 1
              ? _copy(
                  out.pages[i],
                  keepItem: (it) =>
                      !(it is BoxDecorationItem && it.node == div),
                )
              : out.pages[i],
      ];
      final r = _check(c, pages);
      expect(r.violations.map((v) => (v.kind, v.node)), [
        (ConservationKind.decorationMissing, div),
      ]);
      expect(r.violations.single.reason, contains('fragmento ausente'));
    });

    test('bloco vazio de altura 0 (margens colapsam através dele) não é '
        'cobrado; com conteúdo, é', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="background-color:red"></div>'
        '<div style="border-left:3px solid"><span></span></div>'
        '<div style="background-color:#eee"><p>b</p></div>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final full = _elements(c, 'div')[2];
      final pages = [
        for (final p in out.pages)
          _copy(
            p,
            keepItem: (it) => !(it is BoxDecorationItem && it.node == full),
          ),
      ];
      final r = _check(c, pages);
      expect(r.violations.map((v) => (v.kind, v.node)), [
        (ConservationKind.decorationMissing, full),
      ]);
    });
  });

  group('Task 21b, fix round 1 (I1–I3)', () {
    double visibleHeight(PaginatedChapter out, int node) {
      var sum = 0.0;
      for (final p in out.pages) {
        for (final d in p.items.whereType<BoxDecorationItem>()) {
          if (d.node != node) continue;
          final a = d.rect.top > p.clip.top ? d.rect.top : p.clip.top;
          final b = d.rect.bottom < p.clip.bottom
              ? d.rect.bottom
              : p.clip.bottom;
          if (b > a) sum += b - a;
        }
      }
      return sum;
    }

    for (final (name, body, height) in const [
      (
        'I1: height alta só com fundo',
        '<div style="height:1500px;background-color:#eee">x</div>',
        1500.0,
      ),
      (
        'I1: padding-bottom sem borda no fim do capítulo',
        '<p>a</p><div style="padding-bottom:600px;background-color:#eee">'
            '<p>x</p></div>',
        619.2,
      ),
      (
        'I1: min-height só com fundo no meio do capítulo',
        '<div style="min-height:1500px;background-color:#eee">x</div>'
            '<p>y</p>',
        1500.0,
      ),
    ]) {
      test('$name: o fundo aparece inteiro', () {
        final (:c, :out) = _layout(body);
        expectConserved(_check(c, out.pages, out.diagnostics));
        expect(visibleHeight(out, _element(c, 'div')), closeTo(height, 0.5));
      });
    }

    test('I1: página do meio que não sai é acusada (altura visível curta)', () {
      final (:c, :out) = _layout(
        '<div style="min-height:1500px;background-color:#eee">x</div>'
        '<p>y</p>',
      );
      expect(out.pages, hasLength(3));
      final div = _element(c, 'div');
      final r = _check(c, [out.pages[0], out.pages[2]], out.diagnostics);
      expect(r.violations.map((v) => (v.kind, v.node)).toSet(), {
        (ConservationKind.decorationMissing, div),
      });
      expect(r.violations.first.reason, contains('altura visível'));
    });

    test('I2: tabela larga de células nowrap cabe na página', () {
      final (:c, :out) = _layout(
        '<table><tr>'
        '${List.generate(8, (i) => '<td style="white-space:nowrap">'
            'celula${i}xxxx</td>').join()}'
        '</tr></table>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      for (final p in out.pages) {
        for (final s in p.positions) {
          expect(s.rect.left, lessThan(p.clip.right), reason: '$s');
        }
      }
    });

    test('I2: margin-left maior que a página é limitado, com '
        'layout.contentLimited no nó', () {
      final (:c, :out) = _layout('<p style="margin-left:500px">fora</p>');
      expectConserved(_check(c, out.pages, out.diagnostics));
      for (final span in out.pages.single.positions) {
        expect(span.rect.left, lessThan(400));
      }
      expect(
        out.diagnostics
            .where((d) => d.code == DiagnosticCodes.layoutContentLimited)
            .map((d) => nodeOfLocation(d.location)),
        [_element(c, 'p')],
      );
    });

    test('I2: border-spacing maior que a página é reduzido, com '
        'layout.contentLimited na tabela', () {
      final (:c, :out) = _layout(
        '<table style="border-spacing:400px"><tr><td>b</td></tr></table>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      expect(
        out.diagnostics
            .where((d) => d.code == DiagnosticCodes.layoutContentLimited)
            .map((d) => nodeOfLocation(d.location)),
        contains(_element(c, 'table')),
      );
    });

    test('I2: pre largo com vários nós quebra a linha', () {
      final (:c, :out) = _layout(
        '<pre>${'a' * 60} <b>${'b' * 60}</b> <img src="a.png"/></pre>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
    });

    test('I2: trecho inteiro fora da página na horizontal é acusado', () {
      final (:c, :out) = _layout('<p>um texto</p>');
      final p = out.pages.single;
      final node = _textNode(c, 'um texto');
      final pages = [
        _copy(
          p,
          keepPosition: (s) => s.node != node,
          extraPositions: [
            for (final s in p.positions)
              if (s.node == node)
                PositionSpan(
                  s.rect.translate(p.clip.right + 10, 0),
                  s.node,
                  s.start,
                  s.end,
                ),
          ],
        ),
      ];
      expect(_kinds(_check(c, pages)), contains(ConservationKind.textHole));
    });

    test(
      'I3: bloco com float que atravessa a página e padding/borda no fim',
      () {
        final (:c, :out) = _layout(
          '<p>a</p><div style="display:flow-root;padding-bottom:300px;'
          'border-bottom:4px solid red;background-color:#eee">'
          '<div style="float:left;width:50px;height:900px;'
          'background-color:#f00"></div><p>x</p></div>',
        );
        expectConserved(_check(c, out.pages, out.diagnostics));
        final div = _elements(c, 'div').first;
        final ends = [
          for (final p in out.pages)
            for (final d in p.items.whereType<BoxDecorationItem>())
              if (d.node == div && d.sides[2].width == 4)
                (d.rect.bottom, p.clip.bottom),
        ];
        expect(ends, hasLength(1));
        expect(ends.single.$1, lessThanOrEqualTo(ends.single.$2));
      },
    );
  });

  group('Task 21b, fix round 2 (tempo)', () {
    test('tabelas aninhadas com URLs nowrap numa página estreita: termina '
        'depressa e nada some', () {
      final url = 'http://example.com/${'x' * 300}';
      String cell(int depth) => depth == 0
          ? '<td style="white-space:nowrap;border:1px solid">$url</td>'
                '<td style="border:1px solid">aaaa bbbb</td>'
          : '<td style="border:1px solid"><table style="border:1px solid">'
                '<tr>${cell(depth - 1)}</tr></table></td>'
                '<td style="border:1px solid">${'palavra ' * 20}</td>';
      final body = '<table><tr>${cell(3)}</tr></table>' * 3;
      final c = chapter(body, css: _css);
      final out = paginate(c.document, c.styled, width: 250, height: 300);
      final r = _check(c, out.pages, out.diagnostics);
      // Trabalho determinístico (unidades + linhas + páginas; ~1500 hoje):
      // teto de ~3×, independente da máquina.
      expect(out.work, lessThan(4500));
      expectConserved(r);
    });
  });

  group('Task 21b, rodada 2 (I2 estendido, contentLimited, pre-wrap)', () {
    List<int> limited(PaginatedChapter out) => [
      for (final d in out.diagnostics)
        if (d.code == DiagnosticCodes.layoutContentLimited)
          ?nodeOfLocation(d.location),
    ];

    for (final (name, body, tag) in const [
      (
        'float com margin-left maior que a página',
        '<div style="float:left;margin-left:500px;width:50px">fl</div>'
            '<p>b</p>',
        'div',
      ),
      (
        'inline-block com margin-left maior que a página',
        '<p>a <span style="display:inline-block;margin-left:500px">ib</span>'
            '</p>',
        'span',
      ),
      (
        'célula com padding-left maior que a página',
        '<table><tr><td style="padding-left:600px">x</td></tr></table>',
        'td',
      ),
      (
        'legenda com padding-left maior que a página',
        '<table><caption style="padding-left:600px">leg</caption>'
            '<tr><td>x</td></tr></table>',
        'caption',
      ),
      (
        'imagem em bloco com margin-left maior que a página',
        '<img src="a.png" style="display:block;margin-left:500px"/>',
        'img',
      ),
      ('margin-left negativo', '<p style="margin-left:-500px">fora</p>', 'p'),
    ]) {
      test('$name: fica na página, com layout.contentLimited no nó', () {
        final (:c, :out) = _layout(body);
        expectConserved(_check(c, out.pages, out.diagnostics));
        for (final p in out.pages) {
          for (final s in p.positions) {
            expect(s.rect.left, lessThan(p.clip.right), reason: '$s');
            expect(s.rect.right, greaterThan(p.clip.left), reason: '$s');
          }
        }
        expect(limited(out), contains(_element(c, tag)));
      });
    }

    test('border-spacing reduzido depois do piso de 1em: 8 células cabem', () {
      final (:c, :out) = _layout(
        '<table style="border-spacing:60px"><tr>'
        '${List.generate(8, (i) => '<td>c$i</td>').join()}</tr></table>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final page = out.pages.single;
      for (final s in page.positions) {
        expect(s.rect.right, lessThanOrEqualTo(page.clip.right), reason: '$s');
      }
      expect(limited(out), [_element(c, 'table')]);
    });

    test(
      'contentLimited não isenta: texto apagado sob nó limitado é acusado',
      () {
        for (final body in const [
          '<div style="margin-left:500px"><p>alfa</p><p>beta</p></div>',
          '<table style="border-spacing:200px"><tr><td>alfa</td>'
              '<td>beta</td></tr></table>',
        ]) {
          final (:c, :out) = _layout(body);
          expect(limited(out), isNotEmpty);
          final node = _textNode(c, 'beta');
          final pages = [
            for (final p in out.pages)
              _copy(p, keepPosition: (s) => s.node != node),
          ];
          final r = _check(c, pages, out.diagnostics);
          expect(r.violations.map((v) => v.node), contains(node), reason: body);
          expect(r.exceptions, isEmpty, reason: body);
        }
      },
    );

    test(
      'nowrap/pre forçados a quebrar: primeiro nos espaços do documento',
      () {
        for (final body in const [
          '<p style="white-space:nowrap">aaaa bbbb cccc dddd</p>',
          '<pre>aaaa bbbb cccc dddd</pre>',
        ]) {
          // 8 caracteres por linha (64 px): uma palavra de 4 por linha.
          final c = chapter(body, css: '$_css pre{margin:0}');
          final out = paginate(c.document, c.styled, width: 64);
          expectConserved(conservationOf(c, out.pages, out.diagnostics));
          final starts = {
            for (final s in out.pages.single.positions)
              if (s.end > s.start) s.start,
          };
          expect(starts, {0, 5, 10, 15}, reason: body);
        }
      },
    );

    test(
      'nowrap: palavra sozinha maior que a linha quebra em qualquer ponto',
      () {
        final c = chapter(
          '<p style="white-space:nowrap">${'x' * 30}</p>',
          css: _css,
        );
        final out = paginate(c.document, c.styled, width: 80);
        expectConserved(conservationOf(c, out.pages, out.diagnostics));
        expect(out.pages.single.positions.length, 3);
      },
    );

    test('decoração inteira fora da página na horizontal é acusada', () {
      final (:c, :out) = _layout(
        '<div style="background-color:#eee"><p>x</p></div>',
      );
      final p = out.pages.single;
      final div = _element(c, 'div');
      final pages = [
        PageContent(
          paragraphs: p.paragraphs,
          items: [
            for (final i in p.items)
              if (i is BoxDecorationItem && i.node == div)
                BoxDecorationItem(
                  i.rect.translate(p.clip.right + 10, 0),
                  i.hasBackground,
                  i.sides,
                  i.radii,
                  node: i.node,
                  styleRef: i.styleRef,
                )
              else
                i,
          ],
          positions: p.positions,
          clip: p.clip,
          styleEpoch: p.styleEpoch,
          start: p.start,
        ),
      ];
      expect(_check(c, pages).violations.map((v) => (v.kind, v.node)), [
        (ConservationKind.decorationMissing, div),
      ]);
    });
  });

  group('Task 21b, rodada 3', () {
    List<int> limited(PaginatedChapter out) => [
      for (final d in out.diagnostics)
        if (d.code == DiagnosticCodes.layoutContentLimited)
          ?nodeOfLocation(d.location),
    ];

    test('tabela com margin-left maior que a página: margem reduzida até a '
        'largura mínima dela, texto visível sem isenção', () {
      final (:c, :out) = _layout(
        '<table style="margin-left:500px"><tr><td>xx</td></tr></table>',
      );
      final r = _check(c, out.pages, out.diagnostics);
      expectConserved(r);
      expect(r.exceptions, isEmpty);
      final page = out.pages.single;
      final xx = page.positions.where((s) => s.node == _textNode(c, 'xx'));
      expect(xx, isNotEmpty);
      for (final x in xx) {
        expect(x.rect.right, lessThanOrEqualTo(page.clip.right));
      }
      expect(
        out.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isEmpty,
      );
      expect(limited(out), [_element(c, 'table')]);
    });

    test('tabela com margin-left negativo: limitada ao começo do contêiner; '
        'dentro de padding, a margem negativa legítima fica', () {
      final (:c, :out) = _layout(
        '<table style="margin-left:-500px"><tr><td>xx</td></tr></table>'
        '<div style="padding-left:40px"><table style="margin-left:-20px">'
        '<tr><td>yy</td></tr></table></div>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final page = out.pages.single;
      for (final s in page.positions) {
        expect(s.rect.left, greaterThanOrEqualTo(0), reason: '$s');
      }
      final yy = page.positions.firstWhere((s) => s.node == _textNode(c, 'yy'));
      expect(yy.rect.left, lessThan(40));
      expect(limited(out), [_elements(c, 'table').first]);
    });

    test('um só layout.contentLimited por nó (margem e spacing na tabela)', () {
      final (:c, :out) = _layout(
        '<table style="margin-left:500px;border-spacing:200px"><tr>'
        '<td>a</td><td>b</td></tr></table>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      expect(limited(out), [_element(c, 'table')]);
    });

    test('margem negativa legítima de inline-block e de float fica', () {
      final ib = _layout(
        '<p>aaaa <span style="display:inline-block;margin-left:-16px">ib'
        '</span></p>',
      );
      expectConserved(_check(ib.c, ib.out.pages, ib.out.diagnostics));
      final s = ib.out.pages.single.positions.singleWhere(
        (s) => s.node == _textNode(ib.c, 'ib'),
      );
      expect(s.rect.left, closeTo(24, 1e-6));
      expect(limited(ib.out), isEmpty);

      final fl = _layout(
        '<div style="margin-left:40px"><div style="float:left;'
        'margin-left:-20px;width:50px">fl</div><p>b</p></div>',
      );
      expectConserved(_check(fl.c, fl.out.pages, fl.out.diagnostics));
      final f = fl.out.pages.single.positions.singleWhere(
        (s) => s.node == _textNode(fl.c, 'fl'),
      );
      expect(f.rect.left, closeTo(20, 1e-6));
      expect(limited(fl.out), isEmpty);
    });

    test(
      'U+00A0 do documento segue inquebrável no nowrap forçado a quebrar',
      () {
        final c = chapter(
          '<p style="white-space:nowrap">aaaa bb&#160;cc dd</p>',
          css: _css,
        );
        final out = paginate(c.document, c.styled, width: 64);
        expectConserved(conservationOf(c, out.pages, out.diagnostics));
        final starts = {
          for (final s in out.pages.single.positions)
            if (s.end > s.start) s.start,
        };
        expect(starts, {0, 5});
      },
    );

    test('text-indent negativo limitado à área de conteúdo', () {
      final (:c, :out) = _layout('<p style="text-indent:-500px">fora</p>');
      expectConserved(_check(c, out.pages, out.diagnostics));
      for (final s in out.pages.single.positions) {
        expect(s.rect.left, greaterThanOrEqualTo(0), reason: '$s');
      }
      expect(limited(out), [_element(c, 'p')]);
    });
  });

  group('Task 21b, rodada 4 (margens negativas, shrink, RTL)', () {
    List<int> limited(PaginatedChapter out) => [
      for (final d in out.diagnostics)
        if (d.code == DiagnosticCodes.layoutContentLimited)
          ?nodeOfLocation(d.location),
    ];

    const ib = 'display:inline-block';
    const it = 'display:inline-table';
    const cellIt =
        '<span style="display:table-row"><span style="display:table-cell">'
        'xx</span></span>';
    for (final (name, body, width) in [
      (
        'IB −100 no meio',
        '<p>aaaa <span style="$ib;margin-left:-100px">ib'
            '</span> zz</p>',
        400.0,
      ),
      (
        'IB −500 no meio',
        '<p>aaaa <span style="$ib;margin-left:-500px">ib'
            '</span></p>',
        400.0,
      ),
      (
        'IB −500 no começo da linha',
        '<p><span style="$ib;'
            'margin-left:-500px">ib</span> resto</p>',
        400.0,
      ),
      (
        'IB −16 no começo da linha',
        '<p><span style="$ib;margin-left:-16px">'
            'ib</span> resto</p>',
        400.0,
      ),
      (
        'IB −500 em div com padding',
        '<div style="padding-left:40px"><p>aaaa '
            '<span style="$ib;margin-left:-500px">ib</span> zz</p></div>',
        400.0,
      ),
      (
        'IB −500 com quebra de linha',
        '<p>aaaa bbbb cccc dddd eeee ffff gggg '
            'hhhh iiii jjjj kkkk llll mmmm <span style="$ib;'
            'margin-left:-500px">ib</span> nnnn oooo</p>',
        120.0,
      ),
      (
        'inline-table −500',
        '<p>aaaa <span style="$it;margin-left:-500px">'
            '$cellIt</span></p>',
        400.0,
      ),
      (
        'imagem em linha −500',
        '<p>aaaa <img src="a.png" '
            'style="margin-left:-500px"/></p>',
        400.0,
      ),
      (
        'IB dentro de IB −500',
        '<p>aa <span style="$ib"><span style="$ib;'
            'margin-left:-500px">ib</span></span></p>',
        400.0,
      ),
      (
        'float −500 dentro de div com margin-left 40',
        '<div style="'
            'margin-left:40px"><div style="float:left;margin-left:-500px;'
            'width:50px">fl</div><p>b</p></div>',
        400.0,
      ),
      (
        'tabela float −500',
        '<table style="float:left;margin-left:-500px">'
            '<tr><td>xx</td></tr></table><p>b</p>',
        400.0,
      ),
      (
        'p com margin-left 500 dentro de float',
        '<div style="float:left">'
            '<p style="margin-left:500px">xx</p></div><p>b</p>',
        400.0,
      ),
      (
        'tabela com margin-left 500 dentro de float',
        '<div style="'
            'float:left"><table style="margin-left:500px"><tr><td>xx</td></tr>'
            '</table></div><p>b</p>',
        400.0,
      ),
      (
        'tabela com margin-left 500 dentro de inline-block',
        '<p>a <span '
            'style="$ib"><table style="margin-left:500px"><tr><td>xx</td>'
            '</tr></table></span></p>',
        400.0,
      ),
      (
        'text-indent −500 RTL',
        '<p dir="rtl" style="text-indent:-500px">'
            'fora daqui</p>',
        400.0,
      ),
      (
        'text-indent −500 RTL em div com margin-left 40',
        '<div style="'
            'margin-left:40px"><p dir="rtl" style="text-indent:-500px">fora '
            'daqui</p></div>',
        400.0,
      ),
      (
        'text-indent −500 RTL em div com padding-left 40',
        '<div style="'
            'padding-left:40px"><p dir="rtl" style="text-indent:-500px">fora '
            'daqui</p></div>',
        400.0,
      ),
      (
        'text-indent −500 em float',
        '<div style="margin-left:100px"><div '
            'style="float:left;width:80px;text-indent:-500px">fl</div></div>'
            '<p>b</p>',
        400.0,
      ),
      (
        'text-indent −500 em célula',
        '<table><tr><td style="'
            'text-indent:-500px">fora</td></tr></table>',
        400.0,
      ),
    ]) {
      test('$name: nada antes nem depois da página, sem isenção', () {
        final c = chapter(body, css: _css);
        final out = paginate(c.document, c.styled, width: width);
        final r = conservationOf(c, out.pages, out.diagnostics);
        expectConserved(r);
        expect(r.exceptions, isEmpty);
        for (final p in out.pages) {
          for (final s in p.positions) {
            expect(s.rect.width, greaterThanOrEqualTo(0), reason: '$s');
            expect(s.rect.left, greaterThanOrEqualTo(-1e-6), reason: '$s');
            // Na direita, basta cruzar a página (o limite deixa ao menos 1
            // px de área: corte parcial aceito).
            expect(s.rect.left, lessThan(p.clip.right), reason: '$s');
          }
        }
      });
    }

    test('IB com margem −16 dentro de float: vai até a página (x=84), sem '
        'contentLimited', () {
      final (:c, :out) = _layout(
        '<div style="margin-left:100px"><div style="float:left;width:80px">'
        '<span style="display:inline-block;margin-left:-16px">ib</span>'
        '</div></div><p>b</p>',
      );
      expectConserved(_check(c, out.pages, out.diagnostics));
      final s = out.pages.single.positions.singleWhere(
        (s) => s.node == _textNode(c, 'ib'),
      );
      expect(s.rect.left, closeTo(84, 1e-6));
      expect(limited(out), isEmpty);
    });
  });

  group('Task 21b, rodada 5: propriedade (margens ± aninhadas)', () {
    // Combinações de margens ± em 1 a 3 níveis × float/inline-block/tabela/
    // célula × LTR/RTL × text-indent ±: nada some e todo item (texto,
    // imagem, fundo/borda) fica INTEIRO na página (Ruling r6), salvo sob
    // layout.oversizedContent.
    final rnd = math.Random(2111);
    String pick(List<String> xs) => xs[rnd.nextInt(xs.length)];
    String margins() {
      final b = StringBuffer();
      for (final side in const ['margin-left', 'margin-right']) {
        b.write(
          '$side:${pick(const ['0', '40px', '-40px', '500px', '-500px'])};',
        );
      }
      if (rnd.nextBool()) {
        b.write('padding-left:${pick(const ['0', '40px', '300px'])};');
      }
      if (rnd.nextInt(3) == 0) b.write('direction:rtl;');
      return b.toString();
    }

    String inner() {
      final ti = pick(const ['0', '-40px', '-500px', '20px']);
      final ib = pick(const ['-16px', '-500px', '30px', '0']);
      final ibr = pick(const ['0', '-500px', '-10px']);
      return '<p style="text-indent:$ti;${margins()}">aaaa bbbb '
          '<span style="display:inline-block;margin-left:$ib;'
          'margin-right:$ibr">ib</span> cccc dddd</p>';
    }

    String wrap(String content) => switch (rnd.nextInt(5)) {
      0 => '<div style="${margins()}">$content</div>',
      1 =>
        '<div style="float:${pick(const ['left', 'right'])};width:'
            '${pick(const ['80px', '200px'])};${margins()}">$content</div>'
            '<p>depois</p>',
      2 =>
        '<p>xx <span style="display:inline-block;${margins()}">$content'
            '</span> yy</p>',
      3 =>
        '<table style="${margins()}"><tr><td style="${margins()}">'
            '$content</td><td>c</td></tr></table>',
      _ =>
        '<div style="${margins()}"><div style="${margins()}">$content'
            '</div></div>',
    };

    for (var k = 0; k < 300; k++) {
      var body = inner();
      final levels = 1 + rnd.nextInt(3);
      for (var l = 0; l < levels; l++) {
        body = wrap(body);
      }
      final width = rnd.nextBool() ? 400.0 : 250.0;
      test('caso $k (largura $width)', () {
        final c = chapter(body, css: _css);
        final out = paginate(c.document, c.styled, width: width);
        final r = conservationOf(c, out.pages, out.diagnostics);
        expect(r.violations, isEmpty, reason: '$body\n${r.describe()}');
        // Corte de último recurso (oversizedContent: tabela que não cabe
        // nem com colunas de 1em) vale só para o nó cortado e a subárvore.
        final underCut = _cutBy(c, out.diagnostics);

        for (final p in out.pages) {
          for (final s in p.positions) {
            if (s.end <= s.start || underCut(s.node, s.start)) continue;
            expect(s.rect.width, greaterThanOrEqualTo(0), reason: body);
            _expectInside(s.rect, p.clip, '$s $body');
          }
          for (final d in p.items.whereType<BoxDecorationItem>()) {
            if (d.rect.width <= 0 || underCut(d.node, 0)) continue;
            _expectInside(d.rect, p.clip, '$d $body');
          }
          for (final i in p.items.whereType<ImageItem>()) {
            _expectInside(i.rect, p.clip, '$i $body');
          }
        }
      });
    }
  });

  group('Task 21b, rodada 5: posições exatas', () {
    List<(int, double, double)> spans(PaginatedChapter out) => [
      for (final s in out.pages.single.positions)
        if (s.end > s.start && s.rect.width > 0)
          (s.node, s.rect.left, s.rect.right),
    ];
    int limited(PaginatedChapter out) => out.diagnostics
        .where((d) => d.code == DiagnosticCodes.layoutContentLimited)
        .length;

    void exact(
      String name,
      String body,
      String text,
      double left,
      double right, {
      required int limits,
    }) {
      test(name, () {
        final (:c, :out) = _layout(body);
        expectConserved(_check(c, out.pages, out.diagnostics));
        final n = _textNode(c, text);
        final s = spans(out).where((s) => s.$1 == n).single;
        expect(s.$2, closeTo(left, 1e-6), reason: '$s');
        expect(s.$3, closeTo(right, 1e-6), reason: '$s');
        expect(limited(out), limits);
      });
    }

    exact(
      'margin-right negativo de inline-block não empurra a margem esquerda',
      '<p>aaaa <span style="display:inline-block;margin-right:-500px">ib'
          '</span> zz</p>',
      'ib',
      40,
      56,
      limits: 1,
    );
    exact(
      'float com margin-left −40 em div com margin-left 40 e p −40 dentro: '
          'o texto para na borda da página',
      '<div style="margin-left:40px"><div style="float:left;'
          'margin-left:-40px;width:80px"><p style="margin-left:-40px">tx</p>'
          '</div><p>b</p></div>',
      'tx',
      0,
      16,
      limits: 1,
    );
    exact(
      'RTL: text-indent −500 vai até a borda direita da página',
      '<p dir="rtl" style="text-indent:-500px">fora daqui</p>',
      'fora daqui',
      320,
      400,
      limits: 1,
    );
    exact(
      'RTL em div com margin-left 40: até a borda direita da página',
      '<div style="margin-left:40px"><p dir="rtl" style="text-indent:-500px">'
          'fora daqui</p></div>',
      'fora daqui',
      320,
      400,
      limits: 1,
    );
    exact(
      'RTL em float à direita: até a borda direita da página',
      '<div style="float:right;width:100px;direction:rtl;'
          'text-indent:-500px">fora</div><p>b</p>',
      'fora',
      368,
      400,
      limits: 1,
    );
    exact(
      'margem negativa legítima dentro de átomo num bloco recuado',
      '<div style="margin-left:100px"><p>a <span style="display:'
          'inline-block"><span style="display:block;margin-left:-50px">x'
          '</span></span></p></div>',
      'x',
      66,
      74,
      limits: 0,
    );
    exact(
      'tabela −40 em div com padding 40 e célula com text-indent −40',
      '<div style="padding-left:40px"><table style="margin-left:-40px"><tr>'
          '<td style="text-indent:-40px">ti</td></tr></table></div>',
      'ti',
      0,
      16,
      limits: 1,
    );
  });

  group('Task 21b, rodada 6: fuzz do revisor (semente 4242)', () {
    // O gerador do revisor da rodada 5 (rv_r5f): 300 casos com margens,
    // padding, text-indent, larguras e RTL em div, float, inline-block,
    // tabela e p aninhados; 16 deles cortavam texto à direita sem
    // diagnóstico. Agora: nada some e todo trecho fica inteiro na página,
    // salvo sob layout.oversizedContent.
    final rnd = math.Random(4242);
    String m() => [
      '',
      'margin-left:${[-300, -60, 60, 300][rnd.nextInt(4)]}px;',
      'margin-right:${[-300, -60, 60][rnd.nextInt(3)]}px;',
      'padding-left:${[30, 390][rnd.nextInt(2)]}px;',
      'text-indent:${[-200, 200, 390][rnd.nextInt(3)]}px;',
      'width:${[20, 150, 600][rnd.nextInt(3)]}px;',
      'direction:rtl;',
    ][rnd.nextInt(7)];
    String box(int d) {
      final words = List.generate(
        1 + rnd.nextInt(6),
        (i) => const [
          'aa',
          'palavra',
          'xx',
          'supercalifragilistic',
        ][rnd.nextInt(4)],
      ).join(' ');
      if (d == 0) return words;
      final k = rnd.nextInt(5);
      final inner = '${box(d - 1)} ${rnd.nextBool() ? words : ''}';
      final st = m() + m();
      return switch (k) {
        0 => '<div style="$st">$inner</div>',
        1 =>
          '<div style="float:${rnd.nextBool() ? 'left' : 'right'};$st">'
              '$inner</div>',
        2 =>
          '$words <span style="display:inline-block;$st">$inner</span> '
              '$words',
        3 =>
          '<table style="$st"><tr><td>$words</td><td style="${m()}">$inner'
              '</td></tr></table>',
        _ =>
          '<p style="$st">$words <span style="display:inline-block;${m()}">'
              '$inner</span></p>',
      };
    }

    for (var n = 0; n < 300; n++) {
      final body = box(1 + rnd.nextInt(3));
      test('caso $n', () {
        final c = chapter(body, css: _css);
        final out = paginate(c.document, c.styled);
        final r = conservationOf(c, out.pages, out.diagnostics);
        expect(r.violations, isEmpty, reason: '$body\n${r.describe()}');
        final underCut = _cutBy(c, out.diagnostics);

        for (final p in out.pages) {
          for (final s in p.positions) {
            if (s.end <= s.start || underCut(s.node, s.start)) continue;
            _expectInside(s.rect, p.clip, '$s $body');
          }
        }
      });
    }
  });

  test('Task 21b, rodada 6: caractere mais largo que a página é corte de '
      'último recurso (oversizedContent no bloco), não falta sem motivo', () {
    final (:c, :out) = _layout('<p style="font-size:1000px">x</p>');
    final r = _check(c, out.pages, out.diagnostics);
    expect(r.violations, isEmpty, reason: r.describe());
    expect(r.exceptions.map((e) => e.node), [_textNode(c, 'x')]);
    expect(
      out.diagnostics
          .where((d) => d.code == DiagnosticCodes.layoutOversizedContent)
          .map((d) => nodeOfLocation(d.location))
          .toSet(),
      {_element(c, 'p')},
    );
  });

  group('Task 21b, rodada 7', () {
    test('margem direita negativa de tabela em RTL não a estende além da '
        'página (caso da semente 11)', () {
      const body =
          '<div style="margin-left:-60px;direction:rtl;"><table '
          'style="margin-right:-60px;margin-left:-60px;"><tr><td>aa '
          'supercalifragilistic supercalifragilistic</td><td '
          'style="text-indent:200px;"><p style="padding-left:30px;'
          'margin-left:-300px;">aa supercalifragilistic xx <span '
          'style="display:inline-block;">aa palavra aa xx supercalifragilistic '
          'xx aa supercalifragilistic xx</span></p> aa supercalifragilistic '
          'supercalifragilistic</td></tr></table> aa</div>';
      final c = chapter(body, css: _css);
      final out = paginate(c.document, c.styled, width: 400);
      final r = conservationOf(c, out.pages, out.diagnostics);
      expect(r.violations, isEmpty, reason: r.describe());
      expect(
        out.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isEmpty,
      );
      for (final p in out.pages) {
        for (final s in p.positions) {
          if (s.end <= s.start) continue;
          _expectInside(s.rect, p.clip, '$s');
        }
      }
    });

    test('linha larga isenta só a própria faixa: o resto do parágrafo e o '
        'texto solto continuam cobrados', () {
      // Página alta: só a largura corta (a linha de 508 px).
      const body =
          '<p>solto <span style="letter-spacing:500px">a</span> fim</p>'
          '<p>outro texto</p>';
      final c = chapter(body, css: _css);
      final out = paginate(c.document, c.styled, width: 400, height: 2000);
      final wide = [
        for (final d in out.diagnostics)
          if (d.code == DiagnosticCodes.layoutOversizedContent) d,
      ];
      expect(wide, hasLength(1));
      final a = _textNode(c, 'a');
      final range = rangeOfLocation(wide.single.location);
      expect(range, isNotNull);
      expect(rangeContains(range!, a, 0), isTrue);
      expect(rangeContains(range, _textNode(c, 'solto '), 0), isFalse);
      expect(rangeContains(range, _textNode(c, ' fim'), 1), isFalse);
      final r = _check(c, out.pages, out.diagnostics);
      expect(r.violations, isEmpty, reason: r.describe());
      expect(r.exceptions.map((e) => e.node).toSet(), {a});
      // O texto de fora da faixa some: falta sem motivo, mesmo com a linha
      // larga no mesmo parágrafo (antes a isenção cobria o bloco inteiro).
      for (final gone in ['solto ', ' fim', 'outro texto']) {
        final n = _textNode(c, gone);
        final pages = [
          for (final p in out.pages) _copy(p, keepPosition: (s) => s.node != n),
        ];
        final cut = _check(c, pages, out.diagnostics);
        expect(
          cut.violations.map((v) => v.node),
          contains(n),
          reason: '$gone: ${cut.describe()}',
        );
      }
    });

    test('caractere mais largo que a página: a faixa é só ele', () {
      final (:c, :out) = _layout('<p style="font-size:1000px">x</p>');
      final d = out.diagnostics.singleWhere(
        (d) =>
            d.code == DiagnosticCodes.layoutOversizedContent &&
            d.message.startsWith('line wider'),
      );
      final x = _textNode(c, 'x');
      expect(rangeOfLocation(d.location), (
        fromNode: x,
        fromOffset: 0,
        toNode: x,
        toOffset: 1,
      ));
    });

    test('a área mínima é a largura mínima do conteúdo: palavra inteira '
        'numa linha (margem que apertava a área)', () {
      for (final body in [
        '<p dir="rtl" style="margin-left:380px">palavra longa</p>',
        '<div style="float:left;margin-left:300px;width:300px;'
            'padding-right:95px">palavra longa</div>',
      ]) {
        final c = chapter(body, css: _css);
        final out = paginate(c.document, c.styled, width: 400);
        final r = conservationOf(c, out.pages, out.diagnostics);
        expect(r.violations, isEmpty, reason: '$body\n${r.describe()}');
        final n = _textNode(c, 'palavra longa');
        final tops = {
          for (final p in out.pages)
            for (final s in p.positions)
              if (s.node == n && s.start < 7 && s.end > s.start) s.rect.top,
        };
        expect(tops, hasLength(1), reason: '"palavra" partida: $body');
        for (final p in out.pages) {
          for (final s in p.positions) {
            if (s.end <= s.start) continue;
            _expectInside(s.rect, p.clip, '$s $body');
          }
        }
      }
    });
  });

  group('Task 21b, rodada 7: verificador com página sintética', () {
    List<PageContent> moved(
      List<PageContent> pages,
      bool Function(PositionSpan) which,
      double dx,
    ) => [
      for (final p in pages)
        _copy(
          p,
          keepPosition: (s) => !which(s),
          extraPositions: [
            for (final s in p.positions)
              if (which(s))
                PositionSpan(s.rect.translate(dx, 0), s.node, s.start, s.end),
          ],
        ),
    ];

    test('texto cortado na direita ou na esquerda é falta', () {
      final (:c, :out) = _layout('<p>abcdef</p>');
      final t = _textNode(c, 'abcdef');
      final clip = out.pages.first.clip;
      for (final dx in [clip.width - 10, -clip.left - 10 - 0.0]) {
        final pages = moved(out.pages, (s) => s.node == t, dx);
        final r = _check(c, pages);
        expect(_kinds(r), contains(ConservationKind.textHole), reason: '$dx');
        expect(r.exceptions, isEmpty);
      }
    });

    test('imagem cortada na borda é falta', () {
      final (:c, :out) = _layout('<p><img src="a.png"/></p>');
      final img = _element(c, 'img');
      final pages = moved(out.pages, (s) => s.node == img, 400);
      final r = _check(c, pages);
      expect(_kinds(r), contains(ConservationKind.imageMissing));
    });

    test('fundo/borda cortado na borda é falta', () {
      final (:c, :out) = _layout(
        '<div style="background-color:#ff0;height:10px"></div>',
      );
      final pages = [
        for (final p in out.pages)
          _copy(
            p,
            keepItem: (i) => i is! BoxDecorationItem,
            extraItems: [
              for (final i in p.items.whereType<BoxDecorationItem>())
                BoxDecorationItem(
                  i.rect.translate(p.clip.width - 5, 0),
                  i.hasBackground,
                  i.sides,
                  i.radii,
                  node: i.node,
                  styleRef: i.styleRef,
                ),
            ],
          ),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), contains(ConservationKind.decorationMissing));
    });

    test('isenção estreita: falta dentro da faixa é exceção, fora dela é '
        'violação', () {
      final (:c, :out) = _layout('<p>abcdef</p>');
      final t = _textNode(c, 'abcdef');
      final p = _element(c, 'p');
      // "ab" fica; "cdef" sai da página.
      final pages = [
        for (final pg in out.pages)
          _copy(
            pg,
            keepPosition: (s) => s.node != t,
            extraPositions: [
              for (final s in pg.positions)
                if (s.node == t) ...[
                  PositionSpan(s.rect, t, 0, 2),
                  PositionSpan(s.rect.translate(1000, 0), t, 2, 6),
                ],
            ],
          ),
      ];
      Diagnostic cut(int from, int to) => Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'teste',
        location: nodeLocation(
          c.document.path,
          p,
          range: (fromNode: t, fromOffset: from, toNode: t, toOffset: to),
        ),
      );
      final inside = _check(c, pages, [cut(2, 6)]);
      expect(inside.violations, isEmpty, reason: inside.describe());
      expect(inside.exceptions.map((e) => e.node), [t]);
      final outside = _check(c, pages, [cut(0, 2)]);
      expect(outside.violations.map((v) => v.node), [t]);
      // Sem faixa, só o próprio nó (o <p>) fica isento, não o texto dele;
      // sem faixa no nó de texto, o texto inteiro.
      Diagnostic bare(int node) => Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'teste',
        location: nodeLocation(c.document.path, node),
      );
      expect(_check(c, pages, [bare(p)]).violations.map((v) => v.node), [t]);
      expect(_check(c, pages, [bare(t)]).violations, isEmpty);
    });
  });

  group('Task 20 fix: continuidade das caixas entre páginas', () {
    BoxDecorationItem moved(BoxDecorationItem d, double top, double height) =>
        BoxDecorationItem(
          LayoutRect(d.rect.left, top, d.rect.width, height),
          d.hasBackground,
          d.sides,
          d.radii,
          node: d.node,
          styleRef: d.styleRef,
        );

    test('caixa com fundo partida no pé: sem falha no layout real', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="background-color:#ccc;padding-top:570px">'
        '<p>x</p></div>',
      );
      expect(out.pages, hasLength(2));
      expect(_check(c, out.pages, out.diagnostics).violations, isEmpty);
    });

    test('faixa de fundo abaixo do recorte que não reaparece: acusa', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="background-color:#ccc;padding-top:570px">'
        '<p>x</p></div>',
      );
      final div = _element(c, 'div');
      // O defeito do I-1: o 1º fragmento passa 13 px do pé e o 2º começa
      // no topo como se nada faltasse (a soma das alturas ainda bate).
      final pages = [
        for (final (i, p) in out.pages.indexed)
          _copy(
            p,
            keepItem: (it) => !(it is BoxDecorationItem && it.node == div),
            extraItems: [
              for (final it in p.items)
                if (it is BoxDecorationItem && it.node == div)
                  i == 0 ? moved(it, it.rect.top, it.rect.height + 13) : it,
            ],
          ),
      ];
      final r = _check(c, pages, out.diagnostics);
      expect(r.violations.map((v) => (v.kind, v.node)), [
        (ConservationKind.decorationMissing, div),
      ]);
      expect(r.violations.single.reason, contains('abaixo do fim da página'));
    });

    test('fragmento deslocado (o mesmo retângulo mais acima) continua', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="background-color:#ccc;height:900px"><p>b</p></div>',
      );
      final div = _element(c, 'div');
      final first = out.pages.first.items
          .whereType<BoxDecorationItem>()
          .firstWhere((d) => d.node == div);
      final clip = out.pages.first.clip;
      final whole = moved(first, first.rect.top, 900);
      final shown = clip.bottom - whole.rect.top;
      final pages = [
        _copy(
          out.pages[0],
          keepItem: (it) => !(it is BoxDecorationItem && it.node == div),
          extraItems: [whole],
        ),
        _copy(
          out.pages[1],
          keepItem: (it) => !(it is BoxDecorationItem && it.node == div),
          extraItems: [moved(whole, clip.top - shown, 900)],
        ),
      ];
      expect(_check(c, pages, out.diagnostics).violations, isEmpty);
      // Deslocado de menos: uma faixa não aparece.
      final wrong = [
        pages[0],
        _copy(
          out.pages[1],
          keepItem: (it) => !(it is BoxDecorationItem && it.node == div),
          extraItems: [moved(whole, clip.top - shown + 20, 900)],
        ),
      ];
      expect(_check(c, wrong, out.diagnostics).violations.map((v) => v.node), [
        div,
      ]);
    });

    test('N1: corte sem relação com a caixa (glifo largo) não isenta a '
        'perda dela', () {
      final (:c, :out) = _layout(
        '<p style="font-size:900px;line-height:20px">W</p>'
        '<div style="background-color:#ccc;border-top:2px solid">'
        '${'<p>${wordsForLines(1)}</p>' * 40}</div>',
      );
      expect(
        out.diagnostics.any(
          (d) =>
              d.code == DiagnosticCodes.layoutOversizedContent &&
              d.message.contains('wider'),
        ),
        isTrue,
      );
      final div = _element(c, 'div');
      expect(_check(c, out.pages, out.diagnostics).violations, isEmpty);
      // Dano 1: o fragmento da página 0 passa 50 px do pé.
      final longer = [
        for (final (i, p) in out.pages.indexed)
          _copy(
            p,
            keepItem: (it) => !(it is BoxDecorationItem && it.node == div),
            extraItems: [
              for (final it in p.items)
                if (it is BoxDecorationItem && it.node == div)
                  i == 0 ? moved(it, it.rect.top, it.rect.height + 50) : it,
            ],
          ),
      ];
      final r1 = _check(c, longer, out.diagnostics);
      expect(r1.violations.map((v) => v.node), [div], reason: r1.describe());
      // Dano 2: sem a borda de cima.
      final noTop = [
        for (final p in out.pages)
          _copy(
            p,
            keepItem: (it) => !(it is BoxDecorationItem && it.node == div),
            extraItems: [
              for (final it in p.items)
                if (it is BoxDecorationItem && it.node == div)
                  BoxDecorationItem(
                    it.rect,
                    it.hasBackground,
                    [BorderSide.none, ...it.sides.skip(1)],
                    it.radii,
                    node: it.node,
                    styleRef: it.styleRef,
                  ),
            ],
          ),
      ];
      final r2 = _check(c, noTop, out.diagnostics);
      expect(r2.violations.map((v) => v.node), [div], reason: r2.describe());
    });

    test('N1: linha mais alta que a página dentro da caixa leva a borda '
        'junto (exceção, não violação)', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="margin-top:600px;border:2px solid">'
        '<p style="font-size:700px;line-height:1">x</p><p>y</p></div>',
      );
      final r = _check(c, out.pages, out.diagnostics);
      expect(r.violations, isEmpty, reason: r.describe());
    });

    /// [pages] com a decoração de [node] trocada por [map] (`null` tira).
    List<PageContent> damage(
      List<PageContent> pages,
      int node,
      BoxDecorationItem? Function(int page, BoxDecorationItem d) map,
    ) => [
      for (final (i, p) in pages.indexed)
        _copy(
          p,
          keepItem: (it) => !(it is BoxDecorationItem && it.node == node),
          extraItems: [
            for (final it in p.items)
              if (it is BoxDecorationItem && it.node == node) ?map(i, it),
          ],
        ),
    ];

    BoxDecorationItem withoutTop(BoxDecorationItem d) => BoxDecorationItem(
      d.rect,
      d.hasBackground,
      [BorderSide.none, ...d.sides.skip(1)],
      d.radii,
      node: d.node,
      styleRef: d.styleRef,
    );

    test('Fix round 3: corte HORIZONTAL dentro da caixa não isenta a perda '
        'vertical dela', () {
      final (:c, :out) = _layout(
        '<div style="background-color:#ccc;border-top:3px solid">'
        '<p style="font-size:900px;line-height:20px">W</p>'
        '${'<p>${wordsForLines(1)}</p>' * 40}</div>',
      );
      final div = _element(c, 'div');
      final wide = out.diagnostics.where(
        (d) =>
            d.code == DiagnosticCodes.layoutOversizedContent &&
            isHorizontalCut(d.location),
      );
      expect(wide, isNotEmpty);
      expect(_check(c, out.pages, out.diagnostics).violations, isEmpty);
      final longer = damage(
        out.pages,
        div,
        (i, d) => i == 0 ? moved(d, d.rect.top, d.rect.height + 50) : d,
      );
      expect(_check(c, longer, out.diagnostics).violations.map((v) => v.node), [
        div,
      ]);
      final noTop = damage(out.pages, div, (i, d) => withoutTop(d));
      expect(_check(c, noTop, out.diagnostics).violations.map((v) => v.node), [
        div,
      ]);
    });

    test('Fix round 3: float irmão mais alto que a página não isenta a '
        'perda da caixa', () {
      final (:c, :out) = _layout(
        '<div style="float:left;width:30%;height:1500px">f</div>'
        '<div class="b" style="background-color:#ccc;border-top:3px solid">'
        '${'<p>${wordsForLines(1)}</p>' * 40}</div>',
      );
      final divs = _elements(c, 'div');
      final box = divs[1];
      // Onda final A (T21b): o float partido entre páginas sem perda não
      // tem mais `oversizedContent` de faixa vazia, só `contentLimited` —
      // nada a isentar; a perda da caixa continua acusada.
      expect(
        out.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isEmpty,
      );
      expect(
        out.diagnostics.where(
          (d) =>
              d.code == DiagnosticCodes.layoutContentLimited &&
              nodeOfLocation(d.location) == divs.first,
        ),
        hasLength(1),
      );
      expect(_check(c, out.pages, out.diagnostics).violations, isEmpty);
      final longer = damage(
        out.pages,
        box,
        (i, d) => i == 0 ? moved(d, d.rect.top, d.rect.height + 50) : d,
      );
      expect(_check(c, longer, out.diagnostics).violations.map((v) => v.node), [
        box,
      ]);
      final noTop = damage(out.pages, box, (i, d) => withoutTop(d));
      expect(_check(c, noTop, out.diagnostics).violations.map((v) => v.node), [
        box,
      ]);
    });

    test('Fix round 3: corte VERTICAL fora da caixa (linha alta na página '
        'anterior, irmã) não isenta a borda de cima perdida', () {
      final (:c, :out) = _layout(
        '<p style="font-size:700px;line-height:1">T</p>'
        '<div style="background-color:#ccc;border-top:3px solid">'
        '${'<p>${wordsForLines(1)}</p>' * 40}</div>',
      );
      final box = _element(c, 'div');
      expect(_check(c, out.pages, out.diagnostics).violations, isEmpty);
      final noTop = damage(out.pages, box, (i, d) => withoutTop(d));
      expect(_check(c, noTop, out.diagnostics).violations.map((v) => v.node), [
        box,
      ]);
    });

    test('Fix round 3: legenda mais alta que a página dentro de div '
        'decorado, com vão entre os itens, não perde nada', () {
      // Caso reduzido do fuzz pesado: o corte entre itens da legenda
      // (posta pelo fluxo) recua para a borda do <div>; o item seguinte
      // não pode cair além da página nova.
      for (final (gap, h) in const [(100, 40.0), (300, 40.0)]) {
        final c = chapter(
          '<div style="border:1px solid;padding:1px"><table><caption>'
          '<p style="margin:0 0 ${gap}px">a</p><p>b</p><p>c</p>'
          '</caption><tr><td>d</td></tr></table></div>',
          css: _css,
        );
        final out = paginate(c.document, c.styled, height: h);
        expectConserved(
          _check(c, out.pages, out.diagnostics),
          context: 'vão $gap, página $h',
        );
        // Nenhum item da legenda é mais alto que a página: nada de corte de
        // último recurso (que isentaria a perda).
        expect(
          out.diagnostics.where(
            (d) => d.code == DiagnosticCodes.layoutOversizedContent,
          ),
          isEmpty,
          reason: 'vão $gap',
        );
      }
    });

    test('só borda de cima e padding grande: sem falha falsa', () {
      final (:c, :out) = _layout(
        '<p>a</p><div style="border-top:2px solid;padding-top:570px">'
        '<p>x</p></div>',
      );
      expect(_check(c, out.pages, out.diagnostics).violations, isEmpty);
    });
  });

  group('Onda final A: linha cortada na borda de cima ou de baixo', () {
    // A página de [p] com o texto e as linhas pintadas descidos [dy].
    PageContent shifted(PageContent p, double dy) => _copy(
      p,
      keepItem: (i) => i is! TextLinesItem,
      keepPosition: (_) => false,
      extraItems: [
        for (final i in p.items.whereType<TextLinesItem>())
          TextLinesItem(i.paragraph, i.firstLine, i.lineCount, i.dx, i.dy + dy),
      ],
      extraPositions: [
        for (final s in p.positions)
          PositionSpan(s.rect.translate(0, dy), s.node, s.start, s.end),
      ],
    );

    test('linha 10 px acima do recorte, sem diagnóstico: falta', () {
      final (:c, :out) = _layout('<p>abcdef</p>');
      final p = out.pages.single;
      final r = _check(c, [shifted(p, p.clip.top - 10)]);
      expect(_kinds(r), contains(ConservationKind.textHole));
    });

    test('a mesma linha sob layout.oversizedContent na faixa: exceção', () {
      final (:c, :out) = _layout('<p>abcdef</p>');
      final p = out.pages.single;
      final t = _textNode(c, 'abcdef');
      final cut = Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'teste',
        location: nodeLocation(
          c.document.path,
          _element(c, 'p'),
          range: (fromNode: t, fromOffset: 0, toNode: t, toOffset: 6),
        ),
      );
      final r = _check(c, [shifted(p, p.clip.top - 10)], [cut]);
      expect(r.violations, isEmpty, reason: r.describe());
      expect(r.exceptions.map((e) => e.node), [t]);
    });

    test('linha cortada no pé que reaparece no topo da seguinte: as partes '
        'somam a altura, sem falta', () {
      final (:c, :out) = _layout('<p>abcdef</p>');
      final p = out.pages.single;
      final h = p.positions.single.rect.height;
      // 10 px no pé da primeira página, o resto no topo da segunda.
      final a = shifted(p, p.clip.bottom - 10);
      final b = shifted(p, p.clip.top - 10);
      expectConserved(_check(c, [a, b]));
      // Partes que não somam a altura (5 px em cada página): falta.
      final a5 = shifted(p, p.clip.bottom - 5);
      final b5 = shifted(p, p.clip.top - (h - 5));
      expect(_kinds(_check(c, [a5, b5])), contains(ConservationKind.textHole));
    });

    test('onda A2: a mesma metade vista em duas páginas não cobre a linha '
        '(união das partes, não soma)', () {
      final (:c, :out) = _layout('<p>abcdef</p>');
      final p = out.pages.single;
      final h = p.positions.single.rect.height;
      // A metade de cima da linha no pé das duas páginas: a de baixo nunca
      // aparece.
      final a = shifted(p, p.clip.bottom - h / 2 - 0.1);
      expect(_kinds(_check(c, [a, a])), contains(ConservationKind.textHole));
    });
  });

  group('SP6: cores pela paleta do capítulo', () {
    const body =
        '<p>a</p><div style="background-color:#ff0;border:2px solid #00f">'
        '<p>b</p></div>';

    test('paleta do próprio capítulo: sem falha', () {
      final (:c, :out) = _layout(body);
      final r = checkConservation(
        tree: c.document.tree,
        styled: c.styled,
        pages: out.pages,
        diagnostics: out.diagnostics,
        documentPath: c.document.path,
        colors: ChapterColors.of(c.styled, tree: c.document.tree),
      );
      expect(r.violations, isEmpty, reason: r.describe());
    });

    test('paleta adulterada (fundo de outra cor): acusa', () {
      final (:c, :out) = _layout(body);
      final other = chapter(body.replaceAll('#ff0', '#f0f'), css: _css).styled;
      final r = checkConservation(
        tree: c.document.tree,
        styled: c.styled,
        pages: out.pages,
        diagnostics: out.diagnostics,
        documentPath: c.document.path,
        colors: ChapterColors.of(other, tree: c.document.tree),
      );
      expect(_kinds(r), [ConservationKind.decorationMissing]);
    });

    test('paleta adulterada (borda de outra cor): acusa', () {
      final (:c, :out) = _layout(body);
      final other = chapter(body.replaceAll('#00f', '#0f0'), css: _css).styled;
      final r = checkConservation(
        tree: c.document.tree,
        styled: c.styled,
        pages: out.pages,
        diagnostics: out.diagnostics,
        documentPath: c.document.path,
        colors: ChapterColors.of(other, tree: c.document.tree),
      );
      expect(_kinds(r), [ConservationKind.decorationMissing]);
    });
  });
}
