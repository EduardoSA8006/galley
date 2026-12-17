import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/data/image_header.dart';

Uint8List _be32(int v) =>
    Uint8List.fromList([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);

Uint8List _png(int w, int h) => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0, 0, 0, 13, ...'IHDR'.codeUnits, ..._be32(w), ..._be32(h), 8, 2, 0, 0, 0,
]);

Uint8List _jpeg(int w, int h, {List<int> before = const []}) =>
    Uint8List.fromList([
      0xFF, 0xD8, ...before, //
      0xFF, 0xC0, 0, 17, 8, h >> 8, h & 255, w >> 8, w & 255, 3, //
      1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1,
    ]);

List<int> _app1Orientation(int o) {
  final tiff = <int>[
    0x49, 0x49, 42, 0, 8, 0, 0, 0, // II, offset 8
    1, 0, // uma entrada
    0x12, 0x01, 3, 0, 1, 0, 0, 0, o, 0, 0, 0,
    0, 0, 0, 0,
  ];
  final body = [...'Exif'.codeUnits, 0, 0, ...tiff];
  final len = body.length + 2;
  return [0xFF, 0xE1, len >> 8, len & 255, ...body];
}

Uint8List _riff(String fourCc, List<int> payload) {
  final chunk = [...fourCc.codeUnits, payload.length, 0, 0, 0, ...payload];
  return Uint8List.fromList([
    ...'RIFF'.codeUnits, ..._le32(chunk.length + 4), ...'WEBP'.codeUnits, //
    ...chunk,
  ]);
}

List<int> _le32(int v) => [v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255];

Uint8List _svg(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('raster', () {
    test('PNG', () {
      expect(readImageSize(_png(1, 1)), const ImageSize(1, 1));
      expect(readImageSize(_png(600, 800)), const ImageSize(600, 800));
    });

    test('JPEG com SOF depois de um APP1 qualquer', () {
      final app = [0xFF, 0xE1, 0, 6, 1, 2, 3, 4];
      expect(
        readImageSize(_jpeg(640, 480, before: app)),
        const ImageSize(640, 480),
      );
    });

    test('JPEG com EXIF orientação 6 troca largura e altura', () {
      expect(
        readImageSize(_jpeg(640, 480, before: _app1Orientation(6))),
        const ImageSize(480, 640),
      );
      expect(
        readImageSize(_jpeg(640, 480, before: _app1Orientation(3))),
        const ImageSize(640, 480),
      );
    });

    test('JPEG progressivo (SOF2) e SOF excluídos (DHT/C8/DAC)', () {
      final sof2 = _jpeg(10, 20)..[3] = 0xC2;
      expect(readImageSize(sof2), const ImageSize(10, 20));
      final dht = _jpeg(10, 20)..[3] = 0xC4;
      expect(readImageSize(dht), isNull);
    });

    test('PNG exatamente no teto de 100.000 px é aceito', () {
      expect(readImageSize(_png(100000, 1)), const ImageSize(100000, 1));
    });

    test('GIF', () {
      final gif = Uint8List.fromList([
        ...'GIF89a'.codeUnits, 10, 0, 20, 0, 0, 0, 0, //
      ]);
      expect(readImageSize(gif), const ImageSize(10, 20));
    });

    test('WebP VP8, VP8L e VP8X', () {
      final vp8 = _riff('VP8 ', [
        0,
        0,
        0,
        0x9D,
        0x01,
        0x2A,
        300 & 255,
        300 >> 8,
        200,
        0,
      ]);
      expect(readImageSize(vp8), const ImageSize(300, 200));
      const w = 299, h = 199;
      final bits = w | (h << 14);
      final vp8l = _riff('VP8L', [0x2F, ..._le32(bits)]);
      expect(readImageSize(vp8l), const ImageSize(300, 200));
      final vp8x = _riff('VP8X', [
        0,
        0,
        0,
        0,
        3999 & 255,
        3999 >> 8,
        0,
        2999 & 255,
        2999 >> 8,
        0,
      ]);
      expect(readImageSize(vp8x), const ImageSize(4000, 3000));
    });

    test('BMP', () {
      final bmp = Uint8List(54);
      bmp[0] = 0x42;
      bmp[1] = 0x4D;
      bmp[14] = 40;
      bmp[18] = 2;
      bmp[22] = 3;
      bmp[26] = 1;
      expect(readImageSize(bmp), const ImageSize(2, 3));
    });
  });

  group('SVG', () {
    const ns = 'xmlns="http://www.w3.org/2000/svg"';
    test('width/height em px', () {
      expect(
        readImageSize(_svg('<svg $ns width="600" height="800"/>')),
        const ImageSize(600, 800),
      );
    });

    test('unidades', () {
      final s = readImageSize(_svg('<svg $ns width="10cm" height="1in"/>'))!;
      expect(s.width, closeTo(377.95, 0.01));
      expect(s.height, 96);
      final t = readImageSize(_svg('<svg $ns width="12pt" height="2em"/>'))!;
      expect(t.width, 16);
      expect(t.height, 32);
    });

    test('viewBox sem width/height', () {
      expect(
        readImageSize(_svg('<svg $ns viewBox="0 0 1200 1600"/>')),
        const ImageSize(1200, 1600),
      );
    });

    test('% e viewBox', () {
      expect(
        readImageSize(
          _svg('<svg $ns width="100%" height="100%" viewBox="0 0 30 40"/>'),
        ),
        const ImageSize(30, 40),
      );
    });

    test('preserveAspectRatio é repassado', () {
      final s = readImageSize(
        _svg('<svg $ns viewBox="0 0 10 20" preserveAspectRatio="none"/>'),
      );
      expect(s, const ImageSize(10, 20, preserveAspectRatio: 'none'));
    });

    test('sem dimensão alguma, null', () {
      expect(readImageSize(_svg('<svg $ns/>')), isNull);
    });

    test('SVG truncado depois do <svg> ainda dá o tamanho', () {
      final s = readImageSize(
        _svg('<svg $ns width="5" height="6"><g><image href="a.png"'),
      );
      expect(s, const ImageSize(5, 6));
    });

    test('XHTML com <svg> embutido não é imagem (null, sem lançar)', () {
      final xhtml = _svg(
        '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml">'
        '<body><svg $ns width="5" height="6"/></body></html>',
      );
      expect(readImageSize(xhtml), isNull);
      expect(readImageSize(xhtml, mediaType: 'image/svg+xml'), isNull);
    });
  });

  group('hostil', () {
    // Revisão final (teste instável): passos de varredura contados em vez de
    // tempo de relógio; os laços andam ao menos um byte por passo e param
    // no teto lido (JPEG 1 MiB, o resto 64 KiB).
    void fast(String name, Uint8List bytes) {
      test(name, () {
        final before = imageHeaderScanSteps;
        expect(readImageSize(bytes), isNull);
        final read = math.min(bytes.length, 1 << 20);
        expect(imageHeaderScanSteps - before, lessThanOrEqualTo(2 * read + 16));
      });
    }

    // Rodada 2 (Minor 1): o laço do `<svg` conta por byte.
    test('1 MiB de texto sem <svg>: um passo por byte dos 64 KiB lidos', () {
      final bytes = Uint8List(1 << 20)..fillRange(0, 1 << 20, 0x3C);
      final before = imageHeaderScanSteps;
      expect(readImageSize(bytes), isNull);
      final steps = imageHeaderScanSteps - before;
      expect(steps, greaterThan((64 << 10) - 8));
      expect(steps, lessThanOrEqualTo(64 << 10));
    });

    test('JPEG de 2 MiB só de preenchimento: para no teto de 1 MiB', () {
      final bytes = Uint8List(2 << 20)..fillRange(0, 2 << 20, 0xFF);
      bytes[1] = 0xD8;
      final before = imageHeaderScanSteps;
      expect(readImageSize(bytes), isNull);
      expect(imageHeaderScanSteps - before, lessThanOrEqualTo(1 << 20));
    });

    fast('PNG truncado no meio do IHDR', _png(10, 10).sublist(0, 18));
    fast(
      'JPEG sem SOF',
      Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2]),
    );
    fast('vazio', Uint8List(0));
    fast('1 MiB de lixo', Uint8List(1 << 20)..fillRange(0, 1 << 20, 0x41));
    fast('1 MiB de 0xFF', Uint8List(1 << 20)..fillRange(0, 1 << 20, 0xFF));
    fast(
      'JPEG com segmento gigante',
      Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF, 1, 2, 3]),
    );
    fast('PNG de largura zero', _png(0, 5));
    fast(
      'texto começando com BM não vira BMP',
      Uint8List.fromList(utf8.encode('BM this is plain text, not a bitmap!')),
    );
    fast('PNG acima do teto por lado', _png(100001, 10));
    fast(
      'JPEG com SOS antes do SOF',
      Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xDA, 0, 4, 1, 2, //
        0xFF, 0xC0, 0, 17, 8, 1, 0, 1, 0, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11,
        1,
      ]),
    );
    fast(
      'JPEG com EXIF truncado',
      Uint8List.fromList([0xFF, 0xD8, ..._app1Orientation(6).sublist(0, 12)]),
    );
  });

  group('resolveImageSizes', () {
    test('leitura que devolve null ou lança vira null', () async {
      final r = await resolveImageSizes(['a.png', 'b.png', 'c.png', 'a.png'], (
        path,
      ) async {
        if (path == 'a.png') return _png(2, 3);
        if (path == 'b.png') return null;
        throw StateError('boom');
      });
      expect(r, {'a.png': const ImageSize(2, 3), 'b.png': null, 'c.png': null});
    });

    test('caminho que é um XHTML com <svg> embutido dá null', () async {
      final r = await resolveImageSizes(['ch.xhtml'], (_) async {
        return _svg(
          '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
          '<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>'
          '</body></html>',
        );
      });
      expect(r['ch.xhtml'], isNull);
    });
  });

  group('resolveImageSizesByPrefix', () {
    /// JPEG de [total] bytes com o SOF0 de 7×9 depois de [padding] bytes de
    /// comentário.
    Uint8List jpeg(int padding, int total) {
      final b = BytesBuilder()..add([0xFF, 0xD8]);
      var left = padding;
      while (left > 0) {
        final n = left < 0xFFFD ? left : 0xFFFD;
        b.add([0xFF, 0xFE, (n + 2) >> 8, (n + 2) & 0xFF, ...Uint8List(n)]);
        left -= n;
      }
      b.add([0xFF, 0xC0, 0, 17, 8, 0, 9, 0, 7, 3, 1, 0x22, 0, 2, 0x11, 1]);
      b.add([3, 0x11, 1, 0xFF, 0xDA]);
      b.add(Uint8List(total - b.length));
      return b.takeBytes();
    }

    Future<(Map<String, ImageSize?>, List<(String, int)>)> resolve(
      Map<String, Uint8List> files,
      List<String> paths,
    ) async {
      final calls = <(String, int)>[];
      final r = await resolveImageSizesByPrefix(paths, (path, max) async {
        calls.add((path, max));
        final bytes = files[path];
        if (bytes == null) return null;
        return bytes.length <= max ? bytes : bytes.sublist(0, max);
      });
      return (r, calls);
    }

    test('pede 64 KiB; JPEG sem SOF nesse trecho pede até 1 MiB e dá o '
        'mesmo que a leitura inteira', () async {
      final files = {
        'near.jpg': jpeg(100, 3 << 20),
        'far.jpg': jpeg(300 * 1024, 3 << 20),
        'none.jpg': jpeg(1100 * 1024, 3 << 20),
        'a.png': _png(2, 3),
      };
      final paths = files.keys.toList();
      final (r, calls) = await resolve(files, paths);
      expect(r, await resolveImageSizes(paths, (p) async => files[p]));
      expect(r, {
        'near.jpg': const ImageSize(7, 9),
        'far.jpg': const ImageSize(7, 9),
        'none.jpg': null,
        'a.png': const ImageSize(2, 3),
      });
      expect(calls, [
        ('near.jpg', 64 * 1024),
        ('far.jpg', 64 * 1024),
        ('far.jpg', 1 << 20),
        ('none.jpg', 64 * 1024),
        ('none.jpg', 1 << 20),
        ('a.png', 64 * 1024),
      ]);
    });

    test('ausente, ilegível e GalleyException', () async {
      final (r, _) = await resolve({}, ['x.png']);
      expect(r, {'x.png': null});
      expect(await resolveImageSizesByPrefix(['y'], (_, _) async => throw 1), {
        'y': null,
      });
      await expectLater(
        resolveImageSizesByPrefix([
          'z',
        ], (_, _) async => throw const BookClosedException()),
        throwsA(isA<BookClosedException>()),
      );
    });
  });
}
