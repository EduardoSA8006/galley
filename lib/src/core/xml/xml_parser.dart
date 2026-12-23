import 'xml_dom.dart';
import 'xml_exception.dart';
import 'xml_tokenizer.dart';

/// Lê [source] com as regras do `XmlDocument.parse` do `package:xml` 6.6.1,
/// que aceita vários documentos fora da norma (atributo repetido, texto fora
/// da raiz).
///
/// Lança [XmlException] no primeiro erro, na ordem do documento e com a
/// posição do `package:xml`: o início do token nos de aninhamento e de ordem,
/// o fim do texto no que falta fechar. Declaração ou doctype dentro de
/// elemento é erro sem posição.
XmlDocument parseXml(String source) {
  final tokens = XmlTokenizer(source);
  Never fail(String message, int offset) =>
      throw XmlException(message, source: source, offset: offset);

  final document = XmlDocument();
  // Os elementos abertos são os ancestrais deste.
  XmlElement? open;
  var hasDeclaration = false;
  var hasDoctype = false;
  var hasRoot = false;

  void add(XmlNode node) => (open ?? document).append(node);

  while (tokens.moveNext()) {
    switch (tokens.kind) {
      case XmlTokenKind.startElement:
        if (open == null) {
          if (hasRoot) fail('Unexpected root element', tokens.start);
          hasRoot = true;
        }
        final element = XmlElement(
          XmlName(tokens.name),
          attributes: [
            for (final a in tokens.attributes)
              XmlAttribute(
                XmlName(a.name),
                a.value,
                singleQuoted: a.singleQuoted,
              ),
          ],
        );
        add(element);
        if (!tokens.isSelfClosing) open = element;
      case XmlTokenKind.endElement:
        final name = tokens.name;
        if (open == null) fail('Unexpected </$name>', tokens.start);
        final expected = open.name.qualified;
        if (name != expected) {
          fail('Expected </$expected>, but found </$name>', tokens.start);
        }
        open.selfClosing = open.children.isNotEmpty;
        open = open.parentElement;
      case XmlTokenKind.text:
        add(XmlText(tokens.value));
      case XmlTokenKind.cdata:
        add(XmlCDATA(tokens.value));
      case XmlTokenKind.comment:
        add(XmlComment(tokens.value));
      case XmlTokenKind.processing:
        add(XmlProcessing(tokens.name, tokens.value));
      case XmlTokenKind.declaration:
        if (open != null) {
          throw XmlException('Unexpected XML declaration', source: source);
        }
        if (hasDeclaration || hasDoctype || hasRoot) {
          fail('Unexpected XML declaration', tokens.start);
        }
        hasDeclaration = true;
      case XmlTokenKind.doctype:
        if (open != null) {
          throw XmlException('Unexpected doctype', source: source);
        }
        if (hasDoctype || hasRoot) fail('Unexpected doctype', tokens.start);
        hasDoctype = true;
    }
  }
  if (open != null) fail('Missing </${open.name.qualified}>', source.length);
  if (!hasRoot) fail('Expected a single root element', source.length);
  return document;
}
