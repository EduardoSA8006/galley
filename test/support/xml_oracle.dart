import 'dart:convert';

import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:xml/xml.dart';

/// Resultado da leitura estrita de um documento.
///
/// `tree` só no aceito (ver [packageTree]); `offset`, `line` e `column` são
/// nulos no aceito e no recusado sem posição. A mensagem do erro fica de fora:
/// não faz parte do contrato.
typedef XmlOutcome = ({
  bool accepted,
  String? tree,
  int? offset,
  int? line,
  int? column,
});

/// Lê [xml] com o `XmlDocument.parse`, como os parsers da abertura.
XmlOutcome packageOutcome(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml, entityMapping: linearHtml5Entities);
  } on XmlException catch (e) {
    final (offset, line, column) = switch (e) {
      XmlFormatException(
        buffer: _?,
        :final position?,
        :final line,
        :final column,
      ) =>
        (position, line, column),
      _ => (null, null, null),
    };
    return (
      accepted: false,
      tree: null,
      offset: offset,
      line: line,
      column: column,
    );
  }
  return (
    accepted: true,
    tree: packageTree(doc),
    offset: null,
    line: null,
    column: null,
  );
}

/// Forma canônica de [doc]: uma linha por nó, em pré-ordem, com a
/// profundidade na frente e tudo entre aspas. No fim, o `innerText` e o
/// `innerXml` da raiz.
///
/// Declaração e doctype ficam de fora: os parsers do pacote não os usam.
String packageTree(XmlDocument doc) {
  final out = StringBuffer();
  void line(int depth, String kind, List<String?> fields) =>
      out.writeln('$depth $kind ${jsonEncode(fields)}');
  List<String?> name(XmlName n) => [
    n.qualified,
    n.prefix,
    n.local,
    n.namespaceUri,
  ];

  // Pilha explícita: o percurso não pode estourar com aninhamento fundo.
  final pending = [for (final n in doc.children.reversed) (0, n)];
  while (pending.isNotEmpty) {
    final (depth, node) = pending.removeLast();
    switch (node) {
      case XmlElement():
        line(depth, 'elemento', name(node.name));
        for (final a in node.attributes) {
          line(depth, 'atributo', [...name(a.name), a.value]);
        }
        for (final c in node.children.reversed) {
          pending.add((depth + 1, c));
        }
      case XmlText():
        line(depth, 'texto', [node.value]);
      case XmlCDATA():
        line(depth, 'cdata', [node.value]);
      case XmlComment():
        line(depth, 'comentário', [node.value]);
      case XmlProcessing():
        line(depth, 'pi', [node.target, node.value]);
      case XmlDeclaration() || XmlDoctype():
        break;
      default:
        throw StateError('nó inesperado: ${node.nodeType}');
    }
  }
  final root = doc.rootElement;
  line(0, 'innerText', [root.innerText]);
  line(0, 'innerXml', [root.innerXml]);
  return out.toString();
}
