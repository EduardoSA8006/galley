import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';
import 'package:galley/src/features/document/domain/tree_builder.dart';

import 'broken_xhtml.dart';
import 'frozen_document_reader/parse_document.dart';

/// Falha se o leitor de `lib/` e o congelado diferem em [bytes]: árvore
/// ([exactTree]), `recovered`, `internalError`, diagnósticos e teto de nós.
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

const List<String> _aspects = ['desfecho', 'árvore', 'diagnósticos'];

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
  ];
}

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

const List<String> _markup = [
  '<!DOCTYPE html>', '<!DOCTYPE html [<!ENTITY a "b">]>', //
  '<?xml version="1.0"?>', '<?xml?>', '<?p q?>', '<!--c-->', '<![CDATA[z]]>',
  '<html>', '</html>', '<body>', '</body>', '<p>', '</p>', '<br/>',
  '<b c="1" d="2">', '</b>', '<svg xmlns="http://www.w3.org/2000/svg">',
  '</svg>', 'x', ' ', '\n', '\r', '&amp;', '&eacute;',
];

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
