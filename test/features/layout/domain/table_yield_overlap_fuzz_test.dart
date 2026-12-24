// O padding que uma tabela apertada cede não pode pôr texto sobre texto nem
// fora da página: cada tabela aleatória é medida com a regra e sem ela, e a
// regra não pode piorar nenhuma das duas contas. As mesmas tabelas com `%` nas
// células também não podem ficar piores do que sem ele.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const double _width = 340;

typedef _Rect = ({double l, double t, double r, double b});

/// Os pedaços de [line] fora de [holes], as caixas em linha: o que há nelas
/// tem retângulo próprio.
Iterable<_Rect> _pieces(_Rect line, Iterable<LayoutRect> holes) sync* {
  final inside = [
    for (final h in holes)
      if (min(line.b, h.bottom) - max(line.t, h.top) > 0) h,
  ]..sort((a, b) => a.left.compareTo(b.left));
  var l = line.l;
  for (final h in inside) {
    if (h.left > l) yield (l: l, t: line.t, r: min(h.left, line.r), b: line.b);
    l = max(l, h.right);
  }
  if (line.r > l) yield (l: l, t: line.t, r: line.r, b: line.b);
}

/// Linhas de texto, imagens e marcadores de lista de [page].
List<_Rect> _rects(PageContent page) => [
  for (final item in page.items)
    if (item is TextLinesItem)
      for (var k = item.firstLine; k < item.firstLine + item.lineCount; k++)
        ...() {
          final line = page.paragraphs[item.paragraph].lineAt(k);
          final l = item.dx + line.left;
          final t = item.dy + line.top;
          return _pieces(
            (l: l, t: t, r: l + line.width, b: t + line.height),
            [
              for (final h
                  in page.paragraphs[item.paragraph].paintedPlaceholderBoxes)
                h.translate(item.dx, item.dy),
            ],
          );
        }()
    else if (item is ImageItem)
      (
        l: item.rect.left,
        t: item.rect.top,
        r: item.rect.right,
        b: item.rect.bottom,
      )
    else if (item is ListMarkerItem)
      (
        l: item.x,
        t: item.baseline - 10,
        r: item.x + 8.0 * item.text.length,
        b: item.baseline,
      ),
];

/// Pares de textos sobrepostos e textos fora da página.
({int over, int outside}) _faults(PaginatedChapter chapter) {
  var over = 0;
  var outside = 0;
  for (final page in chapter.pages) {
    final rects = _rects(page);
    for (var i = 0; i < rects.length; i++) {
      final a = rects[i];
      if (a.r > _width + 0.5 || a.l < -0.5) outside++;
      for (var j = i + 1; j < rects.length; j++) {
        final b = rects[j];
        if (min(a.r, b.r) - max(a.l, b.l) > 0.6 &&
            min(a.b, b.b) - max(a.t, b.t) > 1) {
          over++;
        }
      }
    }
  }
  return (over: over, outside: outside);
}

/// Onde começam os textos da primeira página.
String _left(PaginatedChapter chapter) =>
    _rects(chapter.pages.first).map((r) => r.l.toStringAsFixed(1)).join(' ');

PaginatedChapter _run(String body, {required bool yields}) {
  TableLayouter.debugYieldsPadding = yields;
  try {
    final c = chapter(body, css: 'body{margin:0} p{margin:0}');
    return paginate(c.document, c.styled, width: _width);
  } finally {
    TableLayouter.debugYieldsPadding = true;
  }
}

/// `true` se a regra mudou a tabela; falha se ela piorou.
bool _check(String body) {
  final without = _run(body, yields: false);
  final with_ = _run(body, yields: true);
  final a = _faults(without);
  final b = _faults(with_);
  expect(
    b.over <= a.over && b.outside <= a.outside,
    isTrue,
    reason: '$a → $b\n$body',
  );
  return with_.diagnostics.any((d) => d.message.contains('side padding'));
}

/// O conteúdo de uma célula com o texto dado.
typedef _Cell = String Function(Random r, String text);

String _list(String tag, String style, String text, {String inner = ''}) =>
    '<$tag style="$style"><li>$text$inner</li></$tag>';

final Map<String, _Cell> _contents = {
  'texto': (r, t) => t,
  'ul da folha padrão': (r, t) => _list('ul', '', t),
  'ul sem margem nem padding': (r, t) => _list('ul', 'margin:0;padding:0', t),
  'ul com 1em': (r, t) => _list('ul', 'margin:0;padding:0 1em', t),
  'ol com números grandes': (r, t) =>
      '<ol start="${r.nextInt(3000)}"><li>$t</li><li>$t</li></ol>',
  'ol sem margem nem padding': (r, t) =>
      '<ol start="98" style="margin:0;padding:0"><li>$t</li><li>$t</li></ol>',
  'marcador por CSS': (r, t) =>
      '<div style="display:list-item;'
      'list-style-type:${const ['upper-roman', 'square', "'---'"][r.nextInt(3)]}'
      '">$t</div>',
  'lista aninhada': (r, t) =>
      _list('ol', 'padding:0', t, inner: _list('ul', 'padding:0 8px', t)),
  'lista em float': (r, t) =>
      '<div style="float:left">${_list('ul', 'padding:0', t)}</div>',
  'lista em tabela na célula': (r, t) =>
      '<table cellpadding="0" cellspacing="0"><tr><td>'
      '${_list('ul', 'padding:0', t)}</td></tr></table>',
  'marcador dentro': (r, t) =>
      _list('ul', 'padding:0;list-style-position:inside', t),
  'recuo pendurado em bloco': (r, t) =>
      '<p style="padding:0 2em;text-indent:-2em">$t</p>',
  'margem negativa': (r, t) => '<p style="margin:0 -${r.nextInt(20)}px">$t</p>',
  'margem negativa em %': (r, t) =>
      '<p style="margin-left:-${r.nextInt(30)}%">$t</p>',
  'espaço em linha': (r, t) => _spaced(r, t),
  'espaço em linha com recuo pendurado': (r, t) =>
      '<p style="padding:0 2em;text-indent:-2em">${_spaced(r, t)}</p>',
  'espaço em linha em lista': (r, t) =>
      _list('ol', 'margin:0;padding:0', _spaced(r, t)),
  'espaço em linha em px': (r, t) =>
      '<span style="padding-left:${r.nextInt(60)}px;'
      'margin-right:${r.nextInt(120)}px">$t</span> a',
  'espaço em linha em %': (r, t) =>
      '<span style="margin-left:${r.nextInt(60)}%;'
      'padding-right:${r.nextInt(150)}%">$t</span> a',
  'espaço em linha negativo': (r, t) =>
      'a <span style="margin:0 -${r.nextInt(50)}px 0 -${r.nextInt(40)}%;'
      'padding:0 ${r.nextInt(30)}px">$t</span> a',
  'espaço em linha aninhado': (r, t) =>
      '<b style="padding:0 ${r.nextInt(40)}px"><i style="margin:0 '
      '${r.nextInt(30)}%"><span style="padding:0 ${r.nextInt(30)}px 0 '
      '${r.nextInt(20)}%">$t</span></i></b> a',
};

/// [text] num `span` com espaço dos dois lados, às vezes dentro de outro.
String _spaced(Random r, String text) {
  final style =
      'padding:0 ${r.nextInt(40)}px;margin-left:${r.nextInt(80) - 20}px;'
      'margin-right:${r.nextInt(12)}%';
  final span = '<span style="$style">$text</span>';
  return r.nextInt(4) == 0
      ? '$text <b style="padding-left:1em">$span</b> $text'
      : span;
}

/// Só com `%` nas células: o conteúdo cuja largura não acompanha a da célula, e
/// o que parece com ele. A regra do padding não trata destes.
final Map<String, _Cell> _percentContents = {
  'width:100% com padding': (r, t) =>
      '<div style="width:100%;padding:0 12px">$t</div>',
  'width:100% com margem': (r, t) =>
      '<div style="width:100%;margin-left:16px">$t</div>',
  'width:100% com borda, à direita': (r, t) =>
      '<div style="width:100%;border-left:9px solid;text-align:right">$t</div>',
  'width:100% com padding em %': (r, t) =>
      '<div style="width:100%;padding-left:20%;text-align:right">$t</div>',
  'border-box com margem': (r, t) =>
      '<div style="width:100%;box-sizing:border-box;padding:0 9px;'
      'margin-left:9px;text-align:right">$t</div>',
  'width acima de 100%': (r, t) =>
      '<div style="width:150%;text-align:right">$t</div>',
  'width menor com padding': (r, t) =>
      '<div style="width:80%;padding-left:30px;text-align:right">$t</div>',
  'min-width acima de 100%': (r, t) =>
      '<div style="min-width:130%;text-align:right">$t</div>',
  'calc': (r, t) =>
      '<div style="width:calc(100% + 20px);text-align:right">$t</div>',
  'width em px menor que o texto': (r, t) =>
      '<div style="width:${r.nextInt(60)}px">$t</div>',
  'max-width em px': (r, t) =>
      '<div style="max-width:${r.nextInt(60)}px">$t</div>',
  'width em % simples': (r, t) => '<div style="width:60%">$t</div>',
  'width:100% simples': (r, t) => '<div style="width:100%">$t</div>',
  'tabela interna com margem': (r, t) =>
      '<table style="width:100%;margin-left:15px"><tr><td>$t</td></tr></table>',
  'tabela interna acima de 100%': (r, t) =>
      '<table style="width:140%"><tr><td>$t</td><td>$t</td></tr></table>',
  for (final (columns, width) in [(2, 100), (4, 100), (3, 60)])
    'tabela fixed de $columns colunas, $width%': (r, t) =>
        '<table style="table-layout:fixed;width:$width%"><tr>'
        '${'<td>${t.split(' ').first}</td>' * columns}</tr></table>',
  'float com padding': (r, t) =>
      '<div style="float:left;width:100%;padding:0 9px">$t</div>',
  'imagem': (r, t) =>
      '<img src="a.png" alt="x" style="width:${r.nextInt(150)}%;'
      'margin-left:${r.nextInt(12)}px"/>$t',
  'inline-block': (r, t) =>
      '<span style="display:inline-block">$t</span> ${t.split(' ').first}',
  'inline-block com margem negativa': (r, t) =>
      '<span style="display:inline-block;margin:0 -${r.nextInt(20)}px">$t'
      '</span>',
  'inline-block com lista': (r, t) =>
      '<span style="display:inline-block">'
      '${_list('ul', 'margin:0;padding:0', t)}</span>',
  'inline-block com recuo': (r, t) =>
      '<span style="display:inline-block;text-indent:-2em">$t</span>',
  'inline-block com padding': (r, t) =>
      '<span style="display:inline-block;width:100%;padding:0 12px">$t</span>',
  'lista na coluna do meio': (r, t) =>
      '<table cellpadding="0" cellspacing="0"><tr><td>$t</td><td>'
      '${_list('ul', 'margin:0;padding:0', t)}</td><td>a</td></tr></table>',
  'lista na legenda': (r, t) =>
      '<table><caption>${_list('ul', 'margin:0;padding:0', t)}</caption>'
      '<tr><td>a</td></tr></table>',
  'recuo positivo': (r, t) => '<p style="text-indent:3em">$t</p>',
  'padding em %': (r, t) => '<p style="padding:0 20%">$t</p>',
  'nowrap': (r, t) => '<span style="white-space:nowrap">$t</span>',
  'margem em % e px': (r, t) => '<p style="margin:0 10% 0 9px">$t</p>',
};

/// Os de [_percentContents] que acompanham a célula: recebem os `%`.
const _following = [
  'width em % simples',
  'width:100% simples',
  'inline-block',
  'recuo positivo',
  'padding em %',
  'nowrap',
];

const _percents = [
  '',
  '5%',
  '20%',
  '33.3%',
  '50%',
  '70%',
  '100%',
  '90px',
  '300px',
];

void _fuzz(
  _Cell content, {
  required bool rtl,
  required int tables,
  bool percent = false,
  bool yields = true,
}) {
  final r = Random(5);
  // À parte: as tabelas são as mesmas com e sem `%`.
  final p = Random(7);
  var changed = 0;
  String word() => 'abcdefghijklmnopqrst'.substring(0, 1 + r.nextInt(14));
  var yielded = 0;
  for (var n = 0; n < tables; n++) {
    final cols = 2 + r.nextInt(5);
    final rows = 1 + r.nextInt(4);
    final b = StringBuffer(
      '<table style="${r.nextInt(3) == 0 ? 'border-collapse:collapse;' : ''}'
      '${rtl ? 'direction:rtl;' : ''}">',
    );
    for (var y = 0; y < rows; y++) {
      b.write('<tr>');
      for (var c = 0; c < cols; c++) {
        final left = r.nextInt(30);
        final right = r.nextInt(30);
        final border = r.nextInt(5) == 0 ? 'border-left:1px solid;' : '';
        final span = r.nextInt(8) == 0 ? ' colspan="2"' : '';
        var text = [for (var k = 0; k <= r.nextInt(3); k++) word()].join(' ');
        if (r.nextBool()) text = content(r, text);
        b.write(
          '<td$span style="${percent ? '%${p.nextInt(_percents.length)}%' : ''}'
          'padding-left:${left}px;padding-right:${right}px;'
          '$border">$text</td>',
        );
      }
      b.write('</tr>');
    }
    b.write('</table>');
    if (!percent) {
      if (_check('$b')) yielded++;
      continue;
    }
    final mark = RegExp(r'%(\d)%(?=padding-left)');
    String widths({bool percent = true, bool pixels = true}) =>
        '$b'.replaceAllMapped(mark, (m) {
          final w = _percents[int.parse(m[1]!)];
          return w.isEmpty || !(w.endsWith('%') ? percent : pixels)
              ? ''
              : 'width:$w;';
        });
    final plain = widths(percent: false);
    final body = widths();
    // A regra do padding não cobre aqui as larguras em px: só os `%`.
    if (yields && _check(widths(pixels: false))) yielded++;
    final before = _run(plain, yields: true);
    final after = _run(body, yields: true);
    final x = _faults(before);
    final y = _faults(after);
    expect(
      y.over <= x.over && y.outside <= x.outside,
      isTrue,
      reason: 'com %: $x → $y\n$body',
    );
    if (_left(before) != _left(after)) changed++;
  }
  // Conteúdo que sai da célula desliga os `%` em quase toda tabela.
  if (percent &&
      (identical(content, _contents['texto']) ||
          _following.any((name) => content == _percentContents[name]))) {
    expect(changed, greaterThan(tables ~/ 10));
  }
  // O caso só prova algo se a regra agiu.
  if (yields) expect(yielded, greaterThan(0));
}

void main() {
  test('número de lista sem CSS do livro: não vai para a coluna ao lado', () {
    for (final list in [
      '<ol start="10">',
      '<ol start="10" style="margin:0;padding:0">',
      '<ol start="10" style="padding-left:1em">',
      '<ul>',
    ]) {
      final cell =
          '<td>$list<li>desenvolvimento</li><li>transparência</li>'
          '</${list.substring(1, 3)}></td>';
      for (final style in ['', 'direction:rtl']) {
        for (final padding in [12, 16, 24]) {
          _check(
            '<table cellpadding="$padding" style="$style">'
            '<tr>${cell * 4}</tr><tr>${cell * 4}</tr></table>',
          );
        }
      }
    }
  });

  test('span recuado em tabela que não cabe: nada na coluna ao lado', () {
    for (final style in [
      'padding-left:3em',
      'padding:0 3em',
      'margin-left:120px',
      'margin-left:240px',
      'padding-right:200px',
      'margin-left:-2em;padding-right:2em',
    ]) {
      for (final table in ['', 'direction:rtl', 'border-collapse:collapse']) {
        for (final padding in [0, 12, 24]) {
          final cell =
              '<td><span style="$style">desenvolvimento</span> sustentável '
              '<i style="$style">hoje</i></td>';
          final body =
              '<table cellpadding="$padding" style="$table">'
              '<tr>${cell * 3}</tr><tr>${cell * 3}</tr></table>';
          final faults = _faults(_run(body, yields: true));
          expect(faults, (over: 0, outside: 0), reason: body);
        }
      }
    }
  });

  for (final MapEntry(key: name, value: content) in _percentContents.entries) {
    for (final rtl in [false, true]) {
      final title = '$name, ${rtl ? 'rtl' : 'ltr'}, só com %';
      test(
        title,
        () =>
            _fuzz(content, rtl: rtl, tables: 60, percent: true, yields: false),
      );
      test(
        '$title, mais tabelas (pesado)',
        () =>
            _fuzz(content, rtl: rtl, tables: 700, percent: true, yields: false),
        tags: 'heavy',
      );
    }
  }

  for (final MapEntry(key: name, value: content) in _contents.entries) {
    for (final rtl in [false, true]) {
      final title = '$name, ${rtl ? 'rtl' : 'ltr'}';
      test(title, () => _fuzz(content, rtl: rtl, tables: 60));
      test(
        '$title, com %',
        () => _fuzz(content, rtl: rtl, tables: 60, percent: true),
      );
      test(
        '$title, com %, mais tabelas (pesado)',
        () => _fuzz(content, rtl: rtl, tables: 700, percent: true),
        tags: 'heavy',
      );
      test(
        '$title, mais tabelas (pesado)',
        () => _fuzz(content, rtl: rtl, tables: 700),
        tags: 'heavy',
      );
    }
  }
}
