import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:galley/src/features/container/data/parsers/tolerant_xml.dart';
import 'package:xml/xml.dart';

import '../../../../support/epub_builder.dart';

/// Árvore canônica: nomes com namespace, atributos e texto (comentários e
/// instruções de fora).
String _canonical(XmlElement e) {
  final b = StringBuffer('<${e.name.qualified}{${e.name.namespaceUri}}');
  for (final a in e.attributes) {
    b.write(' ${a.name.qualified}{${a.name.namespaceUri}}="${a.value}"');
  }
  b.write('>');
  for (final c in e.children) {
    switch (c) {
      case XmlElement():
        b.write(_canonical(c));
      case XmlText():
        b.write('T(${c.value})');
      case XmlCDATA():
        b.write('C(${c.value})');
      default:
        break;
    }
  }
  return (b..write('</>')).toString();
}

XmlElement _strict(String xml) =>
    XmlDocument.parse(xml, entityMapping: linearHtml5Entities).rootElement;

XmlElement _tolerant(String xml, {Set<String> leaves = const {}}) =>
    parseTolerantXml(xml, leaves: leaves)!.rootElement;

void main() {
  group('XML válido: a mesma árvore do estrito', () {
    final docs = {
      'opf3': opf3(
        title: 'Caf&eacute; &amp; <![CDATA[x<y]]>',
        manifest:
            '<item id="c1" href="a%20b.xhtml" media-type="application/xhtml+xml"'
            ' properties="nav  svg"/>',
        spine: '<itemref idref="c1" linear="no"/>',
        extraMetadata:
            '<!-- comentário --><?pi x?>'
            '<dc:description><p>Um <b>dois</b></p>\n</dc:description>'
            '<meta property="belongs-to-collection" id="s">Série</meta>'
            '<meta refines="#s" property="group-position">2</meta>',
        packageAttrs: 'xml:lang="pt-BR" prefix="a: http://a/"',
      ),
      'opf2': opf2(
        extraMetadata: '<meta name="cover" content="img"/>',
        identifierAttrs: 'opf:scheme="ISBN"',
      ),
      'ncx':
          '<?xml version="1.0"?><!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx//EN" '
          '"http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">'
          '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>'
          '<navPoint id="a" playOrder="1"><navLabel><text>A</text></navLabel>'
          '<content src="a.xhtml#x"/></navPoint></navMap></ncx>',
      'nav':
          '<html xmlns="http://www.w3.org/1999/xhtml" '
          'xmlns:epub="http://www.idpf.org/2007/ops"><head><meta '
          'charset="utf-8"/></head><body><nav epub:type="toc"><ol><li>'
          '<a href="a.xhtml">A&nbsp;1</a></li></ol></nav></body></html>',
      'container':
          '<container version="1.0" '
          'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/c.opf" '
          'media-type="application/oebps-package+xml"/></rootfiles>'
          '</container>',
    };
    for (final MapEntry(key: name, value: xml) in docs.entries) {
      test(name, () {
        expect(
          _canonical(_tolerant(xml, leaves: const {'item', 'meta'})),
          _canonical(_strict(xml)),
        );
      });
    }
  });

  group('reparos', () {
    test('fechamento fecha até o de mesmo nome; sem abertura, descartado', () {
      final root = _tolerant('<a><b><c>x</b></z>y</a>');
      expect(_canonical(root), _canonical(_strict('<a><b><c>x</c></b>y</a>')));
    });

    test('fechamento com caixa trocada casa sem diferença de caixa', () {
      expect(
        _canonical(_tolerant('<a><B>x</b>y</a>')),
        _canonical(_strict('<a><B>x</B>y</a>')),
      );
    });

    test('leaves não têm filhos; siblings fecham o irmão', () {
      final leaf = parseTolerantXml(
        '<m><item id="1"><item id="2"></m>',
        leaves: const {'item'},
      )!.rootElement;
      expect(leaf.childElements.map((e) => e.getAttribute('id')), ['1', '2']);
      final li = parseTolerantXml(
        '<ol><li>1<li>2<li><ol><li>3</ol></ol>',
        siblings: const {'li'},
      )!.rootElement;
      expect(li.childElements, hasLength(3));
      expect(li.childElements.last.childElements.single.innerText, '3');
    });

    test('controle: sem leaves, o item sem fechamento engole o irmão', () {
      final root = _tolerant('<m><item id="1"><item id="2"></m>');
      expect(root.childElements, hasLength(1));
    });

    test('tag leniente: sem aspas, sem valor, "<" no valor, entidades', () {
      final e = _tolerant(
        '<a><b x=1 y=caf&eacute; z t="1<2" x="dup" u=v/>w</a>',
      ).childElements.single;
      expect(e.attributes.map((a) => '${a.name.qualified}=${a.value}'), [
        'x=1',
        'y=café',
        'z=',
        't=1<2',
        'u=v',
      ]);
      expect(e.children, isEmpty);
      expect(e.parentElement!.innerText, 'w');
    });

    test('"<" que não abre marcação fica no texto, num nó só', () {
      final root = _tolerant('<a>1 < 2 <3</a>');
      expect(root.children.single, isA<XmlText>());
      expect(root.innerText, '1 < 2 <3');
    });

    test('comentário, CDATA e instrução sem fim viram texto', () {
      for (final open in ['<!--', '<![CDATA[', '<?']) {
        final root = _tolerant('<a>x${open}y<b/></a>');
        expect(root.innerText, 'x${open}y', reason: open);
        expect(root.childElements.single.name.local, 'b', reason: open);
      }
    });

    test('doctype sai; sem fim, vira texto', () {
      expect(
        _canonical(_tolerant('<!DOCTYPE a [<!ENTITY x "y">]><a>1</a>')),
        _canonical(_strict('<a>1</a>')),
      );
      expect(_tolerant('<a>x<!DOCTYPE [y</a>').innerText, 'x<!DOCTYPE [y');
    });

    test('fechamento sem par sob pilha funda é descartado', () {
      final root = _tolerant('<a><b><c></z></C>x</a>');
      expect(_canonical(root), _canonical(_strict('<a><b><c/>x</b></a>')));
    });

    test('texto fora da raiz é ignorado; elemento depois dela a reabre', () {
      final root = _tolerant('lixo<a>1</a>mais<b/>fim');
      expect(_canonical(root), _canonical(_strict('<a>1<b/>fim</a>')));
    });

    test('sem elemento raiz → null', () {
      for (final xml in ['', 'texto', '<!-- só -->', '<', '<a']) {
        expect(parseTolerantXml(xml), isNull, reason: xml);
      }
    });

    test('namespaces resolvidos como no estrito', () {
      final root = _tolerant(
        '<package xmlns="http://www.idpf.org/2007/opf" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata>'
        '<dc:title>T</metadata></package>',
      );
      final title = root.descendantElements.singleWhere(
        (e) => e.name.local == 'title',
      );
      expect(title.name.namespaceUri, 'http://purl.org/dc/elements/1.1/');
      expect(root.name.namespaceUri, 'http://www.idpf.org/2007/opf');
    });
  });

  group('tempo linear em entrada patológica', () {
    // O EPUB é entrada não confiável: um caso quadrático trava o app com um
    // livro forjado. Quadrático, cada caso faria ~10^10 a 10^11 operações
    // (minutos: a versão que reiniciava a leitura a cada tag levava ~5 s com
    // n = 50.000, e a que varria a pilha a cada fechamento passou de 3 min
    // com n = 80.000). Linear, cada um leva menos de 1 s com n = 200.000
    // (medido: 4× a entrada, ~4× o tempo); o teto de 20 s só pega o
    // quadrático, mesmo com a máquina carregada.
    const n = 200000;
    final cases = {
      'comentários sem fim': '<a>${'<!--x' * n}',
      'CDATA sem fim': '<a>${'<![CDATA[x' * n}',
      'instruções sem fim': '<a>${'<?x' * n}',
      'doctypes sem fim': '<a>${'<!DOCTYPE x ' * n}',
      'doctypes com subconjunto sem fim': '<a>${'<!DOCTYPE x [' * n}',
      '"<" no texto': '<a>${'1 < 2 ' * n}</a>',
      'tags sem aspas': '<a>${'<b x=1>' * n}',
      'aspas sem fechamento': '<a>${'<b x="' * n}${"<b y='" * n}',
      '"<" no valor de tag sem fim': '<a>${'<a x="<a" ' * n}',
      'fechamentos sem par sob pilha funda': '${'<a>' * n}${'</z>' * n}',
      'fechamentos com caixa trocada sob pilha funda':
          '${'<a>' * n}${'</A>' * n}',
    };
    for (final MapEntry(key: name, value: xml) in cases.entries) {
      test(name, () {
        expect(parseTolerantXml(xml), isNotNull);
      }, timeout: const Timeout(Duration(seconds: 20)));
    }
  });

  group('recoveredDiagnostic', () {
    test('warning document.recovered na linha do erro do estrito', () {
      try {
        _strict('<a>\n<b>\n</a>');
        fail('o estrito devia recusar');
      } on XmlException catch (e) {
        final d = recoveredDiagnostic(e, 'OEBPS/x.opf');
        expect(d.code, DiagnosticCodes.recovered);
        expect(d.severity, DiagnosticSeverity.warning);
        expect(d.location, 'OEBPS/x.opf:3');
        expect(d.message, contains('modo tolerante'));
      }
    });

    test('sem posição: só o caminho', () {
      final d = recoveredDiagnostic(XmlParserException('x'), 'p.opf');
      expect(d.location, 'p.opf');
    });
  });
}
