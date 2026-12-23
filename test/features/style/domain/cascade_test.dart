import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/default_stylesheet.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/data/stylesheet_builder.dart';
import 'package:galley/src/features/style/domain/cascade.dart';
import 'package:galley/src/features/style/domain/css_value.dart';
import 'package:galley/src/features/style/domain/matched_document.dart';
import 'package:galley/src/features/style/domain/properties.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/selector.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart';

import '../../../support/style_fixture.dart'
    show checkedMatch, restyleChecked, styleOfElement;

const env = StyleEnvironment(pageWidth: 500, pageHeight: 800);

const red = CssColor(0xFFFF0000);
const blue = CssColor(0xFF0000FF);
const green = CssColor(0xFF008000);

StyleSheet sheet(String css) => buildStyleSheet(
  css,
  path: 'ua.css',
  fontPrefix: '',
  sink: const NullDiagnosticSink(),
);

/// Casa o documento com [body] (dentro de `<body>`), com as folhas [css]
/// (caminho relativo a `OEBPS/` → texto) ligadas por `<link>` na ordem do
/// mapa, mais o [head] extra.
MatchedDocument run(
  String body, {
  Map<String, String> css = const {},
  Map<String, String> files = const {},
  String head = '',
  String? ua,
  StyleEnvironment environment = env,
  DiagnosticSink? sink,
}) {
  final all = {
    for (final e in {...css, ...files}.entries)
      'OEBPS/${e.key}': Uint8List.fromList(utf8.encode(e.value)),
  };
  final links = [
    for (final name in css.keys) '<link rel="stylesheet" href="$name"/>',
  ].join();
  final xml =
      '<html xmlns="http://www.w3.org/1999/xhtml"><head>$links$head</head>'
      '<body>$body</body></html>';
  final document = parseDocumentBytes(
    Uint8List.fromList(utf8.encode(xml)),
    path: 'OEBPS/ch.xhtml',
  );
  final context = BookStyleContext(resolve: (p) => all[p], bookKey: 'livro');
  return checkedMatch(
    matchDocument(
      context,
      document,
      environment,
      sink: sink,
      userAgentSheet: ua == null ? null : sheet(ua),
    ),
  );
}

/// Elementos de nome [name], em ordem de documento.
List<int> named(DocumentTree tree, String name) => [
  for (var n = 0; n < tree.nodeCount; n++)
    if (tree.kindOf(n) == NodeKind.element && tree.localNameOf(n) == name) n,
];

CascadedValues valuesOf(MatchedDocument m, int element) =>
    m.sets[m.elementSets[element]];

CssValue? colorOf(MatchedDocument m, String name, {int index = 0}) =>
    valuesOf(m, named(m.tree, name)[index]).valueOf(PropertyId.color);

void main() {
  test('folha padrão lida uma vez', () {
    expect(kDefaultStyleSheetCss, isNotEmpty);
    expect(identical(defaultStyleSheet, defaultStyleSheet), isTrue);
  });

  group('ordem da cascata', () {
    test('agente normal < editora normal', () {
      final m = run(
        '<p>a</p>',
        ua: 'p{color:blue}',
        css: {'a.css': 'p{color:red}'},
      );
      expect(colorOf(m, 'p'), red);
    });

    test('agente !important > editora !important', () {
      final m = run(
        '<p>a</p>',
        ua: 'p{color:blue !important}',
        css: {'a.css': 'p{color:red !important}'},
      );
      expect(colorOf(m, 'p'), blue);
    });

    test('folha !important > style= normal', () {
      final m = run(
        '<p style="color:green">a</p>',
        css: {'a.css': 'p{color:red !important}'},
      );
      expect(colorOf(m, 'p'), red);
    });

    test('style= !important > folha !important', () {
      final m = run(
        '<p style="color:green !important">a</p>',
        css: {'a.css': 'p{color:red !important}'},
      );
      expect(colorOf(m, 'p'), green);
    });

    test('!important só no style= vence a declaração normal seguinte', () {
      final m = run(
        '<p style="color:red!important;color:green">a</p>',
        css: {'a.css': 'p{color:blue}'},
      );
      expect(colorOf(m, 'p'), red);
    });

    test('style= normal > folha normal de qualquer especificidade', () {
      final m = run(
        '<p id="x" style="color:green">a</p>',
        css: {'a.css': '#x{color:red}'},
      );
      expect(colorOf(m, 'p'), green);
    });

    test('especificidade: #x vence p mesmo antes', () {
      final m = run(
        '<p id="x">a</p>',
        css: {'a.css': '#x{color:red} p{color:blue}'},
      );
      expect(colorOf(m, 'p'), red);
    });

    test('mesma especificidade: a última regra vence', () {
      final m = run('<p>a</p>', css: {'a.css': 'p{color:red} p{color:blue}'});
      expect(colorOf(m, 'p'), blue);
    });

    test('a segunda folha vence a primeira', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': 'p{color:red}', 'b.css': 'p{color:blue}'},
      );
      expect(colorOf(m, 'p'), blue);
    });

    test('<style> depois do <link> vence', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': 'p{color:red}'},
        head: '<style>p{color:blue}</style>',
      );
      expect(colorOf(m, 'p'), blue);
    });

    test('regras de um @import perdem para as de quem importa', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': '@import "b.css"; p{color:red}'},
        files: {'b.css': 'p{color:blue}'},
      );
      expect(colorOf(m, 'p'), red);
    });

    test('folha com <link media="print"> não conta', () {
      final m = run(
        '<p>a</p>',
        head: '<link rel="stylesheet" href="a.css" media="print"/>',
        files: {'a.css': 'p{color:red}'},
      );
      expect(colorOf(m, 'p'), isNull);
      expect(
        valuesOf(m, named(m.tree, 'p').single).declares(PropertyId.color),
        isFalse,
      );
    });

    test('@import com media falsa não conta', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': '@import "b.css" print;'},
        files: {'b.css': 'p{color:red}'},
      );
      expect(colorOf(m, 'p'), isNull);
    });

    test('regra com :hover não casa', () {
      final m = run('<p>a</p>', css: {'a.css': 'p:hover{color:red}'});
      expect(colorOf(m, 'p'), isNull);
    });

    test('dentro da mesma regra, a última declaração vence', () {
      final m = run('<p>a</p>', css: {'a.css': 'p{color:red;color:blue}'});
      expect(colorOf(m, 'p'), blue);
    });

    test('nomes de tipo XHTML sem caixa', () {
      final m = run('<p>a</p>', css: {'a.css': 'P{color:red}'});
      expect(colorOf(m, 'p'), red);
    });
  });

  group('valores em cascata', () {
    test('properties ordenado e valueOf/declares', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': 'p{text-indent:1em;color:red;font-style:italic}'},
      );
      final v = valuesOf(m, named(m.tree, 'p').single);
      final props = v.properties.toList();
      expect(props, [...props]..sort());
      expect(
        props,
        containsAll([
          PropertyId.color,
          PropertyId.textIndent,
          PropertyId.fontStyle,
        ]),
      );
      expect(v.values, hasLength(props.length));
      expect(v.declares(PropertyId.color), isTrue);
      expect(v.declares(PropertyId.fontWeight), isFalse);
      expect(v.valueOf(PropertyId.fontWeight), isNull);
    });

    test('nós que não são elementos ficam com −1', () {
      final m = run('<p>a</p>');
      final t = m.tree;
      expect(m.elementSets, hasLength(t.nodeCount));
      for (var n = 0; n < t.nodeCount; n++) {
        if (t.kindOf(n) == NodeKind.element) {
          expect(m.elementSets[n], inInclusiveRange(0, m.sets.length - 1));
        } else {
          expect(m.elementSets[n], -1);
        }
      }
    });
  });

  group('internamento', () {
    test('1.000 <p class="t"> apontam para o mesmo conjunto', () {
      final m = run(
        List.filled(1000, '<p class="t">x</p>').join(),
        css: {'a.css': '.t{color:red}'},
      );
      final ps = named(m.tree, 'p');
      expect(ps, hasLength(1000));
      final first = m.elementSets[ps.first];
      for (final p in ps) {
        expect(m.elementSets[p], first);
      }
      expect(colorOf(m, 'p'), red);
      expect(m.sets.length, lessThanOrEqualTo(5));
    });

    test('o mesmo style= em 100 elementos é lido uma vez', () {
      final m = run(List.filled(100, '<p style="color:red">x</p>').join());
      expect(styleAttributeParses, 1);
      final ps = named(m.tree, 'p');
      expect({for (final p in ps) m.elementSets[p]}, hasLength(1));
      expect(colorOf(m, 'p', index: 99), red);
    });

    test('diagnósticos de style= limitados por documento', () {
      final sink = CollectingDiagnosticSink();
      run(
        [for (var i = 0; i < 30; i++) '<p style="zoom$i:1">x</p>'].join(),
        sink: sink,
      );
      final unsupported = sink.diagnostics
          .where((d) => d.code == DiagnosticCodes.cssUnsupportedProperty)
          .toList();
      // 20 repassados + o resumo do flush.
      expect(unsupported, hasLength(21));
      expect(unsupported.last.message, contains('total 30'));
      expect(unsupported.first.location, 'OEBPS/ch.xhtml');
    });
  });

  test(
    '<style> com mais de 20 erros: só o limite do livro, sem total falso',
    () {
      final sink = CollectingDiagnosticSink();
      final decls = [for (var i = 0; i < 30; i++) 'zoom$i:1'].join(';');
      run('<p>x</p>', head: '<style>p{$decls}</style>', sink: sink);
      final unsupported = sink.diagnostics
          .where((d) => d.code == DiagnosticCodes.cssUnsupportedProperty)
          .toList();
      // 20 repassados + o aviso único do limite do livro.
      expect(unsupported, hasLength(21));
      expect(unsupported.last.message, contains('limit of 20'));
      expect(unsupported.where((d) => d.message.contains('total')), isEmpty);
    },
  );

  test('style= continua limitado por documento junto com <style>', () {
    final sink = CollectingDiagnosticSink();
    run(
      [for (var i = 0; i < 30; i++) '<p style="zoomx$i:1">x</p>'].join(),
      head: '<style>p{zoomy:1}</style>',
      sink: sink,
    );
    final inline = sink.diagnostics
        .where(
          (d) =>
              d.code == DiagnosticCodes.cssUnsupportedProperty &&
              d.location == 'OEBPS/ch.xhtml',
        )
        .toList();
    // 20 de style= + o resumo do flush; o de <style> tem local com linha.
    expect(inline, hasLength(21));
    expect(inline.last.message, contains('total 30'));
  });

  group('filtro de ancestrais', () {
    test('2.000 <p> e 1.000 regras .kN p: poucas tentativas completas', () {
      final rules = StringBuffer();
      for (var i = 0; i < 1000; i++) {
        rules.write('.k$i p{color:red}');
      }
      rules.write('.w p{color:blue}');
      final m = run(
        '<div class="w">${List.filled(2000, '<p>x</p>').join()}</div>',
        css: {'a.css': '$rules'},
      );
      final ps = named(m.tree, 'p');
      expect(ps, hasLength(2000));
      for (final p in ps) {
        expect(valuesOf(m, p).valueOf(PropertyId.color), blue);
      }
      expect(lastFullMatchAttempts, lessThan(100000));
    });

    test('Revisão 3: 10.000 <div> aninhados, sem estouro e linear', () {
      const depth = 10000;
      final body = '${'<div>' * depth}<p>fundo</p>${'</div>' * depth}';
      final watch = Stopwatch()..start();
      final m = run(body, css: {'a.css': 'div div div p{color:red}'});
      watch.stop();
      expect(colorOf(m, 'p'), red);
      expect(named(m.tree, 'div'), hasLength(depth));
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('profundo sem casar: seletor que falha também é linear', () {
      const depth = 10000;
      final body = '${'<div>' * depth}<p>fundo</p>${'</div>' * depth}';
      final watch = Stopwatch()..start();
      final m = run(body, css: {'a.css': 'div div span p{color:red}'});
      watch.stop();
      expect(colorOf(m, 'p'), isNull);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('@media e isValidFor', () {
    test('max-width 600 casado em 500', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': '@media (max-width: 600px){p{color:red}}'},
      );
      expect(colorOf(m, 'p'), red);
      expect(
        m.isValidFor(const StyleEnvironment(pageWidth: 550, pageHeight: 800)),
        isTrue,
      );
      expect(
        m.isValidFor(const StyleEnvironment(pageWidth: 700, pageHeight: 800)),
        isFalse,
      );
      expect(
        m.isValidFor(
          const StyleEnvironment(
            pageWidth: 500,
            pageHeight: 800,
            colorScheme: ColorScheme.dark,
          ),
        ),
        isTrue,
      );
    });

    test('regra fora do @media em 700 não casa e a troca invalida', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': '@media (max-width: 600px){p{color:red}}'},
        environment: const StyleEnvironment(pageWidth: 700, pageHeight: 800),
      );
      expect(colorOf(m, 'p'), isNull);
      expect(m.isValidFor(env), isFalse);
    });

    test('media do <link> também é registrada', () {
      final m = run(
        '<p>a</p>',
        head:
            '<link rel="stylesheet" href="a.css" media="(min-width: 600px)"/>',
        files: {'a.css': 'p{color:red}'},
      );
      expect(colorOf(m, 'p'), isNull);
      expect(
        m.isValidFor(const StyleEnvironment(pageWidth: 700, pageHeight: 800)),
        isFalse,
      );
    });

    test('sem @media, sempre válido', () {
      final m = run('<p>a</p>', css: {'a.css': 'p{color:red}'});
      for (final e in const [
        StyleEnvironment(pageWidth: 1, pageHeight: 1),
        StyleEnvironment(pageWidth: 5000, pageHeight: 300),
        StyleEnvironment(
          pageWidth: 500,
          pageHeight: 800,
          colorScheme: ColorScheme.dark,
        ),
      ]) {
        expect(m.isValidFor(e), isTrue);
      }
    });
  });

  group('pseudo-elementos', () {
    test('p::before gera entrada para cada p, em ordem', () {
      final m = run(
        '<p>a</p><div>x</div><p>b</p>',
        css: {'a.css': 'p::before{content:"x"}'},
      );
      final ps = named(m.tree, 'p');
      expect(m.pseudoElements.toList(), ps);
      expect(m.pseudoKinds.toList(), [
        PseudoElement.before.index,
        PseudoElement.before.index,
      ]);
      expect(m.sets[m.pseudoSets[0]].declares(PropertyId.content), isTrue);
      // O elemento em si não recebe o `content` do pseudo.
      expect(valuesOf(m, ps.first).declares(PropertyId.content), isFalse);
    });

    test('::first-letter vazio também gera entrada; ordenado por tipo', () {
      final m = run(
        '<p>a</p>',
        css: {
          'a.css':
              'p::first-letter{} p::after{content:"y"} p::before{content:"x"}',
        },
      );
      final p = named(m.tree, 'p').single;
      expect(m.pseudoElements.toList(), [p, p, p]);
      expect(m.pseudoKinds.toList(), [
        PseudoElement.before.index,
        PseudoElement.after.index,
        PseudoElement.firstLetter.index,
      ]);
      expect(m.sets[m.pseudoSets[2]].properties, isEmpty);
    });

    test('sem regra de pseudo, nenhuma entrada', () {
      final m = run('<p>a</p>', css: {'a.css': 'p{color:red}'});
      expect(m.pseudoElements, isEmpty);
      expect(m.pseudoKinds, isEmpty);
      expect(m.pseudoSets, isEmpty);
    });
  });

  group('@page e @font-face', () {
    test('@page{margin:1em} → top em 1', () {
      final m = run('<p>a</p>', css: {'a.css': '@page{margin:1em}'});
      expect(m.pageMargins!.top!.em, 1);
    });

    test('por lado, o último @page com condição verdadeira', () {
      final m = run(
        '<p>a</p>',
        css: {
          'a.css':
              '@page{margin:1em} @page{margin-left:2px} '
              '@media print{@page{margin-top:9px}}',
        },
      );
      final pm = m.pageMargins!;
      expect(pm.top!.em, 1);
      expect(pm.left!.px, 2);
      expect(pm.right!.em, 1);
    });

    test('lado nunca declarado fica null', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': '@page{margin-top:1em} @page{margin-left:2px}'},
      );
      final pm = m.pageMargins!;
      expect(pm.top!.em, 1);
      expect(pm.left!.px, 2);
      expect(pm.right, isNull);
      expect(pm.bottom, isNull);
    });

    test('sem @page, null', () {
      expect(run('<p>a</p>').pageMargins, isNull);
    });

    test('@font-face das folhas do documento', () {
      final m = run(
        '<p>a</p>',
        css: {'a.css': '@font-face{font-family:Body;src:url(f.ttf)}'},
      );
      expect(m.fontFaces.single.family, 'Body');
    });
  });

  group('alinhamento de atributo não entra na table', () {
    const rows = '<tr><th>h</th><td>a</td></tr>';
    const table = '<table>$rows</table>';

    /// `text-align` da `table` mais interna, do primeiro `th` e do último
    /// `td`.
    (String, String, String) aligns(
      String body, {
      String css = '',
      ReaderPreferences preferences = ReaderPreferences.none,
    }) {
      final m = run(body, css: {'a.css': css});
      final s = restyleChecked(m, preferences);
      String of(int n) => CssKeywords.nameOf(
        (styleOfElement(s, n)[PropertyId.textAlign] as CssKeyword).id,
      );
      return (
        of(named(m.tree, 'table').last),
        of(named(m.tree, 'th').first),
        of(named(m.tree, 'td').last),
      );
    }

    test('div, center, p e célula em volta: a tabela volta a start', () {
      for (final body in [
        for (final v in ['left', 'right', 'center', 'middle']) ...[
          '<div align="$v">$table</div>',
          '<div align="$v"><div><blockquote>$table</blockquote></div></div>',
          '<table><tr><td align="$v">$table</td></tr></table>',
          '<table><tr align="$v"><td>$table</td></tr></table>',
          '<table><tbody align="$v"><tr><td>$table</td></tr></tbody></table>',
        ],
        '<center>$table</center>',
        '<CENTER>$table</CENTER>',
        '<center><div>$table</div></center>',
        '<p align="right">$table</p>',
      ]) {
        expect(aligns(body), ('start', 'center', 'start'), reason: body);
      }
    });

    test('o texto em volta continua alinhado', () {
      final m = run('<center><p>a</p>$table<p>b</p></center>');
      final s = restyleChecked(m, ReaderPreferences.none);
      for (final p in named(m.tree, 'p')) {
        expect(
          styleOfElement(s, p)[PropertyId.textAlign],
          const CssKeyword(CssKeywords.center),
        );
      }
    });

    test('justify de atributo e CSS do livro continuam herdados', () {
      expect(aligns('<div align="justify">$table</div>'), (
        'justify',
        'justify',
        'justify',
      ));
      const right = ('right', 'right', 'right');
      for (final (body, css) in [
        ('<div>$table</div>', 'div{text-align:right}'),
        ('<div style="text-align:right">$table</div>', ''),
        ('<div align="right">$table</div>', 'div{text-align:right}'),
        ('<div align="left">$table</div>', 'div{text-align:right}'),
        ('<center>$table</center>', 'center{text-align:right}'),
        ('<center><div>$table</div></center>', 'div{text-align:right}'),
        ('<div align="left">$table</div>', 'table{text-align:right}'),
        ('<center>$table</center>', '*{text-align:right}'),
      ]) {
        expect(aligns(body, css: css), right, reason: '$body $css');
      }
      // Igual ao valor do atributo, mas escrito no CSS: herda.
      expect(
        aligns(
          '<div align="center">$table</div>',
          css: 'div{text-align:center}',
        ),
        ('center', 'center', 'center'),
      );
    });

    test('inherit e unset na table não trazem o do atributo', () {
      for (final v in ['inherit', 'unset']) {
        expect(aligns('<center>$table</center>', css: 'table{text-align:$v}'), (
          'start',
          'center',
          'start',
        ));
        expect(
          aligns(
            '<center><div>$table</div></center>',
            css: 'div,table{text-align:$v}',
          ),
          ('start', 'center', 'start'),
        );
      }
    });

    test('td align e table align na tabela de dentro', () {
      expect(
        aligns(
          '<div align="center"><table align="right">'
          '<tr><th>h</th><td align="right">a</td></tr></table></div>',
        ),
        ('start', 'center', 'right'),
      );
      expect(aligns('<table align="right">$rows</table>'), (
        'start',
        'center',
        'start',
      ));
      expect(
        aligns(
          '<center><table><tr align="right"><th>h</th><td>a</td></tr>'
          '</table></center>',
        ),
        ('start', 'right', 'right'),
      );
    });

    test('a preferência do leitor forçada continua valendo em tudo', () {
      expect(
        aligns(
          '<center>$table</center>',
          preferences: const ReaderPreferences(
            textAlign: Preference(
              ReaderTextAlign.justify,
              policy: PreferencePolicy.force,
            ),
          ),
        ),
        ('justify', 'justify', 'justify'),
      );
    });

    test('vale também só com a folha padrão', () {
      final tree = run('<center>$table</center>').tree;
      final m = userAgentMatch(
        path: 'a',
        documentLang: null,
        userAgentSheet: defaultStyleSheet,
        tree: tree,
        environment: env,
        internalError: 'teste',
      );
      expect(
        valuesOf(m, named(tree, 'table').single).valueOf(PropertyId.textAlign),
        const CssKeyword(CssKeywords.start),
      );
    });

    test('1.000 tabelas dentro de tabelas alinhadas: sem estouro', () {
      const depth = 1000;
      final body =
          '${'<table><tr><td align="right">' * depth}<table>$rows</table>'
          '${'</td></tr></table>' * depth}';
      expect(aligns(body), ('start', 'center', 'start'));
    });
  });

  group('alinhamento do th', () {
    String align(
      String body, {
      String css = '',
      String name = 'th',
      int index = 0,
      ReaderPreferences preferences = ReaderPreferences.none,
    }) {
      final m = run(body, css: {'a.css': css});
      final style = styleOfElement(
        restyleChecked(m, preferences),
        named(m.tree, name)[index],
      );
      return CssKeywords.nameOf((style[PropertyId.textAlign] as CssKeyword).id);
    }

    const table = '<table><tr><th>a</th></tr></table>';

    test('pai no valor inicial: centralizado', () {
      expect(align(table), 'center');
      for (final css in [
        'body{text-align:start}',
        'body{text-align:initial}',
        'body{text-align:justify} tr{text-align:initial}',
        'body{text-align:justify} table{text-align:start}',
        'body{text-align:unset}',
        'tr{text-align:inherit}',
        // Só o pai conta, não o irmão nem o próprio conteúdo.
        'td,p{text-align:right}',
      ]) {
        expect(align(table, css: css), 'center', reason: css);
      }
    });

    test('pai com outro alinhamento: o do pai', () {
      for (final (css, expected) in [
        ('body{text-align:justify}', 'justify'),
        ('table{text-align:left}', 'left'),
        ('tr{text-align:right}', 'right'),
        ('body{text-align:end} tr{text-align:inherit}', 'end'),
        ('body{text-align:right} table{text-align:unset}', 'right'),
        ('*{color:red} tr{text-align:left!important}', 'left'),
      ]) {
        expect(align(table, css: css), expected, reason: css);
      }
      expect(
        align('<table><tr align="right"><th>a</th></tr></table>'),
        'right',
      );
      expect(
        align('<table><thead align="left"><tr><th>a</th></tr></thead></table>'),
        'left',
      );
      expect(align('<center>$table</center>'), 'center');
      expect(align('<div align="center">$table</div>'), 'center');
      expect(align('<div align="justify">$table</div>'), 'justify');
    });

    test('o alinhamento do próprio th vence o do pai', () {
      expect(align(table, css: 'th{text-align:left}'), 'left');
      expect(
        align(table, css: 'body{text-align:justify} th{text-align:center}'),
        'center',
      );
      expect(
        align('<table><tr><th align="right">a</th></tr></table>'),
        'right',
      );
      expect(
        align(
          '<table><tr align="right"><th align="center">a</th></tr></table>',
        ),
        'center',
      );
      expect(
        align('<table><tr align="right"><th align="x">a</th></tr></table>'),
        'right',
      );
    });

    test('tabela dentro de th: o th de dentro herda o centro', () {
      const nested =
          '<table><tr><th><table><tr><th>a</th><td>b</td></tr></table></th>'
          '</tr></table>';
      expect(align(nested, index: 1), 'center');
      expect(align(nested, name: 'td'), 'center');
    });

    test('irmãos com pais diferentes não se misturam', () {
      const body =
          '<table><tr align="right"><th>a</th></tr><tr><th>b</th></tr>'
          '<tr align="left"><th>c</th></tr><tr><TH>d</TH></tr></table>';
      expect(align(body), 'right');
      expect(align(body, index: 1), 'center');
      expect(align(body, index: 2), 'left');
      expect(align(body, name: 'TH'), 'center');
    });

    test('continua em negrito', () {
      final m = run(table, css: {'a.css': 'body{text-align:left}'});
      final set = valuesOf(m, named(m.tree, 'th').single);
      expect(set.declares(PropertyId.fontWeight), isTrue);
      expect(set.declares(PropertyId.textAlign), isFalse);
    });

    test('a preferência do leitor não descentraliza o cabeçalho', () {
      for (final value in ReaderTextAlign.values) {
        expect(
          align(
            table,
            preferences: ReaderPreferences(textAlign: Preference(value)),
          ),
          'center',
        );
      }
      expect(
        align(
          table,
          preferences: const ReaderPreferences(
            textAlign: Preference(
              ReaderTextAlign.justify,
              policy: PreferencePolicy.force,
            ),
          ),
        ),
        'justify',
        reason: 'forçado, vale em tudo, como antes',
      );
    });

    test('10.000 níveis: sem estouro', () {
      const depth = 10000;
      final body =
          '${'<div>' * depth}<table><tr><th>a</th></tr></table>'
          '${'</div>' * depth}';
      expect(align(body), 'center');
      expect(align(body, css: 'body{text-align:left}'), 'left');
    });
  });

  test('retainedBytes inclui a árvore e cresce com o conteúdo', () {
    final small = run('<p>a</p>');
    final big = run(
      List.filled(500, '<p class="t">x</p>').join(),
      css: {'a.css': '.t{color:red}'},
    );
    expect(small.retainedBytes, greaterThan(small.tree.retainedBytes));
    expect(big.retainedBytes, greaterThan(small.retainedBytes));
  });
}
