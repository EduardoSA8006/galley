import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/domain/json/info_json.dart';

import '../../../../support/metadata_fixtures.dart';

/// Ida e volta pelo texto: `jsonEncode` e `jsonDecode`, como o app grava.
Map<String, Object?> _wire(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

Map<String, Uint8List Function()> get _fixtures => {
  'Misfit': misfitEpub,
  'Shadow Slave': shadowSlaveEpub,
  'Standard Ebooks': standardEbooksEpub,
  'Gutenberg': gutenbergEpub,
  'DRM': drmEpub,
};

Matcher _formatError(String fragment) => throwsA(
  isA<FormatException>().having(
    (e) => e.message,
    'message',
    contains(fragment),
  ),
);

const _cover = EpubCover(
  path: 'OEBPS/images/cover.jpg',
  mediaType: 'image/jpeg',
  source: EpubCoverSource.coverPage,
  confidence: EpubCoverConfidence.derived,
  pagePath: 'OEBPS/wrap0000.xhtml',
);

EpubInfo _info({EpubCover? cover = _cover, String? contentFingerprint}) =>
    EpubInfo(
      metadata: EpubMetadata(titles: [EpubTitle(text: 'Título B')]),
      version: EpubVersion.epub2,
      rendition: const EpubRendition(layout: RenditionLayout.prePaginated),
      direction: PageProgressionDirection.rtl,
      cover: cover,
      drmProtected: true,
      contentFingerprint: contentFingerprint,
    );

const _goldenPath = 'test/features/container/domain/json/info_v1.json';

/// O modelo que o dourado `info_v1.json` descreve, montado à mão.
EpubInfo _goldenModel() => EpubInfo(
  metadata: EpubMetadata(
    titles: [EpubTitle(text: 'Título B', rawType: 'main', lang: 'pt-BR')],
    creators: [
      EpubContributor(
        name: 'Autor A',
        fileAs: 'A, Autor',
        rawRoles: const ['aut'],
      ),
    ],
    packageLanguage: 'pt-BR',
    identifiers: [
      EpubIdentifier(value: 'urn:isbn:9788535902778', id: 'pub-id'),
    ],
    uniqueIdentifier: 'pub-id',
    rawSeries: const [
      EpubRawSeries(
        source: EpubSeriesSource.calibre,
        name: 'Shadow Slave',
        rawPosition: '2',
      ),
    ],
  ),
  version: EpubVersion.epub3,
  rendition: const EpubRendition(
    layout: RenditionLayout.prePaginated,
    orientation: RenditionOrientation.landscape,
    spread: RenditionSpread.none,
  ),
  direction: PageProgressionDirection.rtl,
  cover: const EpubCover(
    path: 'OEBPS/images/cover.jpg',
    mediaType: 'image/jpeg',
    source: EpubCoverSource.coverPage,
    confidence: EpubCoverConfidence.derived,
    pagePath: 'OEBPS/Text/cover.xhtml',
  ),
  drmProtected: false,
);

void main() {
  group('dourado v1', () {
    final text = File(_goldenPath).readAsStringSync();

    test('decodifica igual ao modelo montado à mão', () {
      final info = EpubInfo.fromJson(jsonDecode(text) as Map<String, Object?>);
      expect(info, _goldenModel());
      // Vistas recalculadas a partir dos crus do metadata aninhado.
      expect(info.metadata.title, 'Título B');
      expect(info.metadata.languages, ['pt-BR']);
      expect(info.metadata.series?.name, 'Shadow Slave');
      expect(info.cover?.pagePath, 'OEBPS/Text/cover.xhtml');
      expect(info.coverImage, isNull);
      expect(info.diagnostics, isEmpty);
    });

    test('codifica de volta igual ao arquivo', () {
      final info = EpubInfo.fromJson(jsonDecode(text) as Map<String, Object?>);
      expect(jsonDecode(jsonEncode(info.toJson())), jsonDecode(text));
      expect(jsonDecode(jsonEncode(_goldenModel().toJson())), jsonDecode(text));
    });
  });

  test('v só na raiz; metadata aninhado sem v', () async {
    final json = (await EpubBook.readInfoFromBytes(misfitEpub())).toJson();
    expect(json['v'], 1);
    expect(json['metadata'], isA<Map<String, Object?>>());
    expect((json['metadata']! as Map).containsKey('v'), isFalse);
    expect(json.keys, isNot(contains('diagnostics')));
    expect(json.keys, isNot(contains('coverImage')));
  });

  test('chaves e nomes de fio explícitos', () {
    final json = _info().toJson();
    expect(json.keys.toSet(), {
      'v',
      'metadata',
      'version',
      'rendition',
      'direction',
      'drmProtected',
      'cover',
    });
    expect(json['version'], 'epub2');
    expect(json['direction'], 'rtl');
    expect(json['drmProtected'], isTrue);
    expect(json['rendition'], {
      'layout': 'prePaginated',
      'orientation': 'auto',
      'spread': 'auto',
    });
    expect(json['cover'], {
      'path': 'OEBPS/images/cover.jpg',
      'mediaType': 'image/jpeg',
      'source': 'coverPage',
      'confidence': 'derived',
      'pagePath': 'OEBPS/wrap0000.xhtml',
    });
    final noCover = _info(cover: null).toJson();
    expect(noCover.containsKey('cover'), isFalse);
    expect(
      EpubInfo.fromJson({...noCover, 'direction': 'ltr', 'version': 'epub3'}),
      isA<EpubInfo>()
          .having((i) => i.direction, 'direction', PageProgressionDirection.ltr)
          .having((i) => i.version, 'version', EpubVersion.epub3),
    );
    expect(
      EpubInfo.fromJson({...noCover, 'direction': 'unspecified'}).direction,
      PageProgressionDirection.unspecified,
    );
  });

  group('ida e volta das fixtures', () {
    for (final MapEntry(key: name, value: build) in _fixtures.entries) {
      test(name, () async {
        final info = await EpubBook.readInfoFromBytes(build());
        final back = EpubInfo.fromJson(_wire(info.toJson()));
        expect(back, info);
        expect(back.hashCode, info.hashCode);
        expect(back.diagnostics, isEmpty);
      });
    }
  });

  test('withCover: o decodificado só tem a referência da capa', () async {
    final info = await EpubBook.readInfoFromBytes(
      gutenbergEpub(),
      withCover: true,
    );
    expect(info.coverImage, isNotNull);
    final back = EpubInfo.fromJson(_wire(info.toJson()));
    expect(back.coverImage, isNull);
    expect(back.cover, info.cover);
    expect(back, info);
  });

  test('EpubCover: ida e volta, com e sem pagePath', () {
    expect(EpubCover.fromJson(_wire(_cover.toJson())), _cover);
    const declared = EpubCover(
      path: 'a.png',
      mediaType: 'image/png',
      source: EpubCoverSource.coverImage,
      confidence: EpubCoverConfidence.declared,
    );
    expect(declared.toJson().containsKey('pagePath'), isFalse);
    expect(EpubCover.fromJson(declared.toJson()), declared);
    for (final source in EpubCoverSource.values) {
      for (final confidence in EpubCoverConfidence.values) {
        final c = EpubCover(
          path: 'x',
          mediaType: 'image/jpeg',
          source: source,
          confidence: confidence,
        );
        expect(EpubCover.fromJson(_wire(c.toJson())), c);
      }
    }
  });

  test('==/hashCode ignoram diagnostics e coverImage', () async {
    final a = _info();
    final b = EpubInfo(
      metadata: a.metadata,
      version: a.version,
      rendition: a.rendition,
      direction: a.direction,
      cover: a.cover,
      drmProtected: a.drmProtected,
      diagnostics: const [
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.coverDrm,
          message: 'x',
        ),
      ],
    );
    expect(b, a);
    expect(b.hashCode, a.hashCode);
    expect(_info(cover: null), isNot(a));
  });

  group('contentFingerprint', () {
    test('ida e volta', () {
      final x = _info(contentFingerprint: '0123456789abcdef');
      expect(EpubInfo.fromJson(_wire(x.toJson())), x);
      expect(x.toJson()['contentFingerprint'], '0123456789abcdef');
    });

    test('sem o campo, toJson não tem a chave', () {
      expect(_info().toJson().containsKey('contentFingerprint'), isFalse);
    });

    test('dourado v1 antigo sem a chave → null', () {
      final info = EpubInfo.fromJson(
        jsonDecode(File(_goldenPath).readAsStringSync())
            as Map<String, Object?>,
      );
      expect(info.contentFingerprint, isNull);
    });

    test('não string → FormatException; null explícito → null', () {
      final json = _info().toJson();
      expect(
        () => EpubInfo.fromJson({...json, 'contentFingerprint': 42}),
        _formatError('contentFingerprint'),
      );
      expect(
        () => EpubInfo.fromJson({
          ...json,
          'contentFingerprint': <String, Object?>{},
        }),
        _formatError('contentFingerprint'),
      );
      expect(
        EpubInfo.fromJson({...json, 'contentFingerprint': null})
            .contentFingerprint,
        isNull,
      );
    });
  });

  group('erros', () {
    final json = _info().toJson();

    test('v maior que o suportado', () {
      expect(() => EpubInfo.fromJson({...json, 'v': 2}), _formatError('v'));
    });

    test('v ausente', () {
      expect(
        () => EpubInfo.fromJson(<String, Object?>{...json}..remove('v')),
        _formatError('v'),
      );
    });

    test('enum desconhecido', () {
      expect(
        () => EpubInfo.fromJson({...json, 'direction': 'up'}),
        _formatError('direction'),
      );
      expect(
        () => EpubInfo.fromJson({
          ...json,
          'cover': {...(json['cover']! as Map), 'source': 'nope'},
        }),
        _formatError('source'),
      );
    });

    test('tipo errado e campo obrigatório ausente', () {
      expect(
        () => EpubInfo.fromJson({...json, 'drmProtected': 'sim'}),
        _formatError('drmProtected'),
      );
      expect(
        () => EpubInfo.fromJson(<String, Object?>{...json}..remove('metadata')),
        _formatError('metadata'),
      );
      expect(
        () => EpubInfo.fromJson({
          ...json,
          'cover': {...(json['cover']! as Map)}..remove('path'),
        }),
        _formatError('path'),
      );
    });

    test('erro aninhado sai com o caminho a partir da raiz', () {
      expect(
        () => EpubInfo.fromJson({
          ...json,
          'metadata': {
            'titles': [
              {'text': 'a'},
              {'text': 3},
            ],
          },
        }),
        _formatError(r'info JSON: $.metadata.titles[1].text must be a string'),
      );
      expect(
        () => EpubInfo.fromJson({
          ...json,
          'rendition': {'layout': 'nope'},
        }),
        _formatError(r'$.rendition.layout'),
      );
      expect(
        () => EpubInfo.fromJson({
          ...json,
          'cover': {...(json['cover']! as Map), 'source': 'nope'},
        }),
        _formatError(r'$.cover.source'),
      );
    });

    test('mensagens não vazam tipos internos do Dart', () {
      final cases = <Object?>[
        'x',
        <String, Object?>{...json, 'metadata': 'x'},
        <String, Object?>{...json, 'drmProtected': 'sim'},
        <String, Object?>{...json, 'cover': <Object?>[]},
        <String, Object?>{...json, 'v': '1'},
      ];
      for (final c in cases) {
        expect(
          () => decodeInfo(c),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              allOf(
                isNot(contains('_Map')),
                isNot(contains('String')),
                isNot(contains('List<')),
                isNot(contains('Map<')),
                isNot(contains('_Growable')),
              ),
            ),
          ),
        );
      }
    });

    test('chave desconhecida é ignorada', () {
      expect(EpubInfo.fromJson({...json, 'novo': 1}), _info());
    });
  });
}
