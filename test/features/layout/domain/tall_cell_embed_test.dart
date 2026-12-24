// Célula mais alta que a página com o conteúdo alto num float ou numa
// tabela aninhada (#127): o embutido contava como um item só, recortado no
// pé da página, e o resto não saía em nenhuma outra. Agora ele é aberto nas
// linhas de dentro ([_CellFlow] em `block_layout.dart`), e cada linha vai
// inteira para uma página — também as de colunas desalinhadas, que não têm
// um corte horizontal comum. O mesmo vale para a linha só de `inline-block`
// altos (#133).
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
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

String _block(String content, [String style = '']) =>
    '<span style="display:inline-block;width:64px;$style">$content</span>';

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

/// As palavras inteiras dentro do recorte de cada página.
List<List<String>> _visible(TestChapter c, List<PageContent> pages) {
  final t = c.document.tree;
  return [
    for (final page in pages)
      [
        for (final p in page.positions)
          if (p.end > p.start &&
              t.kindOf(p.node) == NodeKind.text &&
              p.rect.top >= page.clip.top - 0.01 &&
              p.rect.bottom <= page.clip.bottom + 0.01)
            ...t.textOf(p.node).substring(p.start, p.end).trim().split(' '),
      ],
  ];
}

/// Pagina com pedaços de [chunk] caracteres.
({List<PageContent> pages, int work, List<String> oversized}) _run(
  TestChapter c, {
  int chunk = 6000,
  double w = 100,
  double h = 200,
  Map<String, ImageSize?> images = const {},
}) {
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: images,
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
  ..._blockCases,
};

/// Os da linha só de `inline-block` altos (#133).
final Map<String, String> _blockCases = {
  'inline-block na célula': _cell(_block(_words(120))),
  'inline-block com moldura': _cell(
    _block(
      _words(120),
      'border:2px solid;padding:5px;margin:7px 0;background-color:#eee',
    ),
  ),
  'inline-block da direita para a esquerda':
      '<div dir="rtl">${_cell(_block(_words(120)))}</div>',
  'inline-block centralizado entre parágrafos': _cell(
    '<p>${_words(12, 'x')}</p><div style="text-align:center">'
    '${_block(_words(120))}</div><p>${_words(30, 'y')}</p>',
  ),
  'inline-block lado a lado': _cell(
    '${_block(_words(120), 'width:44px')} '
    '${_block(_words(70, 'x'), 'width:44px;font-size:7px')}',
  ),
  'inline-block alto ao lado de um baixo': _cell(
    '${_block(_words(120), 'width:44px;vertical-align:top')} '
    '${_block(_words(2, 'x'), 'width:44px;vertical-align:top')}',
  ),
  'inline-block em linhas seguidas': _cell(
    '${_block(_words(60))}<br/>'
    '${_block(_words(120).split(' ').skip(60).join(' '))}',
  ),
  'inline-block numa tabela aninhada': _cell(_cell(_block(_words(120)))),
  'inline-block com tabela dentro': _cell(_block(_cell(_words(120)))),
  'inline-block com float dentro': _cell(
    _block('${_float(_words(120), 'width:44px')}<b>${_words(9, 'x')}</b>'),
  ),
  'inline-block com parágrafos': _cell(
    _block(
      [
        for (var i = 0; i < 120; i++)
          '<span style="display:block;margin:3px 0">w${'$i'.padLeft(3, '0')}</span>',
      ].join(),
    ),
  ),
  'inline-block em elemento com espaço lateral': _cell(
    '<span style="padding:0 6px">${_block(_words(120))}</span>',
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
        _cell(_block(_words(1000))),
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

  group('linha só de inline-block altos (#133)', () {
    String? idOf(TestChapter c, int node) {
      final t = c.document.tree;
      return node >= 0 && t.kindOf(node) == NodeKind.element
          ? t.attribute(node, Namespaces.none, 'id')
          : null;
    }

    TestChapter chapterOf(String body) =>
        chapter(body, css: 'body{margin:0} p{margin:0}');

    test('moldura e fundo em todas as páginas', () {
      final c = chapterOf(
        _cell(
          '<span id="b" style="display:inline-block;width:64px;'
          'border:1px solid;background-color:#eee;padding:3px">'
          '${_words(56)}</span>',
        ),
      );
      final pages = _run(c).pages;
      expect(pages.length, greaterThanOrEqualTo(3));
      for (var i = 0; i < pages.length; i++) {
        final d = pages[i].items
            .whereType<BoxDecorationItem>()
            .where((d) => idOf(c, d.node) == 'b')
            .single;
        expect(d.hasBackground, isTrue);
        expect(d.sides[0].width, i == 0 ? 1 : 0, reason: 'cima, página $i');
        expect(d.sides[1].width, 1);
        expect(d.sides[2].width, i == pages.length - 1 ? 1 : 0);
        expect(d.sides[3].width, 1);
        expect(d.rect.bottom, lessThanOrEqualTo(200.01));
      }
    });

    test('a região da tabela de dentro aparece em cada página', () {
      final c = chapterOf(
        _cell(
          _block(
            '<table id="t">'
                '${[for (var i = 0; i < 60; i++) '<tr><td>w${'$i'.padLeft(3, '0')}</td><td>b b b b b b b b b b</td></tr>'].join()}'
                '</table>',
            'width:90px',
          ),
        ),
      );
      final r = _run(c);
      expect(_seen(c, r.pages)..remove('b'), hasLength(60));
      expect(r.pages.length, greaterThan(3));
      for (final page in r.pages) {
        final region = page.items
            .whereType<TableRegionItem>()
            .where((t) => idOf(c, t.node) == 't')
            .single
            .rect;
        final text = page.positions.where(
          (p) =>
              p.end > p.start &&
              c.document.tree.kindOf(p.node) == NodeKind.text,
        );
        expect(text, isNotEmpty);
        for (final p in text) {
          expect(p.rect.top, greaterThanOrEqualTo(region.top - 0.01));
          expect(p.rect.bottom, lessThanOrEqualTo(region.bottom + 0.01));
        }
        expect(region.bottom, lessThanOrEqualTo(200.01));
      }
    });

    for (final dir in const ['ltr', 'rtl']) {
      test('imagens dentro e ao lado, $dir', () {
        final c = chapterOf(
          '<div dir="$dir">${_cell('${_block('${_words(40)} <img src="i.png"/> '
              '${_words(40, 'x')} <img src="i.png"/> ${_words(40, 'y')}', 'width:44px')} '
          '<img src="i.png"/>')}</div>',
        );
        final r = _run(
          c,
          images: const {'OEBPS/text/i.png': ImageSize(20, 24)},
        );
        final images = [
          for (final page in r.pages) ...page.items.whereType<ImageItem>(),
        ];
        expect(images, hasLength(3));
        for (final i in images) {
          expect(i.rect.top, greaterThanOrEqualTo(-0.01));
          expect(i.rect.bottom, lessThanOrEqualTo(200.01));
          expect(i.rect.left, greaterThanOrEqualTo(-0.01));
          expect(i.rect.right, lessThanOrEqualTo(100.01));
        }
        final seen = _seen(c, r.pages);
        expect(seen, hasLength(120));
        expect(seen.values.toSet(), {1});
        expect(_clipped(c, r.pages), isEmpty);
      });
    }

    test('conteúdo que passa da borda direita é trazido para a página sem '
        'mover o resto da célula', () {
      // O float sai 50 px do segundo `inline-block`, no fim da linha.
      final c = chapterOf(
        _cell(
          '${_block(_words(400, 'y'), 'width:220px;vertical-align:top')} '
              '${_block('${_float(_words(60), 'width:90px')}<b>x</b>', 'width:40px;vertical-align:top')}',
          'margin-left:20px',
        ),
      );
      final r = _run(c, w: 300);
      final seen = _seen(c, r.pages);
      expect(seen.keys.where((w) => w.startsWith('w')), hasLength(60));
      final t = c.document.tree;
      final lefts = <int>{};
      for (final page in r.pages) {
        for (final p in page.positions) {
          if (p.end <= p.start || t.kindOf(p.node) != NodeKind.text) continue;
          expect(p.rect.right, lessThanOrEqualTo(300.01));
          if (t.textOf(p.node).startsWith('y')) lefts.add(_px(p.rect.left));
        }
      }
      // Margem de 20, espaço de 2 e padding de 1.
      expect(lefts, {2300});
    });

    group('com texto em outra linha, inline-table e vertical-align: uma '
        'página, igual em qualquer pedaço, com aviso', () {
      final long = _words(600);
      for (final MapEntry(key: name, value: body) in {
        'texto antes do br': _cell('oi<br/>${_block(long)}'),
        'texto depois do br': _cell('${_block(long)}<br/>oi'),
        'texto que quebra para a linha de cima': _cell(
          'oi ola ${_block(long, 'width:90px')}',
        ),
        'texto na mesma linha': _cell('oi ${_block(long)}'),
        'marcador inside': _cell(
          '<ul style="list-style-position:inside;margin:0;padding:0">'
          '<li>${_block(long)}</li></ul>',
        ),
        'inline-table': _cell(
          '<table style="display:inline-table;width:64px">'
          '<tr><td>$long</td></tr></table>',
        ),
        'inline-table ao lado de inline-block': _cell(
          '${_block(_words(3, 'x'), 'width:32px')}'
          '<table style="display:inline-table;width:48px">'
          '<tr><td>$long</td></tr></table>',
        ),
        'vertical-align': _cell(
          '<span style="vertical-align:5px">${_block(long)}</span>',
        ),
      }.entries) {
        test(name, () {
          final c = chapterOf(body);
          final whole = _run(c, chunk: 1 << 30);
          final shown = _visible(c, whole.pages);
          final words = shown.expand((p) => p).where((w) => w.startsWith('w'));
          expect(words, isNotEmpty);
          expect(words.length, lessThan(40));
          for (final chunk in const [100, 700, 1500, 6000]) {
            final r = _run(c, chunk: chunk);
            expect(_visible(c, r.pages), shown, reason: 'pedaço $chunk');
            expect(
              r.oversized.where((m) => !_rowSplit(m)),
              isNotEmpty,
              reason: 'pedaço $chunk',
            );
            // O teto de uma página, conferido entre pedaços.
            if (chunk < 1000) {
              expect(
                r.oversized,
                contains(startsWith('atomic box content taller')),
              );
            }
          }
        });
      }
    });

    test('numa tabela em float o teto continua de uma página', () {
      final c = chapterOf(_cell(_block(_words(600)), 'float:left'));
      expect(
        _run(c, chunk: 100).oversized,
        contains(startsWith('atomic box content taller')),
      );
    });

    test('o texto da linha fica só na primeira página, dentro dela', () {
      final c = chapterOf(
        _cell(
          '${_block(_words(60), 'width:44px')} '
          '${_block(_words(9, 'x'), 'width:40px')}',
        ),
      );
      final pages = _run(c).pages;
      final td = [
        for (var n = 0; n < c.document.tree.nodeCount; n++)
          if (c.document.tree.kindOf(n) == NodeKind.element &&
              c.document.tree.localNameOf(n) == 'td')
            n,
      ].single;
      final blank = [
        for (var i = 0; i < pages.length; i++)
          for (final p in pages[i].positions)
            if (p.end > p.start &&
                c.document.tree.kindOf(p.node) == NodeKind.text &&
                c.document.tree.parentOf(p.node) == td)
              (i, p.rect),
      ];
      expect(blank, hasLength(1));
      expect(blank.single.$1, 0);
      expect(blank.single.$2.bottom, lessThanOrEqualTo(200.01));
    });

    test('o que cabe na página continua indivisível', () {
      final c = chapterOf(
        _cell('<p>${_words(9, 'x')}</p>${_block(_words(6))}'),
      );
      final pages = _run(c, w: 80).pages;
      final whole = [
        for (final page in pages)
          _seen(c, [page]).keys.where((w) => w.startsWith('w')).length,
      ];
      expect(whole.where((n) => n > 0), [6]);
    });

    test('na rolagem a linha continua inteira', () {
      final c = chapterOf(_cell(_block(_words(120))));
      final r = _run(c, h: double.infinity);
      expect(r.pages, hasLength(1));
      expect(_seen(c, r.pages), hasLength(120));
      expect(r.oversized, isEmpty);
    });

    test('custo linear no texto', () {
      int work(int n) =>
          _run(chapterOf(_cell(_block(_words(n)))), h: 6000).work;
      expect(work(12000), lessThanOrEqualTo(12 * work(1200)));
    });

    test('custo linear na profundidade', () {
      // Tabelas e `inline-block` alternados, e só um dentro do outro.
      for (final wrap in <String Function(String)>[
        (s) => _cell(_block(s)),
        (s) => _block(s),
        _cell,
      ]) {
        int work(int depth) {
          var body = _words(120);
          for (var i = 0; i < depth; i++) {
            body = wrap(body);
          }
          return _run(chapterOf(_cell(_block(body)))).work;
        }

        final base = work(10);
        expect(work(40), lessThanOrEqualTo(5 * base));
        expect(work(80), lessThanOrEqualTo(10 * base));
      }
    });
  });
}
