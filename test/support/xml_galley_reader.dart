import 'dart:convert';

import 'package:flutter_test/flutter_test.dart' show fail;
import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:galley/src/core/xml/xml_dom.dart' as galley;
import 'package:galley/src/core/xml/xml_exception.dart' as galley;
import 'package:galley/src/core/xml/xml_parser.dart';
import 'package:galley/src/core/xml/xml_tokenizer.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import 'xml_oracle.dart';

/// Lê [xml] com o `parseXml` do pacote, na mesma forma do [packageOutcome].
XmlOutcome galleyOutcome(String xml) {
  final galley.XmlDocument doc;
  try {
    doc = parseXml(xml);
  } on galley.XmlException catch (e) {
    return (
      accepted: false,
      tree: null,
      offset: e.offset,
      line: e.line,
      column: e.column,
    );
  }
  return (
    accepted: true,
    tree: galleyTree(doc),
    offset: null,
    line: null,
    column: null,
  );
}

/// O mesmo que [packageTree], para a árvore do pacote.
String galleyTree(galley.XmlDocument doc) {
  final out = StringBuffer();
  void line(int depth, String kind, List<String?> fields) =>
      out.writeln('$depth $kind ${jsonEncode(fields)}');
  List<String?> name(galley.XmlName n) => [
    n.qualified,
    n.prefix,
    n.local,
    n.namespaceUri,
  ];

  final pending = [for (final n in doc.children.reversed) (0, n)];
  while (pending.isNotEmpty) {
    final (depth, node) = pending.removeLast();
    switch (node) {
      case galley.XmlElement():
        line(depth, 'elemento', name(node.name));
        for (final a in node.attributes) {
          line(depth, 'atributo', [...name(a.name), a.value]);
        }
        for (final c in node.children.reversed) {
          pending.add((depth + 1, c));
        }
      case galley.XmlText():
        line(depth, 'texto', [node.value]);
      case galley.XmlCDATA():
        line(depth, 'cdata', [node.value]);
      case galley.XmlComment():
        line(depth, 'comentário', [node.value]);
      case galley.XmlProcessing():
        line(depth, 'pi', [node.target, node.value]);
      case galley.XmlDocument():
        throw StateError('documento dentro da árvore');
    }
  }
  final root = doc.rootElement;
  line(0, 'innerText', [root.innerText]);
  line(0, 'innerXml', [root.innerXml]);
  return out.toString();
}

/// Lê [tokenizer] até o fim, retomando depois de cada erro como o
/// `parseEvents`.
///
/// O teto vale para o leitor que não avança: o tempo limite do teste não
/// interrompe um laço síncrono, e a execução travaria.
void drain(
  XmlTokenizer tokenizer, {
  void Function()? onToken,
  void Function(galley.XmlException)? onError,
}) {
  for (var left = tokenizer.source.length + 1; left >= 0; left--) {
    try {
      if (!tokenizer.moveNext()) return;
    } on galley.XmlException catch (e) {
      onError?.call(e);
      continue;
    }
    onToken?.call();
  }
  fail('o leitor não avança: ${jsonEncode(tokenizer.source)}');
}

/// O próximo token ou erro de [t] na forma de [packageEvents], com as posições
/// menos [offset]; `null` no fim.
String? nextToken(XmlTokenizer t, {int offset = 0}) {
  try {
    if (!t.moveNext()) return null;
  } on galley.XmlException catch (e) {
    return 'erro ${e.offset! - offset}';
  }
  return _tokenLine(
    t.kind.name,
    t.start - offset,
    t.end - offset,
    t.name,
    t.value,
    [for (final a in t.attributes) (a.name, a.value, a.singleQuoted)],
    selfClosing: t.isSelfClosing,
  );
}

/// Os tokens e erros de [xml] a partir de [offset], um por linha, com o teto
/// do [drain].
List<String> drainTokens(String xml, {int offset = 0}) {
  final out = <String>[];
  final t = XmlTokenizer(xml, offset: offset);
  while (true) {
    final line = nextToken(t, offset: offset);
    if (line == null) return out;
    out.add(line);
    if (out.length > xml.length) {
      fail('o leitor não avança: ${jsonEncode(xml)}');
    }
  }
}

/// Os eventos e erros do `parseEvents` não validante em [xml].
List<String> packageEvents(String xml) {
  final out = <String>[];
  final events = parseEvents(
    xml,
    entityMapping: linearHtml5Entities,
    withLocation: true,
  ).iterator;
  List<(String, String, bool)> attributes(List<XmlEventAttribute> all) => [
    for (final a in all)
      (a.name, a.value, a.attributeType == XmlAttributeType.SINGLE_QUOTE),
  ];
  while (true) {
    try {
      if (!events.moveNext()) return out;
    } on XmlParserException catch (e) {
      out.add('erro ${e.position}');
      continue;
    }
    final e = events.current;
    String line(
      XmlTokenKind kind, [
      String name = '',
      String value = '',
      List<(String, String, bool)> attributes = const [],
      bool selfClosing = false,
    ]) => _tokenLine(
      kind.name,
      e.start!,
      e.stop!,
      name,
      value,
      attributes,
      selfClosing: selfClosing,
    );
    out.add(switch (e) {
      XmlStartElementEvent() => line(
        XmlTokenKind.startElement,
        e.name,
        '',
        attributes(e.attributes),
        e.isSelfClosing,
      ),
      XmlEndElementEvent() => line(XmlTokenKind.endElement, e.name),
      XmlTextEvent() => line(XmlTokenKind.text, '', e.value),
      XmlCDATAEvent() => line(XmlTokenKind.cdata, '', e.value),
      XmlCommentEvent() => line(XmlTokenKind.comment, '', e.value),
      XmlProcessingEvent() => line(XmlTokenKind.processing, e.target, e.value),
      XmlDoctypeEvent() => line(XmlTokenKind.doctype, e.name),
      XmlDeclarationEvent() => line(
        XmlTokenKind.declaration,
        '',
        '',
        attributes(e.attributes),
      ),
      _ => throw StateError('evento inesperado: ${e.nodeType}'),
    });
  }
}

String _tokenLine(
  String kind,
  int start,
  int end,
  String name,
  String value,
  List<(String, String, bool)> attributes, {
  required bool selfClosing,
}) =>
    '$kind $start-$end ${jsonEncode([
      name,
      value,
      for (final (n, v, single) in attributes) [n, v, single],
      selfClosing,
    ])}';
