import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';

import '../../../support/epub_builder.dart';
import '../../../support/faulty_file.dart';
import '../../../support/metadata_fixtures.dart';
import '../../../support/recording_byte_source.dart';
import '../../../support/zip_builder.dart';

const _xhtml = 'application/xhtml+xml';

String _item(String id, String href, String type, [String props = '']) =>
    '<item id="$id" href="$href" media-type="$type"'
    '${props.isEmpty ? '' : ' properties="$props"'}/>';

String _page(String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>P</title></head>'
    '<body>$body</body></html>';

const _container =
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<container version="1.0" '
    'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" '
    'media-type="application/oebps-package+xml"/></rootfiles></container>';

/// OPF com capítulo e a capa `c.jpg` declarada por `cover-image`.
String _declaredOpf({String coverHref = 'c.jpg'}) => opf3(
  manifest:
      _item('ch1', 'ch1.xhtml', _xhtml) +
      _item('img', coverHref, 'image/jpeg', 'cover-image'),
  spine: '<itemref idref="ch1"/>',
);

Iterable<String> _codes(EpubBook book) => book.diagnostics.map((d) => d.code);

Future<EpubBook> _open(Uint8List epub, {ZipLimits? limits}) async {
  final book = await EpubBook.fromBytes(
    epub,
    limits: limits ?? const ZipLimits(),
  );
  addTearDown(book.close);
  return book;
}

/// Fonte que segura as leituras enquanto [gate] não completa.
final class _GatedSource implements ByteSource {
  _GatedSource(this._inner);

  final ByteSource _inner;
  Completer<void>? gate;

  @override
  int get length => _inner.length;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final g = gate;
    if (g != null) await g.future;
    return _inner.read(offset, length);
  }

  @override
  Future<void> close() => _inner.close();
}

void main() {
  group('fixtures', () {
    test('Misfit: coverPage/heuristic e readCover 1400×2000', () async {
      final book = await _open(misfitEpub());
      expect(book.cover?.path, 'OEBPS/Images/Cover.jpg');
      expect(book.cover?.source, EpubCoverSource.coverPage);
      expect(book.cover?.confidence, EpubCoverConfidence.heuristic);
      expect(book.cover?.pagePath, 'OEBPS/Text/cover.xhtml');
      final image = (await book.readCover())!;
      expect((image.width, image.height), (1400, 2000));
      expect(image.cover, book.cover);
      expect(_codes(book), contains(DiagnosticCodes.coverHeuristic));
    });

    test('Shadow Slave: capa pela marca, bytes WebP declarados JPEG', () async {
      final book = await _open(shadowSlaveEpub());
      expect(book.cover?.path, 'OEBPS/Images/cover_image');
      expect(book.cover?.source, EpubCoverSource.coverPage);
      final image = (await book.readCover())!;
      expect(image.mediaType, 'image/webp');
      expect(image.declaredMediaType, 'image/jpeg');
      expect(_codes(book), contains(DiagnosticCodes.coverMediaTypeMismatch));
    });

    group('Standard Ebooks', () {
      test('declarada: cover.jpg, nunca o letreiro', () async {
        final book = await _open(standardEbooksEpub());
        expect(book.cover?.path, 'OEBPS/images/cover.jpg');
        expect(book.cover?.source, EpubCoverSource.coverImage);
        expect(book.cover?.confidence, EpubCoverConfidence.declared);
        final image = (await book.readCover())!;
        expect(image.cover.path, 'OEBPS/images/cover.jpg');
      });

      test('sem declaração, titlepage marcada: manifestName', () async {
        final book = await _open(standardEbooksEpub(declaredCover: false));
        expect(book.cover?.path, 'OEBPS/images/cover.jpg');
        expect(book.cover?.source, EpubCoverSource.manifestName);
        expect(book.cover?.confidence, EpubCoverConfidence.heuristic);
        final image = (await book.readCover())!;
        expect(image.cover.path, 'OEBPS/images/cover.jpg');
      });

      test('sem declaração nem marca: abertura vê o letreiro, readCover o '
          'recusa', () async {
        final book = await _open(
          standardEbooksEpub(declaredCover: false, titlepageMarked: false),
        );
        expect(book.cover?.path, 'OEBPS/images/titlepage.png');
        expect(book.cover?.source, EpubCoverSource.coverPage);
        expect(book.cover?.confidence, EpubCoverConfidence.heuristic);
        final image = (await book.readCover())!;
        expect(image.cover.path, 'OEBPS/images/cover.jpg');
        expect(image.cover.source, EpubCoverSource.manifestName);
        expect(_codes(book), contains(DiagnosticCodes.coverUnreadable));
      });
    });

    test('Gutenberg: guide → wrap0000.xhtml → derived', () async {
      final book = await _open(gutenbergEpub());
      expect(book.cover?.path, 'OEBPS/images/cover.jpg');
      expect(book.cover?.source, EpubCoverSource.coverPage);
      expect(book.cover?.confidence, EpubCoverConfidence.derived);
      expect(book.cover?.pagePath, 'OEBPS/wrap0000.xhtml');
      expect((await book.readCover())!.cover, book.cover);
    });
  });

  group('abertura', () {
    Future<List<String>> openAndList(Uint8List epub) async {
      final source = RecordingByteSource(MemoryByteSource(epub));
      final book = await EpubBook.fromSource(source);
      final read = await entriesRead(epub, source);
      await book.close();
      return read;
    }

    test('Misfit lê exatamente um XHTML além do nav', () async {
      final read = await openAndList(misfitEpub());
      expect(read.where((n) => n.endsWith('.xhtml')), [
        'OEBPS/nav.xhtml',
        'OEBPS/Text/cover.xhtml',
      ]);
      expect(read, isNot(contains('OEBPS/Images/Cover.jpg')));
    });

    test('Standard Ebooks declarado não lê XHTML além do nav', () async {
      final read = await openAndList(standardEbooksEpub());
      expect(read.where((n) => n.endsWith('.xhtml')), ['OEBPS/toc.xhtml']);
      expect(read.where((n) => n.contains('images/')), isEmpty);
    });

    test(
      'três páginas declaradas que falham: abertura lê só a primeira',
      () async {
        final read = await openAndList(coverPagesEpub());
        expect(read.where((n) => n.startsWith('OEBPS/Text/p')), [
          'OEBPS/Text/p1.xhtml',
        ]);
      },
    );
  });

  group('limite de XHTML no livro', () {
    test(
      'segunda página válida: cover null, readCover acha a segunda',
      () async {
        final book = await _open(coverPagesEpub(failing: 1));
        expect(book.cover, isNull);
        final image = (await book.readCover())!;
        expect(image.cover.pagePath, 'OEBPS/Text/p2.xhtml');
      },
    );

    test('três que falham: readCover null com cover.pageLimit; a quarta '
        'nunca é lida', () async {
      final epub = coverPagesEpub();
      final source = RecordingByteSource(MemoryByteSource(epub));
      final book = await EpubBook.fromSource(source);
      addTearDown(book.close);
      expect(await book.readCover(), isNull);
      expect(_codes(book), contains(DiagnosticCodes.coverPageLimit));
      final read = await entriesRead(epub, source);
      expect(read, containsAll(['OEBPS/Text/p1.xhtml', 'OEBPS/Text/p3.xhtml']));
      expect(read, isNot(contains('OEBPS/Text/p4.xhtml')));
    });
  });

  group('arquivo que some ou disco que falha', () {
    const failure = FileSystemException('disco removido');
    late Directory dir;
    late String path;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('galley_capa');
      path = '${dir.path}/livro.epub';
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Matcher unavailable() => throwsA(
      isA<BookFileUnavailableException>()
          .having((e) => e.path, 'path', path)
          .having((e) => e.cause, 'cause', same(failure)),
    );

    /// Arquivo com [epub], em que só a leitura da entrada [name] falha.
    Future<FaultyFile> failingEntry(Uint8List epub, String name) async {
      File(path).writeAsBytesSync(epub);
      final zip = await ZipArchive.open(MemoryByteSource(epub));
      return FaultyFile(path)
        ..readError = failure
        ..failsAt = zip.entry(name)!.localHeaderOffset;
    }

    test('readCover: lança, e a capa vem quando o disco volta', () async {
      File(path).writeAsBytesSync(shadowSlaveEpub());
      final file = FaultyFile(path);
      final book = await file.run(() => EpubBook.open(path));
      addTearDown(book.close);
      final before = book.diagnostics.length;
      file.readError = failure;
      for (var i = 0; i < 4; i++) {
        await expectLater(book.readCover(), unavailable());
      }
      expect(book.diagnostics, hasLength(before));
      file.readError = null;
      expect((await book.readCover())?.mediaType, 'image/webp');
    });

    test('página da capa: open e readInfo lançam e fecham o arquivo', () async {
      final file = await failingEntry(
        coverPagesEpub(failing: 0),
        'OEBPS/Text/p1.xhtml',
      );
      await expectLater(file.run(() => EpubBook.open(path)), unavailable());
      for (final withCover in [false, true]) {
        await expectLater(
          file.run(() => EpubBook.readInfo(path, withCover: withCover)),
          unavailable(),
        );
      }
      expect(file.closes, 3);
    });

    test('imagem da capa: só quem lê a imagem lança', () async {
      final file = await failingEntry(
        coverPagesEpub(failing: 0),
        'OEBPS/Images/c1.jpg',
      );
      await expectLater(
        file.run(() => EpubBook.readInfo(path, withCover: true)),
        unavailable(),
      );
      final info = await file.run(() => EpubBook.readInfo(path));
      expect(info.cover?.path, 'OEBPS/Images/c1.jpg');
      final book = await file.run(() => EpubBook.open(path));
      addTearDown(book.close);
      await expectLater(book.readCover(), unavailable());
    });

    test(
      'arquivo cortado com o livro aberto segue como capa ilegível',
      () async {
        File(path).writeAsBytesSync(shadowSlaveEpub());
        final book = await EpubBook.open(path);
        addTearDown(book.close);
        File(path).writeAsBytesSync(const []);
        expect(await book.readCover(), isNull);
        expect(_codes(book), contains(DiagnosticCodes.coverUnreadable));
      },
      skip: Platform.isWindows ? 'O Windows tranca o arquivo aberto' : null,
    );

    test('fechado durante a leitura que falha → BookClosedException', () async {
      File(path).writeAsBytesSync(shadowSlaveEpub());
      final file = FaultyFile(path);
      final book = await file.run(() => EpubBook.open(path));
      file.readError = failure;
      final pending = expectLater(
        book.readCover(),
        throwsA(isA<BookClosedException>()),
      );
      await book.close();
      await pending;
    });
  });

  group('casos de borda', () {
    test(
      'imagem acima de maxEntrySize → cover.unreadable, sem lançar',
      () async {
        final book = await _open(
          buildEpub({
            'OEBPS/content.opf': _declaredOpf(),
            'OEBPS/ch1.xhtml': _page('<p>x</p>'),
            'OEBPS/c.jpg': [...fakeJpeg(600, 900), ...List.filled(20000, 7)],
          }),
          limits: const ZipLimits(maxEntrySize: 8000),
        );
        expect(book.cover?.path, 'OEBPS/c.jpg');
        expect(await book.readCover(), isNull);
        final d = book.diagnostics.firstWhere(
          (d) => d.code == DiagnosticCodes.coverUnreadable,
        );
        expect(d.message, contains('limit'));
      },
    );

    test('CRC divergente: bytes entregues e o farejo decide', () async {
      final jpeg = fakeJpeg(600, 900);
      final zip = ZipBuilder()
        ..addFile(
          'mimetype',
          utf8.encode('application/epub+zip'),
          deflate: false,
        )
        ..addFile('META-INF/container.xml', utf8.encode(_container))
        ..addFile('OEBPS/content.opf', utf8.encode(_declaredOpf()))
        ..addFile('OEBPS/ch1.xhtml', utf8.encode(_page('<p>x</p>')))
        ..addFile('OEBPS/c.jpg', jpeg, deflate: false);
      final bytes = zip.build();
      // Troca o EOI (último byte do JPEG armazenado): o SOF continua legível.
      final at = _indexOf(bytes, jpeg) + jpeg.length - 1;
      bytes[at] = 0x00;
      final book = await _open(bytes);
      final image = (await book.readCover())!;
      expect((image.width, image.height), (600, 900));
      expect(image.bytes.last, 0x00);
      expect(_codes(book), contains(DiagnosticCodes.zipCrcMismatch));
    });

    test('close() durante o readCover() → BookClosedException', () async {
      final source = _GatedSource(
        MemoryByteSource(
          buildEpub({
            'OEBPS/content.opf': _declaredOpf(),
            'OEBPS/ch1.xhtml': _page('<p>x</p>'),
            'OEBPS/c.jpg': fakeJpeg(600, 900),
          }),
        ),
      );
      final book = await EpubBook.fromSource(source);
      final gate = source.gate = Completer<void>();
      final pending = book.readCover();
      await book.close();
      gate.complete();
      await expectLater(pending, throwsA(isA<BookClosedException>()));
      await expectLater(book.readCover(), throwsA(isA<BookClosedException>()));
    });

    test('imagem ofuscada no encryption.xml → cover.unreadable', () async {
      const encryption =
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" '
          'xmlns:enc="http://www.w3.org/2001/04/xmlenc#"><enc:EncryptedData>'
          '<enc:EncryptionMethod '
          'Algorithm="http://www.idpf.org/2008/embedding"/>'
          '<enc:CipherData><enc:CipherReference URI="OEBPS/c.jpg"/>'
          '</enc:CipherData></enc:EncryptedData></encryption>';
      final book = await _open(
        buildEpub({
          'OEBPS/content.opf': _declaredOpf(),
          'OEBPS/ch1.xhtml': _page('<p>x</p>'),
          'OEBPS/c.jpg': fakeJpeg(600, 900),
          'META-INF/encryption.xml': encryption,
        }),
      );
      expect(await book.readCover(), isNull);
      final d = book.diagnostics.firstWhere(
        (d) => d.code == DiagnosticCodes.coverUnreadable,
      );
      expect(d.location, 'OEBPS/c.jpg');
      expect(d.message, contains('Encrypted'));
    });

    test('src com outra caixa → achado, com resource.caseMismatch', () async {
      final book = await _open(
        buildEpub({
          'OEBPS/content.opf': opf3(
            manifest:
                _item('pg', 'capa.xhtml', _xhtml, 'cover-image') +
                _item('ch1', 'ch1.xhtml', _xhtml),
            spine: '<itemref idref="ch1"/>',
          ),
          'OEBPS/capa.xhtml': _page('<img src="Images/CAPA.JPG"/>'),
          'OEBPS/ch1.xhtml': _page('<p>x</p>'),
          'OEBPS/images/capa.jpg': fakeJpeg(600, 900),
        }),
      );
      expect(book.cover?.path, 'OEBPS/Images/CAPA.JPG');
      expect(book.cover?.mediaType, 'image/jpeg');
      final image = (await book.readCover())!;
      expect(image.mediaType, 'image/jpeg');
      expect(_codes(book), contains(DiagnosticCodes.resourceCaseMismatch));
    });
  });

  test('EpubCover e EpubCoverImage: igualdade por valor (bytes inclusive)', () {
    const cover = EpubCover(
      path: 'a.jpg',
      mediaType: 'image/jpeg',
      source: EpubCoverSource.guide,
      confidence: EpubCoverConfidence.declared,
    );
    EpubCoverImage image(List<int> bytes) => EpubCoverImage(
      bytes: Uint8List.fromList(bytes),
      mediaType: 'image/jpeg',
      declaredMediaType: 'image/jpeg',
      width: 1,
      height: 2,
      isRaster: true,
      cover: cover,
    );
    expect(
      cover,
      const EpubCover(
        path: 'a.jpg',
        mediaType: 'image/jpeg',
        source: EpubCoverSource.guide,
        confidence: EpubCoverConfidence.declared,
      ),
    );
    expect(image([1, 2, 3]), image([1, 2, 3]));
    expect(image([1, 2, 3]).hashCode, image([1, 2, 3]).hashCode);
    expect(image([1, 2, 3]), isNot(image([1, 2, 4])));
  });
}

int _indexOf(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  throw StateError('não achado');
}
