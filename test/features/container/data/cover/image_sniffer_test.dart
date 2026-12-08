import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/cover/image_sniffer.dart';

// Montadores mínimos de cabeçalho (ruling F7): só os bytes que o farejo lê.

List<int> _be32(int v) => [
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
];
List<int> _le16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
List<int> _le24(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF];
List<int> _le32(int v) => [..._le24(v), (v >> 24) & 0xFF];

List<int> _pngChunk(String type, List<int> data) => [
  ..._be32(data.length),
  ...ascii.encode(type),
  ...data,
  0, 0, 0, 0, // CRC (não conferido)
];

Uint8List _png(int w, int h, {int colorType = 2, bool tRns = false}) =>
    Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      ..._pngChunk('IHDR', [..._be32(w), ..._be32(h), 8, colorType, 0, 0, 0]),
      if (tRns) ..._pngChunk('tRNS', [0, 0]),
      ..._pngChunk('IDAT', [0]),
      ..._pngChunk('IEND', []),
    ]);

Uint8List _jpeg(int w, int h, {int exifBytes = 0}) => Uint8List.fromList([
  0xFF, 0xD8,
  if (exifBytes > 0) ...[
    0xFF, 0xE1,
    (exifBytes + 2) >> 8, (exifBytes + 2) & 0xFF,
    // Conteúdo com FF C0 falso dentro do EXIF: só o comprimento manda.
    for (var i = 0; i < exifBytes; i++) i.isEven ? 0xFF : 0xC0,
  ],
  0xFF, 0xC4, 0x00, 0x04, 0x00, 0x00, // DHT: C4 não é SOF
  0xFF, 0xC0, 0x00, 0x11, 0x08,
  h >> 8, h & 0xFF, w >> 8, w & 0xFF,
  0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
  0xFF, 0xDA, 0x00, 0x02,
  0xFF, 0xD9,
]);

Uint8List _riff(String fourcc, List<int> payload) => Uint8List.fromList([
  ...ascii.encode('RIFF'),
  ..._le32(payload.length + 12),
  ...ascii.encode('WEBP'),
  ...ascii.encode(fourcc),
  ..._le32(payload.length),
  ...payload,
]);

void main() {
  group('sniffImage', () {
    test('PNG com alfa: tipo, dimensões e hasAlpha', () {
      final s = sniffImage(_png(1400, 790, colorType: 6))!;
      expect(s.mediaType, 'image/png');
      expect((s.width, s.height), (1400, 790));
      expect(s.isRaster, isTrue);
      expect(s.hasAlpha, isTrue);
    });

    test('PNG: tipo de cor 4 tem alfa; tRNS também; RGB puro não', () {
      expect(sniffImage(_png(10, 10, colorType: 4))!.hasAlpha, isTrue);
      expect(sniffImage(_png(10, 10, tRns: true))!.hasAlpha, isTrue);
      expect(sniffImage(_png(10, 10))!.hasAlpha, isFalse);
    });

    test('JPEG com APP1/EXIF de 2 KiB antes do SOF0', () {
      final s = sniffImage(_jpeg(1400, 2000, exifBytes: 2048))!;
      expect(s.mediaType, 'image/jpeg');
      expect((s.width, s.height), (1400, 2000));
      expect(s.hasAlpha, isFalse);
    });

    test('JPEG progressivo (SOF2) também dá dimensões', () {
      final bytes = _jpeg(300, 400);
      bytes[bytes.indexOf(0xC0, 8)] = 0xC2;
      expect((sniffImage(bytes)!.width, sniffImage(bytes)!.height), (300, 400));
    });

    test('GIF 10×20', () {
      final s = sniffImage(
        Uint8List.fromList([
          ...ascii.encode('GIF89a'),
          ..._le16(10),
          ..._le16(20),
        ]),
      )!;
      expect(s.mediaType, 'image/gif');
      expect((s.width, s.height), (10, 20));
    });

    test('BMP 30×40 (altura negativa = de cima para baixo)', () {
      Uint8List bmp(int h) => Uint8List.fromList([
        ...ascii.encode('BM'),
        ...List.filled(12, 0),
        ..._le32(40),
        ..._le32(30),
        ..._le32(h & 0xFFFFFFFF),
      ]);
      final s = sniffImage(bmp(40))!;
      expect(s.mediaType, 'image/bmp');
      expect((s.width, s.height), (30, 40));
      expect(sniffImage(bmp(-40))!.height, 40);
    });

    test('WebP VP8 1000×1500', () {
      final s = sniffImage(
        _riff('VP8 ', [
          0x00,
          0x00,
          0x00,
          0x9D,
          0x01,
          0x2A,
          ..._le16(1000),
          ..._le16(1500),
        ]),
      )!;
      expect(s.mediaType, 'image/webp');
      expect((s.width, s.height), (1000, 1500));
    });

    test('WebP VP8L', () {
      // 14 bits largura-1, 14 bits altura-1, a partir do bit 0.
      final bits = (800 - 1) | ((1200 - 1) << 14);
      final s = sniffImage(_riff('VP8L', [0x2F, ..._le32(bits)]))!;
      expect(s.mediaType, 'image/webp');
      expect((s.width, s.height), (800, 1200));
    });

    test('WebP VP8X', () {
      final s = sniffImage(
        _riff('VP8X', [0x10, 0, 0, 0, ..._le24(640 - 1), ..._le24(960 - 1)]),
      )!;
      expect(s.mediaType, 'image/webp');
      expect((s.width, s.height), (640, 960));
    });

    test('AVIF → image/avif sem dimensões; HEIC → image/heic', () {
      Uint8List ftyp(String major, [List<String> compat = const []]) =>
          Uint8List.fromList([
            ..._be32(16 + 4 * compat.length),
            ...ascii.encode('ftyp'),
            ...ascii.encode(major),
            0,
            0,
            0,
            0,
            for (final c in compat) ...ascii.encode(c),
          ]);
      final avif = sniffImage(ftyp('avif'))!;
      expect(avif.mediaType, 'image/avif');
      expect(avif.width, isNull);
      expect(avif.height, isNull);
      expect(avif.isRaster, isTrue);
      expect(sniffImage(ftyp('avis'))!.mediaType, 'image/avif');
      expect(sniffImage(ftyp('mif1', ['avif']))!.mediaType, 'image/avif');
      expect(sniffImage(ftyp('heic'))!.mediaType, 'image/heic');
      expect(sniffImage(ftyp('heix'))!.mediaType, 'image/heic');
      expect(sniffImage(ftyp('mif1'))!.mediaType, 'image/heic');
      expect(sniffImage(ftyp('isom', ['mp41'])), isNull);
    });

    group('SVG', () {
      Uint8List text(String s) => Uint8List.fromList(utf8.encode(s));

      test('sem prólogo', () {
        final s = sniffImage(
          text('  <svg xmlns="http://www.w3.org/2000/svg"/>'),
        )!;
        expect(s.mediaType, 'image/svg+xml');
        expect(s.isRaster, isFalse);
        expect(s.width, isNull);
      });

      test('com prólogo, comentário e DOCTYPE', () {
        final s = sniffImage(
          text(
            '<?xml version="1.0"?>\n<!-- arte -->\n'
            '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "x">\n<svg/>',
          ),
        )!;
        expect(s.mediaType, 'image/svg+xml');
        expect(s.isRaster, isFalse);
      });

      test('com BOM', () {
        final s = sniffImage(
          Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('<svg/>')]),
        )!;
        expect(s.mediaType, 'image/svg+xml');
      });

      test(
        'svg com prefixo de namespace e DOCTYPE com subconjunto interno',
        () {
          expect(
            sniffImage(
              text(
                '<?xml version="1.0"?><?xml-stylesheet href="a.css"?>'
                '<!DOCTYPE svg [<!ENTITY x "y">]>'
                '<svg:svg xmlns:svg="http://www.w3.org/2000/svg"/>',
              ),
            )!.mediaType,
            'image/svg+xml',
          );
        },
      );

      test('XHTML com <svg> dentro do body → null', () {
        expect(
          sniffImage(
            text(
              '<?xml version="1.0" encoding="utf-8"?>\n'
              '<html xmlns="http://www.w3.org/1999/xhtml"><head/>'
              '<body><div><svg viewBox="0 0 1 1"><image href="c.jpg"/>'
              '</svg></div></body></html>',
            ),
          ),
          isNull,
        );
        expect(
          sniffImage(text('<!DOCTYPE html><html><body><svg/></body></html>')),
          isNull,
        );
        expect(sniffImage(text('<!-- x --><div><svg/></div>')), isNull);
      });

      test('prólogo sem <svg> nos primeiros 1.024 bytes → null', () {
        expect(sniffImage(text('<?xml version="1.0"?><html/>')), isNull);
        expect(
          sniffImage(text('<?xml version="1.0"?>${' ' * 1100}<svg/>')),
          isNull,
        );
      });
    });

    test('PNG cortado em 12 bytes → image/png sem dimensões', () {
      final s = sniffImage(Uint8List.sublistView(_png(100, 100), 0, 12))!;
      expect(s.mediaType, 'image/png');
      expect(s.width, isNull);
      expect(s.height, isNull);
    });

    test('JPEG cortado antes do SOF → image/jpeg sem dimensões', () {
      final s = sniffImage(
        Uint8List.sublistView(_jpeg(10, 10, exifBytes: 100), 0, 60),
      )!;
      expect(s.mediaType, 'image/jpeg');
      expect(s.width, isNull);
    });

    test('PNG sem IHDR (bytes não ASCII) → image/png sem dimensões', () {
      final bytes = _png(100, 100);
      bytes.fillRange(12, 16, 0xFF);
      final s = sniffImage(bytes)!;
      expect(s.mediaType, 'image/png');
      expect(s.width, isNull);
    });

    test('3 bytes de PNG → null', () {
      expect(sniffImage(Uint8List.fromList([0x89, 0x50, 0x4E])), isNull);
    });

    test('vazio e <html> → null', () {
      expect(sniffImage(Uint8List(0)), isNull);
      expect(
        sniffImage(Uint8List.fromList(utf8.encode('<html><body/></html>'))),
        isNull,
      );
    });
  });
}
