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
          '<tr align="right"><th>e</th><td>f</td></tr></table></div>';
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
