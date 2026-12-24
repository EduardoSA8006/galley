import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/data/parsers/ncx_parser.dart';

String _ncx(String inner) =>
    '<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">'
    '$inner</ncx>';

String _point(
  String id,
  int order,
  String label,
  String src, [
  String c = '',
]) =>
    '<navPoint id="$id" playOrder="$order"><navLabel><text>$label</text>'
    '</navLabel><content src="$src"/>$c</navPoint>';

void main() {
  test('navPoints aninhados ordenados por playOrder por nível', () {
    final sink = CollectingDiagnosticSink();
    final nav = parseNcx(
      _ncx(
        '<navMap>'
        '${_point('b', 3, 'B', 'b.xhtml')}'
        '${_point('a', 1, 'A', 'text/a%201.xhtml#f', _point('a2', 5, 'A2', 'a2.xhtml') + _point('a1', 2, 'A1', 'a1.xhtml'))}'
        '</navMap>',
      ),
      ncxPath: 'OEBPS/toc.ncx',
      sink: sink,
    )!;
    expect(nav.toc.map((p) => p.label), ['A', 'B']);
    expect(nav.toc[0].path, 'OEBPS/text/a 1.xhtml');
    expect(nav.toc[0].fragment, 'f');
    expect(nav.toc[0].children.map((p) => p.label), ['A1', 'A2']);
    expect(sink.diagnostics, isEmpty);
  });

  test('sem playOrder em todos mantém a ordem do documento', () {
    final nav = parseNcx(
      _ncx(
        '<navMap>'
        '<navPoint playOrder="2"><navLabel><text>B</text></navLabel>'
        '<content src="b.xhtml"/></navPoint>'
        '<navPoint><navLabel><text>A</text></navLabel>'
        '<content src="a.xhtml"/></navPoint></navMap>',
      ),
      ncxPath: 'toc.ncx',
      sink: CollectingDiagnosticSink(),
    )!;
    expect(nav.toc.map((p) => p.label), ['B', 'A']);
  });

  test('pageList', () {
    final nav = parseNcx(
      _ncx(
        '<navMap/><pageList><pageTarget type="normal" value="1">'
        '<navLabel><text>1</text></navLabel><content src="p.xhtml#p1"/>'
        '</pageTarget></pageList>',
      ),
      ncxPath: 'OEBPS/toc.ncx',
      sink: CollectingDiagnosticSink(),
    )!;
    expect(nav.pageList.single.label, '1');
    expect(nav.pageList.single.path, 'OEBPS/p.xhtml');
    expect(nav.pageList.single.fragment, 'p1');
  });

  test('NCX sem namespace é aceito', () {
    final nav = parseNcx(
      '<ncx><navMap><navPoint><navLabel><text>X</text></navLabel>'
      '<content src="x.xhtml"/></navPoint></navMap></ncx>',
      ncxPath: 'toc.ncx',
      sink: CollectingDiagnosticSink(),
    )!;
    expect(nav.toc.single.label, 'X');
  });

  test('NCX inválido devolve null e ncx.invalid', () {
    final sink = CollectingDiagnosticSink();
    expect(parseNcx('<ncx><navMap>', ncxPath: 't.ncx', sink: sink), isNull);
    expect(sink.diagnostics.single.code, DiagnosticCodes.ncxInvalid);
  });

  group('XML malformado: modo tolerante', () {
    void expectRecovered(CollectingDiagnosticSink sink, String location) {
      final d = sink.diagnostics.single;
      expect(d.code, DiagnosticCodes.recovered);
      expect(d.severity, DiagnosticSeverity.warning);
      expect(d.location, location);
    }

    test('content sem fechamento e atributo sem aspas', () {
      final sink = CollectingDiagnosticSink();
      final nav = parseNcx(
        _ncx(
          '<navMap>\n'
          '<navPoint id="a" playOrder="1"><navLabel><text>A</text>'
          '</navLabel><content src="a.xhtml"></navPoint>\n'
          '<navPoint id=b playOrder=2><navLabel><text>B</text></navLabel>'
          '<content src=b.xhtml#x /></navPoint>\n'
          '</navMap>',
        ),
        ncxPath: 'OEBPS/toc.ncx',
        sink: sink,
      );
      expect(nav, isNotNull);
      expect(nav!.toc.map((p) => '${p.label}|${p.path}|${p.fragment}'), [
        'A|OEBPS/a.xhtml|null',
        'B|OEBPS/b.xhtml|x',
      ]);
      expect(nav.toc.first.children, isEmpty);
      expectRecovered(sink, 'OEBPS/toc.ncx:2');
    });

    test('"<" solto no rótulo', () {
      final sink = CollectingDiagnosticSink();
      final nav = parseNcx(
        _ncx('<navMap>${_point('a', 1, '1 < 2', 'a.xhtml')}</navMap>'),
        ncxPath: 'toc.ncx',
        sink: sink,
      )!;
      expect(nav.toc.single.label, '1 < 2');
      expectRecovered(sink, 'toc.ncx:1');
    });

    test('recuperado sem nenhuma entrada → null e ncx.invalid', () {
      final sink = CollectingDiagnosticSink();
      expect(
        parseNcx(_ncx('<navMap><navPoint>'), ncxPath: 't.ncx', sink: sink),
        isNull,
      );
      expect(sink.diagnostics.single.code, DiagnosticCodes.ncxInvalid);
    });
  });

  test('entidade HTML (XML inválido, comum) decodificada no rótulo', () {
    // Antes ficava literal ("Cap&iacute;tulo&nbsp;1"): o NCX era analisado
    // com as entidades do XML. Agora usa as do HTML5, como o nav.
    final sink = CollectingDiagnosticSink();
    final nav = parseNcx(
      _ncx(
        '<navMap>${_point('a', 1, 'Cap&iacute;tulo&nbsp;1', 'a.xhtml')}'
        '${_point('b', 2, 'A &amp; B &#233;', 'b.xhtml')}</navMap>',
      ),
      ncxPath: 'toc.ncx',
      sink: sink,
    )!;
    // O NBSP fica, como no nav.
    expect(nav.toc.map((p) => p.label), ['Capítulo\u00A01', 'A & B é']);
    expect(sink.diagnostics, isEmpty);
  });

  test('entidade desconhecida continua literal no rótulo', () {
    final sink = CollectingDiagnosticSink();
    final nav = parseNcx(
      _ncx('<navMap>${_point('a', 1, 'A &foo; B', 'a.xhtml')}</navMap>'),
      ncxPath: 'toc.ncx',
      sink: sink,
    )!;
    expect(nav.toc.single.label, 'A &foo; B');
  });

  test('NCX todo com prefixo', () {
    final sink = CollectingDiagnosticSink();
    final nav = parseNcx(
      '<n:ncx xmlns:n="http://www.daisy.org/z3986/2005/ncx/"><n:navMap>'
      '<n:navPoint playOrder="2"><n:navLabel><n:text>B</n:text></n:navLabel>'
      '<n:content src="b.xhtml"/></n:navPoint>'
      '<n:navPoint playOrder="1"><n:navLabel><n:text>A</n:text></n:navLabel>'
      '<n:content src="a.xhtml"/></n:navPoint></n:navMap></n:ncx>',
      ncxPath: 'toc.ncx',
      sink: sink,
    )!;
    expect(nav.toc.map((p) => (p.label, p.path)), [
      ('A', 'a.xhtml'),
      ('B', 'b.xhtml'),
    ]);
    expect(sink.diagnostics, isEmpty);
  });

  group('XML malformado: elemento sem filhos e sem fechamento', () {
    test('<content> não engole o navPoint seguinte', () {
      final sink = CollectingDiagnosticSink();
      final nav = parseNcx(
        '<ncx><navMap><navPoint><navLabel><text>A</text></navLabel>'
        '<content src="a"><navPoint><navLabel><text>B</text></navLabel>'
        '<content src="b"/></navPoint></navPoint></navMap></ncx>',
        ncxPath: 'toc.ncx',
        sink: sink,
      )!;
      expect(nav.toc.single.path, 'a');
      expect(nav.toc.single.children.single.path, 'b');
      expect(sink.diagnostics.single.code, DiagnosticCodes.recovered);
    });

    test('<text> termina na abertura de outro elemento', () {
      final sink = CollectingDiagnosticSink();
      final nav = parseNcx(
        '<ncx><navMap><navPoint><navLabel><text>A<b/>B</navLabel>'
        '<content src="a"/></navPoint></navMap></ncx>',
        ncxPath: 'toc.ncx',
        sink: sink,
      )!;
      expect(nav.toc.single.label, 'A');
      expect(sink.diagnostics.single.code, DiagnosticCodes.recovered);
    });
  });
}
