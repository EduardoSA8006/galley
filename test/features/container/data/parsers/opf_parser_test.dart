import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/diagnostics/work_counter.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/parsers/opf_parser.dart';
import 'package:galley/src/features/container/domain/models/epub_metadata.dart';
import 'package:galley/src/features/container/domain/models/opf_document.dart';
import 'package:galley/src/features/container/domain/models/rendition.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';

import '../../../../support/epub_builder.dart';

OpfDocument _parse(
  String xml,
  CollectingDiagnosticSink sink, {
  String opfPath = 'OEBPS/content.opf',
}) => parseOpf(xml, opfPath: opfPath, sink: sink);

List<String> _codes(CollectingDiagnosticSink s) =>
    s.diagnostics.map((d) => d.code).toList();

const _ch1 =
    '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>';

void main() {
  late CollectingDiagnosticSink sink;
  setUp(() => sink = CollectingDiagnosticSink());

  group('manifest', () {
    test('resolve href percent-encoded relativo ao OPF', () {
      final doc = _parse(
        opf3(
          manifest:
              '<item id="a" href="Text/cap%C3%ADtulo%201.xhtml" '
              'media-type="application/xhtml+xml" properties=" scripted  svg "/>'
              '<item id="b" href="../x.css" media-type="text/css" '
              'fallback="a"/>',
          spine: '<itemref idref="a"/>',
        ),
        sink,
      );
      expect(doc.version, EpubVersion.epub3);
      expect(doc.manifest['a']!.path, 'OEBPS/Text/capítulo 1.xhtml');
      expect(doc.manifest['a']!.properties, {'scripted', 'svg'});
      expect(doc.manifest['b']!.path, 'x.css');
      expect(doc.manifest['b']!.fallbackId, 'a');
      expect(_codes(sink), isEmpty);
    });

    test('item sem id/href/media-type ou href irresolvível é ignorado', () {
      final doc = _parse(
        opf3(
          manifest:
              '$_ch1'
              '<item href="a.xhtml" media-type="text/css"/>'
              '<item id="n" media-type="text/css"/>'
              '<item id="m" href="a.css"/>'
              '<item id="h" href="http://x.org/a.css" media-type="text/css"/>',
          spine: '<itemref idref="c1"/>',
        ),
        sink,
      );
      expect(doc.manifest.keys, ['c1']);
      expect(
        _codes(sink).where((c) => c == DiagnosticCodes.opfManifestItemInvalid),
        hasLength(4),
      );
    });

    test('id duplicado: o primeiro vence', () {
      final doc = _parse(
        opf3(
          manifest:
              '$_ch1<item id="c1" href="outro.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine: '<itemref idref="c1"/>',
        ),
        sink,
      );
      expect(doc.manifest['c1']!.path, 'OEBPS/ch1.xhtml');
      expect(_codes(sink), [DiagnosticCodes.opfDuplicateId]);
    });
  });

  group('spine', () {
    test('idref inexistente é pulado; linear="no"; direção rtl', () {
      final doc = _parse(
        opf3(
          manifest:
              '$_ch1<item id="c2" href="ch2.xhtml" '
              'media-type="application/xhtml+xml"/>',
          spine:
              '<itemref idref="c1"/><itemref idref="zz"/>'
              '<itemref idref="c2" linear="no" properties="page-spread-left"/>',
          spineAttrs: 'page-progression-direction="rtl"',
        ),
        sink,
      );
      expect(doc.spine.items.map((i) => i.item.id), ['c1', 'c2']);
      expect(doc.spine.items[0].linear, isTrue);
      expect(doc.spine.items[1].linear, isFalse);
      expect(doc.spine.items[1].properties, {'page-spread-left'});
      expect(doc.spine.direction, PageProgressionDirection.rtl);
      expect(_codes(sink), [DiagnosticCodes.opfSpineRefMissing]);
    });

    test('direção ausente é unspecified; ltr é reconhecido', () {
      expect(
        _parse(
          opf3(manifest: _ch1, spine: '<itemref idref="c1"/>'),
          sink,
        ).spine.direction,
        PageProgressionDirection.unspecified,
      );
      expect(
        _parse(
          opf3(
            manifest: _ch1,
            spine: '<itemref idref="c1"/>',
            spineAttrs: 'page-progression-direction="ltr"',
          ),
          sink,
        ).spine.direction,
        PageProgressionDirection.ltr,
      );
    });

    test('spine vazio gera opf.spineEmpty (error) sem exceção', () {
      _parse(opf3(manifest: _ch1), sink);
      final d = sink.diagnostics.singleWhere(
        (d) => d.code == DiagnosticCodes.opfSpineEmpty,
      );
      expect(d.severity, DiagnosticSeverity.error);
    });

    test('item nav pode estar no spine', () {
      final doc = _parse(
        opf3(
          manifest:
              '<item id="nav" href="nav.xhtml" '
              'media-type="application/xhtml+xml" properties="nav"/>',
          spine: '<itemref idref="nav"/>',
        ),
        sink,
      );
      expect(doc.spine.items, hasLength(1));
      expect(doc.navItem!.id, 'nav');
    });
  });

  group('rendition', () {
    test('padrões', () {
      final r = _parse(
        opf3(manifest: _ch1, spine: '<itemref idref="c1"/>'),
        sink,
      ).rendition;
      expect(r.layout, RenditionLayout.reflowable);
      expect(r.orientation, RenditionOrientation.auto);
      expect(r.spread, RenditionSpread.auto);
    });

    test('pre-paginated + spread portrait → both', () {
      final r = _parse(
        opf3(
          manifest: _ch1,
          spine: '<itemref idref="c1"/>',
          extraMetadata:
              '<meta property="rendition:layout">pre-paginated</meta>'
              '<meta property="rendition:spread">portrait</meta>'
              '<meta property="rendition:orientation">landscape</meta>',
        ),
        sink,
      ).rendition;
      expect(r.layout, RenditionLayout.prePaginated);
      expect(r.spread, RenditionSpread.both);
      expect(r.orientation, RenditionOrientation.landscape);
      expect(_codes(sink), isEmpty);
    });

    test('valor desconhecido → padrão + diagnóstico', () {
      final r = _parse(
        opf3(
          manifest: _ch1,
          spine: '<itemref idref="c1"/>',
          extraMetadata: '<meta property="rendition:layout">bogus</meta>',
        ),
        sink,
      ).rendition;
      expect(r.layout, RenditionLayout.reflowable);
      expect(_codes(sink), [DiagnosticCodes.opfRenditionValueInvalid]);
    });
  });

  group('guide', () {
    String withGuide(String refs) => opf2(
      manifest: '$_ch1<item id="cv" href="c.png" media-type="image/png"/>',
      spine: '<itemref idref="c1"/>',
    ).replaceFirst('</package>', '<guide>$refs</guide></package>');

    test('referências em ordem, type sem caixa e href resolvido sem #', () {
      final doc = _parse(
        withGuide(
          '<reference type=" Cover " href="c.png"/>'
          '<reference type="other.ms-coverimage-standard" href="img/a%20b.jpg"/>'
          '<reference type="title-page" href="ch1.xhtml#x"/>',
        ),
        sink,
      );
      expect(doc.guide, [
        (type: 'cover', path: 'OEBPS/c.png'),
        (type: 'other.ms-coverimage-standard', path: 'OEBPS/img/a b.jpg'),
        (type: 'title-page', path: 'OEBPS/ch1.xhtml'),
      ]);
      expect(sink.diagnostics, isEmpty);
    });

    test('sem type, sem href ou fora da raiz: ignorada', () {
      final doc = _parse(
        withGuide(
          '<reference href="c.png"/>'
          '<reference type="cover"/>'
          '<reference type="cover" href="../../fora.png"/>'
          '<reference type="cover" href="https://x.org/c.png"/>',
        ),
        sink,
      );
      expect(doc.guide, isEmpty);
    });

    test('sem guide: lista vazia', () {
      final doc = _parse(
        opf3(manifest: _ch1, spine: '<itemref idref="c1"/>'),
        sink,
      );
      expect(doc.guide, isEmpty);
    });
  });

  group('nav e ncx', () {
    test('ncxItem por spine@toc', () {
      final doc = _parse(
        opf2(
          manifest:
              '$_ch1<item id="n1" href="a.ncx" '
              'media-type="application/x-dtbncx+xml"/>'
              '<item id="n2" href="b.ncx" '
              'media-type="application/x-dtbncx+xml"/>',
          spine: '<itemref idref="c1"/>',
          spineAttrs: 'toc="n2"',
        ),
        sink,
      );
      expect(doc.ncxItem!.id, 'n2');
      expect(doc.navItem, isNull);
    });

    test('ncxItem cai no primeiro item NCX sem spine@toc', () {
      final doc = _parse(
        opf2(
          manifest:
              '$_ch1<item id="n1" href="a.ncx" '
              'media-type="application/x-dtbncx+xml"/>',
          spine: '<itemref idref="c1"/>',
        ),
        sink,
      );
      expect(doc.ncxItem!.id, 'n1');
    });
  });

  group('robustez', () {
    test('XML quebrado → MissingPackageDocumentException', () {
      expect(
        () => _parse('<package', sink),
        throwsA(isA<MissingPackageDocumentException>()),
      );
    });

    test('raiz que não é package → MissingPackageDocumentException', () {
      expect(
        () => _parse('<html/>', sink),
        throwsA(isA<MissingPackageDocumentException>()),
      );
    });

    test('sem metadata/manifest/spine: vazio + diagnósticos, sem exceção', () {
      final doc = _parse(
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0"/>',
        sink,
      );
      expect(doc.manifest, isEmpty);
      expect(doc.spine.items, isEmpty);
      expect(
        _codes(sink),
        containsAll([
          DiagnosticCodes.opfTitleMissing,
          DiagnosticCodes.opfSpineEmpty,
        ]),
      );
    });
  });

  group('XML malformado: modo tolerante', () {
    // O estrito recusa estes OPFs (MissingPackageDocumentException até a
    // 0.2.3); outros leitores os abrem. Agora são lidos pelo modo tolerante,
    // com document.recovered (warning) na linha do erro.
    const c2 =
        '<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>';
    const spine = '<itemref idref="c1"/><itemref idref="c2"/>';

    List<Diagnostic> recovered() => sink.diagnostics
        .where((d) => d.code == DiagnosticCodes.recovered)
        .toList();

    void expectRecoveredBook(OpfDocument doc, {String title = 'T'}) {
      expect(doc.manifest.keys, ['c1', 'c2']);
      expect(doc.spine.items.map((i) => i.item.path), [
        'OEBPS/ch1.xhtml',
        'OEBPS/ch2.xhtml',
      ]);
      expect(doc.metadata.title, title);
      final d = recovered().single;
      expect(d.severity, DiagnosticSeverity.warning);
      expect(d.location, startsWith('OEBPS/content.opf:'));
    }

    test('item sem fechamento (sem "/>")', () {
      final doc = _parse(
        opf3(
          manifest:
              '<item id="c1" href="ch1.xhtml" '
              'media-type="application/xhtml+xml">$c2',
          spine: spine,
        ),
        sink,
      );
      expectRecoveredBook(doc);
    });

    test('atributos sem aspas', () {
      final doc = _parse(
        opf3(
          manifest:
              '<item id=c1 href=ch1.xhtml '
              'media-type=application/xhtml+xml/>$c2',
          spine: '<itemref idref=c1 /><itemref idref="c2"/>',
        ),
        sink,
      );
      expectRecoveredBook(doc);
      expect(doc.manifest['c1']!.mediaType, 'application/xhtml+xml');
    });

    test('"<" solto no texto', () {
      final doc = _parse(
        opf3(title: '1 < 2', manifest: '$_ch1$c2', spine: spine),
        sink,
      );
      expectRecoveredBook(doc, title: '1 < 2');
    });

    test('lixo depois do elemento raiz', () {
      final doc = _parse(
        '${opf3(manifest: '$_ch1$c2', spine: spine)}\n<package/>lixo',
        sink,
      );
      expectRecoveredBook(doc);
    });

    test('fechamento sem abertura e com caixa trocada', () {
      final doc = _parse(
        opf3(
          extraMetadata: '</dc:creator>',
          manifest: '$_ch1$c2</Item>',
          spine: spine,
        ),
        sink,
      );
      expectRecoveredBook(doc);
    });

    test('declaração XML repetida e comentário sem fim', () {
      final doc = _parse(
        '<?xml version="1.0"?>'
        '${opf3(extraMetadata: '<!-- sem fim', manifest: '$_ch1$c2', spine: spine)}',
        sink,
      );
      expectRecoveredBook(doc);
    });

    test('aspa perdida não leva as tags seguintes', () {
      // Sem a aspa de fechamento do href, as aspas ficariam fora de fase até
      // o fim; a tag termina no "/>" dela e o resto do manifest fica. O item
      // quebrado fica sem media-type e é descartado, como hoje.
      final doc = _parse(
        opf3(
          manifest:
              '<item id="x" href="x.xhtml media-type="text/css"/>\n'
              '$_ch1\n$c2',
          spine: spine,
        ),
        sink,
      );
      expect(doc.manifest.keys, ['c1', 'c2']);
      expect(doc.spine.items, hasLength(2));
      expect(_codes(sink), contains(DiagnosticCodes.opfManifestItemInvalid));
    });

    test('tag que não fecha não cria item fantasma com o miolo do valor', () {
      final doc = _parse(
        opf3(
          manifest:
              '<item id="x" href="<item id=\'g\' href=\'g.xhtml\' '
              'media-type=\'application/xhtml+xml\'/>" '
              '$_ch1$c2',
          spine: spine,
        ),
        sink,
      );
      expect(doc.manifest.keys, ['c1', 'c2']);
      expect(recovered(), hasLength(1));
    });

    test('diagnóstico na linha do erro original', () {
      final doc = _parse(
        '<?xml version="1.0"?>\n'
        '<package xmlns="http://www.idpf.org/2007/opf" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0">\n'
        '<metadata><dc:title>T</dc:title></metadata>\n'
        '<manifest>\n'
        '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml">\n'
        '$c2\n'
        '</manifest>\n'
        '<spine>$spine</spine>\n'
        '</package>\n',
        sink,
      );
      expect(doc.spine.items, hasLength(2));
      final d = recovered().single;
      // O estrito acusa o fechamento </manifest> que não casa com <item>.
      expect(d.location, 'OEBPS/content.opf:7');
      expect(d.message, contains('lenient mode'));
    });

    test('recuperado sem manifest ou sem spine → exceção', () {
      for (final xml in [
        '<package xmlns="http://www.idpf.org/2007/opf"><metadata>'
            '<dc:title>T</metadata><spine>$spine</spine></package>',
        '<package xmlns="http://www.idpf.org/2007/opf"><metadata>'
            '<dc:title>T</metadata><manifest>$_ch1</manifest></package>',
        '<package xmlns="http://www.idpf.org/2007/opf"><metadata>'
            '<dc:title>T</metadata></package>',
      ]) {
        expect(
          () => _parse(xml, CollectingDiagnosticSink()),
          throwsA(isA<MissingPackageDocumentException>()),
          reason: xml,
        );
      }
    });

    test('recuperado com raiz que não é package → exceção', () {
      expect(
        () => _parse('<html><manifest><spine></html>', sink),
        throwsA(isA<MissingPackageDocumentException>()),
      );
    });

    test('controle: XML válido não gera document.recovered', () {
      _parse(opf3(manifest: '$_ch1$c2', spine: spine), sink);
      expect(recovered(), isEmpty);
    });

    test('vizinho: "&" solto e entidade desconhecida já eram aceitos', () {
      final doc = _parse(
        opf3(
          title: 'R&D &foo;',
          manifest:
              '<item id="c1" href="ch1.xhtml?a=1&b=2" '
              'media-type="application/xhtml+xml"/>$c2',
          spine: spine,
        ),
        sink,
      );
      expect(doc.metadata.title, 'R&D &foo;');
      expect(doc.manifest.keys, ['c1', 'c2']);
      expect(recovered(), isEmpty);
    });
  });

  group('entidades HTML (OPF malformado, comum)', () {
    // Antes ficavam literais ("Caf&eacute;&nbsp;Noir"): o OPF era analisado
    // com as entidades do XML. Agora usa as do HTML5, como o nav e os
    // documentos.
    test('título e autor decodificados', () {
      final doc = _parse(
        opf3(
          title: 'Caf&eacute;&nbsp;Noir',
          extraMetadata: '<dc:creator>Jos&eacute; &amp; Ana</dc:creator>',
        ),
        sink,
      );
      // O título de uma linha normaliza espaços, NBSP incluído.
      expect(doc.metadata.title, 'Café Noir');
      expect(doc.metadata.creators.single.name, 'José & Ana');
    });

    test('description com marcação embutida guarda o caractere', () {
      final doc = _parse(
        opf3(
          extraMetadata:
              '<dc:description><p>Caf&eacute;&nbsp;forte</p>'
              '</dc:description>',
        ),
        sink,
      );
      expect(doc.metadata.description, contains('Café\u00A0forte'));
    });

    test('entidade desconhecida continua literal', () {
      final doc = _parse(opf3(title: 'A &foo; B'), sink);
      expect(doc.metadata.title, 'A &foo; B');
    });

    test('controle: entidades do XML seguem iguais', () {
      final doc = _parse(opf3(title: 'A &amp; B &lt;C&gt; &#233;'), sink);
      expect(doc.metadata.title, 'A & B <C> é');
    });
  });

  group('refines em pacote grande', () {
    String opf(int items, {int refines = 500}) => opf3(
      manifest: [
        for (var i = 0; i < items; i++)
          '<item id="i$i" href="h$i" media-type="text/css"/>',
      ].join(),
      extraMetadata: [
        for (var i = 0; i < refines; i++)
          '<meta refines="#i${items - 1 - i}" property="p">v</meta>',
      ].join(),
    );

    test('para itens do manifest não gera aviso', () {
      final doc = _parse(opf(10000), sink);
      expect(doc.manifest, hasLength(10000));
      expect(doc.metadata.meta, hasLength(501));
      expect(_codes(sink), [DiagnosticCodes.opfSpineEmpty]);
    });

    test('com um refines por item, o trabalho cresce como o arquivo', () {
      int steps(int n) {
        final work = WorkCounter();
        parseOpf(
          opf(n, refines: n),
          opfPath: 'o.opf',
          sink: const NullDiagnosticSink(),
          debugWork: work,
        );
        return work.steps;
      }

      final small = steps(100);
      expect(small, greaterThanOrEqualTo(200));
      // Percorrer o documento uma vez por alvo multiplicaria por 64.
      expect(steps(800), lessThan(10 * small));
    });
  });

  group('metadados forjados, o trabalho cresce como o arquivo:', () {
    String repeat(int n, String Function(int i) build) =>
        [for (var i = 0; i < n; i++) build(i)].join();
    String collection(int i) =>
        '<meta property="belongs-to-collection" id="c$i">N$i</meta>';
    String calibre(String name) =>
        '<meta name="calibre:series" content="$name"/>';

    for (final MapEntry(key: name, value: metadata)
        in <String, String Function(int n)>{
          'coleções e calibre:series de nomes diferentes': (n) =>
              repeat(n, (i) => '${collection(i)}${calibre('M$i')}'),
          'coleções e calibre:series de nomes iguais': (n) =>
              repeat(n, (i) => '${collection(i)}${calibre('N$i')}'),
          'calibre:series repetidos': (n) => repeat(n, (i) => calibre('M$i')),
          'coleções set e calibre:series': (n) => repeat(
            n,
            (i) =>
                '${collection(i)}${calibre('N$i')}'
                '<meta refines="#c$i" property="collection-type">set</meta>',
          ),
          for (final (tag, property) in [
            ('title', 'alternate-script'),
            ('creator', 'alternate-script'),
            ('creator', 'role'),
            ('contributor', 'role'),
          ])
            'dc:$tag de mesmo id e $property': (n) => repeat(
              n,
              (i) =>
                  '<dc:$tag id="a" opf:role="r$i">N</dc:$tag>'
                  '<meta refines="#a" property="$property">x$i</meta>',
            ),
        }.entries) {
      test(name, () {
        int steps(int n) {
          final work = WorkCounter();
          parseOpf(
            opf3(
              packageAttrs: 'xmlns:opf="http://www.idpf.org/2007/opf"',
              extraMetadata: metadata(n),
            ),
            opfPath: 'o.opf',
            sink: const NullDiagnosticSink(),
            debugWork: work,
          );
          return work.steps;
        }

        // Comparar ou copiar tudo com tudo multiplicaria por 64.
        expect(steps(800), lessThan(10 * steps(100) + 100));
      });
    }
  });

  test('refines para o id do próprio package não gera aviso', () {
    _parse(
      opf3(
        packageAttrs: 'id="pk"',
        extraMetadata:
            '<meta refines="#pk" property="p">v</meta>'
            '<meta refines="#falta" property="p">v</meta>',
      ),
      sink,
    );
    expect(
      sink.diagnostics
          .where((d) => d.code == DiagnosticCodes.opfRefinesTargetMissing)
          .map((d) => d.message),
      [contains('#falta')],
    );
  });

  test('OPF sem metadata: só faltam o título e o identificador', () {
    final doc = _parse(
      '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
      '<manifest>$_ch1</manifest><spine><itemref idref="c1"/></spine>'
      '</package>',
      sink,
    );
    expect(doc.metadata.meta, isEmpty);
    expect(_codes(sink), [
      DiagnosticCodes.opfTitleMissing,
      DiagnosticCodes.opfUniqueIdentifierMissing,
    ]);
  });
}
