import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/epub_origin.dart';

import '../../../support/epub_builder.dart';

Uint8List _epub() => buildEpub({
  'OEBPS/content.opf':
      '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" '
      'version="3.0" unique-identifier="id"><metadata '
      'xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">x'
      '</dc:identifier><dc:title>T</dc:title></metadata><manifest/><spine/>'
      '</package>',
});

void main() {
  test('open(arquivo) tem EpubFileOrigin com o caminho e os limites', () async {
    final dir = await Directory.systemTemp.createTemp('origin');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/a.epub')..writeAsBytesSync(_epub());
    const limits = ZipLimits(maxEntries: 7);
    final book = await EpubBook.open(file.path, limits: limits);
    addTearDown(book.close);
    final origin = book.origin;
    expect(origin, isA<EpubFileOrigin>());
    expect((origin! as EpubFileOrigin).path, file.path);
    expect(identical(origin.limits, limits), isTrue);
  });

  test('fromBytes tem EpubBytesOrigin com os mesmos bytes e limites', () async {
    final bytes = _epub();
    const limits = ZipLimits(maxEntrySize: 1 << 20);
    final book = await EpubBook.fromBytes(bytes, limits: limits);
    addTearDown(book.close);
    final origin = book.origin;
    expect(origin, isA<EpubBytesOrigin>());
    expect(identical((origin! as EpubBytesOrigin).bytes, bytes), isTrue);
    expect(identical(origin.limits, limits), isTrue);
  });

  test('limites padrão quando não informados', () async {
    final book = await EpubBook.fromBytes(_epub());
    addTearDown(book.close);
    expect(book.origin!.limits.maxEntries, const ZipLimits().maxEntries);
  });

  test(
    'fromSource não tem origem; readAllBytes devolve a fonte inteira',
    () async {
      final bytes = _epub();
      final book = await EpubBook.fromSource(MemoryByteSource(bytes));
      expect(book.origin, isNull);
      expect(await book.readAllBytes(), bytes);
      await book.close();
      await expectLater(
        book.readAllBytes(),
        throwsA(isA<BookClosedException>()),
      );
    },
  );
}
