// O padding que uma tabela apertada cede não pode pôr texto sobre texto nem
// fora da página: cada tabela aleatória é medida com a regra e sem ela, e a
// regra não pode piorar nenhuma das duas contas. As mesmas tabelas com `%` nas
// células também não podem ficar piores do que sem ele.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

const double _width = 340;

typedef _Rect = ({double l, double t, double r, double b});

/// Linhas de texto e marcadores de lista de [page].
List<_Rect> _rects(PageContent page) => [
  for (final item in page.items)
    if (item is TextLinesItem)
      for (var k = item.firstLine; k < item.firstLine + item.lineCount; k++)
        () {
          final line = page.paragraphs[item.paragraph].lineAt(k);
          final l = item.dx + line.left;
          final t = item.dy + line.top;
          return (l: l, t: t, r: l + line.width, b: t + line.height);
        }()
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
};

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
    String widths({required bool all}) => '$b'.replaceAllMapped(mark, (m) {
      final w = _percents[int.parse(m[1]!)];
      return w.isEmpty || !all && w.endsWith('%') ? '' : 'width:$w;';
    });
    final plain = widths(all: false);
    final body = widths(all: true);
    // Larguras em px à parte: a regra do padding não as cobre aqui.
    if (!body.contains(RegExp(r'width:\d+px')) && _check(body)) yielded++;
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
  if (percent && identical(content, _contents['texto'])) {
    expect(changed, greaterThan(tables ~/ 6));
  }
  // O caso só prova algo se a regra agiu.
  expect(yielded, greaterThan(0));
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
