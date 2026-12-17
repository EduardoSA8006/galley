/// Recursos do `ChapterPipeline` sem ler o arquivo inteiro: as dimensões das
/// imagens pelo começo da entrada (H1) e o digest das fontes pelo diretório
/// central do zip (H3).
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/crc32.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/counting_byte_source.dart';
import '../../../support/epub_builder.dart';
import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;

/// JPEG de [total] bytes: SOI, um segmento COM de [padding] bytes (comentário
/// que empurra o SOF), o SOF0 de [width]×[height] e lixo pseudoaleatório
/// (incompressível: o deflate não encolhe a entrada).
Uint8List _jpeg({
  required int width,
  required int height,
  int padding = 16,
  int total = 2 << 20,
}) {
  final b = BytesBuilder();
  b.add([0xFF, 0xD8]);
  var left = padding;
  while (left > 0) {
    final n = min(left, 0xFFFD);
    b.add([0xFF, 0xFE, (n + 2) >> 8, (n + 2) & 0xFF, ...List.filled(n, 0x41)]);
    left -= n;
  }
  b.add([
    0xFF, 0xC0, 0, 17, 8, height >> 8, height & 0xFF, width >> 8, //
    width & 0xFF, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1,
  ]);
  b.add([0xFF, 0xDA]);
  final r = Random(7);
  final rest = total - b.length;
  b.add([for (var i = 0; i < rest; i++) r.nextInt(256)]);
  return b.takeBytes();
}

/// PNG mínimo de [w]×[h] (só o cabeçalho IHDR).
Uint8List _png(int w, int h) => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, //
  0x49, 0x48, 0x44, 0x52, 0, 0, w >> 8, w & 0xFF, 0, 0, h >> 8, h & 0xFF,
  8, 6, 0, 0, 0,
]);

const _font = 'OEBPS/f.otf';

void main() {
  late CountingByteSource source;
  late EpubBook book;
  late ChapterPipeline pipeline;
  late Uint8List font;

  setUp(() async {
    font = Uint8List.fromList([
      ...'OTTO'.codeUnits,
      for (var i = 0; i < 300 * 1024; i++) (i * 31) & 0xFF,
    ]);
    final epub = buildEpub({
      'OEBPS/content.opf': opf3(
        manifest:
            '<item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>',
        spine: '<itemref idref="c"/>',
      ),
      'OEBPS/c.xhtml':
          '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>c</title>'
          '</head><body><p>c</p></body></html>',
      'OEBPS/big.jpg': _jpeg(width: 640, height: 480),
      'OEBPS/far.jpg': _jpeg(width: 33, height: 44, padding: 200 * 1024),
      'OEBPS/small.png': _png(3, 5),
      _font: font,
      'OEBPS/f2.otf': [...font.take(1000), 1],
    });
    source = CountingByteSource(MemoryByteSource(epub));
    book = await EpubBook.fromSource(source);
    pipeline = await ChapterPipeline.start(
      book,
      preferences: const ReaderPreferences(),
      environment: kLayoutTestEnvironment,
      sink: const NullDiagnosticSink(),
    );
  });

  tearDown(() async {
    await pipeline.close();
    await book.close();
  });

  Future<(T, int)> counted<T>(Future<T> Function() f) async {
    final before = source.bytesRead;
    final r = await f();
    return (r, source.bytesRead - before);
  }

  group('imageSizes (H1)', () {
    test('JPEG de 2 MiB deflate com o SOF no começo: lê só o começo da '
        'entrada', () async {
      final (sizes, read) = await counted(
        () => pipeline.imageSizes(['OEBPS/big.jpg']),
      );
      expect(sizes, {'OEBPS/big.jpg': const ImageSize(640, 480)});
      expect(read, lessThanOrEqualTo(192 * 1024));
    });

    test('JPEG com o SOF além de 64 KiB: segunda leitura até 1 MiB, mesma '
        'dimensão', () async {
      final (sizes, read) = await counted(
        () => pipeline.imageSizes(['OEBPS/far.jpg']),
      );
      expect(sizes, {'OEBPS/far.jpg': const ImageSize(33, 44)});
      expect(read, lessThan(1536 * 1024));
    });

    test('imagem pequena, ausente e várias juntas (vizinhos)', () async {
      expect(
        await pipeline.imageSizes([
          'OEBPS/small.png',
          'OEBPS/nada.png',
          'OEBPS/big.jpg',
          'OEBPS/small.png',
        ]),
        {
          'OEBPS/small.png': const ImageSize(3, 5),
          'OEBPS/nada.png': null,
          'OEBPS/big.jpg': const ImageSize(640, 480),
        },
      );
    });
  });

  group('digest (H3)', () {
    test(
      'vem do diretório central (`<crc32>-<bytes>`), sem ler a fonte',
      () async {
        final (digest, read) = await counted(() => pipeline.digest(_font));
        expect(read, 0);
        expect(
          digest,
          '${crc32(font).toRadixString(16).padLeft(8, '0')}-${font.length}',
        );
      },
    );

    test(
      'conteúdos diferentes dão digests diferentes; ausente dá null',
      () async {
        final a = await pipeline.digest(_font);
        final b = await pipeline.digest('OEBPS/f2.otf');
        expect(a, isNotNull);
        expect(b, isNotNull);
        expect(a, isNot(b));
        expect(await pipeline.digest('OEBPS/nada.otf'), isNull);
        // Controle: a leitura da fonte ainda lê os bytes.
        final (bytes, read) = await counted(() => pipeline.resource(_font));
        expect(bytes, font);
        expect(read, greaterThan(0));
      },
    );
  });
}
