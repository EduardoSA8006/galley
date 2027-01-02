import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/cover/cover_resolver.dart';
import 'package:galley/src/features/container/data/parsers/opf_parser.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';
import 'package:galley/src/features/container/domain/models/epub_cover.dart';

import '../../../../support/epub_builder.dart';
import '../../../../support/metadata_fixtures.dart';

const _opfPath = 'OEBPS/content.opf';
const _xhtml = 'application/xhtml+xml';

String _item(String id, String href, String type, [String props = '']) =>
    '<item id="$id" href="$href" media-type="$type"'
    '${props.isEmpty ? '' : ' properties="$props"'}/>';

String _page(String body, {String bodyAttrs = ''}) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>P</title></head>'
    '<body$bodyAttrs>$body</body></html>';

final _chapter = _page('<p>Texto do capítulo, nada de capa aqui.</p>');

/// EPUB com capítulo `ch1` (o spine padrão) e os [manifest], [meta], [guide]
/// e [files] do caso.
Uint8List _epub({
  String manifest = '',
  String spine = '<itemref idref="ch1"/>',
  String meta = '',
  String guide = '',
  Map<String, Object> files = const {},
}) {
  final opf = opf3(
    manifest: '${_item('ch1', 'Text/ch1.xhtml', _xhtml)}$manifest',
    spine: spine,
    extraMetadata: meta,
  );
  return buildEpub({
    _opfPath: guide.isEmpty
        ? opf
        : opf.replaceFirst('</package>', '<guide>$guide</guide></package>'),
    'OEBPS/Text/ch1.xhtml': _chapter,
    ...files,
  });
}

/// Resolvedor sobre o zip de [epub], como o `EpubBook` o monta.
final class _Harness {
  _Harness._(this.archive, this.resolver, this.sink, this.reads, this.failing);

  static Future<_Harness> open(
    Uint8List epub, {
    Set<String> encrypted = const {},
    bool skipDeclared = false,
  }) async {
    final archive = await ZipArchive.open(MemoryByteSource(epub));
    final sink = CollectingDiagnosticSink();
    final reads = <String>[];
    final failing = <String, GalleyException>{};
    final opf = parseOpf(
      decodeText(await archive.read(archive.entry(_opfPath)!)),
      opfPath: _opfPath,
      sink: sink,
    );
    final resolver = CoverResolver(
      opf,
      opfPath: _opfPath,
      entrySize: (p) =>
          (archive.entry(p) ?? archive.entryIgnoringCase(p))?.uncompressedSize,
      read: (p) async {
        reads.add(p);
        if (failing[p] case final error?) throw error;
        final e = archive.entry(p) ?? archive.entryIgnoringCase(p);
        if (e == null) throw ResourceNotFoundException(p);
        return archive.read(e);
      },
      unreadable: encrypted.contains,
      sink: sink,
      skipDeclared: skipDeclared,
    );
    return _Harness._(archive, resolver, sink, reads, failing);
  }

  final ZipArchive archive;
  final CoverResolver resolver;
  final CollectingDiagnosticSink sink;

  /// Caminhos lidos, na ordem.
  final List<String> reads;

  /// Erro da leitura de cada caminho, enquanto estiver aqui.
  final Map<String, GalleyException> failing;

  List<String> get codes => [for (final d in sink.diagnostics) d.code];
}

Future<_Harness> _open(Uint8List epub, {bool skipDeclared = false}) async {
  final h = await _Harness.open(epub, skipDeclared: skipDeclared);
  addTearDown(h.archive.close);
  return h;
}

List<int> _latin1Bytes(String s) => latin1.encode(s);

/// UTF-16 LE com BOM.
List<int> _utf16LeBytes(String s) => [
  0xFF,
  0xFE,
  for (final u in s.codeUnits) ...[u & 0xFF, u >> 8],
];

Matcher _cover(
  String path,
  EpubCoverSource source,
  EpubCoverConfidence confidence, {
  String? pagePath,
}) => isA<EpubCover>()
    .having((c) => c.path, 'path', path)
    .having((c) => c.source, 'source', source)
    .having((c) => c.confidence, 'confidence', confidence)
    .having((c) => c.pagePath, 'pagePath', pagePath);

void main() {
  final jpeg = fakeJpeg(600, 900);

  group('passo 1: cover-image', () {
    test(
      'token entre outros ("cover-image svg") → coverImage/declared',
      () async {
        final h = await _open(
          _epub(
            manifest: _item('img', 'c.jpg', 'image/jpeg', 'cover-image svg'),
            files: {'OEBPS/c.jpg': jpeg},
          ),
        );
        expect(
          await h.resolver.resolveAtOpen(),
          _cover(
            'OEBPS/c.jpg',
            EpubCoverSource.coverImage,
            EpubCoverConfidence.declared,
          ),
        );
        expect(h.resolver.pagesRead, 0);
      },
    );

    test('dois cover-image → o primeiro, com cover.multiple', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('a', 'a.jpg', 'image/jpeg', 'cover-image') +
              _item('b', 'b.jpg', 'image/jpeg', 'cover-image'),
          files: {'OEBPS/a.jpg': jpeg, 'OEBPS/b.jpg': jpeg},
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/a.jpg');
      expect(h.codes, contains(DiagnosticCodes.coverMultiple));
    });

    test('cover-image num XHTML → página de capa, derived', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('p', 'Text/capa.xhtml', _xhtml, 'cover-image') +
              _item('img', 'Images/c.jpg', 'image/jpeg'),
          files: {
            'OEBPS/Text/capa.xhtml': _page('<img src="../Images/c.jpg"/>'),
            'OEBPS/Images/c.jpg': jpeg,
          },
        ),
      );
      expect(
        await h.resolver.resolveAtOpen(),
        _cover(
          'OEBPS/Images/c.jpg',
          EpubCoverSource.coverPage,
          EpubCoverConfidence.derived,
          pagePath: 'OEBPS/Text/capa.xhtml',
        ),
      );
      expect(h.resolver.pagesRead, 1);
      expect(h.codes, isNot(contains(DiagnosticCodes.coverHeuristic)));
    });
  });

  group('passo 2: meta cover', () {
    Future<EpubCover?> resolve(String content, String href) async {
      final h = await _open(
        _epub(
          manifest: _item('cv', href, 'image/jpeg'),
          meta: '<meta name="cover" content="$content"/>',
          files: {'OEBPS/images/My Cover.jpg': jpeg},
        ),
      );
      return h.resolver.resolveAtOpen();
    }

    for (final (label, content) in [
      ('por id', 'cv'),
      ('por id com outra caixa', 'CV'),
      ('por caminho com %20', 'images/My%20Cover.jpg'),
    ]) {
      test('$label → metaCover/declared', () async {
        expect(
          await resolve(content, 'images/My%20Cover.jpg'),
          _cover(
            'OEBPS/images/My Cover.jpg',
            EpubCoverSource.metaCover,
            EpubCoverConfidence.declared,
          ),
        );
      });
    }

    test('name com outra caixa também vale', () async {
      final h = await _open(
        _epub(
          manifest: _item('cv', 'c.jpg', 'image/jpeg'),
          meta: '<meta name="Cover" content=" cv "/>',
          files: {'OEBPS/c.jpg': jpeg},
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/c.jpg');
    });

    test('apontando para XHTML → página, nunca a capa', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('pg', 'capa.xhtml', _xhtml) +
              _item('img', 'c.jpg', 'image/jpeg'),
          meta: '<meta name="cover" content="pg"/>',
          files: {
            'OEBPS/capa.xhtml': _page('<img src="c.jpg"/>'),
            'OEBPS/c.jpg': jpeg,
          },
        ),
      );
      expect(
        await h.resolver.resolveAtOpen(),
        _cover(
          'OEBPS/c.jpg',
          EpubCoverSource.coverPage,
          EpubCoverConfidence.derived,
          pagePath: 'OEBPS/capa.xhtml',
        ),
      );
      expect(h.codes, contains(DiagnosticCodes.coverMetaPointsToDocument));
    });

    test('inexistente → cover.metaUnresolved e a cascata segue', () async {
      final h = await _open(
        _epub(
          manifest: _item('img', 'c.jpg', 'image/jpeg'),
          meta: '<meta name="cover" content="nada"/>',
          guide: '<reference type="cover" href="c.jpg"/>',
          files: {'OEBPS/c.jpg': jpeg},
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.source, EpubCoverSource.guide);
      expect(h.codes, contains(DiagnosticCodes.coverMetaUnresolved));
    });
  });

  group('passo 3: guide', () {
    test('cover para imagem → guide/declared', () async {
      final h = await _open(
        _epub(
          manifest: _item('img', 'c.jpg', 'image/jpeg'),
          guide: '<reference type="cover" href="c.jpg"/>',
          files: {'OEBPS/c.jpg': jpeg},
        ),
      );
      expect(
        await h.resolver.resolveAtOpen(),
        _cover(
          'OEBPS/c.jpg',
          EpubCoverSource.guide,
          EpubCoverConfidence.declared,
        ),
      );
    });

    test('cover para XHTML → página, derived', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('pg', 'capa.xhtml', _xhtml) +
              _item('img', 'c.jpg', 'image/jpeg'),
          guide: '<reference type="cover" href="capa.xhtml#topo"/>',
          files: {
            'OEBPS/capa.xhtml': _page('<img src="c.jpg"/>'),
            'OEBPS/c.jpg': jpeg,
          },
        ),
      );
      expect(
        await h.resolver.resolveAtOpen(),
        _cover(
          'OEBPS/c.jpg',
          EpubCoverSource.coverPage,
          EpubCoverConfidence.derived,
          pagePath: 'OEBPS/capa.xhtml',
        ),
      );
    });

    test('other.ms-coverimage-standard aceito (sem caixa)', () async {
      final h = await _open(
        _epub(
          manifest: _item('img', 'c.jpg', 'image/jpeg'),
          guide:
              '<reference type="Other.MS-CoverImage-Standard" href="c.jpg"/>',
          files: {'OEBPS/c.jpg': jpeg},
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.source, EpubCoverSource.guide);
    });

    group('title-page sozinho', () {
      Uint8List withTitlePage(String img) => _epub(
        manifest:
            _item('tp', 'rosto.xhtml', _xhtml) +
            _item('img', 'rosto.png', 'image/png'),
        spine: '<itemref idref="tp"/><itemref idref="ch1"/>',
        guide: '<reference type="title-page" href="rosto.xhtml"/>',
        files: {
          'OEBPS/rosto.xhtml': _page(img),
          'OEBPS/rosto.png': fakePng(600, 900),
        },
      );

      test('não gera candidato declarado; spine[0] sem marca → nada', () async {
        final h = await _open(withTitlePage('<img src="rosto.png"/>'));
        expect(await h.resolver.resolveAtOpen(), isNull);
        expect(h.resolver.pagesRead, 1);
        expect(h.codes, contains(DiagnosticCodes.coverNone));
      });

      test('spine[0] com marca de capa → coverPage/heuristic', () async {
        final h = await _open(
          withTitlePage('<img src="rosto.png" alt="Capa"/>'),
        );
        expect(
          await h.resolver.resolveAtOpen(),
          _cover(
            'OEBPS/rosto.png',
            EpubCoverSource.coverPage,
            EpubCoverConfidence.heuristic,
            pagePath: 'OEBPS/rosto.xhtml',
          ),
        );
      });
    });
  });

  group('passos 4–7: heurísticos', () {
    test('spine[0] imagem → spineImage/heuristic', () async {
      final h = await _open(
        _epub(
          manifest: _item('p1', 'p001.jpg', 'image/jpeg'),
          spine: '<itemref idref="p1"/><itemref idref="ch1"/>',
          files: {'OEBPS/p001.jpg': jpeg},
        ),
      );
      expect(
        await h.resolver.resolveAtOpen(),
        _cover(
          'OEBPS/p001.jpg',
          EpubCoverSource.spineImage,
          EpubCoverConfidence.heuristic,
        ),
      );
      expect(h.codes, contains(DiagnosticCodes.coverHeuristic));
    });

    test('spine[0] XHTML com imagem única → coverPage/heuristic', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('pg', 'Text/p.xhtml', _xhtml) +
              _item('img', 'Images/x.jpg', 'image/jpeg'),
          spine: '<itemref idref="pg"/><itemref idref="ch1"/>',
          files: {
            'OEBPS/Text/p.xhtml': _page(
              '<div><img src="../Images/x.jpg"/></div>',
            ),
            'OEBPS/Images/x.jpg': jpeg,
          },
        ),
      );
      expect(
        await h.resolver.resolveAtOpen(),
        _cover(
          'OEBPS/Images/x.jpg',
          EpubCoverSource.coverPage,
          EpubCoverConfidence.heuristic,
          pagePath: 'OEBPS/Text/p.xhtml',
        ),
      );
      expect(h.codes, contains(DiagnosticCodes.coverHeuristic));
    });

    test('spine[0] não linear é pulado', () async {
      final h = await _open(
        _epub(
          manifest: _item('p1', 'p001.jpg', 'image/jpeg'),
          spine: '<itemref idref="p1" linear="no"/><itemref idref="ch1"/>',
          files: {'OEBPS/p001.jpg': jpeg},
        ),
      );
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(h.resolver.pagesRead, 1);
    });

    for (final name in ['capa.jpg', 'cover-front.png', 'Cover_Image.jpg']) {
      test('manifestName: $name aceito', () async {
        final h = await _open(
          _epub(
            manifest: _item('x', 'img/$name', 'image/jpeg'),
            files: {'OEBPS/img/$name': jpeg},
          ),
        );
        expect(
          await h.resolver.resolveAtOpen(),
          _cover(
            'OEBPS/img/$name',
            EpubCoverSource.manifestName,
            EpubCoverConfidence.heuristic,
          ),
        );
      });
    }

    test('manifestName pelo id do item', () async {
      final h = await _open(
        _epub(
          manifest: _item('cover-image', 'img/i001.jpg', 'image/jpeg'),
          files: {'OEBPS/img/i001.jpg': jpeg},
        ),
      );
      expect(
        (await h.resolver.resolveAtOpen())!.source,
        EpubCoverSource.manifestName,
      );
    });

    test('cover-back.jpg, cover-thumb.jpg e cover.svg recusados', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('a', 'cover-back.jpg', 'image/jpeg') +
              _item('b', 'cover-thumb.jpg', 'image/jpeg') +
              _item('c', 'cover.svg', 'image/svg+xml'),
          files: {'OEBPS/cover-back.jpg': jpeg, 'OEBPS/cover-thumb.jpg': jpeg},
        ),
      );
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(h.codes, contains(DiagnosticCodes.coverNone));
    });

    test('empate → a maior entrada', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('a', 'cover.jpg', 'image/jpeg') +
              _item('b', 'capa.jpg', 'image/jpeg'),
          files: {
            'OEBPS/cover.jpg': jpeg,
            'OEBPS/capa.jpg': [...jpeg, ...List.filled(4000, 0)],
          },
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/capa.jpg');
    });

    test('nada → null com cover.none', () async {
      final h = await _open(_epub());
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(await h.resolver.readCover(), isNull);
      expect(
        h.codes.where((c) => c == DiagnosticCodes.coverNone),
        hasLength(1),
      );
      expect(h.codes, isNot(contains(DiagnosticCodes.coverUnreadable)));
    });
  });

  test('declarado vence: spine[0] com imagem única nem é lido', () async {
    final h = await _open(
      _epub(
        manifest:
            _item('img', 'c.jpg', 'image/jpeg', 'cover-image') +
            _item('pg', 'p.xhtml', _xhtml) +
            _item('x', 'x.jpg', 'image/jpeg'),
        spine: '<itemref idref="pg"/><itemref idref="ch1"/>',
        files: {
          'OEBPS/c.jpg': jpeg,
          'OEBPS/p.xhtml': _page('<img src="x.jpg"/>'),
          'OEBPS/x.jpg': jpeg,
        },
      ),
    );
    expect(
      (await h.resolver.resolveAtOpen())!.source,
      EpubCoverSource.coverImage,
    );
    expect(h.resolver.pagesRead, 0);
  });

  test('declarado que falha não cai na heurística', () async {
    final h = await _open(
      _epub(
        manifest:
            _item('img', 'c.jpg', 'image/jpeg', 'cover-image') +
            _item('p1', 'p001.jpg', 'image/jpeg') +
            _item('x', 'capa.jpg', 'image/jpeg'),
        spine: '<itemref idref="p1"/><itemref idref="ch1"/>',
        files: {
          'OEBPS/c.jpg': 'não é imagem',
          'OEBPS/p001.jpg': jpeg,
          'OEBPS/capa.jpg': jpeg,
        },
      ),
    );
    expect(await h.resolver.readCover(), isNull);
    expect(h.codes, isNot(contains(DiagnosticCodes.coverHeuristic)));
  });

  test('skipDeclared ignora os passos 1–3', () async {
    final h = await _open(
      _epub(
        manifest:
            _item('img', 'c.jpg', 'image/jpeg', 'cover-image') +
            _item('x', 'capa.jpg', 'image/jpeg'),
        files: {'OEBPS/c.jpg': jpeg, 'OEBPS/capa.jpg': jpeg},
      ),
      skipDeclared: true,
    );
    expect(
      await h.resolver.resolveAtOpen(),
      _cover(
        'OEBPS/capa.jpg',
        EpubCoverSource.manifestName,
        EpubCoverConfidence.heuristic,
      ),
    );
  });

  group('pré-filtro da página de capa', () {
    /// spine[0] = [page] (em `OEBPS/Text/p.xhtml`), com `Images/x.jpg`.
    Future<_Harness> openPage(Object page, {String props = ''}) => _open(
      _epub(
        manifest:
            _item('pg', 'Text/p.xhtml', _xhtml, props) +
            _item('img', 'Images/x.jpg', 'image/jpeg'),
        spine: '<itemref idref="pg"/><itemref idref="ch1"/>',
        files: {'OEBPS/Text/p.xhtml': page, 'OEBPS/Images/x.jpg': jpeg},
      ),
    );

    final found = _cover(
      'OEBPS/Images/x.jpg',
      EpubCoverSource.coverPage,
      EpubCoverConfidence.heuristic,
      pagePath: 'OEBPS/Text/p.xhtml',
    );

    test('capítulo de texto: lido, mas não analisado', () async {
      final h = await openPage(_chapter);
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(h.resolver.pagesRead, 1);
      expect(h.resolver.pagesParsed, 0);
      expect(h.codes, isNot(contains(DiagnosticCodes.coverUnreadable)));
    });

    test('controle: página com <img> é analisada e dá a capa', () async {
      final h = await openPage(_page('<img src="../Images/x.jpg"/>'));
      expect(await h.resolver.resolveAtOpen(), found);
      expect(h.resolver.pagesParsed, 1);
    });

    final withImage = {
      'svg image': _page(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 1 1">'
        '<image xlink:href="../Images/x.jpg"/></svg>',
      ),
      'svg:image com prefixo': _page(
        '<svg:svg xmlns:svg="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink">'
        '<svg:image xlink:href="../Images/x.jpg"/></svg:svg>',
      ),
      'object de imagem': _page(
        '<object data="../Images/x.jpg" type="image/jpeg">Capa</object>',
      ),
      'IMG maiúsculo': _page('<IMG src="../Images/x.jpg"/>'),
      'h:img com prefixo': _page(
        '<h:img xmlns:h="http://www.w3.org/1999/xhtml" '
        'src="../Images/x.jpg"/>',
      ),
      'malformado (regex)': _page('<p><img src="../Images/x.jpg">'),
      'latin1 declarado': _latin1Bytes(
        '<?xml version="1.0" encoding="ISO-8859-1"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Ç</title>'
        '</head><body><img src="../Images/x.jpg" alt="Capa é"/></body></html>',
      ),
      'UTF-16 LE com BOM': _utf16LeBytes(_page('<img src="../Images/x.jpg"/>')),
    };
    for (final MapEntry(:key, :value) in withImage.entries) {
      test('$key → analisada, mesma capa', () async {
        final h = await openPage(value);
        expect(await h.resolver.resolveAtOpen(), found);
        expect(h.resolver.pagesParsed, 1);
      });
    }

    final withoutImage = {
      'nome parecido (imgx, images, objects)': _page(
        '<imgx/><images/><objects/><p>img image object</p>',
      ),
      'tag escapada (&lt;img)': _page('<p>&lt;img src="x.jpg"/&gt;</p>'),
    };
    for (final MapEntry(:key, :value) in withoutImage.entries) {
      test('$key → não analisada', () async {
        final h = await openPage(value);
        expect(await h.resolver.resolveAtOpen(), isNull);
        expect(h.resolver.pagesParsed, 0);
      });
    }

    test('página declarada sem imagem: cover.unreadable igual', () async {
      final h = await openPage(_chapter, props: 'cover-image');
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(h.resolver.pagesParsed, 0);
      expect(h.codes, contains(DiagnosticCodes.coverUnreadable));
    });
  });

  group('validação no readCover', () {
    test('heurístico paisagem 1400×790 → recusado', () async {
      final h = await _open(
        _epub(
          manifest: _item('p1', 'p001.jpg', 'image/jpeg'),
          spine: '<itemref idref="p1"/><itemref idref="ch1"/>',
          files: {'OEBPS/p001.jpg': fakeJpeg(1400, 790)},
        ),
      );
      expect(await h.resolver.resolveAtOpen(), isNotNull);
      expect(await h.resolver.readCover(), isNull);
      expect(h.codes, contains(DiagnosticCodes.coverUnreadable));
      expect(
        h.sink.diagnostics
            .firstWhere((d) => d.code == DiagnosticCodes.coverUnreadable)
            .message,
        contains('1400x790'),
      );
    });

    test(
      'heurístico pequeno demais e PNG com alfa sem marca → recusado',
      () async {
        for (final bytes in [
          fakeJpeg(150, 300),
          fakePng(600, 900, alpha: true),
        ]) {
          final h = await _open(
            _epub(
              manifest: _item('p1', 'p001.png', 'image/png'),
              spine: '<itemref idref="p1"/><itemref idref="ch1"/>',
              files: {'OEBPS/p001.png': bytes},
            ),
          );
          expect(await h.resolver.readCover(), isNull);
        }
      },
    );

    test('declarado paisagem → aceito, com dimensões', () async {
      final h = await _open(
        _epub(
          manifest: _item('img', 'c.jpg', 'image/jpeg', 'cover-image'),
          files: {'OEBPS/c.jpg': fakeJpeg(1400, 790)},
        ),
      );
      final image = (await h.resolver.readCover())!;
      expect((image.width, image.height), (1400, 790));
      expect(image.mediaType, 'image/jpeg');
      expect(image.declaredMediaType, 'image/jpeg');
      expect(image.isRaster, isTrue);
      expect(image.cover.source, EpubCoverSource.coverImage);
      expect(h.codes, isNot(contains(DiagnosticCodes.coverMediaTypeMismatch)));
    });

    test(
      'candidato cujos bytes são <html> → o seguinte, com unreadable',
      () async {
        final h = await _open(
          _epub(
            manifest:
                _item('a', 'a.jpg', 'image/jpeg', 'cover-image') +
                _item('b', 'b.jpg', 'image/jpeg'),
            meta: '<meta name="cover" content="b"/>',
            files: {
              'OEBPS/a.jpg': '<html><body>x</body></html>',
              'OEBPS/b.jpg': jpeg,
            },
          ),
        );
        expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/a.jpg');
        final image = (await h.resolver.readCover())!;
        expect(image.cover.path, 'OEBPS/b.jpg');
        expect(image.cover.source, EpubCoverSource.metaCover);
        expect(h.codes, contains(DiagnosticCodes.coverUnreadable));
      },
    );

    test('capa SVG declarada → isRaster false, sem dimensões', () async {
      final h = await _open(
        _epub(
          manifest: _item('img', 'c.svg', 'image/svg+xml', 'cover-image'),
          files: {
            'OEBPS/c.svg':
                '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" '
                'width="600" height="900"/>',
          },
        ),
      );
      final image = (await h.resolver.readCover())!;
      expect(image.isRaster, isFalse);
      expect(image.mediaType, 'image/svg+xml');
      expect(image.width, isNull);
      expect(image.height, isNull);
    });

    test('cifrado e inexistente → o seguinte', () async {
      final epub = _epub(
        manifest:
            _item('a', 'a.jpg', 'image/jpeg', 'cover-image') +
            _item('b', 'b.jpg', 'image/jpeg') +
            _item('c', 'c.jpg', 'image/jpeg'),
        meta: '<meta name="cover" content="b"/>',
        guide: '<reference type="cover" href="c.jpg"/>',
        files: {'OEBPS/a.jpg': jpeg, 'OEBPS/c.jpg': jpeg},
      );
      final h = await _Harness.open(epub, encrypted: {'OEBPS/a.jpg'});
      addTearDown(h.archive.close);
      expect((await h.resolver.readCover())!.cover.path, 'OEBPS/c.jpg');
      final messages = [
        for (final d in h.sink.diagnostics)
          if (d.code == DiagnosticCodes.coverUnreadable) d.location,
      ];
      expect(messages, ['OEBPS/a.jpg', 'OEBPS/b.jpg']);
    });

    test('readCover repetido não repete diagnósticos', () async {
      final h = await _open(
        _epub(
          manifest: _item('a', 'a.jpg', 'image/jpeg', 'cover-image'),
          files: {'OEBPS/a.jpg': 'não é imagem'},
        ),
      );
      expect(await h.resolver.readCover(), isNull);
      final count = h.sink.diagnostics.length;
      expect(await h.resolver.readCover(), isNull);
      expect(h.sink.diagnostics, hasLength(count));
    });
  });

  group('disco que falha', () {
    const failure = BookFileUnavailableException('/livro.epub', 'disco');
    final unavailable = throwsA(same(failure));
    final noFailure = isNot(
      anyOf(
        contains(DiagnosticCodes.coverUnreadable),
        contains(DiagnosticCodes.coverNone),
        contains(DiagnosticCodes.coverPageLimit),
      ),
    );

    test('na página, ao abrir e no readCover; o disco volta e a capa vem, sem '
        'diagnóstico', () async {
      final h = await _open(coverPagesEpub(failing: 0));
      h.failing['OEBPS/Text/p1.xhtml'] = failure;
      await expectLater(h.resolver.resolveAtOpen(), unavailable);
      await expectLater(h.resolver.readCover(), unavailable);
      h.failing.clear();
      expect((await h.resolver.readCover())!.cover.path, 'OEBPS/Images/c1.jpg');
      expect(h.codes, noFailure);
    });

    test('na página heurística (capítulo do spine)', () async {
      final h = await _open(_epub());
      h.failing['OEBPS/Text/ch1.xhtml'] = failure;
      await expectLater(h.resolver.resolveAtOpen(), unavailable);
      await expectLater(h.resolver.readCover(), unavailable);
      // Lida de verdade, é um livro sem capa.
      h.failing.clear();
      expect(await h.resolver.readCover(), isNull);
      expect(h.codes, [DiagnosticCodes.coverNone]);
    });

    test('a leitura que falhou não gasta o teto de páginas', () async {
      final h = await _open(coverPagesEpub(failing: 2));
      h.failing['OEBPS/Text/p1.xhtml'] = failure;
      for (var i = 0; i <= kCoverPageBudget; i++) {
        await expectLater(h.resolver.readCover(), unavailable);
      }
      expect(h.resolver.pagesRead, 0);
      h.failing.clear();
      expect((await h.resolver.readCover())!.cover.path, 'OEBPS/Images/c3.jpg');
      expect(h.resolver.pagesRead, kCoverPageBudget);
    });

    test('na imagem: lança sem tentar a seguinte; o disco volta e a capa é a '
        'primeira', () async {
      final h = await _open(
        _epub(
          manifest:
              _item('a', 'a.jpg', 'image/jpeg', 'cover-image') +
              _item('b', 'b.jpg', 'image/jpeg'),
          meta: '<meta name="cover" content="b"/>',
          files: {'OEBPS/a.jpg': jpeg, 'OEBPS/b.jpg': jpeg},
        ),
      );
      h.failing['OEBPS/a.jpg'] = failure;
      await expectLater(h.resolver.readCover(), unavailable);
      expect(h.reads, ['OEBPS/a.jpg']);
      h.failing.clear();
      expect((await h.resolver.readCover())!.cover.path, 'OEBPS/a.jpg');
      expect(h.codes, noFailure);
    });

    test('no meio: a página é lida e a imagem dela não', () async {
      final h = await _open(coverPagesEpub(failing: 0));
      h.failing['OEBPS/Images/c1.jpg'] = failure;
      expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/Images/c1.jpg');
      await expectLater(h.resolver.readCover(), unavailable);
      expect(h.codes, noFailure);
    });

    test('readCover simultâneos: cada um recebe o erro', () async {
      final h = await _open(coverPagesEpub(failing: 0));
      h.failing['OEBPS/Images/c1.jpg'] = failure;
      await Future.wait([
        expectLater(h.resolver.readCover(), unavailable),
        expectLater(h.resolver.readCover(), unavailable),
      ]);
    });
  });

  group('falha que é do conteúdo segue sem lançar', () {
    for (final error in <GalleyException>[
      const CorruptArchiveException('estragado'),
      const ArchiveLimitExceededException('grande demais'),
      DrmProtectedException(const ['x']),
      const ResourceNotFoundException('x'),
    ]) {
      test('${error.runtimeType}: página e imagem → a seguinte', () async {
        final h = await _open(coverPagesEpub(failing: 0));
        h.failing['OEBPS/Text/p1.xhtml'] = error;
        h.failing['OEBPS/Images/c2.jpg'] = error;
        expect(await h.resolver.resolveAtOpen(), isNull);
        expect(
          (await h.resolver.readCover())!.cover.path,
          'OEBPS/Images/c3.jpg',
        );
        expect(h.resolver.pagesRead, 3);
        expect(
          [
            for (final d in h.sink.diagnostics)
              if (d.code == DiagnosticCodes.coverUnreadable) d.location,
          ],
          ['OEBPS/Text/p1.xhtml', 'OEBPS/Images/c2.jpg'],
        );
      });
    }
  });

  group('limite de páginas XHTML', () {
    test(
      'três páginas que falham + quarta: abre 1, readCover 3, nunca a 4ª',
      () async {
        final h = await _open(coverPagesEpub());
        expect(await h.resolver.resolveAtOpen(), isNull);
        expect(h.resolver.pagesRead, 1);
        expect(await h.resolver.readCover(), isNull);
        expect(h.resolver.pagesRead, 3);
        expect(h.codes, contains(DiagnosticCodes.coverPageLimit));
        expect(h.codes, isNot(contains(DiagnosticCodes.coverNone)));
        // A segunda chamada não lê nada além do teto.
        expect(await h.resolver.readCover(), isNull);
        expect(h.resolver.pagesRead, 3);
      },
    );

    test('segunda página válida: readCover para nela', () async {
      final h = await _open(coverPagesEpub(failing: 1));
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(h.resolver.pagesRead, 1);
      final image = (await h.resolver.readCover())!;
      expect(h.resolver.pagesRead, 2);
      expect(image.cover.pagePath, 'OEBPS/Text/p2.xhtml');
      expect(image.cover.path, 'OEBPS/Images/c2.jpg');
      expect(image.cover.confidence, EpubCoverConfidence.derived);
    });

    test('primeira página válida: abertura já acha', () async {
      final h = await _open(coverPagesEpub(failing: 0));
      expect(
        (await h.resolver.resolveAtOpen())!.pagePath,
        'OEBPS/Text/p1.xhtml',
      );
      expect((await h.resolver.readCover())!.cover.path, 'OEBPS/Images/c1.jpg');
      expect(h.resolver.pagesRead, 1);
    });

    test('página de 65 KiB não é lida', () async {
      final big = _page('<img src="c.jpg"/><!-- ${'x' * (65 * 1024)} -->');
      final h = await _open(
        _epub(
          manifest:
              _item('pg', 'capa.xhtml', _xhtml, 'cover-image') +
              _item('img', 'c.jpg', 'image/jpeg') +
              _item('g', 'g.jpg', 'image/jpeg'),
          guide: '<reference type="cover" href="g.jpg"/>',
          files: {
            'OEBPS/capa.xhtml': big,
            'OEBPS/c.jpg': jpeg,
            'OEBPS/g.jpg': jpeg,
          },
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/g.jpg');
      expect(h.resolver.pagesRead, 0);
      expect((await h.resolver.readCover())!.cover.path, 'OEBPS/g.jpg');
      expect(h.resolver.pagesRead, 0);
      expect(h.codes, contains(DiagnosticCodes.coverUnreadable));
    });
  });

  group('segurança', () {
    for (final src in [
      '../../../fora.jpg',
      'data:image/jpeg;base64,/9j/4AAQ',
      'https://exemplo.org/c.jpg',
    ]) {
      test('src "$src" ignorado', () async {
        final h = await _open(
          _epub(
            manifest: _item('pg', 'Text/capa.xhtml', _xhtml, 'cover-image'),
            files: {
              'OEBPS/Text/capa.xhtml': _page('<img src="$src"/>'),
              'fora.jpg': jpeg,
            },
          ),
        );
        expect(await h.resolver.resolveAtOpen(), isNull);
        expect(await h.resolver.readCover(), isNull);
      });
    }

    test('meta cover com ../ além da raiz → não resolvido', () async {
      final h = await _open(
        _epub(
          meta: '<meta name="cover" content="../../fora.jpg"/>',
          files: {'fora.jpg': jpeg},
        ),
      );
      expect(await h.resolver.resolveAtOpen(), isNull);
      expect(h.codes, contains(DiagnosticCodes.coverMetaUnresolved));
    });
  });

  group('imagem da página que não é imagem', () {
    for (final (label, manifest, src) in [
      ('XHTML do manifest', _item('x', 'outra.xhtml', _xhtml), 'outra.xhtml'),
      ('.html fora do manifest', '', 'solta.html'),
    ]) {
      test('$label → candidato descartado', () async {
        final h = await _open(
          _epub(
            manifest:
                _item('pg', 'capa.xhtml', _xhtml, 'cover-image') + manifest,
            files: {
              'OEBPS/capa.xhtml': _page('<img src="$src"/>'),
              'OEBPS/outra.xhtml': _chapter,
              'OEBPS/solta.html': _chapter,
            },
          ),
        );
        expect(await h.resolver.resolveAtOpen(), isNull);
        expect(await h.resolver.readCover(), isNull);
        expect(h.codes, contains(DiagnosticCodes.coverUnreadable));
      });
    }
  });

  test('src com outra caixa usa o caminho do item do manifest', () async {
    final h = await _open(
      _epub(
        manifest:
            _item('pg', 'capa.xhtml', _xhtml, 'cover-image') +
            _item('img', 'Images/Capa.jpg', 'image/jpeg'),
        files: {
          'OEBPS/capa.xhtml': _page('<img src="images/CAPA.JPG"/>'),
          'OEBPS/Images/Capa.jpg': jpeg,
        },
      ),
    );
    expect((await h.resolver.resolveAtOpen())!.path, 'OEBPS/Images/Capa.jpg');
  });

  test('readCover simultâneos respeitam o teto juntos', () async {
    final h = await _open(coverPagesEpub(fourthValid: true));
    final results = await Future.wait([
      h.resolver.readCover(),
      h.resolver.readCover(),
    ]);
    expect(results, [isNull, isNull]);
    expect(h.resolver.pagesRead, 3);
    expect(h.reads, [
      'OEBPS/Text/p1.xhtml',
      'OEBPS/Text/p2.xhtml',
      'OEBPS/Text/p3.xhtml',
    ]);
  });

  test('bytes do EpubCoverImage não são modificáveis', () async {
    final h = await _open(
      _epub(
        manifest: _item('img', 'c.jpg', 'image/jpeg', 'cover-image'),
        files: {'OEBPS/c.jpg': jpeg},
      ),
    );
    final image = (await h.resolver.readCover())!;
    expect(() => image.bytes[0] = 0, throwsUnsupportedError);
  });

  group('imagem fora do manifest', () {
    test('tipo declarado pela extensão; farejado pelos bytes', () async {
      final h = await _open(
        _epub(
          manifest: _item('pg', 'capa.xhtml', _xhtml, 'cover-image'),
          files: {
            'OEBPS/capa.xhtml': _page('<img src="solta.png"/>'),
            'OEBPS/solta.png': fakeWebp(600, 900),
          },
        ),
      );
      expect((await h.resolver.resolveAtOpen())!.mediaType, 'image/png');
      final image = (await h.resolver.readCover())!;
      expect(image.declaredMediaType, 'image/png');
      expect(image.mediaType, 'image/webp');
      expect(h.codes, contains(DiagnosticCodes.coverMediaTypeMismatch));
    });

    test('sem extensão → application/octet-stream', () async {
      final h = await _open(
        _epub(
          manifest: _item('pg', 'capa.xhtml', _xhtml, 'cover-image'),
          files: {
            'OEBPS/capa.xhtml': _page('<img src="imagem"/>'),
            'OEBPS/imagem': jpeg,
          },
        ),
      );
      final image = (await h.resolver.readCover())!;
      expect(image.declaredMediaType, 'application/octet-stream');
      expect(image.mediaType, 'image/jpeg');
      expect(h.codes, isNot(contains(DiagnosticCodes.coverMediaTypeMismatch)));
    });
  });
}
