// Testes do verificador de conservação de elementos (Task 21): casos que
// devem acusar falha (com `PageContent` sintético, tirando itens das
// páginas de um layout real) e casos que não devem.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css = 'body{margin:0} p{margin:0}';

/// [p] com os itens e posições filtrados.
PageContent _copy(
  PageContent p, {
  bool Function(PaintItem)? keepItem,
  bool Function(PositionSpan)? keepPosition,
  List<PositionSpan> extraPositions = const [],
}) => PageContent(
  paragraphs: p.paragraphs,
  items: [
    for (final i in p.items)
      if (keepItem?.call(i) ?? true) i,
  ],
  positions: [
    for (final s in p.positions)
      if (keepPosition?.call(s) ?? true) s,
    ...extraPositions,
  ],
  clip: p.clip,
  background: p.background,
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

    test('falta com layout.oversizedContent vira exceção com o motivo', () {
      final (:c, :out) = _layout('<p>um texto</p><p>outro</p>');
      final node = _textNode(c, 'outro');
      final pages = [
        for (final p in out.pages)
          _copy(p, keepPosition: (s) => s.node != node),
      ];
      const cut = Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutOversizedContent,
        message: 'linha de tabela mais alta que 10 páginas: limitada',
      );
      final r = _check(c, pages, const [cut]);
      expect(r.violations, isEmpty);
      expect(r.exceptions, hasLength(1));
      expect(r.exceptions.single.node, node);
      expect(r.exceptions.single.reason, contains('limitada'));
    });

    test('imagem ilegível vale pelo alt', () {
      final c = chapter('<p><img src="x.png" alt="figura"/></p>', css: _css);
      final out = paginate(c.document, c.styled, imageSizes: const {});
      final r = _check(c, out.pages, out.diagnostics);
      expect(r.violations, isEmpty, reason: r.describe());
    });
  });

  group('acusa falha', () {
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
            background: p.background,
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
          background: p.background,
          start: p.start,
        ),
      ];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.textRepeated]);
      expect(r.violations.single.node, _textNode(c, 'abc'));
    });

    test('decoração de célula com a mesma borda da tabela: grupo nomeia '
        'os dois nós', () {
      final (:c, :out) = _layout(
        '<table style="border:1px solid"><tr>'
        '<td style="border:1px solid">a</td></tr></table>',
      );
      final p = out.pages.single;
      final last = p.items.whereType<BoxDecorationItem>().last;
      final pages = [_copy(p, keepItem: (i) => !identical(i, last))];
      final r = _check(c, pages);
      expect(_kinds(r), [ConservationKind.decorationMissing]);
      expect(
        r.violations.single.nodes,
        unorderedEquals([_element(c, 'table'), _element(c, 'td')]),
      );
    });
  });
}
