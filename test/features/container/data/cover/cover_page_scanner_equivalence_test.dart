import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/cover/cover_page_scanner.dart';

import '../../../../support/xml_cases.dart';
import '../../../../support/xml_fragments.dart';
import '../../../../support/xml_samples.dart';
import 'cover_page_scanner_legacy.dart';

const String _page = 'OEBPS/Text/cover.xhtml';

typedef _Scanner = CoverPageImage? Function(
  String xhtml, {
  required String pagePath,
  bool strict,
  bool guideTitlePage,
});

/// O resultado de [scan], ou o tipo do que ele lançou.
Object? _outcome(
  _Scanner scan,
  String xhtml, {
  bool strict = false,
  bool guideTitlePage = false,
}) {
  try {
    final r = scan(
      xhtml,
      pagePath: _page,
      strict: strict,
      guideTitlePage: guideTitlePage,
    );
    return r == null ? null : '${r.marked} ${jsonEncode(r.paths)}';
  } on Object catch (e) {
    return 'lançou ${e.runtimeType}';
  }
}

/// A mesma capa pelos dois caminhos, com e sem o filtro de folha de rosto.
/// Devolve se há capa.
bool _same(String xhtml) {
  for (final (strict, guide) in [(true, false), (true, true), (false, false)]) {
    expect(
      _outcome(scanCoverPage, xhtml, strict: strict, guideTitlePage: guide),
      _outcome(
        legacyScanCoverPage,
        xhtml,
        strict: strict,
        guideTitlePage: guide,
      ),
      reason: jsonEncode(xhtml),
    );
  }
  return _outcome(scanCoverPage, xhtml) != null;
}

/// [content] ao lado de uma imagem que só o caminho do DOM acha: o regex de
/// reserva não conhece `h:img`. Assim o resultado mostra também se a página
/// foi aceita pelo leitor de XML.
String _domOnly(String content) =>
    '<html xmlns:h="http://www.w3.org/1999/xhtml"><body>'
    '<h:img alt="Capa" src="c.jpg"/>$content</body></html>';

/// Páginas de capa de formas variadas; também a base das mutações.
const Map<String, String> _pages = {
  'svg com image e CRLF':
      '<?xml version="1.0" encoding="utf-8"?>\r\n<!DOCTYPE html>\r\n'
      '<html xmlns="http://www.w3.org/1999/xhtml">\r\n<head>'
      '<title>Capa</title></head>\r\n<body>\r\n'
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'xmlns:xlink="http://www.w3.org/1999/xlink">\r\n'
      '<title>Capa</title><image width="1" xlink:href="../i/c%201.jpg"/>'
      '</svg>\r\n</body></html>',
  'tudo com prefixo':
      '<h:html xmlns:h="http://www.w3.org/1999/xhtml" '
      'xmlns:s="http://www.w3.org/2000/svg" '
      'xmlns:e="http://www.idpf.org/2007/ops"><h:body>'
      '<h:section e:type="cover"><s:svg><s:image href="c.jpg"/></s:svg>'
      '</h:section><h:p>Texto</h:p></h:body></h:html>',
  'epub ligado a outro namespace':
      '<html xmlns:epub="urn:x" xmlns:o="http://www.idpf.org/2007/ops">'
      '<body><section o:type="titlepage"><img src="c.jpg"/></section>'
      '</body></html>',
  'type sem prefixo no namespace ops':
      '<html xmlns="http://www.idpf.org/2007/ops"><body>'
      '<section type="cover"><img src="c.jpg"/></section>texto</body></html>',
  'comentário, CDATA e entidades':
      '<html><body><!-- <img src="x.jpg"/> -->&nbsp;<![CDATA[ ]]>'
      '<div><!-- c --><img alt="&Eacute; a capa" src="caf&eacute;&amp;.jpg"/>'
      '</div><![CDATA[<img src="y.jpg"/>]]></body></html>',
  'folha de rosto':
      '<html xmlns:epub="http://www.idpf.org/2007/ops">'
      '<body epub:type="titlepage"><img class="c" src="c.jpg"/></body></html>',
  'object':
      '<html><body><object data="c.png" type=" Image/PNG">Capa</object>'
      '<p hidden="">x</p><p aria-hidden=" TRUE ">y</p></body></html>',
  'dois body':
      '<html><head><BODY><img src="a.jpg"/></BODY></head>'
      '<body><img src="b.jpg"/></body></html>',
  'espaço antes da declaração, imagem com prefixo':
      ' \n<?xml version="1.0"?><html xmlns:h="http://www.w3.org/1999/xhtml">'
      '<body><h:img src="c.jpg"/></body></html>',
  'sem body': '<div><img src="c.jpg" src="d.jpg"/></div>',
  'malformada, com regex':
      '<html><body class="x"><p>&nbsp;<br><img src=\'c&amp;.jpg\' id=cover>'
      '<p>Texto</body></html>',
};

void main() {
  for (final (i, MapEntry(key: name, value: xml)) in _pages.entries.indexed) {
    test('página: $name, e mutações dela', () {
      expect(_same(xml), isTrue);
      var found = 0;
      for (final m in mutateXml(xml, seed: 7000 + i, count: 2000)) {
        if (_same(m)) found++;
      }
      expect(found, inExclusiveRange(30, 2000));
    });
  }

  test('casos de XML, sozinhos e dentro de uma página', () {
    var accepted = 0;
    final cases = [for (final (_, xml, _) in xmlCases) xml, ...xmlDetails];
    for (final xml in cases) {
      _same(xml);
      if (_same(_domOnly(xml))) accepted++;
      // Antes da raiz: é ali que valem declaração e doctype.
      _same('$xml${_domOnly('')}');
      _same('<html><body><img src="c.jpg"/>$xml</body></html>');
    }
    expect(accepted, inExclusiveRange(10, cases.length - 10));
  });

  for (final (i, MapEntry(key: name, value: xml))
      in xmlSamples().entries.indexed) {
    test('amostra $name, e mutações dela', () {
      _same(xml);
      mutateXml(xml, seed: 8000 + i, count: 50).forEach(_same);
    });
  }

  test('marcação sorteada', () {
    final random = Random(3);
    var accepted = 0;
    for (var i = 0; i < 10000; i++) {
      final markup = randomMarkup(random, max: 4);
      if (_same(_domOnly(markup))) accepted++;
      _same('$markup${_domOnly('')}');
    }
    expect(accepted, inExclusiveRange(500, 9500));
  });
}
