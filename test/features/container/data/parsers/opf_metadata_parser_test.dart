import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/core/xml/xml_dom.dart';
import 'package:galley/src/core/xml/xml_parser.dart';
import 'package:galley/src/features/container/data/parsers/opf_metadata_parser.dart';
import 'package:galley/src/features/container/data/parsers/opf_xml.dart';

import '../../../../support/epub_builder.dart';
import '../../../../support/metadata_fixtures.dart';

XmlElement _package(String opf) => parseXml(opf).rootElement;

XmlElement _metadataOf(XmlElement package) =>
    package.childElements.firstWhere((e) => e.name.qualified == 'metadata');

const _opfPath = 'OEBPS/content.opf';

EpubMetadata _parse(
  String opf,
  CollectingDiagnosticSink sink, {
  EpubVersion version = EpubVersion.epub3,
  String? packageLanguage,
}) {
  final pkg = _package(opf);
  return parseOpfMetadata(
    _metadataOf(pkg),
    version: version,
    uniqueIdentifierId: pkg.getAttribute('unique-identifier'),
    packageLanguage: packageLanguage,
    opfPath: _opfPath,
    sink: sink,
  );
}

EpubMetadata _meta(String extra, {CollectingDiagnosticSink? sink}) =>
    _parse(_opfWith(extra), sink ?? CollectingDiagnosticSink());

List<String> _codes(CollectingDiagnosticSink s) =>
    s.diagnostics.map((d) => d.code).toList();

Iterable<Diagnostic> _withCode(CollectingDiagnosticSink s, String code) =>
    s.diagnostics.where((d) => d.code == code);

Future<(EpubMetadata, CollectingDiagnosticSink)> _open(Uint8List epub) async {
  final sink = CollectingDiagnosticSink();
  final book = await EpubBook.fromBytes(epub, diagnostics: sink);
  addTearDown(book.close);
  return (book.metadata, sink);
}

void main() {
  group('títulos', () {
    test('main vem primeiro, mesmo declarado depois do subtitle', () {
      final m = _parse(
        _opfWith(
          '<dc:title id="t1">Subtítulo</dc:title>'
          '<dc:title id="t2">  O   Principal </dc:title>'
          '<meta refines="#t1" property="title-type">subtitle</meta>'
          '<meta refines="#t2" property="title-type">main</meta>',
          includeBaseTitle: false,
        ),
        CollectingDiagnosticSink(),
      );
      expect(m.title, 'O Principal');
      expect(m.titles.map((t) => t.text), ['O Principal', 'Subtítulo']);
      expect(m.subtitle, 'Subtítulo');
    });

    test('display-seq ordena títulos sem main', () {
      final m = _parse(
        _opfWith(
          '<dc:title id="a">B</dc:title><dc:title id="b">A</dc:title>'
          '<meta refines="#a" property="display-seq">2</meta>'
          '<meta refines="#b" property="display-seq">1</meta>',
          includeBaseTitle: false,
        ),
        CollectingDiagnosticSink(),
      );
      expect(m.titles.map((t) => t.text), ['A', 'B']);
      expect(m.titles.map((t) => t.displaySeq), [1, 2]);
    });

    test('os seis title-type viram o tipo certo', () {
      const types = [
        'main',
        'subtitle',
        'short',
        'collection',
        'edition',
        'expanded',
      ];
      final m = _parse(
        _opfWith(
          [
            for (final t in types)
              '<dc:title id="$t">Título $t</dc:title>'
                  '<meta refines="#$t" property="title-type">$t</meta>',
          ].join(),
          includeBaseTitle: false,
        ),
        CollectingDiagnosticSink(),
      );
      expect(
        {for (final t in m.titles) t.text: t.type},
        {
          'Título main': EpubTitleType.main,
          'Título subtitle': EpubTitleType.subtitle,
          'Título short': EpubTitleType.short,
          'Título collection': EpubTitleType.collection,
          'Título edition': EpubTitleType.edition,
          'Título expanded': EpubTitleType.expanded,
        },
      );
      expect(m.titles.first.rawType, 'main');
    });

    test('file-as do título main vira sortTitle', () {
      final m = _meta(
        '<dc:title id="t">O Livro</dc:title>'
        '<meta refines="#t" property="title-type">main</meta>'
        '<meta refines="#t" property="file-as">Livro, O</meta>'
        '<meta name="calibre:title_sort" content="Outro"/>',
      );
      expect(m.title, 'O Livro');
      expect(m.sortTitle, 'Livro, O');
    });

    test('calibre:title_sort sem file-as vira sortTitle', () {
      final m = _meta('<meta name="calibre:title_sort" content="T, O"/>');
      expect(m.sortTitle, 'T, O');
    });

    test('alternate-script com xml:lang', () {
      final m = _parse(
        _opfWith(
          '<dc:title id="t" xml:lang="pt-BR">Título</dc:title>'
          '<meta refines="#t" property="alternate-script" xml:lang="ja">'
          '題名</meta>',
          includeBaseTitle: false,
        ),
        CollectingDiagnosticSink(),
      );
      expect(m.titles.single.lang, 'pt-BR');
      expect(m.titles.single.alternateScripts.single.text, '題名');
      expect(m.titles.single.alternateScripts.single.lang, 'ja');
    });

    test('sem título: title nulo + opf.titleMissing', () {
      final sink = CollectingDiagnosticSink();
      const opf =
          '<package xmlns="http://www.idpf.org/2007/opf" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0" '
          'unique-identifier="b"><metadata>'
          '<dc:identifier id="b">i</dc:identifier></metadata></package>';
      final m = _parse(opf, sink);
      expect(m.title, isNull);
      expect(m.titles, isEmpty);
      expect(_codes(sink), [DiagnosticCodes.opfTitleMissing]);
    });

    test('prefixo dcx: com namespace DC é reconhecido', () {
      const opf =
          '<package xmlns="http://www.idpf.org/2007/opf" '
          'xmlns:dcx="http://purl.org/dc/elements/1.1/" version="3.0" '
          'unique-identifier="b"><metadata>'
          '<dcx:title>Via dcx</dcx:title>'
          '<dcx:identifier id="b">i</dcx:identifier>'
          '</metadata></package>';
      final m = _parse(opf, CollectingDiagnosticSink());
      expect(m.title, 'Via dcx');
      expect(m.uniqueIdentifier, 'i');
    });
  });

  group('contribuidores', () {
    test('file-as e role refinados (scheme não muda o código)', () {
      final sink = CollectingDiagnosticSink();
      final m = _meta(
        '<dc:creator id="c1">Marina  Quintela</dc:creator>'
        '<meta refines="#c1" property="file-as">Quintela, Marina</meta>'
        '<meta refines="#c1" property="role" scheme="marc:relators">aut</meta>',
        sink: sink,
      );
      final c = m.creators.single;
      expect(c.name, 'Marina Quintela');
      expect(c.fileAs, 'Quintela, Marina');
      expect(c.roles, ['aut']);
      expect(_codes(sink), isEmpty);
    });

    test('dois role no mesmo criador ficam os dois', () {
      final m = _meta(
        '<dc:creator id="c">A</dc:creator>'
        '<meta refines="#c" property="role">aut</meta>'
        '<meta refines="#c" property="role">ill</meta>',
      );
      expect(m.creators.single.roles, ['aut', 'ill']);
      expect(m.creators.single.rawRoles, ['aut', 'ill']);
    });

    test('display-seq 2/1 inverte a ordem dos criadores', () {
      final m = _meta(
        '<dc:creator id="a">Primeiro</dc:creator>'
        '<dc:creator id="b">Segundo</dc:creator>'
        '<meta refines="#a" property="display-seq">2</meta>'
        '<meta refines="#b" property="display-seq">1</meta>',
      );
      expect(m.creators.map((c) => c.name), ['Segundo', 'Primeiro']);
    });

    test('alternate-script no nome', () {
      final m = _meta(
        '<dc:creator id="a">Autor</dc:creator>'
        '<meta refines="#a" property="alternate-script" xml:lang="ja">'
        '著者</meta>',
      );
      final alt = m.creators.single.alternateScripts.single;
      expect(alt.text, '著者');
      expect(alt.lang, 'ja');
    });

    test('refinamento role mais opf:role', () {
      final m = _parse(
        _opf2With(
          '<dc:creator id="c" opf:role="ill">A</dc:creator>'
          '<meta refines="#c" property="role">aut</meta>',
        ),
        CollectingDiagnosticSink(),
      );
      expect(m.creators.single.roles, ['aut', 'ill']);
    });

    test('contribuidor tradutor', () {
      final m = _meta(
        '<dc:contributor id="k">Fulano</dc:contributor>'
        '<meta refines="#k" property="role">trl</meta>',
      );
      expect(m.contributors.single.roles, ['trl']);
      expect(m.authors, isEmpty);
    });

    test('authors: só os aut entre os criadores', () {
      final m = _meta(
        '<dc:creator id="a">A</dc:creator>'
        '<meta refines="#a" property="role">aut</meta>'
        '<dc:creator id="b">B</dc:creator>'
        '<meta refines="#b" property="role">ill</meta>',
      );
      expect(m.authors.map((c) => c.name), ['A']);
      expect(m.primaryAuthor?.name, 'A');
    });
  });

  group('refinamentos órfãos', () {
    test('refines="#nada" duas vezes: um opf.refinesTargetMissing', () {
      final sink = CollectingDiagnosticSink();
      final m = _meta(
        '<meta refines="#nada" property="role">aut</meta>'
        '<meta refines="#nada" property="file-as">X</meta>',
        sink: sink,
      );
      final d = _withCode(sink, DiagnosticCodes.opfRefinesTargetMissing);
      expect(d, hasLength(1));
      expect(d.single.severity, DiagnosticSeverity.info);
      expect(d.single.location, _opfPath);
      expect(m.meta.where((e) => e.refines == 'nada'), hasLength(2));
    });

    test('alvo no manifest (#audio1) é válido', () {
      final sink = CollectingDiagnosticSink();
      final opf = opf3(
        extraMetadata:
            '<meta refines="#audio1" property="media:duration">'
            '0:01:00</meta>',
        manifest: '<item id="audio1" href="a.mp3" media-type="audio/mpeg"/>',
      );
      _parse(opf, sink);
      expect(
        _codes(sink),
        isNot(contains(DiagnosticCodes.opfRefinesTargetMissing)),
      );
    });

    test('refines sem # é aceito', () {
      final sink = CollectingDiagnosticSink();
      final m = _meta(
        '<dc:creator id="c">A</dc:creator>'
        '<meta refines="c" property="role">ill</meta>',
        sink: sink,
      );
      expect(m.creators.single.roles, ['ill']);
      expect(_codes(sink), isEmpty);
    });

    test('1.000 meta refinando o mesmo alvo: todos em meta', () {
      final m = _meta(
        '<dc:creator id="c">A</dc:creator>'
        '${[for (var i = 0; i < 1000; i++) '<meta refines="#c" property="x:n">$i</meta>'].join()}',
      );
      final values = [
        for (final e in m.meta)
          if (e.refines == 'c') e.value,
      ];
      expect(values, [for (var i = 0; i < 1000; i++) '$i']);
    });
  });

  group('meta crua', () {
    test('três schema:accessibilityFeature em ordem', () {
      final m = _meta(
        '<meta property="schema:accessibilityFeature">a</meta>'
        '<meta property="schema:accessibilityFeature">b</meta>'
        '<meta property="schema:accessibilityFeature">c</meta>',
      );
      expect(m.metaValues('schema:accessibilityFeature'), ['a', 'b', 'c']);
      expect(m.metaValue('schema:accessibilityFeature'), 'a');
      expect(m.metaValues('nada'), isEmpty);
      expect(m.metaValue('nada'), isNull);
    });

    test('<meta name="cover" content="img"/> (EPUB 2)', () {
      final m = _parse(
        _opf2With('<meta name="cover" content="img"/>'),
        CollectingDiagnosticSink(),
        version: EpubVersion.epub2,
      );
      expect(m.metaValue('cover'), 'img');
      expect(
        m.meta.where((e) => e.property == 'cover').single.kind,
        EpubMetaKind.name,
      );
    });

    test('opf:meta e opf:metadata com prefixo', () {
      const opf =
          '<package xmlns:opf="http://www.idpf.org/2007/opf" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0" '
          'unique-identifier="bookid">'
          '<opf:metadata><dc:title>T</dc:title>'
          '<dc:identifier id="bookid">x</dc:identifier>'
          '<opf:meta name="cover" content="c"/></opf:metadata></package>';
      final pkg = _package(opf);
      final m = parseOpfMetadata(
        pkg.childElements.firstWhere((e) => e.name.local == 'metadata'),
        version: EpubVersion.epub2,
        uniqueIdentifierId: 'bookid',
        sink: CollectingDiagnosticSink(),
      );
      expect(m.metaValue('cover'), 'c');
      expect(m.uniqueIdentifier, 'x');
    });

    test('<link> vira entrada link com os demais atributos', () {
      final m = _meta(
        '<link rel="record" href="r.xml" media-type="application/xml"/>',
      );
      final link = m.meta.singleWhere((e) => e.kind == EpubMetaKind.link);
      expect(link.property, 'record');
      expect(link.value, 'r.xml');
      expect(link.attributes, {'media-type': 'application/xml'});
      expect(m.metaValues('record'), isEmpty);
    });

    test('DC desconhecido: dc:source', () {
      final m = _meta('<dc:source>urn:isbn:123</dc:source>');
      expect(m.metaValue('dc:source'), 'urn:isbn:123');
      expect(
        m.meta.singleWhere((e) => e.property == 'dc:source').kind,
        EpubMetaKind.dublinCore,
      );
    });

    test('refinadores ficam em meta, mas fora de metaValues', () {
      final m = _meta(
        '<dc:creator id="c">A</dc:creator>'
        '<meta refines="#c" property="role">aut</meta>',
      );
      expect(
        m.meta.where((e) => e.property == 'role' && e.refines == 'c'),
        hasLength(1),
      );
      expect(m.metaValues('role'), isEmpty);
    });

    test('dcterms:modified em meta e em modified', () {
      final m = _meta('');
      expect(m.metaValue('dcterms:modified'), '2024-01-01T00:00:00Z');
      expect(m.modified?.raw, '2024-01-01T00:00:00Z');
      expect(m.modified?.value, DateTime.utc(2024));
    });

    test('valor de meta só com trim', () {
      final m = _meta('<meta property="x:y">  a\n  b  </meta>');
      expect(m.metaValue('x:y'), 'a\n  b');
    });

    test('meta na ordem do documento', () {
      final m = _meta(
        '<meta property="a:1">1</meta><dc:source>2</dc:source>'
        '<link rel="a:3" href="3"/><meta name="a:4" content="4"/>',
      );
      expect(
        [
          for (final e in m.meta)
            if (e.property != 'dcterms:modified') e.value,
        ],
        ['1', '2', '3', '4'],
      );
    });
  });

  group('identificadores', () {
    test('uniqueIdentifier correto entre dois identificadores', () {
      final sink = CollectingDiagnosticSink();
      final m = _meta(
        '<dc:identifier id="other">urn:isbn:9788535902778</dc:identifier>',
        sink: sink,
      );
      expect(m.identifiers, hasLength(2));
      expect(
        m.uniqueIdentifier,
        'urn:uuid:12345678-1234-1234-1234-123456789abc',
      );
      expect(m.identifiers.last.id, 'other');
      expect(m.isbn, '9788535902778');
      expect(_codes(sink), isEmpty);
    });

    test('uniqueIdentifier ausente usa o primeiro e reporta', () {
      final sink = CollectingDiagnosticSink();
      final pkg = _package(_opfWith(''));
      final m = parseOpfMetadata(
        _metadataOf(pkg),
        version: EpubVersion.epub3,
        uniqueIdentifierId: 'naoexiste',
        sink: sink,
      );
      expect(
        m.uniqueIdentifier,
        'urn:uuid:12345678-1234-1234-1234-123456789abc',
      );
      expect(_codes(sink), [DiagnosticCodes.opfUniqueIdentifierMissing]);
    });

    test('opf:scheme ISBN (EPUB 2) vira rawScheme e scheme', () {
      final m = _parse(
        _opf2With(
          '<dc:identifier opf:scheme="ISBN">978-85-359-0277-8</dc:identifier>',
        ),
        CollectingDiagnosticSink(),
        version: EpubVersion.epub2,
      );
      expect(m.identifiers.last.rawScheme, 'ISBN');
      expect(m.identifiers.last.scheme, EpubIdentifierScheme.isbn);
      expect(m.isbn, '9788535902778');
    });

    test('identifier-type com scheme vira onix:codelist5:15', () {
      final m = _meta(
        '<dc:identifier id="i">9788535902778</dc:identifier>'
        '<meta refines="#i" property="identifier-type" '
        'scheme="onix:codelist5">15</meta>',
      );
      expect(m.identifiers.last.rawScheme, 'onix:codelist5:15');
      expect(m.identifiers.last.scheme, EpubIdentifierScheme.isbn);
    });

    test('rótulo ISBN com valor inválido: opf.isbnInvalid', () {
      final sink = CollectingDiagnosticSink();
      final m = _parse(
        _opf2With(
          '<dc:identifier opf:scheme="ISBN">9788535902772</dc:identifier>',
        ),
        sink,
      );
      expect(m.isbn, isNull);
      final d = _withCode(sink, DiagnosticCodes.opfIsbnInvalid).single;
      expect(d.severity, DiagnosticSeverity.info);
      expect(d.location, _opfPath);
    });
  });

  group('datas', () {
    test('publication + conversion: date é a de publicação', () {
      final m = _parse(
        _opf2With(
          '<dc:date opf:event="conversion">2024-05-03</dc:date>'
          '<dc:date opf:event="publication">1998-01-01</dc:date>',
        ),
        CollectingDiagnosticSink(),
      );
      expect(m.dates, hasLength(2));
      expect(m.date?.raw, '1998-01-01');
      expect(m.date?.event, 'publication');
    });

    test('só conversion: date nulo', () {
      final m = _parse(
        _opf2With('<dc:date opf:event="conversion">2024-05-03</dc:date>'),
        CollectingDiagnosticSink(),
      );
      expect(m.dates.single.event, 'conversion');
      expect(m.date, isNull);
    });

    test('só uma sem evento: essa', () {
      final m = _meta('<dc:date>2020-05-01</dc:date>');
      expect(m.date?.raw, '2020-05-01');
      expect(m.date?.value, DateTime.utc(2020, 5, 1));
      expect(m.date?.precision, EpubDatePrecision.day);
    });

    test('lixo: opf.dateInvalid e value nulo', () {
      final sink = CollectingDiagnosticSink();
      final m = _meta('<dc:date>ontem</dc:date>', sink: sink);
      expect(m.date?.raw, 'ontem');
      expect(m.date?.value, isNull);
      final d = _withCode(sink, DiagnosticCodes.opfDateInvalid).single;
      expect(d.severity, DiagnosticSeverity.info);
      expect(d.location, _opfPath);
    });
  });

  group('idiomas', () {
    test('pt_br vira pt-BR', () {
      final m = _parse(opf3(language: 'pt_br'), CollectingDiagnosticSink());
      expect(m.languages, ['pt-BR']);
      expect(m.rawLanguages, ['pt_br']);
    });

    test('Português + package pt-BR: language do package e diagnósticos', () {
      final sink = CollectingDiagnosticSink();
      final m = _parse(
        opf3(language: 'Português'),
        sink,
        packageLanguage: 'pt-BR',
      );
      expect(m.language, 'pt-BR');
      expect(m.rawLanguages, ['Português']);
      expect(m.packageLanguage, 'pt-BR');
      final invalid = _withCode(
        sink,
        DiagnosticCodes.opfLanguageInvalid,
      ).single;
      expect(invalid.severity, DiagnosticSeverity.warning);
      expect(invalid.message, contains('Português'));
      expect(invalid.location, _opfPath);
      final fromPackage = _withCode(
        sink,
        DiagnosticCodes.opfLanguageFromPackage,
      ).single;
      expect(fromPackage.severity, DiagnosticSeverity.info);
    });

    test('idioma válido: sem fallback do package', () {
      final sink = CollectingDiagnosticSink();
      final m = _parse(opf3(language: 'en'), sink, packageLanguage: 'pt-BR');
      expect(m.languages, ['en']);
      expect(_codes(sink), isEmpty);
    });
  });

  group('assuntos, editoras e direitos', () {
    test('assunto com vírgula fica inteiro; repetidos ficam dois', () {
      final m = _meta(
        '<dc:subject>Fantasia, Romance</dc:subject>'
        '<dc:subject>Aventura</dc:subject><dc:subject>Aventura</dc:subject>',
      );
      expect(m.subjects.map((s) => s.label), [
        'Fantasia, Romance',
        'Aventura',
        'Aventura',
      ]);
    });

    test('authority e term refinados', () {
      final m = _meta(
        '<dc:subject id="s">Ficção</dc:subject>'
        '<meta refines="#s" property="authority">BISAC</meta>'
        '<meta refines="#s" property="term">FIC000000</meta>',
      );
      expect(
        m.subjects.single,
        const EpubSubject(
          label: 'Ficção',
          authority: 'BISAC',
          code: 'FIC000000',
        ),
      );
    });

    test('opf:authority (EPUB 2)', () {
      final m = _parse(
        _opf2With('<dc:subject opf:authority="LCSH">Ficção</dc:subject>'),
        CollectingDiagnosticSink(),
      );
      expect(m.subjects.single.authority, 'LCSH');
    });

    test('dois dc:publisher e dois dc:rights', () {
      final m = _meta(
        '<dc:publisher>Ed A</dc:publisher><dc:publisher>Ed B</dc:publisher>'
        '<dc:rights>R1</dc:rights><dc:rights>R2</dc:rights>',
      );
      expect(m.publishers, ['Ed A', 'Ed B']);
      expect(m.publisher, 'Ed A');
      expect(m.rights, ['R1', 'R2']);
    });
  });

  group('descrição', () {
    test('texto com parágrafos preserva \\n\\n', () {
      final m = _meta('<dc:description>  Um.\n\nDois.  </dc:description>');
      expect(m.description, 'Um.\n\nDois.');
    });

    test('filhos XHTML: description com <p> e descriptionText limpo', () {
      final m = _meta(
        '<dc:description><p>Um.</p><p>Dois.</p></dc:description>',
      );
      expect(m.description, contains('<p>'));
      expect(m.descriptionText, 'Um.\n\nDois.');
    });

    test('segunda dc:description vai para meta', () {
      final m = _meta(
        '<dc:description>Primeira</dc:description>'
        '<dc:description>Segunda</dc:description>',
      );
      expect(m.description, 'Primeira');
      expect(m.metaValues('dc:description'), ['Segunda']);
    });
  });

  group('séries cruas', () {
    test('belongs-to-collection aninhada e de topo', () {
      final m = _meta(
        '<meta id="c1" property="belongs-to-collection">Saga</meta>'
        '<meta refines="#c1" property="collection-type">series</meta>'
        '<meta refines="#c1" property="group-position">3</meta>'
        '<meta id="c2" property="belongs-to-collection">Arco</meta>'
        '<meta refines="#c2" property="belongs-to-collection">Sub</meta>'
        '<meta id="c3" property="belongs-to-collection" refines="#c1">'
        'Parte</meta>',
      );
      expect(m.rawSeries.map((r) => (r.name, r.parentId)), [
        ('Saga', null),
        ('Arco', null),
        ('Sub', 'c2'),
        ('Parte', 'c1'),
      ]);
      expect(m.series?.name, 'Saga');
      expect(m.series?.positionLabel, '3');
    });

    test('belongs-to-collection refinando um não-coleção: só em meta', () {
      final m = _meta(
        '<dc:creator id="a">A</dc:creator>'
        '<meta refines="#a" property="belongs-to-collection">X</meta>',
      );
      expect(m.rawSeries, isEmpty);
      expect(
        m.meta.where((e) => e.property == 'belongs-to-collection'),
        hasLength(1),
      );
    });

    test('título collection como último recurso', () {
      final m = _meta(
        '<dc:title id="tc">Coleção X</dc:title>'
        '<meta refines="#tc" property="title-type">collection</meta>',
      );
      expect(m.rawSeries.single.source, EpubSeriesSource.titleCollection);
      expect(m.series?.name, 'Coleção X');
    });

    test('nomes diferentes: opf.seriesConflict', () {
      final sink = CollectingDiagnosticSink();
      final m = _meta(
        '<meta id="c" property="belongs-to-collection">Saga</meta>'
        '<meta name="calibre:series" content="Outra"/>'
        '<meta name="calibre:series_index" content="1"/>',
        sink: sink,
      );
      expect(m.collections, hasLength(2));
      final d = _withCode(sink, DiagnosticCodes.opfSeriesConflict).single;
      expect(d.severity, DiagnosticSeverity.info);
      expect(d.location, _opfPath);
    });
  });

  group('fixtures', () {
    test('Misfit', () async {
      final (m, sink) = await _open(misfitEpub());
      expect(m.creators, hasLength(4));
      expect(m.authors.single.roles, ['aut']);
      expect(m.isbn, isNull);
      expect(_withCode(sink, DiagnosticCodes.opfIsbnInvalid), hasLength(1));
    });

    test('Gutenberg', () async {
      final (m, _) = await _open(gutenbergEpub());
      expect(m.authors, isEmpty);
      expect(m.contributors.single.roles, ['com']);
      expect(m.date?.raw, '1998-01-01');
      expect(m.identifiers.single.scheme, EpubIdentifierScheme.uri);
    });

    test('Shadow Slave', () async {
      final (m, sink) = await _open(shadowSlaveEpub());
      expect(m.series?.name, 'Shadow Slave');
      expect(m.series?.positionLabel, '2');
      expect(m.series?.source, EpubSeriesSource.epub3AndCalibre);
      expect(m.collections, hasLength(1));
      expect(m.language, 'pt-BR');
      expect(m.contributors.single.roles, ['trl']);
      // parseOpf repassa o xml:lang do package e o caminho do OPF.
      expect(m.packageLanguage, 'pt-BR');
      expect(m.rawLanguages, isEmpty);
      expect(
        _withCode(sink, DiagnosticCodes.opfLanguageFromPackage).single.location,
        'OEBPS/content.opf',
      );
      expect(_withCode(sink, DiagnosticCodes.opfSeriesConflict), isEmpty);
    });

    test('Standard Ebooks', () async {
      final (m, _) = await _open(standardEbooksEpub());
      expect(m.metaValues('schema:accessibilityFeature'), hasLength(3));
      expect(m.descriptionText, isNot(contains('<')));
      expect(m.descriptionText, isNot(contains('&amp;')));
      expect(m.descriptionText, 'Um resumo & outro.');
      final long = m.meta.singleWhere(
        (e) => e.property == 'se:long-description',
      );
      expect(long.refines, 'description');
    });
  });

  group('igualdade e imutabilidade', () {
    String opf({String role = 'ill'}) => _opfWith(
      '<dc:creator id="a">A</dc:creator>'
      '<meta refines="#a" property="role">aut</meta>'
      '<dc:creator id="b">B</dc:creator>'
      '<meta refines="#b" property="role">$role</meta>'
      '<dc:subject>S</dc:subject><dc:date>2020</dc:date>'
      '<meta property="schema:x">x</meta>',
    );

    test('dois parses do mesmo OPF são iguais, com o mesmo hashCode', () {
      final a = _parse(opf(), CollectingDiagnosticSink());
      final b = _parse(opf(), CollectingDiagnosticSink());
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('trocar o role de um criador: desiguais', () {
      final a = _parse(opf(), CollectingDiagnosticSink());
      final b = _parse(opf(role: 'trl'), CollectingDiagnosticSink());
      expect(a, isNot(b));
    });

    test('listas não modificáveis', () {
      final m = _meta('');
      expect(() => m.titles.add(m.titles.first), throwsUnsupportedError);
      expect(() => m.meta.add(m.meta.first), throwsUnsupportedError);
      expect(() => m.creators.clear(), throwsUnsupportedError);
      expect(() => m.authors.clear(), throwsUnsupportedError);
    });
  });

  group('parseEpubVersion', () {
    XmlElement pkg(String attrs, {String manifest = ''}) => _package(
      '<package xmlns="http://www.idpf.org/2007/opf" $attrs>'
      '<metadata/><manifest>$manifest</manifest></package>',
    );

    test('"3.0" -> epub3', () {
      final sink = CollectingDiagnosticSink();
      expect(parseEpubVersion(pkg('version="3.0"'), sink), EpubVersion.epub3);
      expect(_codes(sink), isEmpty);
    });

    test('"2.0.1" -> epub2', () {
      final sink = CollectingDiagnosticSink();
      expect(parseEpubVersion(pkg('version="2.0.1"'), sink), EpubVersion.epub2);
      expect(_codes(sink), isEmpty);
    });

    test('ausente sem nav -> epub2 + opf.versionInvalid', () {
      final sink = CollectingDiagnosticSink();
      expect(parseEpubVersion(pkg(''), sink), EpubVersion.epub2);
      expect(_codes(sink), [DiagnosticCodes.opfVersionInvalid]);
    });

    test('inválida com item nav -> epub3 + opf.versionInvalid', () {
      final sink = CollectingDiagnosticSink();
      final p = pkg(
        'version="abc"',
        manifest:
            '<item id="n" href="nav.xhtml" properties="scripted nav" '
            'media-type="application/xhtml+xml"/>',
      );
      expect(parseEpubVersion(p, sink), EpubVersion.epub3);
      expect(_codes(sink), [DiagnosticCodes.opfVersionInvalid]);
    });
  });

  group('releaseIdentifier', () {
    test('uid@modified do OPF 3', () {
      final m = _parse(opf3(), CollectingDiagnosticSink());
      expect(
        m.releaseIdentifier,
        'urn:uuid:12345678-1234-1234-1234-123456789abc@2024-01-01T00:00:00Z',
      );
    });

    test('EPUB 2 sem dcterms:modified: null', () {
      final m = _parse(
        opf2(),
        CollectingDiagnosticSink(),
        version: EpubVersion.epub2,
      );
      expect(m.releaseIdentifier, isNull);
    });

    test('EPUB 2 com dcterms:modified: não nulo (sem checar versão)', () {
      final m = _parse(
        opf2(
          extraMetadata:
              '<meta property="dcterms:modified">2020-05-05T00:00:00Z</meta>',
        ),
        CollectingDiagnosticSink(),
        version: EpubVersion.epub2,
      );
      expect(m.releaseIdentifier, endsWith('@2020-05-05T00:00:00Z'));
    });

    test('fora do JSON e recalculado no fromJson', () {
      final m = _parse(opf3(), CollectingDiagnosticSink());
      expect(m.toJson().containsKey('releaseIdentifier'), isFalse);
      expect(
        EpubMetadata.fromJson(m.toJson()).releaseIdentifier,
        m.releaseIdentifier,
      );
    });
  });

  group('espaço Unicode', () {
    test('no título, o U+0085 não é colapsado', () {
      expect(_meta('').titles.single.text, 'T');
      final m = _parse(
        _opfWith(
          '<dc:title>a\u0085 \u2003b\uFEFF\u00A0c</dc:title>',
          includeBaseTitle: false,
        ),
        CollectingDiagnosticSink(),
      );
      expect(m.titles.single.text, 'a\u0085 b c');
    });

    test('em properties, separa como o \\s do RegExp', () {
      expect(splitProperties(' nav\u00A0svg\n nav '), {'nav', 'svg'});
      expect(splitProperties('a\u0085b'), {'a\u0085b'});
      expect(splitProperties(null), isEmpty);
      expect(splitProperties(' \uFEFF'), isEmpty);
    });

    test('sem version, o item nav é achado entre espaços Unicode', () {
      final sink = CollectingDiagnosticSink();
      final package = _package(
        '<package><manifest><item properties="svg\u2003nav"/></manifest>'
        '</package>',
      );
      expect(parseEpubVersion(package, sink), EpubVersion.epub3);
    });
  });

  test('elementos de mesmo id recebem, cada um, todos os refinamentos', () {
    const refines =
        '<meta refines="#a" property="role">AUT</meta>'
        '<meta refines="#a" property="role"> trl </meta>'
        '<meta refines="#a" property="role">aut</meta>'
        '<meta refines="#a" property="alternate-script" xml:lang="ja">x</meta>'
        '<meta refines="#a" property="alternate-script">y</meta>';
    final m = _parse(
      _opf2With(
        '<dc:title id="a">T1</dc:title><dc:title id="a">T2</dc:title>'
        '<dc:creator id="a">A</dc:creator>'
        '<dc:creator id="a" opf:role="Edt">B</dc:creator>'
        '<dc:creator id="a" opf:role="TRL">C</dc:creator>'
        '<dc:creator opf:role="ill">D</dc:creator>'
        '<dc:creator>E</dc:creator>$refines',
      ),
      CollectingDiagnosticSink(),
    );
    const scripts = [
      EpubAlternateScript(text: 'x', lang: 'ja'),
      EpubAlternateScript(text: 'y'),
    ];
    EpubContributor person(String name, List<String> roles, [bool a = true]) =>
        EpubContributor(
          name: name,
          rawRoles: roles,
          alternateScripts: a ? scripts : const [],
        );
    final expected = [
      person('A', ['AUT', 'trl', 'aut']),
      person('B', ['AUT', 'trl', 'aut', 'Edt']),
      person('C', ['AUT', 'trl', 'aut', 'TRL']),
      person('D', ['ill'], false),
      person('E', [], false),
    ];
    expect(m.creators, expected);
    expect('${m.creators}', '$expected');
    expect(
      [for (final c in m.creators) c.hashCode],
      [for (final c in expected) c.hashCode],
    );
    expect(
      [for (final c in m.creators) c.toJson()],
      [for (final c in expected) c.toJson()],
    );
    expect(
      [for (final c in m.creators) c.roles],
      [
        ['aut', 'trl'],
        ['aut', 'trl', 'edt'],
        ['aut', 'trl'],
        ['ill'],
        <String>[],
      ],
    );
    expect([for (final a in m.authors) a.name], ['A', 'B', 'C', 'E']);
    for (final c in m.creators) {
      expect(() => c.roles.add('x'), throwsUnsupportedError);
      expect(() => c.rawRoles.add('x'), throwsUnsupportedError);
      expect(() => c.alternateScripts.clear(), throwsUnsupportedError);
    }
    for (final t in m.titles.where((t) => t.text != 'T')) {
      expect(t.alternateScripts, scripts);
    }
  });
}

String _opfWith(String extra, {bool includeBaseTitle = true}) {
  final base = opf3(extraMetadata: extra);
  return includeBaseTitle
      ? base
      : base.replaceFirst('<dc:title>T</dc:title>', '');
}

String _opf2With(String extra) => opf2(
  extraMetadata: extra,
  packageAttrs: 'xmlns:opf="http://www.idpf.org/2007/opf"',
);
