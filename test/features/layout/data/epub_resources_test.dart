import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/container/data/crypto/sha1.dart';
import 'package:galley/src/features/layout/data/epub_resources.dart';
import 'package:galley/src/features/layout/data/image_header.dart';
import 'package:galley/src/features/layout/domain/font_registry.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart';

import '../../../support/epub_builder.dart';
import '../../../support/real_fonts.dart';

const String _uuid = '12345678-1234-1234-1234-123456789abc';

String _encryptionXml(String uri) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" '
    'xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
    '<enc:EncryptedData>'
    '<enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>'
    '<enc:CipherData><enc:CipherReference URI="$uri"/>'
    '</enc:CipherData></enc:EncryptedData></encryption>';

final class _Loader implements FontLoader {
  final List<Uint8List> loaded = [];

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async {
    loaded.add(bytes);
    return true;
  }
}

Future<EpubBook> _book(Uint8List font) {
  final key = sha1(utf8.encode('urn:uuid:$_uuid'));
  final obfuscated = Uint8List.fromList(font);
  for (var i = 0; i < 1040 && i < obfuscated.length; i++) {
    obfuscated[i] ^= key[i % 20];
  }
  return EpubBook.fromBytes(
    buildEpub({
      'META-INF/encryption.xml': _encryptionXml('OEBPS/Fonts/serif.ttf'),
      'OEBPS/content.opf': opf3(
        manifest: '<item id="f" href="Fonts/serif.ttf" media-type="font/ttf"/>',
      ),
      'OEBPS/Fonts/serif.ttf': obfuscated,
    }),
  );
}

void main() {
  test('fonte ofuscada (IDPF) chega desofuscada ao FontRegistry', () async {
    final font = fixtureFontBytes(kRealFontFiles[kSerif]!);
    final book = await _book(font);
    final loader = _Loader();
    final registry = FontRegistry(loader, epubResourceBytes(book));
    await registry.ensure(
      const [
        FontFaceRule(
          family: 'Serif',
          internalFamily: 'livro-serif',
          sources: [FontUrlSource('OEBPS/Fonts/serif.ttf', 'truetype')],
        ),
      ],
      {'livro-serif'},
    );
    expect(loader.loaded, hasLength(1));
    expect(loader.loaded.single, font);
    await book.close();
  });

  test(
    'erro de uma entrada vira null; só BookClosedException escapa',
    () async {
      for (final e in <Object>[
        const ResourceNotFoundException('x'),
        const CorruptArchiveException('x'),
        DrmProtectedException(['x']),
        const ArchiveLimitExceededException('x'),
        const FormatException('x'),
      ]) {
        final read = resourceBytesOver((_) async => throw e);
        expect(await read('a.png'), isNull, reason: '$e');
        expect(await resolveImageSizes(['a.png'], read), {'a.png': null});
      }
      final closed = resourceBytesOver(
        (_) async => throw const BookClosedException(),
      );
      await expectLater(closed('a'), throwsA(isA<BookClosedException>()));
    },
  );

  test('um Error (bug) propaga, não vira recurso ilegível', () async {
    final read = resourceBytesOver((_) async => throw StateError('bug'));
    await expectLater(read('a.png'), throwsA(isA<StateError>()));
  });

  test('fonte numa entrada ilegível: inutilizável, sem lançar', () async {
    final loader = _Loader();
    final registry = FontRegistry(
      loader,
      resourceBytesOver((_) async => throw DrmProtectedException(['x'])),
    );
    await registry.ensure(
      const [
        FontFaceRule(
          family: 'Serif',
          internalFamily: 'livro-serif',
          sources: [FontUrlSource('a.ttf', 'truetype')],
        ),
      ],
      {'livro-serif'},
    );
    expect(loader.loaded, isEmpty);
  });

  test('recurso ausente → null; livro fechado propaga', () async {
    final book = await _book(fixtureFontBytes(kRealFontFiles[kSerif]!));
    final read = epubResourceBytes(book);
    expect(await read('OEBPS/nada.png'), isNull);
    await book.close();
    await expectLater(
      read('OEBPS/Fonts/serif.ttf'),
      throwsA(isA<BookClosedException>()),
    );
    await expectLater(
      resolveImageSizes(['OEBPS/a.png'], read),
      throwsA(isA<BookClosedException>()),
    );
  });

  test('resourcePrefix: fonte ofuscada sai desofuscada e cortada; '
      'resourceStamp sem ler, null se ausente; fechado lança', () async {
    final font = fixtureFontBytes(kRealFontFiles[kSerif]!);
    final book = await _book(font);
    const path = 'OEBPS/Fonts/serif.ttf';
    expect(await book.resourcePrefix(path, 2000), font.sublist(0, 2000));
    expect(await book.resourcePrefix(path, 1 << 30), font);
    final stamp = book.resourceStamp(path)!;
    expect(stamp.size, font.length);
    expect(book.resourceStamp('OEBPS/nada.ttf'), isNull);
    final prefix = resourcePrefixOver(book.resourcePrefix);
    expect(await prefix('OEBPS/nada.png', 10), isNull);
    await book.close();
    expect(() => book.resourceStamp(path), throwsA(isA<BookClosedException>()));
    await expectLater(prefix(path, 10), throwsA(isA<BookClosedException>()));
  });
}
