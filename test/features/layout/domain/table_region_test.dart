// Região das tabelas que vale a pena ampliar ([TableRegionItem]): onde ela
// aparece em cada página ou faixa, e que ela não muda nada do resto do
// layout. A mesma tabela com `role="none"` não tem região: é a referência.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const String _css =
    'body{margin:0} p{margin:0} table{border-spacing:0} td,th{padding:0}';

const Map<String, ImageSize?> _sizes = {'OEBPS/text/i.png': ImageSize(60, 50)};

/// Altura de uma linha de 16 px no medidor falso.
const double _line = 19.2;

String _words(int n, [String word = 'aaaa']) => List.filled(n, word).join(' ');

/// Tabela-alvo de 2 × 2: [content] ao lado de uma célula curta e uma segunda
/// linha com uma frase longa, que quebra. `ROLE` vira o `role` da tabela.
String _table(String content, {String style = '', String caption = ''}) =>
    '<table ROLE style="$style">$caption'
    '<tr><td>$content</td><td>b</td></tr>'
    '<tr><td>${_words(40)}</td><td>c</td></tr></table>';

/// Tabela de diagramação de uma célula: nunca é alvo.
String _cell(String content) => '<table><tr><td>$content</td></tr></table>';

List<PageContent> _pages(
  String body, {
  String css = _css,
  double width = 160,
  double height = 200,
  int chunk = 6000,
  bool regions = true,
}) {
  final c = chapter(
    body.replaceAll('ROLE', regions ? '' : 'role="none"'),
    css: css,
  );
  return paginate(
    c.document,
    c.styled,
    width: width,
    height: height,
    imageSizes: _sizes,
    chunkChars: chunk,
  ).pages;
}

/// As faixas do capítulo na rolagem.
Future<(TestChapter, List<PageContent>)> _strips(
  String body, {
  bool regions = true,
}) async {
  final c = chapter(
    body.replaceAll('ROLE', regions ? '' : 'role="none"'),
    css: _css,
  );
  final p = BookPaginator(
    chapterCount: 1,
    provider: (_) async => ChapterInput(document: c.document, styled: c.styled),
    measurer: FakeTextMeasurer(),
    config: const LayoutConfig(
      viewportWidth: 208,
      viewportHeight: 300,
      mode: ReadingMode.scroll,
    ),
    resources: (_) async => null,
    imageSizes: (_, _) async => _sizes,
  );
  addTearDown(p.dispose);
  while (await p.step(
        target: const DocumentPosition(0, 0, 0),
        budgetMicros: 1 << 30,
      ) !=
      LayoutStep.complete) {}
  return (c, [for (var i = 0; i < p.index.length; i++) await p.page(i)]);
}

List<TableRegionItem> _regions(PageContent page) =>
    page.items.whereType<TableRegionItem>().toList();

/// Tudo o que a página tem, menos as regiões.
List<String> _rest(List<PageContent> pages) => [
  for (final (i, page) in pages.indexed) ...[
    'página $i ${page.start} ${page.clip}',
    for (final item in page.items)
      if (item is! TableRegionItem) '$item',
    for (final p in page.positions) '$p ${p.paragraph} ${p.textStart}',
  ],
];

/// [_rest] igual nos dois, sem montar os textos: um float de 64 páginas
/// repete todas as posições em cada uma.
bool _same(List<PageContent> a, List<PageContent> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].start != b[i].start || a[i].clip != b[i].clip) return false;
    String items(PageContent page) =>
        page.items.where((e) => e is! TableRegionItem).join();
    if (items(a[i]) != items(b[i])) return false;
    final p = a[i].positions;
    final q = b[i].positions;
    if (p.length != q.length) return false;
    for (var k = 0; k < p.length; k++) {
      if (p[k].rect != q[k].rect ||
          p[k].node != q[k].node ||
          p[k].start != q[k].start ||
          p[k].end != q[k].end ||
          p[k].paragraph != q[k].paragraph) {
        return false;
      }
    }
  }
  return true;
}

/// As páginas de [body] iguais às da mesma tabela sem região; devolve as
/// com região (ao menos uma).
List<PageContent> _checked(
  String body, {
  String css = _css,
  double width = 160,
  double height = 200,
}) {
  final pages = _pages(body, css: css, width: width, height: height);
  final plain = _pages(
    body,
    css: css,
    width: width,
    height: height,
    regions: false,
  );
  expect(plain.expand(_regions), isEmpty, reason: 'referência sem região');
  expect(_rest(pages), _rest(plain));
  expect(pages.expand(_regions), isNotEmpty);
  for (final page in pages) {
    for (final r in _regions(page)) {
      expect(r.rect.height, greaterThan(0));
      expect(r.rect.top, greaterThanOrEqualTo(page.clip.top));
      expect(r.rect.bottom, lessThanOrEqualTo(page.clip.bottom));
      expect(r.rect.left, greaterThanOrEqualTo(page.clip.left));
      expect(r.rect.right, lessThanOrEqualTo(page.clip.right));
    }
  }
  return pages;
}

/// A parte de [rect] que a página mostra; `null` se nenhuma.
LayoutRect? _shown(LayoutRect rect, PageContent page) {
  final left = math.max(rect.left, page.clip.left);
  final top = math.max(rect.top, page.clip.top);
  final right = math.min(rect.right, page.clip.right);
  final bottom = math.min(rect.bottom, page.clip.bottom);
  if (right - left <= 0.02 || bottom - top <= 0.02) return null;
  return LayoutRect(left, top, right - left, bottom - top);
}

/// O que aparece em [page] da tabela [node]: a caixa dela, as de dentro e o
/// texto (um float cortado repete as posições das outras páginas).
List<LayoutRect> _inkOf(DocumentTree tree, int node, PageContent page) {
  bool inside(int n) {
    for (; n >= 0; n = tree.parentOf(n)) {
      if (n == node) return true;
    }
    return false;
  }

  return [
    for (final item in page.items)
      if (item is BoxDecorationItem && inside(item.node))
        ?_shown(item.rect, page),
    for (final p in page.positions)
      if (tree.kindOf(p.node) == NodeKind.text &&
          p.end > p.start &&
          spanShownOnPage(p, page) &&
          inside(p.node))
        ?_shown(p.rect, page),
  ];
}

/// A tabela-alvo tem uma região em cada página em que algo dela aparece, em
/// volta de tudo, e nenhuma nas outras; com a caixa da própria tabela à
/// vista, os lados são os da caixa.
void _covers(
  String body, {
  String css = _css,
  double width = 160,
  double height = 200,
}) {
  final tree = chapter(body.replaceAll('ROLE', ''), css: css).document.tree;
  final pages = _pages(body, css: css, width: width, height: height);
  final nodes = {for (final p in pages) ..._regions(p).map((r) => r.node)};
  for (final node in nodes) {
    for (final (i, page) in pages.indexed) {
      final where = 'página $i, nó $node';
      final ink = _inkOf(tree, node, page);
      final own = _regions(page).where((r) => r.node == node).toList();
      expect(own, hasLength(ink.isEmpty ? 0 : 1), reason: where);
      if (own.isEmpty) continue;
      final region = own.single.rect;
      for (final r in ink) {
        expect(region.left, lessThanOrEqualTo(r.left + 0.01), reason: where);
        expect(region.top, lessThanOrEqualTo(r.top + 0.01), reason: where);
        expect(
          region.right,
          greaterThanOrEqualTo(r.right - 0.01),
          reason: where,
        );
        expect(
          region.bottom,
          greaterThanOrEqualTo(r.bottom - 0.01),
          reason: where,
        );
      }
      for (final item in page.items) {
        if (item is! BoxDecorationItem || item.node != node) continue;
        final box = _shown(item.rect, page);
        if (box == null) continue;
        expect(region.left, closeTo(box.left, 0.01), reason: where);
        expect(region.right, closeTo(box.right, 0.01), reason: where);
      }
    }
  }
}

void main() {
  group('uma página', () {
    test('sem borda: a região é a caixa da tabela, com nó e larguras', () {
      final body = '<p>antes</p>${_table('a')}';
      final tree = chapter(body, css: _css).document.tree;
      final region = _regions(_checked(body, height: 576).single).single;
      expect(tree.localNameOf(region.node), 'table');
      expect(region.rect.left, 0);
      expect(region.rect.top, _line);
      expect(region.rect.width, closeTo(160, 0.01));
      expect(region.naturalWidth, 40 * 5 * 8 - 8 + 8);
      expect(region.squeezed, isFalse);
    });

    test('espremida', () {
      final body = _table('a' * 30);
      expect(
        _regions(_checked(body, height: 576).single).single.squeezed,
        isTrue,
      );
    });

    test('a região vem antes dos itens da tabela', () {
      final items = _checked(
        '<p>antes</p>${_table('a', style: 'border:1px solid')}',
        height: 576,
      ).single.items;
      final at = items.indexWhere((i) => i is TableRegionItem);
      expect(items.sublist(0, at), everyElement(isA<TextLinesItem>()));
      expect(items[at + 1], isA<BoxDecorationItem>());
    });

    test('com margem: só a caixa, sem a margem', () {
      final region = _regions(
        _checked(
          _table('a', style: 'margin:30px 10px 0 20px'),
          height: 576,
        ).single,
      ).single;
      expect(region.rect.left, 20);
      expect(region.rect.top, 30);
      expect(region.rect.right, closeTo(150, 0.01));
    });

    test('a legenda faz parte da região, em cima e embaixo', () {
      const caption = '<caption>legenda</caption>';
      for (final side in ['top', 'bottom']) {
        final body = _table('a', caption: caption, style: 'caption-side:$side');
        final page = _checked(body, height: 576).single;
        final region = _regions(page).single;
        final without = _regions(_checked(_table('a'), height: 576).single)
            .single;
        expect(region.rect.top, 0, reason: side);
        expect(
          region.rect.height,
          closeTo(without.rect.height + _line, 0.01),
          reason: side,
        );
        expect(region.naturalWidth, without.naturalWidth, reason: side);
      }
      _covers(_table('a', caption: caption));
    });

    test('a que passa da direita da página: só a parte dentro dela', () {
      // A margem negativa alarga a tabela em linha para 190 px.
      const style = 'display:inline-table;border:2px solid;margin-left:-30px';
      final body = '<p>${_table('a', style: style)}</p>';
      final page = _checked(body, height: 576).single;
      final box = page.items.whereType<BoxDecorationItem>().first.rect;
      expect(box.right, closeTo(190, 0.01));
      final region = _regions(page).single.rect;
      expect((region.left, region.right), (0, 160));
      _covers(body, height: 576);
    });

    test('num float e numa linha de texto', () {
      for (final style in ['float:right;width:100px', 'display:inline-table']) {
        final body = '<p>${_words(3)}</p>${_table('a', style: style)}';
        _checked(body, height: 900);
        _covers(body, height: 900);
      }
    });

    test('tabela que não vale ampliar não grava região', () {
      for (final body in [
        _cell(_words(40)),
        '<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr>'
            '</table>',
      ]) {
        expect(_pages(body).expand(_regions), isEmpty);
      }
    });

    test('aninhada: cada alvo tem a sua, a de fora primeiro', () {
      final body = _table(_table('a'));
      final tree = chapter(
        body.replaceAll('ROLE', ''),
        css: _css,
      ).document.tree;
      final regions = _regions(_checked(body, height: 3000).single);
      expect(regions, hasLength(2));
      expect(regions[0].node, lessThan(regions[1].node));
      expect(tree.localNameOf(regions[1].node), 'table');
      expect(regions[1].rect.top, greaterThanOrEqualTo(regions[0].rect.top));
      expect(regions[1].rect.bottom, lessThanOrEqualTo(regions[0].rect.bottom));
    });

    test('a de diagramação em volta não esconde a de dados', () {
      expect(
        _regions(_checked(_cell(_table('a')), height: 900).single),
        hasLength(1),
      );
    });
  });

  group('partida entre páginas', () {
    test('uma região por página, com a parte dela', () {
      final body = '<p>antes</p>${_table(_words(60))}<p>depois</p>';
      final pages = _checked(body);
      expect(pages.length, greaterThan(3));
      _covers(body);
      // A primeira só tem o texto de antes; a última, o de depois.
      expect([for (final p in pages) _regions(p).length], [0, 1, 1, 1, 0]);
    });

    test('a célula em três páginas tem a região da tabela de dentro nas '
        'três', () {
      final body = _cell('<p>antes</p>${_table(_words(40))}<p>depois</p>');
      final pages = _checked(body);
      expect(pages.length, greaterThanOrEqualTo(3));
      _covers(body);
      // A última só tem o texto de depois.
      expect([for (final p in pages) _regions(p).length], [1, 1, 1, 0]);
      // Começa abaixo do texto de antes e continua no topo das seguintes.
      expect(_regions(pages.first).single.rect.top, closeTo(_line, 0.01));
      expect(_regions(pages[1]).single.rect.top, closeTo(0, 0.01));
    });

    test('a tabela de dentro que cabe segue inteira na página dela', () {
      final body = _cell('${_words(60)}${_table('a')}${_words(60)}');
      final pages = _checked(body, height: 400);
      expect(pages.length, greaterThan(1));
      expect(pages.expand(_regions), hasLength(1));
      _covers(body, height: 400);
    });

    test('na segunda coluna da célula alta, com borda e uma linha alta: a '
        'região acompanha a caixa em todas as páginas', () {
      final inner =
          '<table ROLE style="border:2px solid;margin-left:30px">'
          '<tr style="height:700px"><td>a</td><td>b</td></tr>'
          '<tr><td>${_words(40)}</td><td>c</td></tr></table>';
      final body =
          '<table><tr><td style="width:60px">x</td><td>$inner</td></tr>'
          '</table>';
      final pages = _checked(body, width: 260);
      _covers(body, width: 260);
      final regions = pages.expand(_regions).toList();
      expect(regions.length, greaterThan(4));
      expect({for (final r in regions) r.rect.left}, hasLength(1));
      expect(regions.first.rect.left, greaterThan(80));
      // Uma página só com a caixa, sem texto, tem a região.
      expect(
        pages.where((p) => p.positions.isEmpty).expand(_regions),
        isNotEmpty,
      );
    });

    test('uma linha vazia no pé da página não leva a região para ela', () {
      final body = _cell(
        '<p>${_words(24)}</p><table ROLE>'
        '<tr style="height:75px"><td></td><td></td></tr>'
        '<tr><td>${_words(60)}</td><td>c</td></tr></table>',
      );
      final pages = _checked(body);
      expect(_regions(pages.first), isEmpty);
      expect(_regions(pages[1]), hasLength(1));
      _covers(body);
    });

    test('float alto', () {
      for (final outer in [
        (String s) => '<div style="float:left;width:100px">$s</div>x',
        (String s) => _cell('<div style="float:left;width:100px">$s</div>x'),
      ]) {
        final body = outer('<p>antes</p>${_table(_words(40))}');
        expect(_checked(body).length, greaterThan(2));
        _covers(body);
      }
    });

    test('aninhada dentro de aninhada', () {
      final body = _table(_cell(_table(_words(40))));
      _checked(body);
      _covers(body);
    });

    test('tabela em inline-block e inline-table partidos no fluxo', () {
      for (final body in [
        '<p><span style="display:inline-block;width:150px">${_words(30)}'
            '<br/>${_table('a')}</span></p>',
        '<p>${_table(_words(40), style: 'display:inline-table')}</p>',
      ]) {
        final pages = _checked(body);
        expect(pages.length, greaterThan(1));
        _covers(body);
      }
    });

    test('um vão sem nada na tabela em linha não vira conteúdo da página', () {
      for (final align in ['top', 'bottom']) {
        final body =
            '<p>x</p><p><table ROLE style="display:inline-table">'
            '<tr style="height:900px"><td style="vertical-align:$align">a</td>'
            '<td style="vertical-align:$align">b</td></tr>'
            '<tr><td>${_words(40)}</td><td>c</td></tr></table></p>';
        _checked(body);
        _covers(body);
      }
    });

    test('pedaços de outro tamanho dão as mesmas regiões', () {
      final body = _cell('<p>antes</p>${_table(_words(90))}<p>depois</p>');
      List<String> regions(int chunk) => [
        for (final (i, p) in _pages(body, chunk: chunk).indexed)
          for (final r in _regions(p))
            '$i ${r.node} ${r.rect.top.toStringAsFixed(2)} '
                '${r.rect.bottom.toStringAsFixed(2)}',
      ];
      expect(regions(37), regions(6000));
      expect(regions(300), regions(6000));
    });
  });

  test('tabela sem nada a mostrar: mesmas páginas de antes', () {
    // Espremida só pelo padding, sem borda, fundo nem texto.
    const empty =
        '<table ROLE><tr><td></td><td></td></tr><tr><td></td><td></td></tr>'
        '</table>';
    for (final around in [
      empty,
      '<div style="float:left">$empty</div>',
      '<table ROLE style="float:left"><tr><td></td><td></td></tr>'
          '<tr><td></td><td></td></tr></table>',
    ]) {
      final body = '<p>a</p>$around<p style="break-before:page">b</p>';
      const css = '$_css td{padding:150px 90px}';
      expect(
        _rest(_pages(body, css: css)),
        _rest(_pages(body, css: css, regions: false)),
      );
    }
  });

  test('a imagem leva o elemento dela', () {
    const body =
        '<p>a <img src="i.png" alt="x"/></p><img src="i.png" '
        'style="display:block"/><table><tr><td><img src="i.png"/></td></tr>'
        '</table>';
    final tree = chapter(body, css: _css).document.tree;
    final images = [
      for (final p in _pages(body)) ...p.items.whereType<ImageItem>(),
    ];
    expect(images, hasLength(3));
    expect({for (final i in images) i.node}, hasLength(3));
    expect({for (final i in images) tree.localNameOf(i.node)}, {'img'});
  });

  group('rolagem', () {
    test(
      'tabela que cruza faixas: os retângulos somam a altura dela',
      () async {
        final body = '<p>${_words(12)}</p>${_table(_words(20))}<p>fim</p>';
        final whole = _regions(_pages(body, height: 5000).single).single;
        final (_, strips) = await _strips(body);
        final parts = strips.expand(_regions).toList();
        expect(parts.length, greaterThan(1));
        expect({for (final r in parts) r.node}, {whole.node});
        expect(
          parts.fold(0.0, (h, r) => h + r.rect.height),
          closeTo(whole.rect.height, 0.05),
        );
        for (final strip in strips) {
          for (final r in _regions(strip)) {
            expect(r.rect.top, greaterThanOrEqualTo(0));
            expect(r.rect.bottom, lessThanOrEqualTo(strip.clip.bottom + 0.01));
            expect(r.naturalWidth, whole.naturalWidth);
          }
        }
        final (_, plain) = await _strips(body, regions: false);
        expect(_rest(strips), _rest(plain));
        expect(plain.expand(_regions), isEmpty);
      },
    );

    test('a imagem que cruza faixas mantém o nó', () async {
      final (c, strips) = await _strips(
        '<p>${_words(48)}</p><img src="i.png" style="display:block;'
        'width:100px;height:90px"/>',
      );
      final images = [
        for (final s in strips) ...s.items.whereType<ImageItem>(),
      ];
      expect(images, hasLength(2));
      for (final i in images) {
        expect(c.document.tree.localNameOf(i.node), 'img');
      }
    });
  });

  test('fuzz: a região não muda página, item nem posição', () {
    var regions = 0;
    for (var seed = 0; seed < 150; seed++) {
      final rnd = math.Random(seed);
      String table(int depth) => _randomTable(rnd, depth);
      final body = [
        for (var i = 0; i < 1 + rnd.nextInt(3); i++)
          switch (rnd.nextInt(6)) {
            0 => '<p>${_words(rnd.nextInt(30))}</p>',
            1 => _cell('<p>${_words(rnd.nextInt(30))}</p>${table(1)}'),
            2 =>
              '<div style="float:left;width:${60 + rnd.nextInt(80)}px">'
                  '${table(1)}</div>',
            3 =>
              '<p><span style="display:inline-block">'
                  '${table(1)}</span></p>',
            _ => table(0),
          },
      ].join();
      final height = const [100.0, 200.0, 333.0][rnd.nextInt(3)];
      final a = _pages(body, height: height);
      final b = _pages(body, height: height, regions: false);
      if (!_same(a, b)) {
        fail('[$seed, $height] a região mudou o layout :: $body');
      }
      for (final page in a) {
        final own = _regions(page);
        regions += own.length;
        expect({for (final r in own) r.node}, hasLength(own.length));
      }
    }
    expect(regions, greaterThan(200), reason: 'controle do gerador');
  });
}

String _randomTable(math.Random rnd, int depth) {
  final cols = 2 + rnd.nextInt(2);
  final style = [
    if (rnd.nextInt(3) == 0) 'border:2px solid',
    if (rnd.nextInt(3) == 0) 'border-collapse:collapse',
    if (rnd.nextInt(4) == 0) 'border-spacing:${rnd.nextInt(30)}px',
    if (rnd.nextInt(4) == 0) 'margin:${rnd.nextInt(30)}px 0',
    if (rnd.nextInt(6) == 0) 'display:inline-table',
    if (rnd.nextInt(6) == 0) 'float:right',
  ].join(';');
  final b = StringBuffer('<table ROLE style="$style">');
  if (rnd.nextInt(4) == 0) b.write('<caption>${_words(5)}</caption>');
  for (var r = 0; r < 2 + rnd.nextInt(3); r++) {
    b.write('<tr>');
    for (var c = 0; c < cols; c++) {
      final cell = [
        if (rnd.nextInt(5) == 0) 'height:${rnd.nextInt(500)}px',
        if (rnd.nextInt(5) == 0) 'width:${rnd.nextInt(90)}px',
        if (rnd.nextInt(5) == 0) 'padding:${rnd.nextInt(40)}px',
        if (rnd.nextInt(4) == 0) 'border:1px solid',
        'vertical-align:${rnd.nextBool() ? 'top' : 'bottom'}',
      ].join(';');
      b.write(
        '<td style="$cell">'
        '${switch (rnd.nextInt(depth < 3 ? 6 : 4)) {
          0 => '',
          1 => 'a',
          2 => _words(1 + rnd.nextInt(8)),
          3 => _words(rnd.nextInt(60)),
          4 => '<div style="float:left;width:60px">${_words(rnd.nextInt(30))}</div>${_randomTable(rnd, depth + 1)}',
          _ => _randomTable(rnd, depth + 1),
        }}</td>',
      );
    }
    b.write('</tr>');
  }
  b.write('</table>');
  return b.toString();
}
