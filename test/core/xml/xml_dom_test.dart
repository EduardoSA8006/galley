import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/xml_dom.dart';
import 'package:galley/src/core/xml/xml_parser.dart';
import 'package:galley/src/core/xml/xml_tokenizer.dart';

import '../../support/xml_galley_reader.dart';
import '../../support/xml_oracle.dart';
import '../../support/xml_samples.dart';

void main() {
  test('200.000 níveis não estouram a pilha', () {
    const depth = 200000;
    final xml = '${'<a>' * depth}x${'</a>' * depth}';
    final doc = parseXml(xml);
    final root = doc.rootElement;
    expect(root.innerText, 'x');
    expect(root.innerXml == xml.substring(3, xml.length - 4), isTrue);
    expect(doc.innerXml == xml, isTrue);
    expect(root.descendantElements.length, depth - 1);
    final deepest = root.descendantElements.last;
    expect(deepest.document, same(doc));
    expect(deepest.name.namespaceUri, isNull);
  });

  test('descendantElements em ordem, sem o próprio nó', () {
    final doc = parseXml('<a><b><c/>x<d/></b><!--c--><c/></a>');
    Iterable<String> names(XmlNode n) =>
        n.descendantElements.map((e) => e.name.qualified);
    expect(names(doc), ['a', 'b', 'c', 'd', 'c']);
    expect(names(doc.rootElement), ['b', 'c', 'd', 'c']);
    expect(doc.rootElement.childElements.map((e) => e.name.local), ['b', 'c']);
    expect(doc.findAllElements('c'), hasLength(2));
  });

  test('findAllElements e getAttribute comparam o nome qualificado', () {
    final doc = parseXml('<c:a c:x="1" x="2" x="3"><c:b/><b/></c:a>');
    expect(doc.findAllElements('b').single.name.qualified, 'b');
    expect(doc.findAllElements('c:b').single.name.prefix, 'c');
    final root = doc.rootElement;
    expect(root.getAttribute('x'), '2');
    expect(root.getAttribute('c:x'), '1');
    expect(root.getAttribute('y'), isNull);
    expect(root.attributes, hasLength(3));
  });

  test('selfClosing é falso só no fechado por tag e sem filhos', () {
    final root = parseXml('<a><i></i><br/><p>x</p></a>').rootElement;
    expect(root.childElements.map((e) => e.selfClosing), [false, true, true]);
    expect(root.selfClosing, isTrue);
    expect(root.innerXml, '<i></i><br/><p>x</p>');
  });

  test('elemento criado à mão e sem pai', () {
    final e = XmlElement(XmlName('p:metadata'));
    expect(e.document, isNull);
    expect(e.parent, isNull);
    expect(e.name.namespaceUri, isNull);
    expect(e.childElements, isEmpty);
    expect(e.innerXml, '');
    expect((e.name.prefix, e.name.local), ('p', 'metadata'));
  });

  test('árvore montada com append', () {
    final child = XmlElement(
      XmlName('p:b'),
      attributes: [XmlAttribute(XmlName('c'), "x'<", singleQuoted: true)],
    );
    final root = XmlElement(
      XmlName('a'),
      attributes: [
        XmlAttribute(XmlName('xmlns'), 'u'),
        XmlAttribute(XmlName('xmlns:p'), 'v'),
      ],
    )..append(child);
    final doc = XmlDocument()..append(root);
    child
      ..append(XmlText('1 < 2'))
      ..append(XmlCDATA('&'));
    expect(child.parentElement, same(root));
    expect((root.parent, root.parentElement), (doc, null));
    expect(child.document, same(doc));
    expect(child.name.namespaceUri, 'v');
    expect(child.attributes.single.name.namespaceUri, 'u');
    expect(child.innerText, '1 < 2&');
    expect(root.innerXml, "<p:b c='x&apos;&lt;'>1 &lt; 2<![CDATA[&]]></p:b>");
    expect(() => XmlText('x').append(XmlText('y')), throwsUnsupportedError);
  });

  test('dois leitores alternados não interferem um no outro', () {
    // Doctype com subconjunto e erros: os dois usam as tabelas e os índices.
    const a = '<!DOCTYPE a [<!ENTITY x "]>">]><a b="1">x<c d="</a><!-- z';
    const b = "<!DOCTYPE b [<!DOCTYPE c [<!--]>--> ]x><b c='&amp;'/><?p q";
    final tokenizers = [XmlTokenizer(a), XmlTokenizer(b)];
    final alternated = [<String>[], <String>[]];
    for (var round = 0; round < a.length + b.length; round++) {
      for (final (i, t) in tokenizers.indexed) {
        final line = nextToken(t);
        if (line != null) alternated[i].add(line);
      }
    }
    expect(alternated, [drainTokens(a), drainTokens(b)]);
  });

  test('o mesmo texto no worker e no raiz, ao mesmo tempo', () async {
    final xml = xmlSamples()['opf3']!;
    final expected = packageOutcome(xml);
    final worker = Isolate.run(() => galleyOutcome(xml));
    final here = [for (var i = 0; i < 20; i++) galleyOutcome(xml)];
    expect(here, everyElement(expected));
    expect(await worker, expected);
  });
}
