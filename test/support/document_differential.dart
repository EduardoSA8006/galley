import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/limited_diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_head.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/document/domain/tree_builder.dart';

import 'broken_xhtml.dart';
import 'frozen_document_reader/parse_document.dart';

/// Falha se o leitor de `lib/` e o congelado diferem em [bytes]: árvore
/// ([exactTree]), `recovered`, `internalError`, diagnósticos, `head` e teto de
/// nós.
///
/// [name] identifica a entrada. Com [show] `false` (livros), a falha não
/// imprime nada da entrada, só o nome e o que difere.
void expectSameDocument(
  String name,
  Uint8List bytes, {
  required String mediaType,
  int? maxNodes,
  bool show = true,
}) {
  final max = maxNodes ?? kDefaultMaxDocumentNodes;
  final current = _outcome(
    () => parseDocumentBytes(
      bytes,
      path: 'x',
      mediaType: mediaType,
      maxNodes: max,
    ),
  );
  final frozen = _outcome(
    () => frozenParseDocumentBytes(
      bytes,
      path: 'x',
      mediaType: mediaType,
      maxNodes: max,
    ),
  );
  for (final (i, aspect) in _aspects.indexed) {
    final (a, b) = (current[i], frozen[i]);
    if (_sameLines(a, b)) continue;
    final what = '$name ($mediaType): $aspect';
    if (!show) fail('$what difere');
    expect(
      a,
      b,
      reason:
          '$what; entrada: ${jsonEncode(utf8.decode(bytes, allowMalformed: true))}',
    );
  }
}

const List<String> _aspects = ['desfecho', 'árvore', 'diagnósticos', 'head'];

/// O resultado de [read], uma lista de linhas por item de [_aspects]. O teto
/// de nós é um resultado; qualquer outra exceção quebra o contrato "nunca
/// lança" e reprova, mesmo que as duas leituras lancem.
List<List<String>> _outcome(ParsedDocument Function() read) {
  final ParsedDocument d;
  try {
    d = read();
  } on ArchiveLimitExceededException catch (e) {
    return [
      ['$e'],
      const [],
      const [],
      const [],
    ];
  } on Object catch (e) {
    // Só o tipo: a mensagem poderia trazer texto da entrada.
    fail('a leitura lançou ${e.runtimeType}');
  }
  return [
    ['recovered: ${d.recovered}', 'internalError: ${d.internalError}'],
    exactTree(d.tree),
    [
      for (final (i, line) in shortDiagnostics(d).indexed)
        // A mensagem é só o texto do erro de XML, fora do contrato.
        if (d.diagnostics[i] case final e
            when e.code == DiagnosticCodes.unparseable)
          '${e.code} ${e.severity.name} ${e.location}'
        else
          line,
    ],
    _headLines(d.head),
  ];
}

List<String> _headLines(DocumentHead head) => [
  'title: ${head.title}',
  'lang: ${head.lang}',
  'dir: ${head.dir}',
  'viewport: ${head.viewport}',
  for (final sheet in head.styleSheets)
    switch (sheet) {
      LinkedStyleSheet() =>
        'link: ${sheet.path} media: ${sheet.media} title: ${sheet.title}',
      InlineStyleSheet() => 'style: ${sheet.css} media: ${sheet.media}',
    },
];

bool _sameLines(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Uma linha por nó, em pré-ordem (a linha é o id do nó): pai, tipo,
/// `virtual`, namespace, nome, atributos na ordem da árvore (namespace, nome,
/// valor) e texto.
List<String> exactTree(DocumentTree tree) => [
  for (var n = 0; n < tree.nodeCount; n++)
    [
      '$n<${tree.parentOf(n)}',
      tree.kindOf(n).name,
      if (tree.isVirtual(n)) 'virtual',
      ...switch (tree.kindOf(n)) {
        NodeKind.document => const <String>[],
        NodeKind.text => [jsonEncode(tree.textOf(n))],
        NodeKind.element => [
          '{${tree.names.namespaceUriOf(tree.namespaceOf(n))}}${tree.localNameOf(n)}',
          for (final a in tree.attributesOf(n))
            '{${tree.names.namespaceUriOf(tree.names.namespaceOf(a.name))}}'
                '${tree.names.localNameOf(a.name)}=${jsonEncode(a.value)}',
        ],
      },
    ].join(' '),
];

final List<String> _markup = [
  '<!DOCTYPE html>', '<!DOCTYPE html [<!ENTITY a "b">]>', //
  '<?xml version="1.0"?>', '<?xml?>', '<?p q?>', '<!--c-->', '<![CDATA[z]]>',
  '<html>', '</html>', '<body>', '</body>', '<p>', '</p>', '<br/>',
  '<b c="1" d="2">', '</b>', '<svg xmlns="http://www.w3.org/2000/svg">',
  '</svg>', 'x', ' ', '\n', '\r', '&amp;', '&eacute;',
  // Proibidos no XML 1.0, no texto e nos atributos.
  '\u0001', '\uD800', '\uFFFE', '&#1;', '<b c="\u0001\n" d="\uFFFE">',
  // Prefixos: declaração ilegal, conhecido sem declaração e escopo.
  '<p:i xmlns:p="">', '<a xlink:href="h"/>', '<p:i xmlns:p="u:1">', '</p:i>',
  '<p:i/>', '<svg:svg xmlns:svg="http://www.w3.org/2000/svg">', '</svg:svg>',
  // `<html>` tardio, com prefixo e atributo a sanear.
  '<html xmlns:p="u:2" c="\u0001\n">',
  // Acima do teto de diagnósticos por código, sem deixar de ser bem formado.
  '<q a="1" a="2"/>' * (kDiagnosticReportLimit + 1),
  '<![CDATA[&amp;]]>', "<b c='&amp;\"' d='2'>",
  '<!DOCTYPE html [<!--]>-->]>',
];

/// Os bytes de [text]: UTF-8 ou, com surrogate solto (que o UTF-8 trocaria por
/// U+FFFD), UTF-16 com BOM.
Uint8List markupBytes(String text) {
  if (!text.runes.any((c) => c >= 0xD800 && c <= 0xDFFF)) {
    return utf8.encode(text);
  }
  final bytes = ByteData(2 + text.length * 2)..setUint16(0, 0xFEFF);
  for (var i = 0; i < text.length; i++) {
    bytes.setUint16(2 + i * 2, text.codeUnitAt(i));
  }
  return bytes.buffer.asUint8List();
}

/// [count] documentos de 1 a 9 marcações completas, sem `<` solto; um terço
/// dentro de `<html><body>`. A mesma [seed] dá sempre a mesma sequência.
///
/// Os estragos de `mutateXml` quase nunca deixam um doctype ou uma declaração
/// inteiros dentro de um elemento bem fechado; estas sequências deixam.
Iterable<String> completeMarkup({required int seed, required int count}) sync* {
  final random = Random(seed);
  for (var i = 0; i < count; i++) {
    final markup = [
      for (var n = 1 + random.nextInt(9); n > 0; n--)
        _markup[random.nextInt(_markup.length)],
    ].join();
    yield random.nextInt(3) == 0 ? '<html><body>$markup</body></html>' : markup;
  }
}

/// (nome, entrada, local do `document.recovered` ou `null` se é bem formada
/// ou ilegível): a ordem de doctype, declaração, raiz e texto.
const List<(String, String, String?)> orderCases = [
  ('doctype dentro', '<html><body>\n<!DOCTYPE html></body></html>', null),
  (
    'declaração dentro',
    '<html><body>\n<?xml version="1.0"?></body></html>',
    null,
  ),
  (
    'os dois dentro, repetidos',
    '<html><!DOCTYPE a><?xml?><body><!DOCTYPE b><?xml?></body></html>',
    null,
  ),
  (
    'doctype fora e dentro',
    '<!DOCTYPE html><html><body><!DOCTYPE html></body></html>',
    null,
  ),
  (
    'doctype repetido',
    '<!DOCTYPE html>\n<!DOCTYPE html><html><body/></html>',
    'x:2',
  ),
  ('doctype depois da raiz', '<html><body/></html>\n<!DOCTYPE html>', 'x:2'),
  (
    'declaração repetida',
    '<?xml version="1.0"?>\n<?xml version="1.0"?><html><body/></html>',
    'x:2',
  ),
  (
    'declaração depois do doctype',
    '<!DOCTYPE html>\n<?xml version="1.0"?><html><body/></html>',
    'x:2',
  ),
  (
    'declaração depois da raiz',
    '<html><body/></html>\n<?xml version="1.0"?>',
    'x:2',
  ),
  ('fechamento trocado', '<html><body>\n<p><b>x</p></body></html>', 'x:2'),
  ('CR sozinho', '<html>\r\r<body><b></body></html>', 'x:3'),
  ('CRLF', '<html>\r\n\r\n<body><b></body></html>', 'x:3'),
  ('sem fechar', '<html><body>\n<p>x\n', 'x:3'),
  ('segunda raiz', '<html><body/></html>\n<p/>', 'x:2'),
  ('texto depois da raiz', '<html><body/></html>\nx', 'x:1'),
  ('texto antes da raiz', 'x\n<html><body/></html>', 'x'),
  ('tag inválida', '<html><body>\n<p a=></p></body></html>', 'x:2'),
  ('comentário sem fim', '<html><body>\n<!-- x</body></html>', 'x:2'),
  ('vazio', '', null),
  ('só espaço', ' \n ', null),
];

/// (nome, entrada): o que o sorteio só alcança por acaso, um caso para cada.
final List<(String, String)> detailCases = [
  ('<html> tardio com atributo a sanear', 'x<html c="\u0001\n\uFFFE">y</html>'),
  (
    '<html> tardio com prefixos',
    'x<html xmlns:p="u:2" p:c="1"><p:i>y</p:i></html>',
  ),
  (
    'raiz svg com prefixo, sem fim',
    '<svg:svg xmlns:svg="http://www.w3.org/2000/svg" width="3" height="4">'
        '<svg:g>',
  ),
  ('raiz svg com prefixo sem declaração, sem fim', '<svg:svg><svg:g>'),
  (
    'controle cru',
    '<html><body><p c="\u0001">\u0001<![CDATA[\u0001]]></p></body></html>',
  ),
  ('surrogate solto', '<html><body><p c="\uDC00">a\uD800</p></body></html>'),
  ('U+FFFE e U+FFFF', '<html><body><p c="\uFFFF">\uFFFE</p></body></html>'),
  ('referência a controle', '<html><body><p c="&#1;">&#x1;</p></body></html>'),
  (
    'quebras em atributo',
    '<html><body><p c="a\r\nb\tc&#10;d">x</p></body></html>',
  ),
  (
    'declarações ilegais',
    '<html><body xmlns:p="" xmlns:="u"><p:i/></body></html>',
  ),
  (
    'prefixos conhecidos sem declaração',
    '<html><body><a xlink:href="h" epub:type="t"/></body></html>',
  ),
  (
    'prefixo só vale no elemento',
    '<html xmlns:p="u:1"><p:a xmlns:p="u:2"><p:b/></p:a><p:b/>'
        '<i xmlns:q="u:3"/><q:b/></html>',
  ),
  ('xmlns vazio', '<html><body xmlns=""><p>x</p></body></html>'),
  for (final n in [0, 1, 2])
    (
      'teto de diagnósticos e $n',
      '<html><body>${'<q a="1" a="2"/>' * (kDiagnosticReportLimit + n)}'
          '</body></html>',
    ),
  ('teto de diagnósticos na tolerante', '<p>${'</i>' * 30}'),
  (
    'entidade em CDATA',
    '<html><body><p><![CDATA[&amp;&eacute;]]></p></body></html>',
  ),
  (
    'aspas simples',
    "<html><body><p c='&amp;\"&eacute;' d='>'>x</p></body></html>",
  ),
  (
    'colchete em comentário do subconjunto',
    '<!DOCTYPE html [<!-- ]> --><!ENTITY a "]>">]><html><body/></html>',
  ),
  (
    'linha do defeito depois de doctype de várias linhas',
    '<!DOCTYPE html [\n<!ENTITY a "b">\n]>\n<html><body>\n<i></body></html>',
  ),
  (
    'head completo',
    '<html xml:lang="pt" lang="en" dir="rtl"><head><title> a  b </title>'
        '<link rel="stylesheet" href="a.css" media="print" title="t"/>'
        '<style media="screen">p &gt; b {}</style>'
        '<meta name="viewport" content="width=3"/></head><body/></html>',
  ),
  (
    'head completo, sem fim',
    '<html lang="en"><head><title>a</title>'
        '<link rel="stylesheet" href="a.css"><style>p > b {}</style></head>'
        '<body><p>',
  ),
];
