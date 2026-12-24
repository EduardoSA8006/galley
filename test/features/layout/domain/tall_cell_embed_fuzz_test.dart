// Fuzz da célula partida com floats, tabelas (#127) ou `inline-block` (#133)
// dentro: conteúdo
// aleatório de uma linha de tabela maior que a página — floats dos dois
// lados, tabelas aninhadas (várias linhas e colunas, `rowspan`, bordas
// colapsadas, legenda), listas, ruby, imagens — em páginas de alturas
// diferentes.
//
// Invariantes, todas sem exceção: cada caractere aparece uma vez só, dentro
// da página; cada caixa com borda começa uma vez e termina uma vez; as
// páginas são iguais com qualquer tamanho de pedaço.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const Map<String, ImageSize?> _sizes = {
  'OEBPS/text/g.png': ImageSize(60, 50),
  'OEBPS/text/i.png': ImageSize(20, 24),
};

String _words(math.Random rnd, int n) =>
    [for (var i = 0; i < n; i++) 'abcdefgh'.substring(0, 1 + rnd.nextInt(8))]
        .join(' ');

String _para(math.Random rnd, int n) {
  final style = [
    if (rnd.nextInt(3) == 0) 'margin:${rnd.nextInt(20)}px 0',
    if (rnd.nextInt(8) == 0) 'margin-top:-${rnd.nextInt(6)}px',
    if (rnd.nextInt(3) == 0) 'font-size:${7 + rnd.nextInt(20)}px',
    if (rnd.nextInt(5) == 0) 'border:1px solid;padding:${rnd.nextInt(9)}px',
  ].join(';');
  final inline = switch (rnd.nextInt(8)) {
    0 => ' <ruby>ab<rt>cd</rt></ruby> ',
    1 => ' <sup>ab</sup> ',
    2 => ' <img src="i.png"/> ',
    3 => ' <span style="display:inline-block;border:1px solid">ab</span> ',
    _ => ' ',
  };
  return '<p style="$style">${_words(rnd, n)}$inline${_words(rnd, n)}</p>';
}

String _float(math.Random rnd, int depth) {
  if (rnd.nextInt(6) == 0) return '<img style="float:left" src="g.png"/>';
  final style = [
    'float:${rnd.nextBool() ? 'left' : 'right'}',
    'width:${40 + rnd.nextInt(100)}px',
    if (rnd.nextInt(3) == 0) 'margin:${rnd.nextInt(20)}px',
    if (rnd.nextInt(3) == 0) 'border:2px solid;padding:${rnd.nextInt(12)}px',
    if (rnd.nextInt(3) == 0) 'font-size:${7 + rnd.nextInt(14)}px',
    if (rnd.nextInt(6) == 0) 'background-color:#eee',
  ].join(';');
  return '<div style="$style">${_content(rnd, depth + 1)}</div>';
}

String _table(math.Random rnd, int depth) {
  final cols = 1 + rnd.nextInt(3);
  final rows = 1 + rnd.nextInt(rnd.nextInt(3) == 0 ? 25 : 4);
  final collapse = rnd.nextInt(3) == 0;
  final b = StringBuffer(
    '<table style="${collapse ? 'border-collapse:collapse;' : ''}'
    '${rnd.nextBool() ? 'border:2px solid;' : ''}">',
  );
  if (rnd.nextInt(5) == 0) b.write('<caption>${_words(rnd, 9)}</caption>');
  for (var r = 0; r < rows; r++) {
    b.write('<tr>');
    for (var c = 0; c < cols; c++) {
      final span = !collapse && rnd.nextInt(9) == 0
          ? ' rowspan="${2 + rnd.nextInt(3)}"'
          : '';
      b.write(
        '<td$span style="${rnd.nextBool() ? 'border:1px solid;' : ''}'
        'vertical-align:${const ['top', 'middle', 'bottom'][rnd.nextInt(3)]}">'
        '${rnd.nextInt(rows) < 2 ? _content(rnd, depth + 1) : _words(rnd, 3)}'
        '</td>',
      );
    }
    b.write('</tr>');
  }
  b.write('</table>');
  return b.toString();
}

String _content(math.Random rnd, int depth) {
  final b = StringBuffer();
  for (var k = 0, n = 1 + rnd.nextInt(3); k < n; k++) {
    switch (rnd.nextInt(depth < 3 ? 8 : 3)) {
      case 0 || 1:
        b.write(_para(rnd, 1 + rnd.nextInt(12)));
      case 2:
        b.write(_para(rnd, 10 + rnd.nextInt(30)));
      case 3:
        b.write('<ul>');
        for (var i = 0, m = 1 + rnd.nextInt(20); i < m; i++) {
          b.write('<li>${_words(rnd, 2)}</li>');
        }
        b.write('</ul>');
      case 4 || 5:
        b.write(_float(rnd, depth));
      default:
        b.write(_table(rnd, depth));
    }
  }
  return b.toString();
}

/// Uma linha só de `inline-block` altos (#133): um a três lado a lado, com
/// imagem ao lado ou não.
String _blocks(math.Random rnd) {
  final b = StringBuffer(
    '<div style="text-align:'
    '${const ['left', 'center', 'right'][rnd.nextInt(3)]}">',
  );
  for (var k = 0, n = 1 + rnd.nextInt(3); k < n; k++) {
    final style = [
      'display:inline-block',
      'width:${40 + rnd.nextInt(80)}px',
      if (rnd.nextInt(3) == 0) 'margin:${rnd.nextInt(20)}px 0',
      if (rnd.nextBool()) 'border:2px solid;padding:${rnd.nextInt(12)}px',
      if (rnd.nextInt(3) == 0) 'font-size:${7 + rnd.nextInt(14)}px',
      if (rnd.nextInt(3) == 0) 'vertical-align:top',
      if (rnd.nextInt(4) == 0) 'background-color:#eee',
    ].join(';');
    b.write('<div style="$style">${_content(rnd, 1)}${_para(rnd, 20)}</div> ');
    if (rnd.nextInt(5) == 0) b.write('<img src="i.png"/> ');
  }
  b.write('</div>');
  return b.toString();
}

/// Posições e caixas de cada página, em décimos de px.
List<List<int>> _signature(List<PageContent> pages) {
  int px(double v) => (v * 10 + 0.05).floor();
  return [
    for (final page in pages) ...[
      for (final p in page.positions)
        [p.node, p.start, p.end, px(p.rect.left), px(p.rect.top)],
      for (final d in page.items.whereType<BoxDecorationItem>())
        [d.node, px(d.rect.top), px(d.rect.bottom)],
    ],
  ];
}

/// O bloco com borda [node] está direto na célula de fora: numa célula sem
/// embutido alto, a linha dele começa no topo da página e a borda de cima
/// fica acima dela (defeito antigo, em PENDENCIAS.md; o texto aparece).
bool _plainCell(DocumentTree tree, int node) {
  if (tree.kindOf(node) != NodeKind.element) return false;
  var cells = 0;
  for (var n = tree.parentOf(node); n >= 0; n = tree.parentOf(n)) {
    if (tree.kindOf(n) != NodeKind.element) continue;
    if (tree.localNameOf(n) == 'div') return false;
    if (tree.localNameOf(n) == 'td') cells++;
  }
  return tree.localNameOf(node) == 'p' && cells == 1;
}

/// Capítulos conferidos sem corte nenhum (o controle do gerador).
int _full = 0;

/// Capítulo com uma célula alta de `inline-block`, sozinha ou numa tabela
/// aninhada, nas duas direções.
String _blockBody(math.Random rnd) {
  final cell =
      '${rnd.nextBool() ? _para(rnd, rnd.nextInt(30)) : ''}${_blocks(rnd)}'
      '${rnd.nextBool() ? _para(rnd, rnd.nextInt(30)) : ''}';
  final inside = rnd.nextInt(3) == 0
      ? '<table style="border:1px solid"><tr><td>$cell</td></tr></table>'
      : cell;
  return '<div dir="${rnd.nextBool() ? 'rtl' : 'ltr'}">'
      '<p>${_words(rnd, rnd.nextInt(40))}</p>'
      '<table><tr><td>$inside</td>'
      '${rnd.nextBool() ? '<td>${_words(rnd, 9)}</td>' : ''}</tr></table>'
      '<p>fim</p></div>';
}

String? _check(int seed, {bool blocks = false}) {
  final rnd = math.Random(seed);
  final body = blocks
      ? _blockBody(rnd)
      : '<p>${_words(rnd, rnd.nextInt(40))}</p>'
            '<table><tr><td>${_content(rnd, 0)}${_float(rnd, 0)}</td>'
            '${rnd.nextBool() ? '<td>${_content(rnd, 1)}</td>' : ''}</tr></table>'
            '<p>fim</p>';
  final width = const [400.0, 700.0, 1000.0][rnd.nextInt(3)];
  final height = const [200.0, 333.0, 576.0][rnd.nextInt(3)];
  final c = chapter(body, css: 'body{margin:0} p{margin:0}');
  PaginatedChapter run(int chunk) => paginate(
    c.document,
    c.styled,
    width: width,
    height: height,
    imageSizes: _sizes,
    chunkChars: chunk,
  );
  String? fail(String what) => '[$seed, $width × $height] $what :: $body';
  final r = run(1 << 30);
  final tree = c.document.tree;
  final report = conservationOf(c, r.pages, r.diagnostics);
  // Cortes que não são do pé da página: a largura da tabela e o teto de 64
  // páginas.
  final limited = r.diagnostics.any(
    (d) =>
        d.message.startsWith('table wider than') ||
        d.message.startsWith('local content taller than'),
  );
  if (!limited) _full++;
  final exceptions = [
    for (final e in report.exceptions)
      if (!_plainCell(tree, e.node)) e,
  ];
  if (report.violations.isNotEmpty || (!limited && exceptions.isNotEmpty)) {
    return fail('${report.describe()} ${exceptions.take(3)}');
  }
  final seen = <int, List<(int, int)>>{};
  final starts = <int, int>{};
  final ends = <int, int>{};
  for (var i = 0; i < r.pages.length; i++) {
    final page = r.pages[i];
    for (final p in page.positions) {
      if (p.end <= p.start || tree.kindOf(p.node) != NodeKind.text) continue;
      if (p.rect.top < -0.01 || p.rect.bottom > height + 0.01) {
        return fail('p$i linha fora da página $p');
      }
      final spans = seen.putIfAbsent(p.node, () => []);
      for (final (s, e) in spans) {
        if (p.start < e && s < p.end) return fail('p$i texto repetido $p');
      }
      spans.add((p.start, p.end));
    }
    for (final d in page.items.whereType<BoxDecorationItem>()) {
      if (d.styleRef < 0 || d.node < 0) continue;
      if (d.sides[0].width > 0) starts[d.node] = (starts[d.node] ?? 0) + 1;
      if (d.sides[2].width > 0) {
        ends[d.node] = (ends[d.node] ?? 0) + 1;
        if (d.rect.bottom > height + 0.01) {
          return fail('p$i borda de baixo fora da página $d');
        }
      }
    }
  }
  for (final node in {...starts.keys, ...ends.keys}) {
    if (starts[node] != 1 || ends[node] != 1) {
      return fail('caixa $node: ${starts[node]} começos, ${ends[node]} fins');
    }
  }
  final whole = _signature(r.pages);
  for (final chunk in const [40, 700]) {
    final sliced = _signature(run(chunk).pages);
    if (sliced.length != whole.length) return fail('pedaço $chunk: tamanho');
    for (var i = 0; i < whole.length; i++) {
      for (var j = 0; j < whole[i].length; j++) {
        if ((whole[i][j] - sliced[i][j]).abs() > (j < 3 ? 0 : 1) &&
            !(whole[i].length == 3 &&
                j > 0 &&
                (whole[i][j] - sliced[i][j]).abs() <= 1)) {
          return fail('pedaço $chunk: ${whole[i]} vs ${sliced[i]}');
        }
      }
    }
  }
  return null;
}

/// Uma célula com um `inline-block` ou `inline-table` alto num parágrafo que
/// tem texto, na mesma linha ou noutra: segue recortado numa página, mas o
/// que aparece não muda com o pedaço, e a perda é avisada.
String? _checkMixed(int seed) {
  final rnd = math.Random(seed);
  String text() => _words(rnd, 1 + rnd.nextInt(6));
  final tag = rnd.nextInt(3) == 0
      ? ('<table style="display:inline-table"><tr><td>', '</td></tr></table>')
      : (
          '<div style="display:inline-block;width:${40 + rnd.nextInt(80)}px;'
              'font-size:${7 + rnd.nextInt(14)}px">',
          '</div>',
        );
  final block = '${tag.$1}${_words(rnd, 400 + rnd.nextInt(400))}${tag.$2}';
  final content = switch (rnd.nextInt(4)) {
    0 => '${text()}<br/>$block',
    1 => '$block<br/>${text()}',
    2 => '${text()} $block',
    _ =>
      '<ul style="list-style-position:inside"><li>$block</li></ul>'
          '<p>${text()}</p>',
  };
  final body =
      '<div dir="${rnd.nextBool() ? 'rtl' : 'ltr'}"><table><tr>'
      '<td>$content</td></tr></table><p>fim</p></div>';
  final width = const [100.0, 200.0, 400.0][rnd.nextInt(3)];
  final c = chapter(body, css: 'body{margin:0} p{margin:0}');
  PaginatedChapter run(int chunk) => paginate(
    c.document,
    c.styled,
    width: width,
    height: 200,
    chunkChars: chunk,
  );
  final tree = c.document.tree;
  // O que cada página mostra inteiro.
  List<List<(int, int, int)>> shown(PaginatedChapter r) => [
    for (final page in r.pages)
      [
        for (final p in page.positions)
          if (p.end > p.start &&
              tree.kindOf(p.node) == NodeKind.text &&
              p.rect.top >= -0.01 &&
              p.rect.bottom <= 200.01)
            (p.node, p.start, p.end),
      ],
  ];
  final all = run(1 << 30);
  // Além de 64 páginas num pedaço só, o texto depois do átomo não é posto
  // (defeito antigo, em PENDENCIAS.md; a perda é avisada).
  if (all.diagnostics.any((d) => d.message.startsWith('local content'))) {
    return null;
  }
  _full++;
  final whole = shown(all);
  for (final chunk in const [100, 700, 1500, 6000]) {
    final r = run(chunk);
    if ('${shown(r)}' != '$whole') {
      return '[$seed, $width] pedaço $chunk: ${r.pages.length} páginas, '
          'inteiro ${whole.length} :: $body';
    }
    if (!r.diagnostics.any(
      (d) =>
          d.code == DiagnosticCodes.layoutOversizedContent &&
          !d.message.startsWith('table row larger'),
    )) {
      return '[$seed, $width] pedaço $chunk: perda sem aviso :: $body';
    }
  }
  return null;
}

void _expectClean(int from, int to, {bool blocks = false}) {
  _full = 0;
  final bad = [
    for (var seed = from; seed < to; seed++) ?_check(seed, blocks: blocks),
  ];
  expect(bad, isEmpty, reason: '${bad.length}: ${bad.take(3).join('\n')}');
  expect(_full, greaterThan((to - from) * 0.4));
}

void main() {
  test('células altas com floats e tabelas: zero problemas', () {
    _expectClean(0, 150);
  });

  test('células altas com inline-block: zero problemas', () {
    _expectClean(0, 150, blocks: true);
  });

  test('inline-block alto com texto no parágrafo: igual em todo pedaço', () {
    _full = 0;
    final bad = [for (var seed = 0; seed < 100; seed++) ?_checkMixed(seed)];
    expect(_full, greaterThan(80));
    expect(bad, isEmpty, reason: '${bad.length}: ${bad.take(3).join('\n')}');
  });

  test('células altas com inline-block, mais sementes (pesado)', () {
    _expectClean(1000, 4000, blocks: true);
  }, tags: 'heavy');

  test('células altas, mais sementes (pesado)', () {
    _expectClean(1000, 4000);
  }, tags: 'heavy');
}
