import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/parsed_document.dart';

/// Um capítulo da coleção `test/fixtures/broken_xhtml.json`.
///
/// `today` é a árvore ([shortTree]) que o leitor dá hoje; `target`, a que o
/// PR `pr` da parte B do leitor de XML deve passar a dar, sem o `*` dos nós
/// virtuais. Os dois são `null` no caso que não pode mudar. `diagnostics`
/// ([shortDiagnostics]) é `null` nos casos de codificação.
typedef BrokenCase = ({
  String id,
  bool html,
  Uint8List bytes,
  String today,
  bool recovered,
  List<String>? diagnostics,
  String? target,
  int? pr,
});

final Map<String, Object?> _collection = jsonDecode(
  File('test/fixtures/broken_xhtml.json').readAsStringSync(),
) as Map<String, Object?>;

List<BrokenCase> _read(String key) => [
  for (final c
      in (_collection[key]! as List<Object?>).cast<Map<String, Object?>>())
    (
      id: c['id']! as String,
      html: c['html']! as bool,
      bytes: switch (c['source']) {
        final String source => utf8.encode(source),
        _ => base64Decode(c['base64']! as String),
      },
      today: c['today']! as String,
      recovered: c['recovered']! as bool,
      diagnostics: (c['diagnostics'] as List<Object?>?)?.cast<String>(),
      target: c['target'] as String?,
      pr: c['pr'] as int?,
    ),
];

/// Os 100 capítulos forjados, cada um com um defeito.
List<BrokenCase> brokenCases() => _read('cases');

/// Os 15 capítulos que variam só a codificação.
List<BrokenCase> encodingCases() => _read('encodings');

/// `nome*{atributos}[filhos]`, com o texto entre aspas e `*` no nó virtual.
String shortTree(DocumentTree tree) {
  String visit(int n) {
    if (tree.kindOf(n) == NodeKind.text) return jsonEncode(tree.textOf(n));
    final out = StringBuffer(tree.localNameOf(n));
    if (tree.isVirtual(n)) out.write('*');
    final attributes = [
      for (final a in tree.attributesOf(n))
        '${tree.names.localNameOf(a.name)}=${a.value}',
    ];
    if (attributes.isNotEmpty) out.write('{${attributes.join(' ')}}');
    final children = tree.childrenOf(n).map(visit).join();
    if (children.isNotEmpty) out.write('[$children]');
    return '$out';
  }

  return tree.childrenOf(tree.documentNode).map(visit).join();
}

/// O texto do erro de XML não faz parte do contrato.
final RegExp _reason = RegExp(r'malformed document \(.*\); read', dotAll: true);

/// Uma linha por diagnóstico, em ordem: código, severidade, local e mensagem,
/// sem o texto do erro de XML do `document.recovered`.
List<String> shortDiagnostics(ParsedDocument document) => [
  for (final d in document.diagnostics)
    '${d.code} ${d.severity.name} ${d.location} '
        '${d.message.replaceFirst(_reason, 'malformed document (…); read')}',
];
