import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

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

EpubInfo _info({EpubCover? cover = _cover}) => EpubInfo(
  metadata: EpubMetadata(titles: [EpubTitle(text: 'Título B')]),
  version: EpubVersion.epub2,
  rendition: const EpubRendition(layout: RenditionLayout.prePaginated),
  direction: PageProgressionDirection.rtl,
  cover: cover,
  drmProtected: true,
);

void main() {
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

    test('chave desconhecida é ignorada', () {
      expect(EpubInfo.fromJson({...json, 'novo': 1}), _info());
    });
  });
}
