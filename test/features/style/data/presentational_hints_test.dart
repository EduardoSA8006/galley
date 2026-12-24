import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/style/data/presentational_hints.dart';
import 'package:galley/src/features/style/domain/computed_style.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/styled_document.dart';

import '../../../support/style_fixture.dart';

/// Documento com [body], com a folha padrão real, e os seus estilos.
(DocumentTree, StyledDocument) _styled(
  String body, {
  String css = '',
  ReaderPreferences preferences = ReaderPreferences.none,
}) {
  final m = matchCss(body, css: css, defaultSheet: true);
  return (m.tree, restyleChecked(m, preferences));
}

/// Estilo do primeiro elemento [name] (o de índice [index]).
ComputedStyle _style(
  String body,
  String name, {
  int index = 0,
  String css = '',
  ReaderPreferences preferences = ReaderPreferences.none,
}) {
  final (tree, s) = _styled(body, css: css, preferences: preferences);
  return styleOfElement(s, elementsNamed(tree, name)[index]);
}

String _keyword(ComputedStyle style, int property) =>
    CssKeywords.nameOf((style[property] as CssKeyword).id);

String _align(String body, String name, {int index = 0, String css = ''}) =>
    _keyword(_style(body, name, index: index, css: css), PropertyId.textAlign);

String _valign(String body, String name, {String css = ''}) =>
    _keyword(_style(body, name, css: css), PropertyId.verticalAlign);

double _size(String body, {String name = 'font', String css = ''}) =>
    (_style(body, name, css: css)[PropertyId.fontSize] as CssLength).px;

/// Uma tabela de uma célula, com os atributos dados em cada nível.
String _table({
  String group = '',
  String row = '',
  String cell = '',
  String tag = 'td',
}) => '<table><tbody $group><tr $row><$tag $cell>a</$tag></tr></tbody></table>';

void main() {
  group('align em célula, linha e grupo', () {
    for (final (value, expected) in [
      ('left', 'left'),
      ('right', 'right'),
      ('center', 'center'),
      ('justify', 'justify'),
      ('middle', 'center'),
      ('RIGHT', 'right'),
      ('Middle', 'center'),
      ('absmiddle', 'center'),
      ('AbsMiddle', 'center'),
    ]) {
      test('$value → $expected', () {
        final a = 'align="$value"';
        expect(_align(_table(cell: a), 'td'), expected);
        expect(_align(_table(cell: a, tag: 'th'), 'th'), expected);
        expect(_align(_table(row: a), 'td'), expected);
        expect(_align(_table(group: a), 'td'), expected);
        for (final g in ['thead', 'tfoot']) {
          final body = '<table><$g $a><tr><td>a</td></tr></$g></table>';
          expect(_align(body, 'td'), expected, reason: g);
        }
      });
    }

    test('a célula vence a linha, e a linha vence o grupo', () {
      const right = 'align="right"';
      const center = 'align="center"';
      expect(_align(_table(row: right, cell: center), 'td'), 'center');
      expect(_align(_table(group: right, row: center), 'td'), 'center');
    });

    test('ALIGN e align no mesmo elemento: vale o primeiro dele', () {
      const cells =
          '<table><tr><td ALIGN="left" align="right">a</td>'
          '<td align="right" ALIGN="left">b</td></tr></table>';
      // O nome que aparece antes no capítulo não decide.
      for (final before in [
        '<p ALIGN="center">x</p>',
        '<p align="center">x</p>',
      ]) {
        expect(_align('$before$cells', 'td'), 'left');
        expect(_align('$before$cells', 'td', index: 1), 'right');
      }
    });

    test('nomes de atributo e de elemento em maiúsculas', () {
      const body =
          '<TABLE><TR><TD ALIGN="RIGHT">a</TD><td align="center">b</td>'
          '<td Align="justify">c</td></TR></TABLE>';
      expect(_align(body, 'TD'), 'right');
      expect(_align(body, 'td'), 'center');
      expect(_align(body, 'td', index: 1), 'justify');
    });
  });

  group('align em bloco de texto', () {
    test('p e h1 a h6: quatro valores; middle não vale', () {
      for (final name in ['p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6']) {
        for (final value in ['left', 'right', 'center', 'justify']) {
          expect(_align('<$name align="$value">a</$name>', name), value);
        }
        expect(_align('<$name align="middle">a</$name>', name), 'start');
      }
    });

    test('div: middle vale center, e o filho herda', () {
      expect(_align('<div align="middle">a</div>', 'div'), 'center');
      expect(_align('<div align="absmiddle">a</div>', 'div'), 'start');
      expect(_align('<div align="right"><p>a</p></div>', 'p'), 'right');
    });
  });

  group('valign', () {
    test('os quatro valores, na célula, na linha e no grupo', () {
      for (final value in ['top', 'middle', 'bottom', 'baseline']) {
        final a = 'valign="$value"';
        expect(_valign(_table(cell: a), 'td'), value);
        expect(_valign(_table(cell: a, tag: 'th'), 'th'), value);
        expect(_valign(_table(row: a), 'td'), value);
        expect(_valign(_table(group: a), 'td'), value);
      }
      expect(_valign(_table(cell: 'valign="TOP"'), 'td'), 'top');
    });

    test('junto do align, nos dois sentidos', () {
      final body = _table(cell: 'valign="bottom" align="right"');
      expect(_valign(body, 'td'), 'bottom');
      expect(_align(body, 'td'), 'right');
      final half = _table(cell: 'valign="nada" align="right"');
      expect(_valign(half, 'td'), 'middle');
      expect(_align(half, 'td'), 'right');
    });

    test('não vale em p nem em div', () {
      const body = '<p valign="top">a</p><div valign="top">b</div>';
      expect(_valign(body, 'p'), 'baseline');
      expect(_valign(body, 'div'), 'baseline');
    });
  });

  group('font size', () {
    for (final (value, px) in [
      ('1', 12.0),
      ('2', 14.2222),
      ('3', 16.0),
      ('4', 19.2),
      ('5', 24.0),
      ('6', 32.0),
      ('7', 48.0),
      ('0', 12.0),
      ('99', 48.0),
      ('+1', 19.2),
      ('-1', 14.2222),
      ('+0', 16.0),
      ('+9', 48.0),
      ('-5', 12.0),
      (' 5', 24.0),
      ('5px', 24.0),
      ('99999999999999999999999999', 48.0),
      ('-99999999999999999999999999', 12.0),
    ]) {
      test('"$value" → $px px', () {
        expect(_size('<p><font size="$value">a</font></p>'), px);
      });
    }

    test('+N soma a 3, não ao tamanho do pai', () {
      expect(
        _size(
          '<div><font size="+1">a</font></div>',
          css: 'div{font-size:40px}',
        ),
        19.2,
      );
    });

    test('ilegível: fica o tamanho do pai', () {
      for (final value in ['', 'abc', '+', '-', '+ 1', '++1', '.5', '٣']) {
        expect(
          _size(
            '<div><font size="$value">a</font></div>',
            css: 'div{font-size:40px}',
          ),
          40,
          reason: '"$value"',
        );
      }
    });

    test('acompanha o tamanho de letra do leitor', () {
      final style = _style(
        '<p><font size="5">a</font></p>',
        'font',
        preferences: const ReaderPreferences(fontSize: Preference(2)),
      );
      expect((style[PropertyId.fontSize] as CssLength).px, 48);
    });

    test('só em font', () {
      expect(_size('<p size="7">a</p>', name: 'p'), 16);
      expect(_align('<p><font align="right">a</font></p>', 'font'), 'start');
    });
  });

  group('table border', () {
    // (largura e estilo dos quatro lados) do primeiro [name].
    (double, String) border(String body, String name, {String css = ''}) {
      final style = _style(body, name, css: css);
      final sides = {
        for (final (w, s) in const [
          (PropertyId.borderTopWidth, PropertyId.borderTopStyle),
          (PropertyId.borderRightWidth, PropertyId.borderRightStyle),
          (PropertyId.borderBottomWidth, PropertyId.borderBottomStyle),
          (PropertyId.borderLeftWidth, PropertyId.borderLeftStyle),
        ])
          ((style[w] as CssLength).px, _keyword(style, s)),
      };
      return sides.single;
    }

    String table(String attributes, {String inner = 'a'}) =>
        '<table $attributes><tr><td>$inner</td></tr></table>';

    for (final (value, px) in [
      ('1', 1.0),
      ('3', 3.0),
      ('3.5', 3.0),
      ('+2', 2.0),
      (' 2px', 2.0),
      ('', 1.0),
      ('abc', 1.0),
      ('-5', 1.0),
      ('border', 1.0),
    ]) {
      test('"$value" → $px px na tabela e 1 px nas células', () {
        final body = table('border="$value"');
        expect(border(body, 'table'), (px, 'outset'));
        expect(border(body, 'td'), (1.0, 'inset'));
      });
    }

    test('0 e -0 não desenham nada', () {
      for (final value in ['0', '-0', '0px']) {
        final body = table('border="$value"');
        expect(border(body, 'table'), (0.0, 'none'), reason: value);
        expect(border(body, 'td'), (0.0, 'none'), reason: value);
      }
    });

    test('só as células da própria tabela', () {
      final body = table('border="1"', inner: table('class="in"'));
      final (tree, s) = _styled(body);
      final cells = elementsNamed(tree, 'td');
      final tables = elementsNamed(tree, 'table');
      double top(int e) =>
          (styleOfElement(s, e)[PropertyId.borderTopWidth] as CssLength).px;
      expect(top(tables[0]), 1);
      expect(top(cells[0]), 1);
      expect(top(tables[1]), 0);
      expect(top(cells[1]), 0);
      // E a de dentro não muda a célula seguinte da de fora.
      final after = _styled(
        '<table border="1"><tr><td>${table('cellpadding="9"')}</td>'
        '<td>b</td></tr></table>',
      );
      final last = elementsNamed(after.$1, 'td').last;
      final style = styleOfElement(after.$2, last);
      expect((style[PropertyId.borderTopWidth] as CssLength).px, 1);
      expect((style[PropertyId.paddingTop] as CssLength).px, 1);
    });

    test('célula em grupo, th e nome em maiúsculas', () {
      for (final g in ['thead', 'tbody', 'tfoot']) {
        final body = '<table border="1"><$g><tr><th>a</th></tr></$g></table>';
        expect(border(body, 'th'), (1.0, 'inset'), reason: g);
      }
      const upper = '<TABLE BORDER="2"><TR><TD>a</TD></TR></TABLE>';
      expect(border(upper, 'TABLE'), (2.0, 'outset'));
      expect(border(upper, 'TD'), (1.0, 'inset'));
    });

    test('perde para o CSS do livro', () {
      final body = table('border="3"');
      for (final css in ['td{border:none}', '*{border:none}']) {
        expect(border(body, 'td', css: css), (0.0, 'none'), reason: css);
      }
      expect(border(body, 'table', css: 'table{border:none}'), (0.0, 'none'));
      expect(border(body, 'table', css: 'td{border:none}'), (3.0, 'outset'));
    });

    test('número enorme fica no limite do CSS, e só em table', () {
      final body = table('border="${'9' * 400}"');
      expect(border(body, 'table'), (kCssMaxMagnitude, 'outset'));
      expect(border('<p border="1">a</p>', 'p'), (0.0, 'none'));
    });
  });

  group('cellpadding e cellspacing', () {
    List<double> padding(String table, {String css = '', int index = 0}) {
      final style = _style(table, 'td', css: css, index: index);
      return [
        for (final p in const [
          PropertyId.paddingTop,
          PropertyId.paddingRight,
          PropertyId.paddingBottom,
          PropertyId.paddingLeft,
        ])
          (style[p] as CssLength).px,
      ];
    }

    String table(String attributes, {String inner = 'a'}) =>
        '<table $attributes><tr><td>$inner</td></tr></table>';

    List<double> spacing(String attributes, {String css = ''}) => [
      for (final v
          in (_style(
                    table(attributes),
                    'table',
                    css: css,
                  )[PropertyId.borderSpacing]
                  as CssList)
              .items)
        (v as CssLength).px,
    ];

    test('os valores lidos; o resto deixa o da folha padrão', () {
      for (final (value, pad, gap) in [
        ('4', 4.0, 4.0),
        ('0', 0.0, 0.0),
        ('3.5', 3.0, 3.0),
        (' 5px', 5.0, 5.0),
        ('-5', 1.0, 2.0),
        ('abc', 1.0, 2.0),
        ('', 1.0, 2.0),
        // A norma leria 50; `%` é ignorado de propósito.
        ('50%', 1.0, 2.0),
        ('5.5%', 1.0, 2.0),
        ('0%', 1.0, 2.0),
        ('9' * 400, kCssMaxMagnitude, kCssMaxMagnitude),
      ]) {
        final p = padding(table('cellpadding="$value"'));
        expect(p, List.filled(4, pad), reason: '"$value"');
        expect(spacing('cellspacing="$value"'), [gap, gap], reason: '"$value"');
      }
    });

    test('cellpadding só nas células da própria tabela', () {
      final body = table('cellpadding="6"', inner: table(''));
      expect(padding(body), List.filled(4, 6.0));
      expect(padding(body, index: 1), List.filled(4, 1.0));
    });

    test('perdem para o CSS do livro', () {
      final body = table('cellpadding="6"');
      expect(padding(body, css: 'td{padding:2px}'), List.filled(4, 2.0));
      expect(padding(body, css: 'td{padding-left:2px}'), [6, 6, 6, 2]);
      expect(padding(body, css: '*{padding:0}'), List.filled(4, 0.0));
      expect(spacing('cellspacing="9"', css: 'table{border-spacing:3px 4px}'), [
        3,
        4,
      ]);
    });

    test('border-collapse do livro continua valendo', () {
      final style = _style(
        table('cellspacing="9" border="1"'),
        'table',
        css: 'table{border-collapse:collapse}',
      );
      expect(_keyword(style, PropertyId.borderCollapse), 'collapse');
    });
  });

  group('width de tabela, célula e coluna', () {
    CssValue width(String attributes, String name, {String css = ''}) {
      final body = switch (name) {
        'col' => '<table><col $attributes/><tr><td>a</td></tr></table>',
        'table' => '<table $attributes><tr><td>a</td></tr></table>',
        _ => '<table><tr><$name $attributes>a</$name></tr></table>',
      };
      return _style(body, name, css: css)[PropertyId.width];
    }

    const auto = CssKeyword(CssKeywords.auto);
    for (final name in ['table', 'td', 'th', 'col']) {
      test(name, () {
        CssValue of(String value) => width('width="$value"', name);
        expect(of('200'), const CssLength(px: 200));
        expect(of('600px'), const CssLength(px: 600));
        expect(of('12.5'), const CssLength(px: 12.5));
        expect(of('50%'), const CssLength(percent: 50));
        expect(of('99999999999'), const CssLength(px: kCssMaxMagnitude));
        for (final value in ['-5', '', 'abc', '*', '%']) {
          expect(of(value), auto, reason: '"$value"');
        }
        // Zero só vale em `col` (HTML §15.3.8).
        expect(of('0'), name == 'col' ? const CssLength() : auto);
        expect(of('0%'), name == 'col' ? const CssLength() : auto);
        expect(
          width('width="200"', name, css: '$name{width:auto}'),
          auto,
          reason: 'o CSS do livro vence',
        );
      });
    }

    test('não é lido em colgroup, tr, p nem hr; height, só em img', () {
      const body =
          '<table height="99"><colgroup width="50"><col/></colgroup>'
          '<tr width="50" height="99"><td height="99">a</td></tr></table>'
          '<p width="50">b</p><hr width="50"/><img width="1" height="1"/>';
      for (final name in ['colgroup', 'tr', 'p', 'hr']) {
        expect(_style(body, name)[PropertyId.width], auto, reason: name);
      }
      for (final name in ['table', 'tr', 'td']) {
        expect(_style(body, name)[PropertyId.height], auto, reason: name);
      }
      expect(
        _style(body, 'img')[PropertyId.width],
        const CssLength(px: 1),
        reason: 'controle positivo',
      );
    });
  });

  group('table align', () {
    (CssValue, CssValue, String) of(String value, {String css = ''}) {
      final style = _style(
        '<table align="$value"><tr><td>a</td></tr></table>',
        'table',
        css: css,
      );
      return (
        style[PropertyId.marginLeft],
        style[PropertyId.marginRight],
        _keyword(style, PropertyId.float),
      );
    }

    const auto = CssKeyword(CssKeywords.auto);
    const zero = CssLength();

    test('center → margens auto; left e right → float', () {
      expect(of('center'), (auto, auto, 'none'));
      expect(of('CENTER'), (auto, auto, 'none'));
      expect(of('left'), (zero, zero, 'left'));
      expect(of('right'), (zero, zero, 'right'));
      for (final value in ['justify', 'middle', '', 'x']) {
        expect(of(value), (zero, zero, 'none'), reason: '"$value"');
      }
    });

    test('perde para o CSS do livro', () {
      expect(of('right', css: 'table{float:none}'), (zero, zero, 'none'));
      expect(of('center', css: '*{margin:0}'), (zero, zero, 'none'));
    });

    test('não alinha o texto das células', () {
      const body = '<table align="right"><tr><td>a</td></tr></table>';
      expect(_align(body, 'table'), 'start');
      expect(_align(body, 'td'), 'start');
    });
  });

  group('img width e height', () {
    (CssValue, CssValue, String) of(String attributes, {String css = ''}) {
      final style = _style('<p><img $attributes/></p>', 'img', css: css);
      return (
        style[PropertyId.width],
        style[PropertyId.height],
        _keyword(style, PropertyId.objectFit),
      );
    }

    const auto = CssKeyword(CssKeywords.auto);
    const none = (auto, auto, 'fill');

    test('px e %; com os dois, a imagem não distorce', () {
      expect(of('width="300"'), (const CssLength(px: 300), auto, 'fill'));
      expect(of('height="300"'), (auto, const CssLength(px: 300), 'fill'));
      expect(of('width="300px" height="50%"'), (
        const CssLength(px: 300),
        const CssLength(percent: 50),
        'contain',
      ));
      expect(of('width="x" height="-1"'), none);
      expect(of('width="0"').$1, const CssLength());
      expect(
        of('width="1" height="2"', css: 'img{object-fit:cover}').$3,
        'cover',
      );
    });

    test('tamanho do livro num lado descarta os dois', () {
      const both = 'class="c" width="300" height="400"';
      for (final css in [
        'img{width:100%}',
        '*{width:100%}',
        '.c{width:100%!important}',
      ]) {
        expect(of(both, css: css), (
          const CssLength(percent: 100),
          auto,
          'fill',
        ), reason: css);
      }
      expect(of('$both style="width:100%"'), (
        const CssLength(percent: 100),
        auto,
        'fill',
      ));
      // Também quando o atributo é só o outro lado.
      expect(of('width="300"', css: 'img{height:10px}'), (
        auto,
        const CssLength(px: 10),
        'fill',
      ));
      // O mesmo valor do atributo ainda é o do livro.
      expect(of(both, css: 'img{width:300px}'), (
        const CssLength(px: 300),
        auto,
        'fill',
      ));
    });

    test('auto do livro anula só o atributo do mesmo lado', () {
      const both = 'width="300" height="400"';
      const wide = (CssLength(px: 300), auto, 'fill');
      const high = (auto, CssLength(px: 400), 'fill');
      for (final value in ['auto', 'auto!important', 'initial', 'unset']) {
        expect(of(both, css: 'img{height:$value}'), wide, reason: value);
        expect(of(both, css: 'img{width:$value}'), high, reason: value);
      }
      expect(of('$both style="height:auto"'), wide);
      expect(of('width="300"', css: 'img{height:auto}'), wide);
      expect(of('height="400"', css: 'img{height:auto}'), none);
      expect(of(both, css: 'img{width:auto;height:auto}'), none);
      // Só vale o que venceu: o `auto` cedeu a um tamanho de verdade.
      expect(of(both, css: 'img{height:auto} p img{height:10px}'), (
        auto,
        const CssLength(px: 10),
        'fill',
      ));
      // `auto` num lado e tamanho no outro.
      expect(of(both, css: 'img{width:50%;height:auto}'), (
        const CssLength(percent: 50),
        auto,
        'fill',
      ));
    });

    test('max-width do livro não descarta', () {
      expect(of('width="300" height="400"', css: 'img{max-width:100%}'), (
        const CssLength(px: 300),
        const CssLength(px: 400),
        'contain',
      ));
    });

    test('a regra é só da imagem: tabela com width e height do livro', () {
      final style = _style(
        '<table width="300"><tr><td>a</td></tr></table>',
        'table',
        css: 'table{height:10px}',
      );
      expect(style[PropertyId.width], const CssLength(px: 300));
    });

    test('svg e image do SVG ficam como estão', () {
      const body =
          '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="400">'
          '<image width="300" height="400"/></svg><img width="1"/>';
      expect(_style(body, 'svg')[PropertyId.width], auto);
      expect(_style(body, 'image')[PropertyId.width], auto);
    });
  });

  test('valor inválido não vale e não lança', () {
    for (final value in [
      '',
      ' ',
      ' right',
      'right ',
      'char',
      'start',
      'inherit',
      'right !important',
      '99999999999',
      '&#x202E;right',
      'x' * 100000,
    ]) {
      expect(_align(_table(cell: 'align="$value"'), 'td'), 'start');
      expect(_valign(_table(cell: 'valign="$value"'), 'td'), 'middle');
      expect(_align('<p align="$value">a</p>', 'p'), 'start');
    }
  });

  group('precedência', () {
    final right = _table(cell: 'class="c" align="right" valign="top"');

    test('perde para qualquer CSS do livro', () {
      for (final css in [
        '*{text-align:left;vertical-align:bottom}',
        'td{text-align:left;vertical-align:bottom}',
        '.c{text-align:left;vertical-align:bottom}',
        'td{text-align:left!important;vertical-align:bottom!important}',
      ]) {
        expect(_align(right, 'td', css: css), 'left', reason: css);
        expect(_valign(right, 'td', css: css), 'bottom', reason: css);
      }
      expect(
        _align('<p align="right" style="text-align:left">a</p>', 'p'),
        'left',
      );
      expect(_size('<font size="7">a</font>', css: '*{font-size:20px}'), 20);
    });

    test('vence a folha padrão', () {
      expect(_align(_table(tag: 'th'), 'th'), 'center');
      expect(_align(_table(tag: 'th', cell: 'align="left"'), 'th'), 'left');
      expect(_valign(_table(), 'td'), 'middle');
      expect(_valign(_table(group: 'valign="top"'), 'td'), 'top');
    });

    test('vence o valor herdado do CSS do livro, como nos navegadores', () {
      const css = 'body{text-align:justify} table{text-align:left}';
      expect(_align(right, 'td', css: css), 'right');
    });
  });

  test('só XHTML: SVG e atributo com prefixo não contam', () {
    const body =
        '<svg xmlns="http://www.w3.org/2000/svg">'
        '<p align="right">a</p><font size="7">b</font></svg>'
        '<div xmlns:x="urn:x" x:align="right">c</div>'
        '<h1 align="right">d</h1>';
    expect(_align(body, 'p'), 'start');
    expect(_size(body), 16);
    expect(_align(body, 'div'), 'start');
    expect(_align(body, 'h1'), 'right', reason: 'controle positivo');
  });

  test('pseudo-elemento herda; não recebe a declaração', () {
    final m = matchCss(
      '<p align="right">a</p>',
      css: 'p::before{content:"x"}',
      defaultSheet: true,
    );
    final set = m.sets[m.pseudoSets.single];
    expect(set.declares(PropertyId.textAlign), isFalse);
    expect(set.declares(PropertyId.content), isTrue);
  });

  group('preferências do leitor', () {
    ReaderPreferences prefs(ReaderTextAlign value, PreferencePolicy policy) =>
        ReaderPreferences(textAlign: Preference(value, policy: policy));

    test('valem como o CSS da editora', () {
      for (final value in ['left', 'right', 'center', 'justify']) {
        for (final policy in PreferencePolicy.values) {
          for (final chosen in ReaderTextAlign.values) {
            final p = prefs(chosen, policy);
            for (final (attribute, css) in [
              ('<p align="$value">a</p>', '<p style="text-align:$value">a</p>'),
              (
                '<div align="$value"><p>a</p></div>',
                '<div style="text-align:$value"><p>a</p></div>',
              ),
            ]) {
              expect(
                _keyword(
                  _style(attribute, 'p', preferences: p),
                  PropertyId.textAlign,
                ),
                _keyword(
                  _style(css, 'p', preferences: p),
                  PropertyId.textAlign,
                ),
                reason: '$attribute $policy $chosen',
              );
            }
          }
        }
      }
    });

    test('forçado, o do leitor vence; ajustado, o alinhado à direita fica', () {
      const body = '<p align="right">a</p>';
      String of(PreferencePolicy policy) => _keyword(
        _style(body, 'p', preferences: prefs(ReaderTextAlign.justify, policy)),
        PropertyId.textAlign,
      );
      expect(of(PreferencePolicy.force), 'justify');
      expect(of(PreferencePolicy.adjust), 'right');
    });

    test('trocar preferências e tema dá o mesmo que calcular do zero', () {
      const light = ReaderTheme(
        background: 0xFFFFFFF0,
        text: 0xFF101010,
        link: 0xFF0000AA,
      );
      const dark = ReaderTheme(
        background: 0xFF000000,
        text: 0xFFEEEEEE,
        link: 0xFF88AAFF,
      );
      const all = [
        ReaderPreferences.none,
        ReaderPreferences(theme: Preference(light)),
        ReaderPreferences(theme: Preference(dark)),
        ReaderPreferences(
          theme: Preference(dark),
          fontSize: Preference(1.5),
          textAlign: Preference(ReaderTextAlign.justify),
        ),
        ReaderPreferences(
          textAlign: Preference(
            ReaderTextAlign.left,
            policy: PreferencePolicy.force,
          ),
        ),
      ];
      const body =
          '<div align="right"><p>a <font size="+1" color="red">b</font></p>'
          '<table><tr valign="top"><th>c</th><td align="center">d</td></tr>'
          '<tr align="right"><th>e</th><td>f</td></tr></table>'
          '<table border="2"><tr><td>g</td></tr></table></div>';
      final kept = matchCss(body, css: 'p{color:blue}', defaultSheet: true);
      for (final p in [...all, ...all.reversed]) {
        final again = restyleChecked(kept, p);
        final whole = restyleChecked(
          matchCss(body, css: 'p{color:blue}', defaultSheet: true),
          p,
        );
        expect(again.elementStyles, whole.elementStyles);
        expect(again.styles, whole.styles);
      }
      // Tema novo sobre o layout do outro: as cores são as do cálculo inteiro.
      final a = restyleChecked(kept, all[1]);
      final b = restyleChecked(kept, all[2]);
      final remap = ChapterColors.remap(a, b, tree: kept.tree);
      final full = ChapterColors.of(b, tree: kept.tree);
      for (var n = 0; n < kept.tree.nodeCount; n++) {
        if (kept.tree.kindOf(n) != NodeKind.element) continue;
        expect(
          remap.textColor(a.elementStyles[n]),
          full.textColor(b.elementStyles[n]),
        );
        expect(
          remap.borderColor(a.elementStyles[n], 0),
          full.borderColor(b.elementStyles[n], 0),
        );
      }
    });
  });

  group('cor da borda do atributo', () {
    const gray = 0xFF808080;
    const text = 0xFF101010;

    // As cores pintadas nos quatro lados do [name] de índice [index].
    int color(
      String body,
      String name, {
      int index = 0,
      String css = '',
      ReaderPreferences preferences = ReaderPreferences.none,
    }) {
      final (tree, s) = _styled(
        body,
        css: 'body{color:#101010} $css',
        preferences: preferences,
      );
      final colors = ChapterColors.of(s, tree: tree);
      final ref = s.elementStyles[elementsNamed(tree, name)[index]];
      return {for (var i = 0; i < 4; i++) colors.borderColor(ref, i)}.single;
    }

    const body =
        '<table border="1"><tbody><tr><td>a</td><th>b</th></tr></tbody>'
        '</table>';

    test('tabela e células em cinza, com a linha e o grupo no meio ou não', () {
      for (final b in [
        body,
        '<table border="1"><tr><td>a</td><th>b</th></tr></table>',
        '<table border=""><thead><tr><td>a</td><th>b</th></tr></thead></table>',
      ]) {
        for (final name in ['table', 'td', 'th']) {
          expect(color(b, name), gray, reason: '$b $name');
        }
      }
    });

    test('sem o atributo, ou com 0, a borda do livro segue a cor do texto', () {
      const css = 'table,td{border-style:solid}';
      for (final a in ['', 'border="0"', 'cellpadding="4"']) {
        final b = '<table $a><tr><td>a</td></tr></table>';
        expect(color(b, 'table', css: css), text, reason: a);
        expect(color(b, 'td', css: css), text, reason: a);
      }
    });

    test('o CSS do livro vence, e a célula herda a cor dada à tabela', () {
      const red = 0xFFFF0000;
      for (final (css, table, cell) in [
        ('table{border-color:red}', red, red),
        ('tr{border-color:red}', gray, red),
        ('tbody{border-color:red}', gray, red),
        ('td{border-color:red}', gray, red),
        ('td{border:1px solid}', gray, text),
        ('td{border:1px solid red}', gray, red),
        ('table{border:1px solid}', text, text),
        ('*{border-color:red}', red, red),
      ]) {
        expect(color(body, 'table', css: css), table, reason: css);
        expect(color(body, 'td', css: css), cell, reason: css);
      }
    });

    test('tabela de dentro sem o atributo não fica cinza', () {
      const nested =
          '<table border="1"><tr><td><table><tr><td>a</td></tr></table>'
          '</td></tr></table>';
      const css = 'table table,table table td{border-style:solid}';
      expect(color(nested, 'table', index: 1, css: css), text);
      expect(color(nested, 'td', index: 1, css: css), text);
    });

    test('o tema do leitor mantém o cinza, e só o do atributo', () {
      for (final (background, themeText) in const [
        (0xFFFFFFFF, 0xFF1A1A1A),
        (0xFFF4ECD8, 0xFF5B4636),
        (0xFF121212, 0xFFD6D6D6),
      ]) {
        final p = ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: background,
              text: themeText,
              link: 0xFF8AB4F8,
            ),
          ),
        );
        expect(color(body, 'table', preferences: p), gray);
        expect(color(body, 'td', preferences: p), gray);
        for (final css in [
          'table{border-color:red}',
          'table{border:1px solid gray}',
          '*{border:1px solid #808080}',
        ]) {
          expect(color(body, 'table', css: css, preferences: p), themeText);
          expect(color(body, 'td', css: css, preferences: p), themeText);
        }
      }
    });
  });

  group('custo', () {
    test('documento sem os atributos: nenhuma camada', () {
      for (final body in [
        '<p>a</p>',
        // `align` só em quem não o lê; `size` sem `font`; `font` sem `size`.
        '<ul><li align="right">b</li></ul>',
        '<p>a</p><hr size="1"/>',
        '<p><font color="red">a</font></p>',
      ]) {
        expect(presentationalHints(matchCss(body).tree), isNull, reason: body);
      }
      expect(
        presentationalHints(matchCss('<p align="left">a</p>').tree),
        isNotNull,
      );
    });

    test('tamanho e borda em quem não os lê: nenhuma camada', () {
      for (final body in [
        '<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>',
        '<p width="1" height="1" border="1">a</p>',
        '<table height="1"><tr><td>a</td></tr></table>',
        '<img border="1" alt="a"/>',
      ]) {
        expect(presentationalHints(matchCss(body).tree), isNull, reason: body);
      }
    });

    test('1.000 células de uma tabela com atributos: um conjunto', () {
      final cells = '<td align="right" width="20">a</td>' * 1000;
      final m = matchCss(
        '<table border="1" cellpadding="4"><tr>$cells</tr></table>',
        defaultSheet: true,
      );
      expect({
        for (final e in elementsNamed(m.tree, 'td')) m.elementSets[e],
      }, hasLength(1));
    });

    test('duas tabelas com os mesmos atributos dividem os conjuntos', () {
      const table =
          '<table border="2" cellpadding="4" cellspacing="0" width="50%">'
          '<tr><td>a</td></tr></table>';
      final m = matchCss('$table$table', defaultSheet: true);
      for (final name in ['table', 'td']) {
        expect(
          {for (final e in elementsNamed(m.tree, name)) m.elementSets[e]},
          hasLength(1),
          reason: name,
        );
      }
    });

    test('1.000 células iguais: um conjunto a mais', () {
      String cells(String attributes) =>
          '<table><tr>${'<td $attributes>a</td>' * 1000}</tr></table>';
      final plain = matchCss('${cells('')}<p>b</p>', defaultSheet: true);
      final right = matchCss(
        '${cells('align="right" valign="top"')}<p>b</p>',
        defaultSheet: true,
      );
      expect(right.sets.length, plain.sets.length);
      final mixed = matchCss(
        '${cells('')}${cells('align="right" valign="top"')}<p>b</p>',
        defaultSheet: true,
      );
      expect(mixed.sets.length, plain.sets.length + 1);
    });
  });

  group('parseLegacyDimension', () {
    for (final (text, expected) in <(String, CssLengthSpec?)>[
      ('200', const CssLengthSpec(px: 200)),
      ('600px', const CssLengthSpec(px: 600)),
      (' \n12.5em', const CssLengthSpec(px: 12.5)),
      ('12.', const CssLengthSpec(px: 12)),
      ('12.%', const CssLengthSpec(percent: 12)),
      ('50%', const CssLengthSpec(percent: 50)),
      ('33.3%x', const CssLengthSpec(percent: 33.3)),
      ('0', const CssLengthSpec()),
      ('9' * 400, const CssLengthSpec(px: kCssMaxMagnitude)),
      ('', null),
      ('  ', null),
      ('-5', null),
      ('+5', null),
      ('.5', null),
      ('abc', null),
      ('٣', null),
    ]) {
      final name = text.length > 20 ? '${text.length} dígitos' : text;
      test('"$name" → $expected', () {
        expect(parseLegacyDimension(text), expected);
      });
    }
  });
}
