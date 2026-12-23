// Célula mais alta que a página com o conteúdo alto num float ou numa
// tabela aninhada (#127): o embutido contava como um item só, recortado no
// pé da página, e o resto não saía em nenhuma outra. Agora ele é aberto nas
// linhas de dentro ([_CellFlow] em `block_layout.dart`), e cada linha vai
// inteira para uma página — também as de colunas desalinhadas, que não têm
// um corte horizontal comum.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

String _words(int n, [String tag = 'w']) =>
    [for (var i = 0; i < n; i++) '$tag${'$i'.padLeft(3, '0')}'].join(' ');

String _float(String content, [String style = '']) =>
    '<div style="float:left;width:64px;$style">$content</div>';

String _cell(String content, [String style = '']) =>
    '<table style="$style"><tr><td>$content</td></tr></table>';

/// Quantas vezes cada palavra de `w000`… aparece, em todas as páginas.
Map<String, int> _seen(TestChapter c, List<PageContent> pages) {
  final t = c.document.tree;
  final out = <String, int>{};
  for (final page in pages) {
    for (final p in page.positions) {
      if (p.end <= p.start || t.kindOf(p.node) != NodeKind.text) continue;
      for (final w
          in t
              .textOf(p.node)
              .substring(p.start, p.end)
              .trim()
              .split(RegExp(r'\s+'))) {
        if (w.isNotEmpty) out[w] = (out[w] ?? 0) + 1;
      }
    }
  }
  return out;
}

/// Trechos de texto que passam do recorte vertical da página.
List<String> _clipped(TestChapter c, List<PageContent> pages) {
  final t = c.document.tree;
  return [
    for (var i = 0; i < pages.length; i++)
      for (final p in pages[i].positions)
        if (p.end > p.start &&
            t.kindOf(p.node) == NodeKind.text &&
            (p.rect.top < pages[i].clip.top - 0.01 ||
                p.rect.bottom > pages[i].clip.bottom + 0.01))
          '$i: ${t.textOf(p.node).substring(p.start, p.end)}',
  ];
}

/// Pagina com pedaços de [chunk] caracteres.
({List<PageContent> pages, int work, List<String> oversized}) _run(
  TestChapter c, {
  int chunk = 6000,
  double w = 100,
  double h = 200,
}) {
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: const {},
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      chunkChars: chunk,
    ),
    spineIndex: 0,
    contentWidth: w,
    fragmentainerHeight: h,
  );
  final pages = <PageContent>[];
  for (var guard = 0; ; guard++) {
    if (guard > 1000000) throw StateError('o fluxo não termina');
    final s = flow.step();
    if (s is FlowPage) pages.add(s.page);
    if (s is FlowEnd) break;
  }
  return (
    pages: pages,
    work: flow.workUnits,
    oversized: [
      for (final d in sink.diagnostics)
        if (d.code == DiagnosticCodes.layoutOversizedContent) d.message,
    ],
  );
}

/// Centésimos de px (a soma em ponto flutuante muda com o pedaço).
int _px(double v) => (v * 100).round();

/// Posições e caixas de cada página, para comparar layouts.
List<String> _signature(List<PageContent> pages) => [
  for (var i = 0; i < pages.length; i++) ...[
    for (final p in pages[i].positions)
      '$i ${p.node}:${p.start}-${p.end} '
          '${_px(p.rect.left)},${_px(p.rect.top)}',
    for (final d in pages[i].items.whereType<BoxDecorationItem>())
      '$i caixa ${d.node} ${_px(d.rect.top)} '
          '${_px(d.rect.bottom)}',
  ],
];

/// Casos: 120 palavras `w000`…`w119`, cada uma uma vez.
final Map<String, String> _cases = {
  'float na célula': _cell(_float(_words(120))),
  'tabela aninhada':
      '<table><tr><td>a</td><td>${_cell(_words(120))}</td></tr></table>',
  'float com texto ao lado': _cell('${_float(_words(120))}${_words(9, 'x')}'),
  'float com texto desalinhado ao lado': _cell(
    '${_float(_words(120), 'margin-top:5px;font-size:11px')}'
    '<p>${_words(90, 'x')}</p>',
  ),
  'tabela aninhada em dois níveis': _cell(_cell(_cell(_words(120)))),
  'float dentro de float': _cell(_float(_float(_words(120)))),
  'tabela num float': _cell(
    '<table style="float:left"><tr><td>${_words(120)}</td></tr></table>',
  ),
  'float numa tabela aninhada': _cell(_cell(_float(_words(120)))),
  'colunas de letras diferentes': _cell(
    '<table><tr><td style="font-size:7px">${_words(120)}</td>'
    '<td style="padding-top:9px;line-height:17px">${_words(80, 'x')}</td>'
    '</tr></table>',
  ),
  'muitas linhas aninhadas': _cell(
    '<table style="border:1px solid">'
    '${[for (var i = 0; i < 120; i++) '<tr><td style="border:1px solid">w${'$i'.padLeft(3, '0')}</td></tr>'].join()}'
    '</table>',
  ),
  'bordas colapsadas': _cell(
    '<table style="border-collapse:collapse">'
    '${[for (var i = 0; i < 120; i++) '<tr><td style="border:2px solid">w${'$i'.padLeft(3, '0')}</td></tr>'].join()}'
    '</table>',
  ),
  'lista na tabela aninhada': _cell(
    _cell(
      '<ul style="margin:0;padding:0 0 0 20px">'
      '${[for (var i = 0; i < 120; i++) '<li>w${'$i'.padLeft(3, '0')}</li>'].join()}</ul>',
    ),
  ),
  'legenda alta na tabela aninhada': _cell(
    '<table style="width:80px"><caption>${_words(120)}</caption>'
    '<tr><td>a</td></tr></table>',
  ),
  'floats com margem de cima': _cell(
    [
      for (var i = 0; i < 120; i++)
        '<div style="float:left;clear:left;width:44px;margin-top:9px">'
            'w${'$i'.padLeft(3, '0')}</div>',
    ].join(),
  ),
  'floats pequenos em série ao lado de texto': _cell(
    '${[for (var i = 0; i < 120; i++) '<div style="float:left;clear:left;width:44px;font-size:11px;margin-top:1px">w${'$i'.padLeft(3, '0')}</div>'].join()}'
    '<p>${_words(60, 'x')}</p>',
  ),
};

/// O aviso da linha de tabela partida: nada se perde (o texto direto na
/// célula também o tem).
bool _rowSplit(String message) =>
    message.startsWith('table row larger than the page split');

void main() {
  group('nenhuma palavra some nem se repete', () {
    for (final MapEntry(key: name, value: body) in _cases.entries) {
      for (final h in const [200.0, 600.0]) {
        test('$name, página de $h', () {
          final c = chapter(body, css: 'body{margin:0} p{margin:0}');
          final r = paginate(c.document, c.styled, width: 100, height: h);
          final seen = _seen(c, r.pages);
          expect(
            {for (var i = 0; i < 120; i++) 'w${'$i'.padLeft(3, '0')}'}
                .difference(seen.keys.toSet()),
            isEmpty,
          );
          expect({
            for (final e in seen.entries)
              if (e.value > 1) e.key,
          }, isEmpty);
          expect(_clipped(c, r.pages), isEmpty);
          expect([
            for (final d in r.diagnostics)
              if (d.code == DiagnosticCodes.layoutOversizedContent &&
                  !_rowSplit(d.message))
                d.message,
          ], isEmpty);
          final report = conservationOf(c, r.pages, r.diagnostics);
          expectConserved(report, context: body);
          expect(report.exceptions, isEmpty);
        });
      }
    }
  });

  group('layout inteiro igual ao fatiado', () {
    for (final MapEntry(key: name, value: body) in _cases.entries) {
      test(name, () {
        final c = chapter(body, css: 'body{margin:0} p{margin:0}');
        for (final h in const [200.0, 600.0]) {
          final whole = _signature(_run(c, chunk: 1 << 30, h: h).pages);
          for (final chunk in const [40, 100, 700, 1500, 6000]) {
            expect(
              _signature(_run(c, chunk: chunk, h: h).pages),
              whole,
              reason: 'pedaço $chunk, página $h',
            );
          }
        }
      });
    }

    test('além do teto de 64 páginas da célula', () {
      for (final body in [
        _cell(_words(1000)),
        _cell(_float(_words(1000))),
        _cell(_cell(_words(1000))),
      ]) {
        final c = chapter(body, css: 'body{margin:0}');
        final whole = _run(c, chunk: 1 << 30, h: 100);
        expect(whole.oversized.where((m) => !_rowSplit(m)), isNotEmpty);
        for (final chunk in const [40, 100, 700, 1500]) {
          expect(
            _signature(_run(c, chunk: chunk, h: 100).pages),
            _signature(whole.pages),
            reason: 'pedaço $chunk',
          );
        }
      }
    });
  });

  test('moldura e fundo da tabela aninhada em todas as páginas', () {
    final c = chapter(
      _cell(
        '<table id="t" style="border:1px solid;background-color:#eee;'
        'padding:3px"><tr><td>${_words(56)}</td></tr></table>',
      ),
      css: 'body{margin:0}',
    );
    final t = c.document.tree;
    final pages = _run(c).pages;
    expect(pages.length, greaterThanOrEqualTo(3));
    final boxes = [
      for (final page in pages)
        [
          for (final d in page.items.whereType<BoxDecorationItem>())
            if (d.node >= 0 &&
                t.kindOf(d.node) == NodeKind.element &&
                t.attribute(d.node, Namespaces.none, 'id') == 't')
              d,
        ],
    ];
    for (var i = 0; i < boxes.length; i++) {
      expect(boxes[i], hasLength(1), reason: 'página $i');
      final d = boxes[i].single;
      expect(d.hasBackground, isTrue);
      expect(d.sides[0].width, i == 0 ? 1 : 0, reason: 'cima, página $i');
      expect(d.sides[1].width, 1);
      expect(d.sides[2].width, i == boxes.length - 1 ? 1 : 0);
      expect(d.sides[3].width, 1);
      // A caixa cobre o texto da página.
      for (final p in pages[i].positions) {
        if (p.end <= p.start) continue;
        expect(p.rect.top, greaterThanOrEqualTo(d.rect.top - 0.01));
        expect(p.rect.bottom, lessThanOrEqualTo(d.rect.bottom + 0.01));
      }
      expect(d.rect.bottom, lessThanOrEqualTo(200.01));
    }
  });

  test('a borda de baixo que não cabe vai para a página seguinte', () {
    for (var padding = 0; padding < 60; padding += 7) {
      final c = chapter(
        _cell(
          '<div style="float:left;width:64px;border:2px solid;'
          'padding-bottom:${padding}px">${_words(18)}</div>',
        ),
        css: 'body{margin:0}',
      );
      final pages = _run(c).pages;
      final bottoms = [
        for (final page in pages)
          for (final d in page.items.whereType<BoxDecorationItem>())
            if (d.sides[2].width == 2) d.rect.bottom,
      ];
      expect(bottoms, hasLength(1), reason: 'padding $padding');
      expect(bottoms.single, lessThanOrEqualTo(200.01));
    }
  });

  test('embutido que cabe na página continua indivisível', () {
    // A tabela aninhada (3 linhas) não cabe no resto da página: vai inteira
    // para a seguinte.
    final c = chapter(
      _cell(
        '<p>${_words(9, 'x')}</p>${_cell(_words(3))}<p>${_words(9, 'y')}</p>',
      ),
      css: 'body{margin:0} p{margin:0}',
    );
    final pages = _run(c, h: 200, w: 50).pages;
    final t = c.document.tree;
    final with0 = {
      for (var i = 0; i < pages.length; i++)
        for (final p in pages[i].positions)
          if (p.end > p.start &&
              t.kindOf(p.node) == NodeKind.text &&
              t.textOf(p.node).startsWith('w000'))
            i,
    };
    expect(with0, hasLength(1));
  });

  test('custo linear: 10× o texto, no máximo 12× o trabalho', () {
    int work(int n) {
      final c = chapter(_cell(_float(_words(n))), css: 'body{margin:0}');
      return _run(c, h: 6000).work;
    }

    expect(work(12000), lessThanOrEqualTo(12 * work(1200)));
  });

  test('aninhamento fundo não usa recursão', () {
    const depth = 1500;
    final body =
        '${'<div style="float:left">' * depth}${_words(120)}${'</div>' * depth}';
    final c = chapter(_cell(body), css: 'body{margin:0}');
    final seen = _seen(c, _run(c).pages);
    expect(seen, hasLength(120));
    expect(seen.values.toSet(), {1});
  });
}
