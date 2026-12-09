import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/domain/json/metadata_json.dart';
import 'package:galley/src/features/container/domain/metadata/language_tables.dart';
import 'package:galley/src/features/container/domain/metadata/language_tag.dart';

import '../../../../support/metadata_fixtures.dart';

const _goldenPath = 'test/features/container/domain/json/metadata_v1.json';

/// Ida e volta pelo texto: `jsonEncode` e `jsonDecode`, como o app grava.
Object? _wire(Map<String, Object?> json) => jsonDecode(jsonEncode(json));

Matcher _formatError(String fragment) => throwsA(
  isA<FormatException>().having(
    (e) => e.message,
    'message',
    contains(fragment),
  ),
);

/// O modelo que o dourado `metadata_v1.json` descreve, montado à mão.
EpubMetadata _goldenModel() => EpubMetadata(
  titles: [
    EpubTitle(
      text: 'Título B',
      rawType: 'main',
      fileAs: 'Titulo B',
      displaySeq: 1,
      lang: 'pt-BR',
      alternateScripts: const [EpubAlternateScript(text: 'タイトルB', lang: 'ja')],
    ),
    EpubTitle(text: 'Um subtítulo', rawType: 'subtitle', displaySeq: 2),
  ],
  creators: [
    EpubContributor(
      name: 'Autor A',
      fileAs: 'A, Autor',
      rawRoles: const ['aut'],
      displaySeq: 1,
      alternateScripts: const [EpubAlternateScript(text: '著者A', lang: 'ja')],
    ),
    EpubContributor(name: 'Autor B', rawRoles: const ['ill'], displaySeq: 2),
  ],
  contributors: [
    EpubContributor(name: 'Tradutor E', rawRoles: const ['trl']),
  ],
  rawLanguages: const ['pt_br', 'Português'],
  packageLanguage: 'pt-BR',
  identifiers: [
    EpubIdentifier(
      value: 'urn:uuid:12345678-1234-1234-1234-123456789abc',
      id: 'bookid',
      rawScheme: 'onix:codelist5:15',
    ),
    EpubIdentifier(value: 'urn:isbn:9788535902778', rawScheme: 'ISBN'),
  ],
  uniqueIdentifier: 'urn:uuid:12345678-1234-1234-1234-123456789abc',
  publishers: const ['Editora C'],
  subjects: const [
    EpubSubject(label: 'Fantasia', authority: 'BISAC', code: 'FIC009000'),
    EpubSubject(label: 'Aventura'),
  ],
  dates: [
    EpubDate(raw: '2001-05-03', event: 'publication'),
    EpubDate(raw: '0101-01-01T00:00:00+00:00'),
  ],
  modified: EpubDate(raw: '2026-12-08T10:20:30Z'),
  rights: const ['Domínio público'],
  description: '<p>Um resumo &amp; outro.</p>',
  rawSeries: const [
    EpubRawSeries(
      source: EpubSeriesSource.epub3,
      name: 'Shadow Slave',
      rawType: 'series',
      rawPosition: '2',
      id: 'col',
    ),
    EpubRawSeries(
      source: EpubSeriesSource.epub3,
      name: 'Arco 1',
      rawType: 'set',
      id: 'arco',
      parentId: 'col',
    ),
    EpubRawSeries(
      source: EpubSeriesSource.calibre,
      name: 'Shadow Slave',
      rawPosition: '2.0',
    ),
    EpubRawSeries(source: EpubSeriesSource.titleCollection, name: 'Coleção F'),
  ],
  meta: [
    EpubMetaEntry(
      kind: EpubMetaKind.property,
      property: 'se:long-description',
      value: '<p>Descrição longa &amp; completa.</p>',
      refines: 'description',
    ),
    EpubMetaEntry(
      kind: EpubMetaKind.property,
      property: 'role',
      value: 'aut',
      refines: 'c1',
      scheme: 'marc:relators',
    ),
    EpubMetaEntry(
      kind: EpubMetaKind.name,
      property: 'calibre:series',
      value: 'Shadow Slave',
    ),
    EpubMetaEntry(
      kind: EpubMetaKind.link,
      property: 'record',
      value: 'meta/record.xml',
      id: 'rec',
      attributes: const {'media-type': 'application/marcxml+xml'},
    ),
    EpubMetaEntry(
      kind: EpubMetaKind.dublinCore,
      property: 'dc:source',
      value: 'Fonte X',
      lang: 'pt-BR',
    ),
  ],
);

Future<EpubMetadata> _metadataOf(Uint8List bytes) async {
  final book = await EpubBook.fromBytes(bytes);
  try {
    return book.metadata;
  } finally {
    await book.close();
  }
}

void main() {
  group('ida e volta', () {
    final fixtures = {
      'misfit': misfitEpub,
      'shadowSlave': shadowSlaveEpub,
      'standardEbooks': standardEbooksEpub,
      'gutenberg': gutenbergEpub,
    };
    for (final MapEntry(key: name, value: build) in fixtures.entries) {
      test('metadata da fixture $name', () async {
        final m = await _metadataOf(build());
        expect(EpubMetadata.fromJson(m.toJson()), m);
        expect(
          EpubMetadata.fromJson(_wire(m.toJson())! as Map<String, Object?>),
          m,
        );
      });
    }

    test('dourado montado à mão', () {
      final m = _goldenModel();
      expect(EpubMetadata.fromJson(m.toJson()), m);
      expect(
        EpubMetadata.fromJson(_wire(m.toJson())! as Map<String, Object?>),
        m,
      );
    });

    final golden = _goldenModel();
    final leaves =
        <
          String,
          (
            Object,
            Map<String, Object?> Function(),
            Object Function(Map<String, Object?>),
          )
        >{
          for (final t in golden.titles)
            'título ${t.text}': (t, t.toJson, EpubTitle.fromJson),
          'título mínimo': (
            EpubTitle(text: 'T'),
            EpubTitle(text: 'T').toJson,
            EpubTitle.fromJson,
          ),
          'grafia alternativa': (
            const EpubAlternateScript(text: 'ア', lang: 'ja'),
            const EpubAlternateScript(text: 'ア', lang: 'ja').toJson,
            EpubAlternateScript.fromJson,
          ),
          for (final c in [...golden.creators, ...golden.contributors])
            'colaborador ${c.name}': (c, c.toJson, EpubContributor.fromJson),
          for (final i in golden.identifiers)
            'identificador ${i.value}': (i, i.toJson, EpubIdentifier.fromJson),
          for (final d in [...golden.dates, golden.modified!])
            'data ${d.raw}': (d, d.toJson, EpubDate.fromJson),
          for (final s in golden.rawSeries)
            'série crua ${s.name}/${s.source}': (
              s,
              s.toJson,
              EpubRawSeries.fromJson,
            ),
          for (final s in golden.collections)
            'série ${s.name}': (s, s.toJson, EpubSeries.fromJson),
          for (final s in golden.subjects)
            'assunto ${s.label}': (s, s.toJson, EpubSubject.fromJson),
          for (final m in golden.meta)
            'meta ${m.property}': (m, m.toJson, EpubMetaEntry.fromJson),
        };
    for (final MapEntry(key: name, value: (x, toJson, fromJson))
        in leaves.entries) {
      test('folha: $name', () {
        expect(fromJson(toJson()), x);
        expect(fromJson(_wire(toJson())! as Map<String, Object?>), x);
        expect(toJson().containsKey('v'), isFalse);
      });
    }

    test('série com todos os campos (vista, JSON próprio)', () {
      const s = EpubSeries(
        name: 'S',
        position: 1.5,
        positionLabel: '1.5',
        type: EpubCollectionType.set,
        source: EpubSeriesSource.epub3AndCalibre,
        id: 'a',
        parentId: 'b',
      );
      expect(s.toJson(), {
        'name': 'S',
        'position': 1.5,
        'positionLabel': '1.5',
        'type': 'set',
        'source': 'epub3AndCalibre',
        'id': 'a',
        'parentId': 'b',
      });
      expect(
        EpubSeries.fromJson(_wire(s.toJson())! as Map<String, Object?>),
        s,
      );
    });
  });

  group('v e omissões', () {
    test('metadata vazio é só {v: 1}', () {
      expect(EpubMetadata().toJson(), {'v': 1});
      expect(kMetadataJsonVersion, 1);
    });

    test('folha não tem v', () {
      expect(_goldenModel().titles[0].toJson().containsKey('v'), isFalse);
    });

    test('metadata aninhado (root: false) não tem v e lê sem v', () {
      final m = _goldenModel();
      final nested = encodeMetadata(m, root: false);
      expect(nested.containsKey('v'), isFalse);
      expect(decodeMetadata(nested, root: false), m);
      expect(encodeMetadata(m, root: true)['v'], 1);
    });

    test('nulos e listas vazias são omitidos', () {
      final json = EpubMetadata(
        titles: [EpubTitle(text: 'T')],
        creators: [EpubContributor(name: 'A')],
      ).toJson();
      expect(json, {
        'v': 1,
        'titles': [
          {'text': 'T'},
        ],
        'creators': [
          {'name': 'A'},
        ],
      });
    });
  });

  group('erros', () {
    test('v maior que o suportado', () {
      expect(() => EpubMetadata.fromJson({'v': 2}), _formatError('v'));
    });

    test('sem v na raiz', () {
      expect(() => EpubMetadata.fromJson({}), _formatError('v'));
      expect(() => decodeMetadata({}, root: true), _formatError('v'));
    });

    test('v não inteiro ou menor que 1', () {
      expect(() => EpubMetadata.fromJson({'v': '1'}), _formatError('v'));
      expect(() => EpubMetadata.fromJson({'v': 0}), _formatError('v'));
    });

    test('raiz que não é objeto', () {
      expect(() => decodeMetadata('x', root: true), throwsFormatException);
      expect(() => decodeMetadata(null, root: false), throwsFormatException);
    });

    test('lista com tipo errado', () {
      expect(
        () => EpubMetadata.fromJson({'v': 1, 'titles': 'x'}),
        _formatError('titles'),
      );
      expect(
        () => EpubMetadata.fromJson({
          'v': 1,
          'rawLanguages': ['pt', 3],
        }),
        _formatError('rawLanguages[1]'),
      );
    });

    test('título sem text', () {
      expect(
        () => EpubMetadata.fromJson({
          'v': 1,
          'titles': [
            {'text': 'A'},
            {'rawType': 'main'},
          ],
        }),
        _formatError('titles[1].text'),
      );
      expect(() => EpubTitle.fromJson({}), _formatError('text'));
    });

    test('kind desconhecido', () {
      expect(
        () => EpubMetadata.fromJson({
          'v': 1,
          'meta': [
            {'kind': 'foo', 'property': 'p', 'value': 'x'},
          ],
        }),
        _formatError('meta[0].kind'),
      );
    });

    test('outros enums desconhecidos', () {
      expect(
        () => EpubRawSeries.fromJson({'source': 'x', 'name': 'S'}),
        _formatError('source'),
      );
      expect(
        () => EpubRendition.fromJson({'layout': 'reflowable '}),
        _formatError('layout'),
      );
    });

    test('chave desconhecida é ignorada', () {
      expect(EpubMetadata.fromJson({'v': 1, 'novo': 1}), EpubMetadata());
      expect(
        EpubTitle.fromJson({'text': 'T', 'novo': true}),
        EpubTitle(text: 'T'),
      );
    });

    test('null explícito vale como ausente', () {
      expect(
        EpubMetadata.fromJson({'v': 1, 'titles': null, 'description': null}),
        EpubMetadata(),
      );
    });
  });

  group('Review Focus 1: tipos do jsonDecode', () {
    test('displaySeq 2.0 vira 2', () {
      final json = jsonDecode(
        '{"v": 1, "titles": [{"text": "T", "displaySeq": 2.0}]}',
      ) as Map<String, dynamic>;
      final m = EpubMetadata.fromJson(json);
      expect(m.titles.single.displaySeq, 2);
      expect(m.titles.single.displaySeq, isA<int>());
    });

    test('displaySeq não integral', () {
      expect(
        () => EpubTitle.fromJson({'text': 'T', 'displaySeq': 2.5}),
        _formatError('displaySeq'),
      );
      expect(
        () => EpubTitle.fromJson({'text': 'T', 'displaySeq': '2'}),
        _formatError('displaySeq'),
      );
    });

    test('attributes com valor não texto dá FormatException', () {
      final json = {
        'kind': 'link',
        'property': 'p',
        'value': 'x',
        'attributes': {'a': 1},
      };
      expect(
        () => EpubMetaEntry.fromJson(json),
        throwsA(isA<FormatException>()),
      );
      expect(() => EpubMetaEntry.fromJson(json), _formatError('attributes.a'));
      expect(
        () => EpubMetaEntry.fromJson({...json, 'attributes': 'x'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('mapas e listas dinâmicos do jsonDecode são aceitos', () {
      final json = jsonDecode(File(_goldenPath).readAsStringSync());
      expect(json, isA<Map<String, dynamic>>());
      expect(decodeMetadata(json, root: true), _goldenModel());
    });
  });

  group('crus + vistas', () {
    test('Shadow Slave grava só os crus e recalcula as vistas', () async {
      final m = await _metadataOf(shadowSlaveEpub());
      final json = m.toJson();
      expect(json.containsKey('rawLanguages'), isFalse);
      expect(json['packageLanguage'], 'pt-BR');
      final sources = [
        for (final s in json['rawSeries']! as List<Object?>)
          (s! as Map<String, Object?>)['source'],
      ];
      expect(sources, containsAll(['epub3', 'calibre']));
      for (final view in ['languages', 'collections', 'descriptionText']) {
        expect(json.containsKey(view), isFalse, reason: view);
      }

      final decoded = EpubMetadata.fromJson(
        _wire(json)! as Map<String, Object?>,
      );
      expect(decoded.language, 'pt-BR');
      expect(decoded.collections, hasLength(1));
      expect(decoded.series?.name, 'Shadow Slave');
    });
  });

  group('recálculo', () {
    tearDown(debugSetLanguageTables);

    const json = {
      'v': 1,
      'rawLanguages': ['xx'],
    };

    test('idioma desconhecido fica fora de languages', () {
      expect(EpubMetadata.fromJson(json).languages, isEmpty);
    });

    test('tabela corrigida dá a vista nova sem mudar v', () {
      debugSetLanguageTables(iso639_1: {...kIso639_1, 'xx'});
      final m = EpubMetadata.fromJson(json);
      expect(m.languages, ['xx']);
      expect(m.toJson(), json);
    });
  });

  group('dourado v1', () {
    final text = File(_goldenPath).readAsStringSync();

    test('decodifica para o modelo esperado', () {
      final m = EpubMetadata.fromJson(jsonDecode(text) as Map<String, Object?>);
      expect(m, _goldenModel());
      // Vistas recalculadas a partir dos crus.
      expect(m.languages, ['pt-BR']);
      expect(m.isbn, '9788535902778');
      expect(m.series?.name, 'Shadow Slave');
      expect(m.series?.positionLabel, '2');
      expect(m.dates[1].value, isNull);
    });

    test('codifica de volta igual ao arquivo', () {
      final m = EpubMetadata.fromJson(jsonDecode(text) as Map<String, Object?>);
      expect(jsonDecode(jsonEncode(m.toJson())), jsonDecode(text));
    });
  });

  group('rendition e manifest', () {
    test('EpubRendition ida e volta, prePaginated no fio', () {
      const r = EpubRendition(
        layout: RenditionLayout.prePaginated,
        orientation: RenditionOrientation.landscape,
        spread: RenditionSpread.none,
      );
      expect(r.toJson(), {
        'layout': 'prePaginated',
        'orientation': 'landscape',
        'spread': 'none',
      });
      expect(
        EpubRendition.fromJson(_wire(r.toJson())! as Map<String, Object?>),
        r,
      );
      expect(EpubRendition.fromJson({}), const EpubRendition());
      expect(r, isNot(const EpubRendition()));
      expect(
        r.hashCode,
        const EpubRendition(
          layout: RenditionLayout.prePaginated,
          orientation: RenditionOrientation.landscape,
          spread: RenditionSpread.none,
        ).hashCode,
      );
      for (final l in RenditionLayout.values) {
        for (final o in RenditionOrientation.values) {
          for (final s in RenditionSpread.values) {
            final x = EpubRendition(layout: l, orientation: o, spread: s);
            expect(
              EpubRendition.fromJson(
                _wire(x.toJson())! as Map<String, Object?>,
              ),
              x,
            );
          }
        }
      }
    });

    test('ManifestItem igual por todos os campos, properties por conjunto', () {
      ManifestItem item({
        String id = 'c',
        Set<String> props = const {'cover-image', 'nav'},
        String? fallback = 'f',
      }) => ManifestItem(
        id: id,
        path: 'OEBPS/c.jpg',
        mediaType: 'image/jpeg',
        properties: props,
        fallbackId: fallback,
      );
      final a = item();
      final b = item(props: const {'nav', 'cover-image'});
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(item(id: 'd')));
      expect(a, isNot(item(props: const {'nav'})));
      expect(a, isNot(item(fallback: null)));
      expect(
        a,
        isNot(
          ManifestItem(
            id: 'c',
            path: 'OEBPS/d.jpg',
            mediaType: 'image/jpeg',
            properties: const {'cover-image', 'nav'},
            fallbackId: 'f',
          ),
        ),
      );
    });
  });
}
