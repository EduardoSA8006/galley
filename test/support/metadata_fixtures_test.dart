import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';

import 'metadata_fixtures.dart';
import 'recording_byte_source.dart';

int _find(Uint8List bytes, int a, int b) {
  for (var i = 0; i < bytes.length - 1; i++) {
    if (bytes[i] == a && bytes[i + 1] == b) return i;
  }
  return -1;
}

void main() {
  group('fixtures abrem com o EpubBook', () {
    test('misfitEpub', () async {
      final book = await EpubBook.fromBytes(misfitEpub());
      expect(book.spine.items.length, 2);
      // Sem capa declarada: só a página do spine (Task 9) a acha.
      expect(book.cover?.path, 'OEBPS/Images/Cover.jpg');
    });

    test('shadowSlaveEpub', () async {
      final book = await EpubBook.fromBytes(shadowSlaveEpub());
      expect(book.spine.items.length, 2);
    });

    test('standardEbooksEpub (as variantes)', () async {
      await EpubBook.fromBytes(standardEbooksEpub());
      await EpubBook.fromBytes(
        standardEbooksEpub(declaredCover: false, titlepageMarked: false),
      );
    });

    test('gutenbergEpub', () async {
      final book = await EpubBook.fromBytes(gutenbergEpub());
      expect(book.spine.items.length, 2);
    });

    test('drmEpub é recusado', () async {
      await expectLater(
        EpubBook.fromBytes(drmEpub()),
        throwsA(isA<DrmProtectedException>()),
      );
    });
  });

  group('imagens falsas', () {
    test('fakePng grava largura, altura e tipo de cor', () {
      final png = fakePng(1400, 790, alpha: true);
      final data = ByteData.sublistView(png);
      expect(data.getUint32(16), 1400);
      expect(data.getUint32(20), 790);
      expect(png[25], 6);
      expect(png.length, lessThan(5 * 1024));
      expect(fakePng(10, 10)[25], 2);
    });

    test('fakeJpeg com exif traz FF E1 antes de FF C0', () {
      final jpeg = fakeJpeg(1400, 2000, exif: true);
      final app1 = _find(jpeg, 0xFF, 0xE1);
      final sof = _find(jpeg, 0xFF, 0xC0);
      expect(app1, greaterThan(0));
      expect(sof, greaterThan(app1));
      final data = ByteData.sublistView(jpeg);
      expect(data.getUint16(sof + 5), 2000);
      expect(data.getUint16(sof + 7), 1400);
      expect(jpeg.length, lessThan(5 * 1024));
      expect(_find(fakeJpeg(1400, 2000), 0xFF, 0xE1), -1);
    });

    test('fakeWebp é um VP8X com o tamanho menos um', () {
      final webp = fakeWebp(1000, 1500);
      expect(String.fromCharCodes(webp.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(webp.sublist(8, 16)), 'WEBPVP8X');
      expect(webp[24] | webp[25] << 8 | webp[26] << 16, 999);
      expect(webp[27] | webp[28] << 8 | webp[29] << 16, 1499);
    });
  });

  group('RecordingByteSource', () {
    test('entriesRead lista só o que a abertura leu', () async {
      final epub = misfitEpub();
      final source = RecordingByteSource(MemoryByteSource(epub));
      final book = await EpubBook.fromSource(source);
      final read = await entriesRead(epub, source);
      expect(
        read,
        containsAll(<String>[
          'mimetype',
          'META-INF/container.xml',
          'OEBPS/content.opf',
          'OEBPS/nav.xhtml',
        ]),
      );
      expect(read, isNot(contains('OEBPS/Images/Cover.jpg')));
      expect(source.reads, isNotEmpty);
      expect(source.closed, isFalse);
      await book.close();
      expect(source.closed, isTrue);
    });
  });

  group('entriesRead', () {
    test(
      'zip pequeno: só abrir o diretório não conta nenhuma entrada',
      () async {
        final epub = misfitEpub();
        // A cauda lida na abertura começa no offset 0 (zip < 64 KiB).
        final source = RecordingByteSource(MemoryByteSource(epub));
        final archive = await ZipArchive.open(source);
        expect(source.reads.first.$1, 0);
        expect(await entriesRead(epub, source), isEmpty);
        await archive.close();
      },
    );

    test('conta só a entrada lida depois do diretório', () async {
      final epub = misfitEpub();
      final source = RecordingByteSource(MemoryByteSource(epub));
      final archive = await ZipArchive.open(source);
      await archive.read(archive.entry('OEBPS/Images/Cover.jpg')!);
      expect(await entriesRead(epub, source), ['OEBPS/Images/Cover.jpg']);
      await archive.close();
    });
  });

  test('misfit: a página de capa tem cerca de 600 bytes', () async {
    final book = await EpubBook.fromBytes(misfitEpub());
    final page = await book.resource('OEBPS/Text/cover.xhtml');
    expect(page.length, inInclusiveRange(550, 650));
  });

  test('shadowSlave: a página de capa tem 268 caracteres de texto', () async {
    final book = await EpubBook.fromBytes(shadowSlaveEpub());
    final html = await book.resourceText('OEBPS/Text/cover_title.xhtml');
    final body = html.substring(html.indexOf('<body'));
    expect(body.replaceAll(RegExp(r'<[^>]*>'), '').length, 268);
  });
}
