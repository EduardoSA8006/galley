import 'dart:isolate';
import 'dart:math';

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

  test(
    'children e attributes são só de leitura, sem visão nova por acesso',
    () {
      final root = parseXml('<a b="1"><c/></a>').rootElement;
      final before = root.children;
      expect(() => before.add(XmlText('x')), throwsUnsupportedError);
      expect(() => before.clear(), throwsUnsupportedError);
      expect(() => root.attributes.clear(), throwsUnsupportedError);
      expect(root.children, same(before));
      root.append(XmlText('x'));
      expect(root.children, hasLength(2));
      final empty = root.childElements.single;
      expect(() => empty.children.add(XmlText('x')), throwsUnsupportedError);
    },
  );

  group('namespaces iguais aos do package:xml:', () {
    for (final (name, xml) in [
      ('não declarado', '<a xmlns="u"><z:b z:c="1" d="2"/></a>'),
      (
        'redeclarado e de volta',
        '<p:a xmlns:p="1"><p:b xmlns:p="2" p:x=""><p:c/></p:b><p:d/></p:a>',
      ),
      ('padrão vazio', '<a xmlns="u"><b xmlns="" c="1"><d/></b><e/></a>'),
      ('prefixo vazio', '<p:a xmlns:p="u"><p:b xmlns:p=""><p:c/></p:b></p:a>'),
      ('xml: e xmlns:', '<a xmlns="u" xml:lang="x" xmlns:p="v" p:q=""/>'),
      ('xml: declarado', '<a xmlns:xml="w" xml:lang="x"><xml:b/></a>'),
      ('xmlns: declarado', '<a xmlns:xmlns="w" xmlns:p="v"><xmlns:b/></a>'),
      (
        'declaração repetida: vale a primeira',
        '<p:a xmlns:p="1" xmlns="2" xmlns:p="3" xmlns="4" q=""><b/></p:a>',
      ),
      (
        'nomes malformados',
        '<a xmlns:="1" xmlns::="2" xmlns:b:c="3" xmlnsx="4" :xmlns="5">'
            '<b:c/><:d/><b/><xmlnsx:e/></a>',
      ),
      (
        'muitos prefixos, declarados fora de ordem',
        '<a>${[for (var i = 0; i < 64; i++) '<p${i * 37 % 64}:b xmlns:p${i * 37 % 64}="$i" xmlns:p${i * 11 % 64}="r$i">'].join()}'
            '${[for (var i = 0; i < 70; i++) '<p$i:c/>'].join()}'
            '${[for (var i = 63; i >= 0; i--) '</p${i * 37 % 64}:b><p$i:d/>'].join()}</a>',
      ),
    ]) {
      test(name, () {
        final outcome = galleyOutcome(xml);
        expect(outcome.accepted, isTrue);
        expect(outcome, packageOutcome(xml));
      });
    }

    test('declarações sorteadas', () {
      final random = Random(3);
      for (var i = 0; i < 300; i++) {
        final out = StringBuffer();
        final open = <String>[];
        String name() => ['', 'p:', 'q:', 'r:', 's:'][random.nextInt(5)];
        for (var n = 0; n < 30; n++) {
          if (n > 0 && open.length > 1 && random.nextInt(3) == 0) {
            out.write('</${open.removeLast()}>');
            continue;
          }
          open.add('${name()}e');
          out.write('<${open.last}');
          for (var k = random.nextInt(4); k > 0; k--) {
            out.write(' xmlns${['', ':p', ':q', ':r'][random.nextInt(4)]}');
            out.write('="${['', 'u$n', 'v$k'][random.nextInt(3)]}"');
          }
          out.write(' ${name()}x="">');
        }
        out.writeAll([for (final e in open.reversed) '</$e>']);
        expect(galleyOutcome('$out'), packageOutcome('$out'), reason: '$out');
      }
    });
  });

  group('namespaceUri de todos os nomes em tempo linear:', () {
    /// Passos da montagem dos escopos e da consulta de todo nome de [xml].
    int steps(String xml) {
      final root = parseXml(xml).rootElement;
      for (final e in [root, ...root.descendantElements]) {
        e.name.namespaceUri;
        for (final a in e.attributes) {
          a.name.namespaceUri;
        }
      }
      return root.debugScopeSteps;
    }

    String nested(int n, String Function(int i) tag, {String root = ''}) =>
        '<r xmlns="u"$root>${[for (var i = 0; i < n; i++) '<${tag(i)}>'].join()}'
        '${[for (var i = n - 1; i >= 0; i--) '</${tag(i).split(' ').first}>'].join()}</r>';

    for (final (name, build) in <(String, String Function(int))>[
      ('aninhamento', (n) => nested(n, (i) => 'item a="1"')),
      (
        'aninhamento sem prefixo declarado',
        (n) => nested(n, (i) => 'x:i x:a=""'),
      ),
      ('atributos repetidos', (n) => '<nav xmlns="u" ${'x:type="a" ' * n}/>'),
      (
        'declarações repetidas',
        (n) => '<p:nav xmlns="u" ${'xmlns:p="a" ' * n}/>',
      ),
      (
        'muitos xmlns:pN num elemento',
        (n) =>
            '<r xmlns="u" ${[for (var i = 0; i < n; i++) 'xmlns:p$i="v"'].join(' ')}>'
            '${[for (var i = 0; i < n; i++) '<p$i:e/>'].join()}</r>',
      ),
      (
        'um xmlns:pN por nível, cada nome com o do outro extremo',
        (n) => nested(
          n,
          (i) => 'p${n - 1 - i}:e xmlns:p${i.toString().padLeft(6, '0')}=""',
        ),
      ),
      (
        'um xmlns:pN por nível, em ordem, nomes não declarados',
        (n) =>
            nested(n, (i) => 'z$i:e xmlns:p${i.toString().padLeft(6, '0')}=""'),
      ),
    ]) {
      test(name, () {
        final small = steps(build(500));
        final big = steps(build(4000));
        // 8 vezes o tamanho; o log n do índice soma menos de metade disso.
        expect(small, greaterThanOrEqualTo(500));
        expect(big, lessThan(12 * small), reason: '$small → $big');
        // Até 3 nomes ou declarações por n, cada um com log2(4000) = 12.
        expect(big, lessThan(4000 * 3 * 30), reason: '$small → $big');
      });
    }
  });

  test('elemento que já tem filhos não entra noutro', () {
    // Os filhos ficariam com os namespaces de antes.
    final root = XmlElement(
      XmlName('a'),
      attributes: [XmlAttribute(XmlName('xmlns'), 'u')],
    );
    final b = XmlElement(XmlName('b'))..append(XmlElement(XmlName('c')));
    expect(() => root.append(b), throwsStateError);
    expect(root.children, isEmpty);
    expect(b.parent, isNull);
    // No documento pode: ele não declara nada.
    expect((XmlDocument()..append(b)).rootElement, same(b));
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
