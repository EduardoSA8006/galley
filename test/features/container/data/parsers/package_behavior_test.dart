import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/parsers/container_xml_parser.dart';
import 'package:galley/src/features/container/data/parsers/encryption_parser.dart';
import 'package:galley/src/features/container/data/parsers/nav_parser.dart';
import 'package:galley/src/features/container/data/parsers/ncx_parser.dart';
import 'package:galley/src/features/container/data/parsers/opf_parser.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/container/domain/models/opf_document.dart';

// O que a abertura faz hoje com XML malformado ou fora da norma e nenhum outro
// teste fixava: a linha do diagnóstico, os aceitos em silêncio e o que muda se
// a leitura do XML mudar por baixo dos parsers. A mensagem não entra.

/// OPF mínimo numa linha só: a linha do erro sai do que o teste põe em volta.
String _opf({
  String head = '',
  String title = 'T',
  String extra = '',
  String tail = '',
}) =>
    '$head<package xmlns="http://www.idpf.org/2007/opf" '
    'xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0"><metadata>'
    '<dc:title>$title</dc:title>$extra</metadata><manifest>'
    '<item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>'
    '</manifest><spine><itemref idref="c"/></spine></package>$tail';

/// `código@location` de cada diagnóstico, em ordem.
List<String> _where(CollectingDiagnosticSink sink) => [
  for (final d in sink.diagnostics) '${d.code}@${d.location}',
];

/// Níveis de `navPoint` aninhados, do mais fundo para fora.
String _ncx(int levels) =>
    '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>'
    '${'<navPoint><navLabel><text>N</text></navLabel><content src="a.xhtml"/>' * levels}'
    '${'</navPoint>' * levels}</navMap></ncx>';

int _depth(List<NavPoint> points) {
  var depth = 0;
  for (var level = points; level.isNotEmpty; level = level.single.children) {
    depth++;
  }
  return depth;
}

void main() {
  late CollectingDiagnosticSink sink;
  setUp(() => sink = CollectingDiagnosticSink());

  OpfDocument read(String xml) => parseOpf(xml, opfPath: 'o.opf', sink: sink);

  /// Lê [xml] e confere que o estrito o aceitou: o único diagnóstico é o do
  /// identificador, que o OPF mínimo não tem.
  OpfDocument readClean(String xml) {
    final doc = read(xml);
    expect(_where(sink), ['opf.uniqueIdentifierMissing@null']);
    return doc;
  }

  group('linha do document.recovered por tipo de erro', () {
    for (final (name, xml, location) in [
      (
        'doctype PUBLIC incompleto',
        _opf(head: '<!DOCTYPE package PUBLIC "x">\n'),
        'o.opf:1',
      ),
      ('CR sozinho', _opf(head: '\r\r', extra: '<b>'), 'o.opf:3'),
      ('CRLF', _opf(head: '\r\n\r\n', extra: '<b>'), 'o.opf:3'),
      ('segunda raiz', _opf(tail: '\n<x/>'), 'o.opf:2'),
      (
        'raiz sem fechamento',
        _opf().replaceFirst('</package>', '\n'),
        'o.opf:2',
      ),
      ('comentário sem fim', _opf(extra: '\n<!-- x'), 'o.opf:2'),
      (
        'atributos colados',
        _opf(head: '\n').replaceFirst('" href', '"href'),
        'o.opf:2',
      ),
      (
        'declaração dentro: sem linha',
        _opf(extra: '\n<?xml version="1.0"?>'),
        'o.opf',
      ),
      ('doctype dentro: sem linha', _opf(extra: '\n<!DOCTYPE x>'), 'o.opf'),
    ]) {
      test(name, () {
        final doc = read(xml);
        expect(doc.metadata.titles.single.text, 'T');
        expect(doc.manifest.keys, ['c']);
        expect(_where(sink).first, 'document.recovered@$location');
      });
    }
  });

  group('OPF fora da norma que abre limpo', () {
    test('atributo duplicado: vale o primeiro', () {
      final doc = readClean(_opf().replaceFirst('id="c"', 'id="c" id="z"'));
      expect(doc.manifest.keys, ['c']);
    });

    test('"<" em valor de atributo', () {
      final doc = readClean(_opf().replaceFirst('c.xhtml', 'a<b.xhtml'));
      expect(doc.manifest['c']!.path, 'a<b.xhtml');
    });

    for (final (name, head, source, title) in [
      (
        'referência numérica inválida fica literal',
        '',
        '&#xFFFFFFFF;&#x;&#65;&#x42;&;&',
        '&#xFFFFFFFF;&#x;AB&;&',
      ),
      ('controle e NUL', '', 'a\u0001b\u0000c', 'a\u0001b\u0000c'),
      (
        'entidade do DTD não é expandida',
        '<!DOCTYPE package [<!ENTITY t "exp">]>',
        '&t;',
        '&t;',
      ),
      (
        'DTD externa não é buscada',
        '<!DOCTYPE package SYSTEM "file:///etc/passwd">',
        'T',
        'T',
      ),
    ]) {
      test(name, () {
        final doc = readClean(_opf(head: head, title: source));
        expect(doc.metadata.titles.single.text.codeUnits, title.codeUnits);
      });
    }

    test('todo com prefixo', () {
      final doc = readClean(
        '<o:package xmlns:o="http://www.idpf.org/2007/opf" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0">'
        '<o:metadata><dc:title>T</dc:title></o:metadata><o:manifest>'
        '<o:item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>'
        '</o:manifest><o:spine><o:itemref idref="c"/></o:spine></o:package>',
      );
      expect(doc.metadata.titles.single.text, 'T');
      expect(doc.manifest, hasLength(1));
      expect(doc.spine.items, hasLength(1));
    });
  });

  test('OPF com namespace estranho herdado não é um pacote', () {
    final xml = _opf().replaceFirst(
      'http://www.idpf.org/2007/opf',
      'http://outro/',
    );
    expect(() => read(xml), throwsA(isA<MissingPackageDocumentException>()));
    expect(_where(sink), isEmpty);
  });

  group('marcação da descrição do OPF', () {
    String? description(String xml) =>
        readClean(_opf(extra: '<dc:description>$xml</dc:description>'))
            .metadata
            .description;

    test('aspas, escapes, elemento vazio, comentário, PI e CDATA', () {
      expect(
        description(
          '<p class=\'a"b\' t="1\t2">x &amp; ]]&gt;<i></i><br/><!--c-->'
          '<?p  z?><![CDATA[<]]>\u0007</p>',
        ),
        '<p class=\'a"b\' t="1&#x9;2">x &amp; ]]&gt;<i></i><br/><!--c-->'
        '<?p z?><![CDATA[<]]>&#x7;</p>',
      );
    });

    test('CRLF não é normalizado', () {
      const xml = 'a\r\nb<i>c\r\nd</i>';
      expect(description(xml), xml);
    });

    test('500 níveis de aninhamento', () {
      final xml = '${'<b>' * 500}x${'</b>' * 500}';
      expect(xml, hasLength(500 * 7 + 1));
      expect(description(xml), xml);
    });
  });

  group('teto de aninhamento do NCX', () {
    for (final (levels, depth) in [(63, 63), (64, 64), (65, 64), (200, 64)]) {
      test('$levels níveis', () {
        final nav = parseNcx(_ncx(levels), ncxPath: 't.ncx', sink: sink)!;
        expect(_depth(nav.toc), depth);
        expect(_where(sink), [if (levels >= 64) 'nav.tooDeep@t.ncx']);
      });
    }
  });

  test('container com prefixo: o rootfile não é achado', () {
    final paths = parseContainerXml(
      '<c:container xmlns:c="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<c:rootfiles><c:rootfile full-path="o.opf" '
      'media-type="application/oebps-package+xml"/></c:rootfiles>'
      '</c:container>',
      sink,
    );
    expect(paths, isEmpty);
    expect(_where(sink), isEmpty);
  });

  test('encryption malformado é ignorado, sem linha', () {
    expect(parseEncryptionXml('<e>\n<a></e>', sink), isEmpty);
    expect(_where(sink), ['encryption.invalid@META-INF/encryption.xml']);
  });

  test('encryption com Algorithm repetido: vale o primeiro', () {
    final resources = parseEncryptionXml(
      '<encryption><EncryptedData>'
      '<EncryptionMethod Algorithm="A" Algorithm="B"/>'
      '<CipherReference URI="f.otf"/></EncryptedData></encryption>',
      sink,
    );
    expect(resources, const [EncryptedResource(path: 'f.otf', algorithm: 'A')]);
    expect(_where(sink), isEmpty);
  });

  test('nav malformado sem sumário: null, sem linha', () {
    final nav = parseNavDocument(
      '<nav>\n<a></nav>',
      navPath: 'n.xhtml',
      sink: sink,
    );
    expect(nav, isNull);
    expect(_where(sink), ['nav.invalid@n.xhtml']);
  });
}
