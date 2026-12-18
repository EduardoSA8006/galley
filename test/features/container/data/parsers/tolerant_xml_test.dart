import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:galley/src/features/container/data/parsers/tolerant_xml.dart';
import 'package:xml/xml.dart';

import '../../../../support/epub_builder.dart';

/// Árvore canônica: nomes com namespace, atributos e texto. Comentários e
/// instruções ficam de fora, e o texto em volta deles conta como um nó só:
/// o tolerante os descarta e junta esse texto, o estrito guarda os nós.
String _canonical(XmlElement e) {
  final b = StringBuffer('<${e.name.qualified}{${e.name.namespaceUri}}');
  for (final a in e.attributes) {
    b.write(' ${a.name.qualified}{${a.name.namespaceUri}}="${a.value}"');
  }
  b.write('>');
  final text = StringBuffer();
  void flush() {
    if (text.isEmpty) return;
    b.write('T($text)');
    text.clear();
  }

  for (final c in e.children) {
    switch (c) {
      case XmlElement():
        flush();
        b.write(_canonical(c));
      case XmlText():
        text.write(c.value);
      case XmlCDATA():
        flush();
        b.write('C(${c.value})');
      default:
        break;
    }
  }
  flush();
  return (b..write('</>')).toString();
}

XmlElement _strict(String xml) =>
    XmlDocument.parse(xml, entityMapping: linearHtml5Entities).rootElement;

XmlElement _tolerant(String xml, {Set<String> leaves = const {}}) =>
    parseTolerantXml(xml, leaves: leaves)!.rootElement;

/// Entradas patológicas de tamanho n.
final Map<String, String Function(int)> _pathological = {
  'comentários sem fim': (n) => '<a>${'<!--x' * n}',
  'CDATA sem fim': (n) => '<a>${'<![CDATA[x' * n}',
  'instruções sem fim': (n) => '<a>${'<?x' * n}',
  'doctypes sem fim': (n) => '<a>${'<!DOCTYPE x ' * n}',
  'doctypes com subconjunto sem fim': (n) => '<a>${'<!DOCTYPE x [' * n}',
  '"<" no texto': (n) => '<a>${'1 < 2 ' * n}</a>',
  'tags sem aspas': (n) => '<a>${'<b x=1>' * n}',
  'aspas sem fechamento': (n) => '<a>${'<b x="' * n}${"<b y='" * n}',
  '"<" no valor de tag sem fim': (n) => '<a>${'<a x="<a" ' * n}',
  'fechamentos sem par sob pilha funda': (n) => '${'<a>' * n}${'</z>' * n}',
  'fechamentos com caixa trocada sob pilha funda': (n) =>
      '${'<a>' * n}${'</A>' * n}',
  'doctypes com "]" e sem ">" depois': (n) =>
      '<a>${'<!DOCTYPE [>' * n}]${'x' * n}',
};

/// Cada abertura repetida [n] vezes dentro de cada trecho que o preparo
/// trata como conteúdo.
Iterable<MapEntry<String, String>> _crossProduct(int n) sync* {
  const openings = [
    '<!--',
    '<![CDATA[',
    '<?x ',
    '<!DOCTYPE x [',
    '<a b="',
    "<a b='",
    '</a',
    '<!DOCTYPE [>',
  ];
  const wrappers = {
    'instrução inválida': ('<?! ', ' ?>'),
    'valor de tag que não fecha': ('<a b="', '"<'),
    'comentário': ('<!--', '-->'),
    'CDATA': ('<![CDATA[', ']]>'),
    'doctype com "]" e sem ">" depois': ('<!DOCTYPE [', ']'),
  };
  for (final MapEntry(key: where, value: (open, close)) in wrappers.entries) {
    for (final opening in openings) {
      yield MapEntry('$opening em $where', '<r>$open${opening * n}$close</r>');
    }
  }
}

void main() {
  group('XML válido: a árvore do estrito, com o texto em volta de comentários '
      'e instruções num nó só', () {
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
      'texto em volta de comentário e instrução':
          '<a>x<!-- c -->y<?p q?>z<b/>w<!---->v</a>',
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

    test('instrução com alvo inválido vira texto, sem ler o miolo', () {
      for (final pi in ['<?!', '<? ', '<?1']) {
        final root = _tolerant('<a>${pi}x<b/>?></a>');
        expect(root.innerText, '${pi}x?>', reason: pi);
        expect(root.childElements.single.name.local, 'b', reason: pi);
      }
      expect(_tolerant('<a><?pi x<b/>?>y</a>').innerText, 'y');
    });

    test('aspa perdida: a tag termina no ">" antes do próximo "<"', () {
      final root = _tolerant(
        '<a><b x="1 y="2"/>\n<c z="3"/><d t="4>\n<e/></a>',
      );
      expect(root.childElements.map((e) => e.name.local), ['b', 'c', 'd']);
      expect(root.childElements.first.getAttribute('x'), '1 y=');
      expect(root.childElements.first.children, isEmpty);
      final d = root.childElements.last;
      expect(d.getAttribute('t'), '4');
      expect(d.childElements.single.name.local, 'e');
    });

    test('tag que não fecha: o miolo dos valores não vira marcação', () {
      final root = _tolerant('<a><b x="<c/>" <d/></a>');
      expect(root.childElements.map((e) => e.name.local), ['d']);
      expect(root.innerText, '<b x="<c/>" ');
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
    // com n = 80.000). Linear, cada um leva menos de 1 s com n = 200.000;
    // o teto de 20 s só pega o quadrático, mesmo com a máquina carregada.
    for (final MapEntry(key: name, value: build) in _pathological.entries) {
      test(name, () {
        expect(parseTolerantXml(build(200000)), isNotNull);
      }, timeout: const Timeout(Duration(seconds: 20)));
    }
  });

  group('produto cruzado: aberturas dentro do que o preparo pula', () {
    // Cada abertura repetida n vezes dentro de cada trecho que o preparo
    // trata como conteúdo (instrução com alvo inválido, valor de tag que não
    // fecha, comentário, CDATA). Se a leitura do `package:xml` voltasse a
    // esse trecho e o lesse como marcação, varreria até o fim a cada
    // abertura (quadrático).
    for (final MapEntry(key: name, value: xml) in _crossProduct(200000)) {
      test(name, () {
        expect(parseTolerantXml(xml), isNotNull);
      }, timeout: const Timeout(Duration(seconds: 20)));
    }
  });

  group('razão de tempo t(4n)/t(n) < 8 (linear ≈ 4, quadrático ≈ 16)', () {
    final cases = {
      ..._pathological,
      for (final MapEntry(key: name) in _crossProduct(1)) name: null,
    };
    for (final name in cases.keys) {
      test(name, () {
        String build(int n) =>
            _pathological[name]?.call(n) ??
            _crossProduct(n).firstWhere((e) => e.key == name).value;
        int best(String xml) {
          var min = 1 << 62;
          for (var k = 0; k < 3; k++) {
            final sw = Stopwatch()..start();
            parseTolerantXml(xml);
            if (sw.elapsedMicroseconds < min) min = sw.elapsedMicroseconds;
          }
          return min;
        }

        // n dobra até t(n) passar de 10 ms: abaixo disso, o ruído domina a
        // razão, e um caso quadrático rápido passaria despercebido.
        var n = 20000;
        var small = build(n);
        parseTolerantXml(small); // aquece
        var tn = best(small);
        while (tn < 10000 && n < 1280000) {
          n *= 2;
          small = build(n);
          tn = best(small);
        }
        final t4n = best(build(4 * n));
        expect(
          t4n / tn,
          lessThan(8),
          reason: 'n=$n, t(n)=$tn µs, t(4n)=$t4n µs',
        );
      }, timeout: const Timeout(Duration(seconds: 60)));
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
