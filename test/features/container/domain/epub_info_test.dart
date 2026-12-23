import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';

import '../../../support/epub_builder.dart';
import '../../../support/metadata_fixtures.dart';
import '../../../support/recording_byte_source.dart';
import '../../../support/zip_builder.dart';

Iterable<String> _codes(List<Diagnostic> diagnostics) =>
    diagnostics.map((d) => d.code);

Future<EpubBook> _open(Uint8List epub) async {
  final book = await EpubBook.fromBytes(epub);
  addTearDown(book.close);
  return book;
}

/// Os quatro livros sem DRM das fixtures, mais o das páginas de capa.
Map<String, Uint8List Function()> get _books => {
  'Misfit': misfitEpub,
  'Shadow Slave': shadowSlaveEpub,
  'Standard Ebooks': standardEbooksEpub,
  'Gutenberg': gutenbergEpub,
  'páginas de capa': coverPagesEpub,
};

void main() {
  group('barato', () {
    test('Misfit: não lê o nav e lê no máximo um XHTML', () async {
      final epub = misfitEpub();
      final source = RecordingByteSource(MemoryByteSource(epub));
      final info = await EpubBook.readInfoFromSource(source);
      expect(info.metadata.title, 'Título B');
      final read = await entriesRead(epub, source);
      expect(read, isNot(contains('OEBPS/nav.xhtml')));
      expect(read.where((n) => n.endsWith('.xhtml')).length, lessThan(2));
      expect(source.closed, isTrue);
    });

    test('fecha a fonte quando o OPF é inválido', () async {
      final source = RecordingByteSource(
        MemoryByteSource(buildEpub({'OEBPS/content.opf': '<package><'})),
      );
      await expectLater(
        EpubBook.readInfoFromSource(source),
        throwsA(isA<MissingPackageDocumentException>()),
      );
      expect(source.closed, isTrue);
    });
  });

  group('equivalente à abertura', () {
    for (final MapEntry(key: name, value: build) in _books.entries) {
      test(name, () async {
        final bytes = build();
        final info = await EpubBook.readInfoFromBytes(bytes);
        final book = await _open(bytes);
        expect(info.metadata, book.metadata);
        expect(info.cover, book.cover);
        expect(info.version, book.version);
        expect(info.rendition, book.rendition);
        expect(info.direction, book.spine.direction);
        expect(info.drmProtected, isFalse);
        expect(info.coverImage, isNull);
      });
    }
  });

  group('withCover', () {
    test('Shadow Slave: bytes WebP e a capa é a da imagem', () async {
      final info = await EpubBook.readInfoFromBytes(
        shadowSlaveEpub(),
        withCover: true,
      );
      expect(info.coverImage?.mediaType, 'image/webp');
      expect(info.cover, isNotNull);
      expect(info.cover, info.coverImage?.cover);
    });

    test('três páginas que falham: null com cover.pageLimit', () async {
      final info = await EpubBook.readInfoFromBytes(
        coverPagesEpub(),
        withCover: true,
      );
      expect(info.coverImage, isNull);
      expect(info.cover, isNull);
      expect(
        _codes(info.diagnostics),
        contains(DiagnosticCodes.coverPageLimit),
      );
    });

    test('repassa os diagnósticos ao sink do chamador', () async {
      final sink = CollectingDiagnosticSink();
      final info = await EpubBook.readInfoFromBytes(
        coverPagesEpub(),
        withCover: true,
        diagnostics: sink,
      );
      expect(sink.diagnostics, info.diagnostics);
    });
  });

  group('DRM', () {
    for (final withCover in [false, true]) {
      test(
        'withCover: $withCover → drmProtected, sem capa, cover.drm',
        () async {
          final info = await EpubBook.readInfoFromBytes(
            drmEpub(),
            withCover: withCover,
          );
          expect(info.drmProtected, isTrue);
          expect(info.metadata.title, 'Título B');
          expect(info.metadata.authors.single.name, 'Autor A');
          expect(info.cover, isNull);
          expect(info.coverImage, isNull);
          final drm = info.diagnostics.where(
            (d) => d.code == DiagnosticCodes.coverDrm,
          );
          expect(drm.single.severity, DiagnosticSeverity.info);
        },
      );
    }

    test('abrir continua lançando DrmProtectedException', () async {
      await expectLater(
        EpubBook.fromBytes(drmEpub()),
        throwsA(isA<DrmProtectedException>()),
      );
    });
  });

  group('erros', () {
    test('bytes que não são zip → NotAnEpubException', () async {
      await expectLater(
        EpubBook.readInfoFromBytes(Uint8List.fromList(utf8.encode('olá'))),
        throwsA(isA<NotAnEpubException>()),
      );
    });

    final missing = throwsA(
      isA<BookFileUnavailableException>()
          .having((e) => e.path, 'path', '/inexistente.epub')
          .having((e) => e.cause, 'cause', isA<PathNotFoundException>()),
    );

    test('arquivo inexistente → BookFileUnavailableException', () async {
      await expectLater(EpubBook.readInfo('/inexistente.epub'), missing);
    });

    test('arquivo inexistente num isolate: a causa atravessa', () async {
      await expectLater(
        Isolate.run(() => EpubBook.readInfo('/inexistente.epub')),
        missing,
      );
    });

    test('pasta → BookFileUnavailableException', () async {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      await expectLater(
        EpubBook.readInfo(dir.path),
        throwsA(
          isA<BookFileUnavailableException>().having(
            (e) => e.path,
            'path',
            dir.path,
          ),
        ),
      );
    });

    test('OPF cifrado na entrada → MissingPackageDocumentException', () async {
      final zip = ZipBuilder()
        ..addFile(
          'mimetype',
          utf8.encode('application/epub+zip'),
          deflate: false,
        )
        ..addFile(
          'META-INF/container.xml',
          utf8.encode(
            '<?xml version="1.0"?><container version="1.0" '
            'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="OEBPS/content.opf" '
            'media-type="application/oebps-package+xml"/></rootfiles>'
            '</container>',
          ),
        )
        ..addFile(
          'OEBPS/content.opf',
          utf8.encode(opf3(manifest: '', spine: '')),
          encrypted: true,
        );
      final bytes = zip.build();
      for (final withCover in [false, true]) {
        await expectLater(
          EpubBook.readInfoFromBytes(bytes, withCover: withCover),
          throwsA(isA<MissingPackageDocumentException>()),
        );
      }
      // Na abertura normal o comportamento não muda.
      await expectLater(
        EpubBook.fromBytes(bytes),
        throwsA(isA<DrmProtectedException>()),
      );
    });
  });

  test(
    'isolate: readInfo num arquivo dá o mesmo que a leitura local',
    () async {
      final dir = await Directory.systemTemp.createTemp('galley_info');
      addTearDown(() => dir.delete(recursive: true));
      final bytes = misfitEpub();
      final path = '${dir.path}/misfit.epub';
      await File(path).writeAsBytes(bytes);

      final remote = await Isolate.run(
        () => EpubBook.readInfo(path, withCover: true),
      );
      final local = await EpubBook.readInfoFromBytes(bytes, withCover: true);
      expect(remote, local);
      expect(remote.coverImage, isNotNull);
      expect(remote.coverImage!.bytes, local.coverImage!.bytes);
    },
  );

  test('Isolate.run(readInfo) devolve contentFingerprint', () async {
    final dir = await Directory.systemTemp.createTemp('galley_info_cf');
    addTearDown(() => dir.delete(recursive: true));
    final bytes = misfitEpub();
    final path = '${dir.path}/misfit.epub';
    await File(path).writeAsBytes(bytes);

    final remote = await Isolate.run(() => EpubBook.readInfo(path));
    final local = await EpubBook.readInfoFromBytes(bytes);
    expect(remote.contentFingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(remote.contentFingerprint, local.contentFingerprint);
  });

  test('== e hashCode consideram contentFingerprint; toString o mostra', () {
    final base = EpubInfo(
      metadata: EpubMetadata(titles: [EpubTitle(text: 'T')]),
      version: EpubVersion.epub3,
      rendition: const EpubRendition(),
      direction: PageProgressionDirection.ltr,
      drmProtected: false,
      contentFingerprint: '0123456789abcdef',
    );
    EpubInfo with_(String? fp) => EpubInfo(
      metadata: base.metadata,
      version: base.version,
      rendition: base.rendition,
      direction: base.direction,
      drmProtected: false,
      contentFingerprint: fp,
    );
    expect(with_('0123456789abcdef'), base);
    expect(with_('0123456789abcdef').hashCode, base.hashCode);
    expect(with_('fedcba9876543210'), isNot(base));
    expect(with_(null), isNot(base));
    expect(base.toString(), contains('0123456789abcdef'));
  });

  test('book.info: resumo do livro aberto', () async {
    final book = await _open(misfitEpub());
    final info = book.info;
    expect(info.drmProtected, isFalse);
    expect(info.coverImage, isNull);
    expect(info.metadata, same(book.metadata));
    expect(info.cover, book.cover);
    expect(info.direction, book.spine.direction);
    expect(info.diagnostics, book.diagnostics);
    expect(info, await EpubBook.readInfoFromBytes(misfitEpub()));

    // Cópia: um diagnóstico posterior (recurso lido com outra caixa) entra
    // em book.diagnostics, mas não no info já lido.
    final before = info.diagnostics.length;
    final path = book.manifest.values.first.path;
    await book.resource(path.toUpperCase());
    expect(
      _codes(book.diagnostics),
      contains(DiagnosticCodes.resourceCaseMismatch),
    );
    expect(book.diagnostics, hasLength(before + 1));
    expect(info.diagnostics, hasLength(before));
  });
}
