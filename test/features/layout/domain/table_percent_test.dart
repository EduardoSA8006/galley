// `%` no `width` de célula, `<col>` e `<colgroup>` no layout automático: as
// onze regras da spec 2026-12-23-galley-030-sp8-recorte-design.md, §4.
//
// As larguras esperadas foram conferidas no Chromium 158 e no Firefox 161, com
// uma fonte de 8 px por caractere; onde os dois diferem, o teste diz.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/box_tree.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/table_layout.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

/// Folha base: sem espaçamento nem padding.
const String _css =
    'body{margin:0} p{margin:0} table{border-spacing:0} td,th{padding:0}';

/// 30 caracteres: máximo de 240 px, palavra mais longa de 40.
const String _thirty = 'aaaa aaaa aaaa aaaa aaaa aaaaa';

/// Texto de [box], com um espaço entre os blocos.
String _text(TestChapter c, LayoutBox box) {
  final out = StringBuffer();
  final stack = <LayoutBox>[box];
  while (stack.isNotEmpty) {
    final b = stack.removeLast();
    if (b is BlockBox) stack.addAll(b.children.reversed);
    if (b is! InlineContentBox) continue;
    for (final s in b.segments) {
      if (s is TextSegment) {
        out.write(c.document.tree.textOf(s.node).substring(s.start, s.end));
      }
    }
  }
  return out.toString().trim();
}

/// A primeira tabela de [body], medida a 8 px por caractere e ainda sem
/// larguras; [words] recebe a palavra mais longa de cada célula, em px.
TableLayouter _measured(String body, {String css = _css, List<double>? words}) {
  final c = chapter(body, css: css);
  final stack = <LayoutBox>[c.boxes().root];
  TableBox? table;
  while (table == null) {
    final box = stack.removeLast();
    if (box is TableBox) table = box;
    if (box is BlockBox) stack.addAll(box.children.reversed);
  }
  final t = TableLayouter(
    table,
    TableStyles(c.styled, viewportWidth: 448, viewportHeight: 624),
  );
  for (var i = 0; t.needsIntrinsicWidths && i < t.cellCount; i++) {
    final text = _text(c, t.cellAt(i));
    final longest = text.split(' ').map((w) => w.length).reduce(max) * 8.0;
    words?.add(longest);
    t.setIntrinsicWidths(i, longest, text.length * 8);
  }
  return t;
}

TableLayouter _layouter(
  String body, {
  String css = _css,
  double width = 400,
  List<double>? words,
}) => _measured(body, css: css, words: words)..resolveWidths(width);

/// Larguras das colunas de [body] em [width] px.
List<double> _columns(String body, {String css = _css, double width = 400}) =>
    _layouter(body, css: css, width: width).finish().columnWidths;

/// Célula com [width] (`''` = sem largura) e [text].
String _td(String width, [String text = 'a', String attributes = '']) =>
    '<td $attributes style="${width.isEmpty ? '' : 'width:$width'}">$text</td>';

/// Tabela de 400 px, ou com o [style] dado, e as [rows].
String _table(List<String> rows, {String style = 'width:400px'}) =>
    '<table style="$style">${rows.map((r) => '<tr>$r</tr>').join()}</table>';

Matcher _near(List<double> expected) => pairwiseCompare<double, double>(
  expected,
  (a, b) => (a - b).abs() < 0.06,
  '≈',
);

void _expectColumns(String body, List<double> expected, {double width = 400}) =>
    expect(_columns(body, width: width), _near(expected), reason: body);

void main() {
  group('as regras, com a tabela de 400 px', () {
    test('1, 4 e 5: cada coluna com o seu %', () {
      _expectColumns(_table([_td('25%') + _td('75%')]), [100, 300]);
      // Vale o maior da coluna, com a célula de rowspan também.
      _expectColumns(
        _table([_td('25%', 'a', 'rowspan="2"') + _td(''), _td('50%')]),
        [400 / 3, 800 / 3],
      );
      _expectColumns(_table([_td('10%') + _td(''), _td('25%') + _td('')]), [
        100,
        300,
      ]);
    });

    test('1: <col> e <colgroup> contra a célula, o maior', () {
      String of(String columns, String cell) =>
          '<table style="width:400px">$columns'
          '<tr>${_td(cell)}${_td('')}</tr></table>';
      const col = '<col style="width:30%"/><col/>';
      _expectColumns(of(col, ''), [120, 280]);
      _expectColumns(of(col, '40%'), [160, 240]);
      _expectColumns(of(col, '20%'), [120, 280]);
      _expectColumns(of('<col width="30%"/><col/>', ''), [120, 280]);
      _expectColumns(
        '<table style="width:400px"><colgroup span="2" style="width:20%">'
        '</colgroup><tr>${_td('') * 3}</tr></table>',
        [80, 80, 240],
      );
    });

    test('1: max-width em % limita o %, e sozinho não conta', () {
      _expectColumns(_table([_td('50%;max-width:30%') + _td('')]), [120, 280]);
      _expectColumns(_table([_td('50%;max-width:60%') + _td('')]), [200, 200]);
      _expectColumns(_table([_td('auto;max-width:30%') + _td('')]), [200, 200]);
    });

    test('2: colspan reparte o que falta na proporção dos máximos', () {
      _expectColumns(
        _table([
          _td('50%', 'a', 'colspan="2"') + _td(''),
          _td('', 'aaaa aaaaa') + _td('', _thirty) + _td(''),
        ]),
        [50, 150, 200],
      );
      // Máximos zero: por igual.
      _expectColumns(_table([_td('50%', '', 'colspan="2"') + _td('')]), [
        100,
        100,
        200,
      ]);
    });

    test('2: colspan sobre colunas que já têm %', () {
      // As duas já têm: 20 e 10 ficam.
      _expectColumns(
        _table([
          _td('50%', 'a', 'colspan="2"') + _td(''),
          _td('20%') + _td('10%') + _td(''),
        ]),
        [80, 40, 280],
      );
      // Só a segunda recebe o que falta.
      _expectColumns(
        _table([
          _td('50%', 'a', 'colspan="2"') + _td(''),
          _td('20%') + _td('') + _td(''),
        ]),
        [80, 120, 200],
      );
      // Já passam: nada a repartir.
      _expectColumns(
        _table([
          _td('20%', 'a', 'colspan="2"') + _td(''),
          _td('50%') + _td('') + _td(''),
        ]),
        [200, 100, 100],
      );
    });

    test('2: colspan que se cruzam', () {
      _expectColumns(
        _table([
          _td('50%', 'a', 'colspan="2"') + _td('', 'aaaa'),
          _td('', 'aaaa') + _td('60%', 'a', 'colspan="2"'),
        ]),
        [200, 0, 200],
      );
    });

    test('3 e 6: a soma acima de 100 é cortada da primeira para a última', () {
      final row = _td('60%', 'aaaa') + _td('60%', 'aaaa') + _td('', 'aaaa');
      _expectColumns(_table([row]), [220.2, 147.8, 32]);
      // Uma coluna depois dos 100% fica como as sem %.
      _expectColumns(_table([_td('250%') + _td('40%', 'aaaa')]), [368, 32]);
    });

    test('6: não cabem os %: cada uma cresce na proporção do que falta', () {
      _expectColumns(_table([_td('50%', 'a' * 5) + _td('50%', 'a' * 35)]), [
        120,
        280,
      ]);
      _expectColumns(_table([_td('50%') + _td('50%') + _td('', 'aaaa')]), [
        184,
        184,
        32,
      ]);
    });

    test('5 e 7: as colunas sem % ficam entre o mínimo e o máximo, e com a '
        'sobra', () {
      _expectColumns(_table([_td('70%', 'aaaa') + _td('', _thirty)]), [
        280,
        120,
      ]);
      _expectColumns(_table([_td('50%') + _td('', 'aaa') + _td('')]), [
        200,
        150,
        50,
      ]);
      // Vazias e sem padding: por igual; com outra ao lado, nada.
      _expectColumns(_table([_td('50%') + _td('', '')]), [200, 200]);
      _expectColumns(_table([_td('50%') + _td('', '') + _td('')]), [
        200,
        0,
        200,
      ]);
    });

    test('7: todas com % e soma abaixo de 100: na proporção dos %', () {
      _expectColumns(_table([_td('20%') + _td('30%')]), [160, 240]);
      _expectColumns(_table([_td('20%', 'a', 'colspan="2"') + _td('30%')]), [
        80,
        80,
        240,
      ]);
    });

    test('4: a base desconta espaços, bordas e padding da tabela; o % inclui '
        'os da célula', () {
      _expectColumns(
        '<table style="width:400px;border-spacing:10px"><tr>'
        '<td style="width:25%;padding:0 5px">a</td>'
        '<td style="padding:0 5px">a</td></tr></table>',
        [92.5, 277.5],
      );
      for (final sizing in ['content-box', 'border-box']) {
        _expectColumns(
          _table([_td('25%;padding:0 5px;box-sizing:$sizing') + _td('')]),
          [100, 300],
        );
      }
      _expectColumns(
        '<table style="width:400px;border-collapse:collapse;border:4px solid">'
        '<tr><td style="width:25%;border:2px solid">a</td>'
        '<td style="border:2px solid">a</td></tr></table>',
        [99, 297],
      );
    });
  });

  group('8: tabela sem largura própria', () {
    TableLayouter of(String row, {double width = 400}) =>
        _layouter(_table([row], style: ''), width: width);

    test('cresce até cada coluna ter o seu %', () {
      final t = of(_td('50%', 'aaaa aaaaa') + _td('', 'aaaaa'));
      expect(t.finish().columnWidths, _near([80, 80]));
      expect(t.width, closeTo(160, 1e-6));
      // Pelas colunas sem %: 40 px são os 25% que sobram.
      expect(of(_td('75%') + _td('', 'aaaaa')).width, closeTo(160, 1e-6));
      expect(
        of(_td('30%', 'aaaa') + _td('30%', 'aaaa')).finish().columnWidths,
        _near([53.33, 53.33]),
      );
    });

    test('no máximo a área', () {
      expect(of(_td('100%') + _td('', 'aaaa')).width, closeTo(400, 1e-6));
      expect(of(_td('1%', 'aaaa') + _td('')).width, closeTo(400, 1e-6));
      // Soma 100 e a outra coluna vazia: nada pede mais.
      expect(of(_td('100%') + _td('', '')).width, 8);
    });

    test('nenhuma coluna fica abaixo da palavra mais longa', () {
      expect(
        of(
          _td('80%', 'aaaa') + _td('', _thirty),
          width: 200,
        ).finish().columnWidths,
        _near([160, 40]),
      );
    });
  });

  group('% ao lado de px: o % vem primeiro, e a coluna em px cede até a '
      'palavra mais longa', () {
    void at(String row, List<double> expected, {double width = 340}) =>
        _expectColumns(_table([row], style: ''), expected, width: width);
    const word = 'aaaa';

    test('duas colunas', () {
      at(_td('50%', word) + _td('300px', word), [170, 170]);
      at(_td('300px', word) + _td('50%', word), [170, 170]);
      at(_td('50%', word) + _td('300px', word), [300, 300], width: 600);
      _expectColumns(
        '<table><col style="width:50%"/><col style="width:300px"/>'
        '<tr><td>aaaa</td><td>aaaa</td></tr></table>',
        [170, 170],
        width: 340,
      );
    });

    test('três: %, px e sem largura', () {
      at(_td('30%', word) + _td('100px', word) + _td('', _thirty), [
        102,
        100,
        138,
      ]);
      at(_td('50%', word) + _td('200px', word) + _td('', _thirty), [
        170,
        130,
        40,
      ]);
    });

    test('duas em px cedem na proporção do que pedem', () {
      at(_td('50%', word) + _td('300px', word) + _td('100px', word), [
        170,
        116.55,
        53.45,
      ]);
    });

    test('soma dos % acima de 100', () {
      at(_td('60%', word) * 2 + _td('300px', word), [184.05, 123.95, 32]);
      at(_td('60%', word) * 2 + _td('100px', word) + _td('', _thirty), [
        159.13,
        108.87,
        32,
        40,
      ]);
    });

    test('o conteúdo pede mais que a sobra dos %', () {
      at(_td('80%', word) + _td('300px', 'a' * 15), [220, 120]);
      at(_td('80%', word) + _td('300px', 'a' * 10) + _td('', 'a' * 8), [
        196,
        80,
        64,
      ]);
    });

    test('a sobra é das sem largura; sem elas, das em px', () {
      _expectColumns(_table([_td('50%') + _td('100px')]), [200, 200]);
      _expectColumns(_table([_td('40%') + _td('60px') + _td('120px')]), [
        160,
        80,
        160,
      ]);
      _expectColumns(_table([_td('20%') + _td('100px') + _td('', 'aa')]), [
        80,
        100,
        220,
      ]);
      _expectColumns(_table([_td('50%') + _td('100px') + _td('', '')]), [
        200,
        100,
        100,
      ]);
    });

    test('a largura em px da coluna vale mais que o texto dela, e o % mais '
        'que os px', () {
      _expectColumns(
        _table([
          _td('50%') + _td('100px') + _td('', word),
          _td('') + _td('', _thirty) + _td('', word),
        ]),
        [200, 100, 100],
      );
      _expectColumns(
        _table([
          _td('50%', word) + _td('', _thirty),
          _td('300px', word) + _td('', word),
        ], style: ''),
        [170, 170],
        width: 340,
      );
    });

    test('px em célula de colspan', () {
      final span = _td('50%', word) + _td('300px', word, 'colspan="2"');
      _expectColumns(_table([span, _td('', word) * 3], style: ''), [
        170,
        85,
        85,
      ], width: 340);
      _expectColumns(
        _table([
          span,
          _td('', word) + _td('100px', word) + _td('', _thirty),
        ], style: ''),
        [170, 100, 70],
        width: 340,
      );
    });

    test('a largura da própria tabela vale, mesmo menor que os px', () {
      final row = _td('50%', word) + _td('300px', word);
      _expectColumns(_table([row], style: 'width:100px'), [50, 50]);
      expect(_measured(_table([row], style: '')).intrinsicWidths, (
        min: 64.0,
        max: 332.0,
      ));
    });

    test('sem %, os px continuam como mínimo', () {
      at(_td('', word) + _td('300px', word), [32, 300]);
    });

    test('nem o conteúdo cabe: como sem o %', () {
      String of(String width) =>
          _table([_td(width, 'a' * 10) + _td('300px', 'a' * 10)], style: '');
      expect(_columns(of('50%'), width: 100), _columns(of(''), width: 100));
    });
  });

  test('9: quem contém a tabela vê só a soma dos máximos', () {
    final row = _td('50%', 'aaaa aaaaa') + _td('', 'aaaaa');
    final inner = _table([row], style: '');
    expect(_measured(inner).intrinsicWidths, (min: 80.0, max: 120.0));
    // De ponta a ponta: 120 px dentro de célula e de float (como no Firefox;
    // o Chromium dá 160 no float), 160 na própria tabela em float.
    double first(String body) {
      final c = chapter(body, css: '$_css table.x{background-color:#ccc}');
      final page = paginate(c.document, c.styled, width: 400).pages.first;
      return page.items.whereType<BoxDecorationItem>().first.rect.width;
    }

    final marked = inner.replaceFirst('<table', '<table class="x"');
    expect(first('<table><tr><td>$marked</td><td>a</td></tr></table>'), 120);
    expect(first('<div style="float:left">$marked</div>'), 120);
    expect(first(marked.replaceFirst('style="', 'style="float:left;')), 160);
  });

  group('o que não muda', () {
    test('sem %: as mesmas larguras, sem passada a mais', () {
      final t = _layouter(
        '<table style="width:400px"><col width="60"/><col/><tr><td>aaaa</td>'
        '<td width="100">aa</td><td>$_thirty</td></tr></table>',
      );
      expect(t.debugHasPercents, isFalse);
      expect(t.debugBoundsPasses, 1);
      // Com %, também uma só.
      final p = _layouter(_table([_td('25%') + _td('75%')]));
      expect(p.debugHasPercents, isTrue);
      expect(p.debugBoundsPasses, 1);
      // Com % e px, mais uma, a que deixa os px cederem.
      final both = _layouter(_table([_td('25%') + _td('75px')]));
      expect(both.debugBoundsPasses, 2);
      both.resolveWidths(90);
      expect(both.debugBoundsPasses, 2);
    });

    test('0% não conta', () {
      expect(
        _layouter(_table([_td('0%') + _td('0%')])).debugHasPercents,
        isFalse,
      );
    });

    test('table-layout: fixed', () {
      const style = 'width:400px;table-layout:fixed';
      _expectColumns(_table([_td('20%') + _td('30%')], style: style), [
        180,
        220,
      ]);
    });

    test('espremida: os % não contam', () {
      List<double> of(String a, String b) => _columns(
        _table([_td(a, 'a' * 20) + _td(b, 'a' * 40)], style: ''),
        width: 200,
      );
      expect(of('90%', '10%'), of('', ''));
      final t = _layouter(
        _table([_td('90%', 'a' * 20) + _td('10%', 'a' * 40)], style: ''),
        width: 200,
      );
      expect(t.squeezed, isTrue);
      expect(t.width, closeTo(200, 1e-6));
    });
  });

  test('padding cedido: a tabela que não cabe continua inteira', () {
    // Mínimos de 72 e 40 mais 40 de padding em cada: 192 em 160.
    final t = _layouter(
      '<table><tr><td style="width:80%;padding:0 20px">aaaaaaaaa</td>'
      '<td style="padding:0 20px">aaaaa</td></tr></table>',
      width: 160,
    );
    expect(t.paddingYielded, isTrue);
    expect(t.squeezed, isFalse);
    expect(t.width, closeTo(160, 1e-6));
    for (var i = 0; i < 2; i++) {
      expect(t.cellContentWidth(i), greaterThanOrEqualTo(i == 0 ? 72 : 40));
    }
  });

  test('resolver de novo, noutra largura: as mesmas larguras', () {
    final body = _table([
      _td('50%', 'aaaa aaaaa', 'colspan="2"') + _td('30%', _thirty),
      _td('') + _td('', 'aaaaaa') + _td(''),
    ], style: '');
    for (final width in [60.0, 150.0, 300.0, 400.0]) {
      final t = _layouter(body, width: 237)
        ..resolveWidths(90)
        ..resolveWidths(width);
      expect(
        t.finish().columnWidths,
        _columns(body, width: width),
        reason: '$width',
      );
    }
  });

  test('da direita para a esquerda: conta da primeira coluna', () {
    final row = _td('60%', 'aaaa') + _td('60%', 'aaaa') + _td('', 'aaaa');
    _expectColumns(_table([row], style: 'width:400px;direction:rtl'), [
      220.2,
      147.8,
      32,
    ]);
  });

  group('conteúdo que passa do padding da célula: os % não contam', () {
    // A primeira coluna de texto e a largura da tabela, na página.
    (double, double) of(String style, String inner, {bool percent = true}) {
      final w = percent ? 'width:20%;' : '';
      final c = chapter(
        '<table><tr><td style="$w">aaaa</td>'
        '<td style="$style">$inner</td></tr></table>',
        css: '$_css table{background-color:#ccc}',
      );
      final page = paginate(c.document, c.styled, width: 400).pages.first;
      final table = page.items.whereType<BoxDecorationItem>().first.rect;
      final second = page.items.whereType<TextLinesItem>().last;
      return (second.dx, table.width);
    }

    test('margem negativa, recuo pendurado e marcador de lista', () {
      const list = '<ul style="margin:0;padding:0"><li>aaaa</li></ul>';
      for (final (style, inner) in [
        ('', '<p style="margin-left:-10px">aaaa</p>'),
        ('', '<p style="margin-right:-10px">aaaa</p>'),
        ('text-indent:-1em', 'aaaa'),
        ('direction:rtl', list),
        ('', list),
        ('', '<table style="margin-left:-10px"><tr><td>aaaa</td></tr></table>'),
      ]) {
        final reason = '$style $inner';
        final without = of(style, inner, percent: false);
        expect(of(style, inner), without, reason: reason);
        // Com espaço para o que avança, contam.
        final padded = of('$style;padding:0 40px', inner);
        expect(padded.$2, greaterThan(150), reason: reason);
        expect(
          padded,
          isNot(of('$style;padding:0 40px', inner, percent: false)),
          reason: reason,
        );
      }
    });
  });

  test('valores extremos: larguras finitas, dentro da área', () {
    for (final w in ['1000000000%', '99999999999999999999%', '0.0000001%']) {
      for (final style in ['', 'width:400px', 'width:1%']) {
        final body = _table([
          _td(w, 'aaaa', 'colspan="1000"'),
          _td(w, 'aaaa') + _td('', 'aaaa') + _td(w, 'aaaa'),
        ], style: style);
        final t = _layouter(body);
        expect(t.width, lessThanOrEqualTo(400 + 1e-6), reason: body);
        for (final c in t.finish().columnWidths) {
          expect(c, inInclusiveRange(0, 400 + 1e-6), reason: body);
        }
      }
    }
  });

  test('fuzz: soma, mínimos e área', () {
    final r = Random(10);
    const widths = [
      '',
      '',
      '10%',
      '25%',
      '33.3%',
      '50%',
      '80%',
      '120%',
      '60px',
    ];
    String pick(List<String> of) => of[r.nextInt(of.length)];
    var used = 0;
    for (var n = 0; n < 1000; n++) {
      final cols = 1 + r.nextInt(6);
      final b = StringBuffer(
        '<table style="${pick(['', 'width:100%', 'width:300px'])};'
        'border-spacing:${r.nextInt(4)}px;'
        '${pick(['', 'border-collapse:collapse'])}">',
      );
      for (var c = 0; r.nextBool() && c < cols; c++) {
        b.write('<col style="width:${pick(widths)}"/>');
      }
      for (var y = 0; y <= r.nextInt(3); y++) {
        b.write('<tr>');
        for (var c = 0; c < cols; c++) {
          final text = [
            for (var k = 0; k <= r.nextInt(4); k++) 'a' * (1 + r.nextInt(9)),
          ].join(' ');
          b.write(
            '<td colspan="${r.nextInt(5) == 0 ? 2 + r.nextInt(3) : 1}" '
            'style="width:${pick(widths)};padding:0 ${r.nextInt(9)}px">'
            '${r.nextInt(9) == 0 ? '' : text}</td>',
          );
        }
        b.write('</tr>');
      }
      b.write('</table>');
      final area = 60.0 + r.nextInt(400);
      final body = '$b';
      final words = <double>[];
      final t = _layouter(body, width: area, words: words);
      final g = t.finish();
      final free = _layouter(
        body
            .replaceAll(RegExp(r'width:[\d.]+%;pa'), 'pa')
            .replaceAll(
              RegExp(r'(<col style=")width:[\d.]+%'),
              r'<col style="',
            ),
        width: area,
      );
      // Os % não mudam quem cabe nem quem cede.
      final reason = '$area: $body';
      expect(t.squeezed, free.squeezed, reason: reason);
      expect(t.paddingYielded, free.paddingYielded, reason: reason);
      if (!t.overflowing) {
        expect(g.width, lessThanOrEqualTo(area + 1e-6), reason: reason);
      }
      if (!t.debugHasPercents) continue;
      used++;
      // Sem largura própria, a tabela só cresce; com px, eles também cedem.
      if (!body.contains('width:60px')) {
        expect(
          g.width,
          greaterThanOrEqualTo(free.width - 1e-6),
          reason: reason,
        );
      }
      if (t.squeezed || t.paddingYielded) continue;
      for (var i = 0; i < t.cellCount; i++) {
        expect(
          t.cellContentWidth(i),
          greaterThanOrEqualTo(words[i] - 1e-6),
          reason: '$i em $reason',
        );
      }
    }
    expect(used, greaterThan(300));
  });

  test('custo: uma passada em cada tabela, e cada caixa olhada umas poucas '
      'vezes em qualquer profundidade e largura', () {
    final rows = List.filled(2000, '${_td('30%')}${_td('', 'aa')}');
    TableLayouter.debugOverhangVisits = 0;
    final wide = _layouter(_table(rows));
    expect(wide.debugBoundsPasses, 1);
    final once = TableLayouter.debugOverhangVisits;
    expect(once, inInclusiveRange(4000, 12000));
    for (var w = 100; w < 400; w++) {
      wide.resolveWidths(w.toDouble());
    }
    expect(TableLayouter.debugOverhangVisits, once);

    double visits(String shape, int depth) {
      final cut = shape.indexOf('@');
      final c = chapter(
        '${shape.substring(0, cut) * depth}aaaa'
        '${shape.substring(cut + 1) * depth}',
        css: _css,
      );
      TableLayouter.debugOverhangVisits = 0;
      // Só as visitas dos `%`; as do padding que cede têm teste próprio.
      TableLayouter.debugYieldsPadding = false;
      addTearDown(() => TableLayouter.debugYieldsPadding = true);
      final p = paginate(c.document, c.styled, width: 400);
      final count = TableLayouter.debugOverhangVisits;
      expect(conservationOf(c, p.pages, p.diagnostics).violations, isEmpty);
      return count / depth;
    }

    for (final shape in [
      '<table><tr><td width="50%">@</td></tr></table>',
      '<table><tr><td width="50%">a</td><td>@</td></tr></table>',
      '<table><tr><td width="50%"><div>@</div></td><td>a</td></tr></table>',
      '<table><tr><td>a</td><td width="50%">@</td><td>a</td></tr></table>',
      '<table><caption>@</caption><tr><td width="50%">a</td></tr></table>',
    ]) {
      // Raso primeiro: o que dobra por nível falha aqui, sem travar.
      for (final depth in [12, 200]) {
        expect(
          visits(shape, depth),
          inExclusiveRange(1, 20),
          reason: '$depth níveis de $shape',
        );
      }
    }
  });

  group('o que sai da célula, em qualquer lugar dentro dela', () {
    const list = '<ul style="margin:0;padding:0"><li>aaaa</li></ul>';

    /// Os % da tabela valem com [inside] na segunda célula.
    bool applies(String inside, {String padding = '0'}) {
      final c = chapter(
        '<table class="x"><tr><td width="20%">aaaa</td>'
        '<td style="padding:0 $padding">$inside</td></tr></table>',
        css: '$_css table.x{background-color:#ccc}',
      );
      final page = paginate(c.document, c.styled, width: 400).pages.first;
      final width = page.items.whereType<BoxDecorationItem>().first.rect.width;
      // Sem os %, 32 px e o conteúdo; com eles, 32 px são 20%.
      return width > 159;
    }

    String inTable(String row) => '<table><tr>$row</tr></table>';

    test('tabela de dentro: qualquer célula, a legenda e o float', () {
      for (final cells in [
        '<td>$list</td><td>aaaa</td>',
        '<td>aaaa</td><td>$list</td>',
        '<td>aaaa</td><td>$list</td><td>aaaa</td>',
      ]) {
        expect(applies(inTable(cells)), isFalse, reason: cells);
        expect(
          applies(inTable('<td>${inTable(cells)}</td>')),
          isFalse,
          reason: cells,
        );
      }
      expect(applies(inTable('<td>aaaa</td><td>aaaa</td>')), isTrue);
      // A de dentro, com % e px, é olhada antes da de fora.
      expect(
        applies(inTable('<td width="20%">aaaa</td><td width="60">$list</td>')),
        isFalse,
      );
      expect(
        applies('<table><caption>$list</caption><tr><td>a</td></tr></table>'),
        isFalse,
      );
      expect(
        applies('<table><caption>aaaa</caption><tr><td>a</td></tr></table>'),
        isTrue,
      );
      final floating = '<div style="float:left">';
      expect(applies('$floating$list</div>'), isFalse);
      expect(applies('$floating${inTable('<td>$list</td>')}</div>'), isFalse);
      expect(applies('${floating}aaaa</div>'), isTrue);
      // O padding da célula de dentro também é espaço.
      expect(applies(inTable('<td style="padding:0 30px">$list</td>')), isTrue);
    });

    test('tabela fixed com largura em %: a mínima dela não conta o texto', () {
      String of(String style) =>
          '<table style="$style"><tr><td>aaaa</td><td>aaaa</td></tr></table>';
      expect(applies(of('table-layout:fixed;width:100%')), isFalse);
      expect(applies(of('table-layout:fixed;width:60%')), isFalse);
      expect(applies(of('width:100%')), isTrue);
      expect(applies(of('table-layout:fixed;width:80px')), isTrue);
      expect(applies(of('table-layout:fixed')), isTrue);
    });

    test('recuo negativo em %', () {
      expect(applies('<p style="text-indent:-10%">aaaa</p>'), isFalse);
      expect(applies('<p style="text-indent:10%">aaaa</p>'), isTrue);
    });

    test('margem negativa em %, e o marcador do lado do começo do texto', () {
      expect(applies('<p style="margin-left:-5%">aaaa</p>'), isFalse);
      expect(applies('<p style="margin-left:5%">aaaa</p>'), isTrue);
      String of(String side) =>
          '<div style="direction:rtl;padding-$side:40px">$list</div>';
      expect(applies(of('right')), isTrue);
      expect(applies(of('left')), isFalse);
    });

    test('a legenda da própria tabela', () {
      double width(String caption) => _layouter(
        '<table><caption>$caption</caption><tr>${_td('20%', 'aaaa')}'
        '${_td('', 'aaaa')}</tr></table>',
      ).width;
      expect(width('aaaa'), closeTo(160, 1e-6));
      expect(width('<p style="margin-left:-9px">aaaa</p>'), 64);
    });

    test('caixa em linha', () {
      String box(String style, [String text = 'aaaa']) =>
          '<span style="display:inline-block;$style">$text</span>';
      expect(applies(box('')), isTrue);
      expect(applies(box('margin-left:-9px')), isFalse);
      expect(applies(box('text-indent:-9px')), isFalse);
      expect(applies(box('width:100%;padding:0 9px')), isFalse);
      expect(applies(box('', list)), isFalse);
      // Num ruby, só a imagem continua caixa.
      String ruby(String style) =>
          '<ruby><img src="a.png" alt="" style="width:40px;$style"/>'
          '<rt>a</rt></ruby>';
      expect(applies(ruby('')), isTrue);
      expect(applies(ruby('margin-left:-9px')), isFalse);
    });

    test('largura em % que, com o resto da caixa, passa da célula', () {
      bool block(String style) => applies('<div style="$style">aaaa</div>');
      for (final fits in [
        'width:100%',
        'width:60%',
        'width:100%;margin:0 auto',
        'width:100%;padding:0 9px;box-sizing:border-box',
        'width:100%;border:0 solid',
        'width:100%;border:9px none',
        'max-width:100%;padding:0 9px',
        'width:32px;padding:0 9px',
        'padding:0 9px;margin:0 9px',
      ]) {
        expect(block(fits), isTrue, reason: fits);
      }
      for (final spills in [
        'width:101%',
        'min-width:101%',
        'width:100%;padding-left:9px',
        'width:100%;padding-right:9px',
        'width:60%;padding-left:9px',
        'width:100%;padding-left:9%',
        'width:100%;margin-left:9px',
        'width:100%;margin-right:9px',
        'width:100%;margin-right:9px;box-sizing:border-box',
        'width:100%;border-left:9px solid',
        'width:100%;border-right:9px solid',
        'min-width:100%;padding-left:9px',
        'width:calc(50% + 9px)',
      ]) {
        expect(block(spills), isFalse, reason: spills);
        // O padding da célula não decide: a sobra depende da largura.
        expect(
          applies('<div style="$spills">aaaa</div>', padding: '1px'),
          isFalse,
          reason: spills,
        );
      }
    });

    test('quem contém a tabela vê os px como mínimos, como sem o %', () {
      String of(String percent, String text) =>
          _table([_td(percent, 'aaaa') + _td('300px', text)], style: '');
      const out = '<p style="margin-left:-9px">aaaa</p>';
      expect(
        _measured(of('50%', out)).intrinsicWidths,
        _measured(of('', out)).intrinsicWidths,
      );
      expect(_measured(of('50%', 'aaaa')).intrinsicWidths.min, 64);
    });
  });

  test('conservação: nada some nem espreme com o % de um livro comum', () {
    final c = chapter(
      '<table width="100%"><tr><td width="20%">aaaa aaaa</td>'
      '<td width="80%">${'aaaa ' * 300}</td></tr></table>',
      css: _css,
    );
    final p = paginate(c.document, c.styled, width: 340);
    expect(conservationOf(c, p.pages, p.diagnostics).violations, isEmpty);
    expect(
      p.diagnostics.where(
        (d) => d.code == DiagnosticCodes.layoutContentLimited,
      ),
      isEmpty,
    );
  });
}
