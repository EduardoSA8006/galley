import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/style/domain/css_value.dart';

// ---- PNG montado no teste (RGBA 8 bits, sem filtro) ----

int _crc(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

List<int> _chunk(String type, List<int> data) {
  final body = [...type.codeUnits, ...data];
  return [
    ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
    ...body,
    ...(ByteData(4)..setUint32(0, _crc(body))).buffer.asUint8List(),
  ];
}

Uint8List _png(int w, int h) {
  final raw = Uint8List((w * 4 + 1) * h);
  for (var y = 0; y < h; y++) {
    for (var i = 1; i <= w * 4; i++) {
      raw[y * (w * 4 + 1) + i] = (i * 37 + y * 11) & 0xFF;
    }
  }
  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ..._chunk('IHDR', ihdr.buffer.asUint8List()),
    ..._chunk('IDAT', ZLibCodec().encode(raw)),
    ..._chunk('IEND', const []),
  ]);
}

Future<ui.Image> _fakeImage(int w, int h) async {
  final pixels = Uint8List(w * h * 4);
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(pixels, w, h, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

class _FakeFrame implements ui.FrameInfo {
  _FakeFrame(this.image);
  @override
  final ui.Image image;
  @override
  Duration get duration => Duration.zero;
}

/// Codec falso controlado por `Completer`s; `created` entrega o codec a quem
/// pediu e `frame` o quadro.
class _FakeCodec implements ui.Codec {
  final created = Completer<ui.Codec>();
  final frame = Completer<ui.FrameInfo>();
  bool disposed = false;

  @override
  int get frameCount => 1;
  @override
  int get repetitionCount => 0;
  @override
  Future<ui.FrameInfo> getNextFrame() => frame.future;
  @override
  void dispose() => disposed = true;
}

class _Hook implements GalleyImageDecoder {
  _Hook(this.onDecode);
  final Future<ui.Image?> Function() onDecode;
  int calls = 0;
  bool handlesThrows = false;

  @override
  bool handles(String? mediaType) {
    if (handlesThrows) throw StateError('handles');
    return mediaType == 'image/avif';
  }

  @override
  Future<ui.Image?> decode(
    Uint8List bytes, {
    required String path,
    String? mediaType,
    required int targetWidth,
    required int targetHeight,
  }) {
    calls++;
    return onDecode();
  }
}

void main() {
  group('object-fit: a decodificação não estica a imagem', () {
    Future<(int, int)> decoded(
      int fit,
      int w,
      int h, {
      int max = 1 << 26,
    }) async {
      final cache = DecodedImageCache(
        read: (_) async => _png(60, 300),
        maxBytes: max,
      );
      addTearDown(cache.dispose);
      final image = (await cache.request('a.png', w, h, fit: fit))!;
      expect(cache.lookup('a.png', w, h, fit: fit), same(image));
      return (image.width, image.height);
    }

    test('na proporção do arquivo, sem ampliar', () async {
      expect(await decoded(CssKeywords.fill, 400, 300), (400, 300));
      expect(await decoded(CssKeywords.contain, 400, 300), (60, 300));
      expect(await decoded(CssKeywords.contain, 400, 100), (20, 100));
      expect(await decoded(CssKeywords.contain, 800, 900), (60, 300));
      expect(await decoded(CssKeywords.scaleDown, 400, 100), (20, 100));
      expect(await decoded(CssKeywords.cover, 30, 100), (30, 150));
      expect(await decoded(CssKeywords.none, 30, 30), (60, 300));
    });

    test('cabe no teto do cache', () async {
      final (w, h) = await decoded(CssKeywords.none, 30, 30, max: 40000);
      expect(w * h * 4, lessThanOrEqualTo(40000));
      expect(h / w, closeTo(5, 0.3));
    });
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  late CollectingDiagnosticSink sink;
  setUp(() => sink = CollectingDiagnosticSink());

  DecodedImageCache make(
    Map<String, Uint8List?> files, {
    GalleyImageDecoder? decoder,
    int maxBytes = kImageCacheMaxBytes,
    Duration timeout = const Duration(seconds: 10),
    void Function(String)? onRead,
    Map<String, String>? types,
  }) => DecodedImageCache(
    read: (p) async {
      onRead?.call(p);
      return files[p];
    },
    decoder: decoder,
    mediaTypeOf: (p) => types?[p],
    sink: sink,
    maxBytes: maxBytes,
    decoderTimeout: timeout,
  );

  List<String> codes() => [for (final d in sink.diagnostics) d.code];

  testWidgets('PNG 2x2 pedido em 1x1 vira 1x1 e lookup devolve a mesma', (
    t,
  ) async {
    await t.runAsync(() async {
      final c = make({'a.png': _png(2, 2)});
      final img = await c.request('a.png', 1, 1);
      expect(img, isNotNull);
      expect((img!.width, img.height), (1, 1));
      expect(identical(c.lookup('a.png', 1, 1), img), isTrue);
      expect(c.bytes, 4);
      c.dispose();
    });
  });

  testWidgets('gancho trata AVIF; PNG não chega ao gancho', (t) async {
    await t.runAsync(() async {
      final hook = _Hook(() => _fakeImage(3, 3));
      final c = make(
        {'a.avif': Uint8List(8), 'b.png': _png(2, 2)},
        decoder: hook,
        types: {'a.avif': 'image/avif', 'b.png': 'image/png'},
      );
      final avif = await c.request('a.avif', 3, 3);
      expect((avif!.width, avif.height), (3, 3));
      expect(hook.calls, 1);
      expect(await c.request('b.png', 2, 2), isNotNull);
      expect(hook.calls, 1);
      c.dispose();
    });
  });

  testWidgets('gancho que lança: Flutter tenta, falha, 1 imageUnreadable', (
    t,
  ) async {
    await t.runAsync(() async {
      final hook = _Hook(() => throw StateError('boom'));
      final c = make(
        {'a.avif': Uint8List(8)},
        decoder: hook,
        types: {'a.avif': 'image/avif'},
      );
      expect(await c.request('a.avif', 4, 4), isNull);
      expect(await c.request('a.avif', 8, 8), isNull);
      expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
      c.dispose();
    });
  });

  testWidgets('AVIF sem gancho: espaço reservado e 1 diagnóstico', (t) async {
    await t.runAsync(() async {
      final c = make({'a.avif': Uint8List(8)}, types: {'a.avif': 'image/avif'});
      expect(await c.request('a.avif', 4, 4), isNull);
      expect(await c.request('a.avif', 4, 4), isNull);
      expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
      c.dispose();
    });
  });

  testWidgets('gancho que devolve null cai no Flutter', (t) async {
    await t.runAsync(() async {
      final hook = _Hook(() async => null);
      final c = make(
        {'a.avif': _png(2, 2)},
        decoder: hook,
        types: {'a.avif': 'image/avif'},
      );
      expect(await c.request('a.avif', 2, 2), isNotNull);
      expect(hook.calls, 1);
      expect(codes(), isEmpty);
      c.dispose();
    });
  });

  testWidgets('gancho lento: estoura o prazo, Flutter tenta, tardio é '
      'descartado sem exceção', (t) async {
    await t.runAsync(() async {
      final late = Completer<ui.Image?>();
      final hook = _Hook(() => late.future);
      final c = make(
        {'a.avif': Uint8List(8)},
        decoder: hook,
        timeout: const Duration(milliseconds: 20),
        types: {'a.avif': 'image/avif'},
      );
      expect(await c.request('a.avif', 4, 4), isNull);
      expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
      final lateImage = await _fakeImage(2, 2);
      late.complete(lateImage);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(lateImage.debugDisposed, isTrue);
      expect(c.bytes, 0);
      c.dispose();
    });
  });

  testWidgets('handles que lança conta como false: o Flutter tenta', (t) async {
    await t.runAsync(() async {
      final hook = _Hook(() async => null)..handlesThrows = true;
      final c = make(
        {'a.avif': _png(2, 2)},
        decoder: hook,
        types: {'a.avif': 'image/avif'},
      );
      expect(await c.request('a.avif', 2, 2), isNotNull);
      expect(hook.calls, 0);
      c.dispose();
    });
  });

  group('codec do Flutter injetado', () {
    const deadline = Duration(milliseconds: 20);
    const pause = Duration(milliseconds: 80);

    var reads = 0;
    setUp(() => reads = 0);

    DecodedImageCache withCodec(_FakeCodec codec) => DecodedImageCache(
      read: (_) async {
        reads++;
        return Uint8List(8);
      },
      sink: sink,
      decoderTimeout: deadline,
      instantiateCodec: (b, {targetWidth, targetHeight}) =>
          codec.created.future,
    );

    testWidgets('codec que chega depois do prazo: null e dispose tardio', (
      t,
    ) async {
      await t.runAsync(() async {
        final codec = _FakeCodec();
        final c = withCodec(codec);
        expect(await c.request('a.png', 2, 2), isNull);
        expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
        expect(codec.disposed, isFalse);
        codec.created.complete(codec);
        await Future<void>.delayed(pause);
        expect(codec.disposed, isTrue);
        expect(c.bytes, 0);
        // Prazo estourado é transitório: pode ser tentado de novo.
        expect(await c.request('a.png', 2, 2), isNull);
        expect(reads, 2);
        c.dispose();
      });
    });

    testWidgets('frame que chega depois do prazo: imagem e codec liberados', (
      t,
    ) async {
      await t.runAsync(() async {
        final codec = _FakeCodec();
        codec.created.complete(codec);
        final c = withCodec(codec);
        final f = c.request('a.png', 2, 2);
        await Future<void>.delayed(pause);
        expect(await f, isNull);
        expect(codec.disposed, isTrue);
        final img = await _fakeImage(2, 2);
        codec.frame.complete(_FakeFrame(img));
        await Future<void>.delayed(pause);
        expect(img.debugDisposed, isTrue);
        expect(c.bytes, 0);
        expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
        c.dispose();
      });
    });

    testWidgets('codec que lança: falha determinística, não repete', (t) async {
      await t.runAsync(() async {
        var reads = 0;
        final c = DecodedImageCache(
          read: (_) async {
            reads++;
            return Uint8List(8);
          },
          sink: sink,
          decoderTimeout: deadline,
          instantiateCodec: (b, {targetWidth, targetHeight}) =>
              Future<ui.Codec>.error(StateError('codec')),
        );
        expect(await c.request('a.png', 2, 2), isNull);
        expect(await c.request('a.png', 2, 2), isNull);
        expect(reads, 1);
        expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
        c.dispose();
      });
    });
  });

  testWidgets('read que lança uma vez: a próxima tentativa funciona', (
    t,
  ) async {
    await t.runAsync(() async {
      var n = 0;
      final c = DecodedImageCache(
        read: (_) async {
          if (n++ == 0) throw StateError('io');
          return _png(2, 2);
        },
        sink: sink,
      );
      expect(await c.request('a.png', 2, 2), isNull);
      expect(await c.request('a.png', 2, 2), isNotNull);
      expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
      c.dispose();
    });
  });

  testWidgets('clear limpa as falhas: o caminho volta a ser tentado', (
    t,
  ) async {
    await t.runAsync(() async {
      final files = <String, Uint8List?>{'a.png': null};
      final c = make(files);
      expect(await c.request('a.png', 2, 2), isNull);
      files['a.png'] = _png(2, 2);
      expect(await c.request('a.png', 2, 2), isNull);
      c.clear();
      expect(await c.request('a.png', 2, 2), isNotNull);
      expect(codes(), hasLength(1));
      c.dispose();
    });
  });

  testWidgets('dispose durante a decodificação do gancho: imagem tardia '
      'liberada, sem diagnóstico', (t) async {
    await t.runAsync(() async {
      final gate = Completer<ui.Image?>();
      final hook = _Hook(() => gate.future);
      final c = make(
        {'a.avif': Uint8List(8)},
        decoder: hook,
        types: {'a.avif': 'image/avif'},
      );
      final f = c.request('a.avif', 3, 3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(hook.calls, 1);
      c.dispose();
      final img = await _fakeImage(3, 3);
      gate.complete(img);
      expect(await f, isNull);
      expect(img.debugDisposed, isTrue);
      expect(codes(), isEmpty);
    });
  });

  testWidgets('bytes corrompidos pedidos 2 vezes: null e 1 diagnóstico', (
    t,
  ) async {
    await t.runAsync(() async {
      final c = make({'a.png': Uint8List.fromList(List.filled(40, 7))});
      expect(await c.request('a.png', 4, 4), isNull);
      expect(await c.request('a.png', 4, 4), isNull);
      expect(codes(), [DiagnosticCodes.layoutImageUnreadable]);
      c.dispose();
    });
  });

  testWidgets('recurso ausente ou read que lança: null e 1 diagnóstico por '
      'caminho', (t) async {
    await t.runAsync(() async {
      final c = DecodedImageCache(
        read: (p) async => p == 'x' ? null : throw StateError('io'),
        sink: sink,
      );
      expect(await c.request('x', 4, 4), isNull);
      expect(await c.request('y', 4, 4), isNull);
      expect(await c.request('y', 4, 4), isNull);
      expect(codes(), hasLength(2));
      c.dispose();
    });
  });

  testWidgets('teto de 10 MB e 3 imagens de 4 MB: a primeira é despejada', (
    t,
  ) async {
    await t.runAsync(() async {
      const cap = 10 * 1024 * 1024;
      final c = make({
        'a.png': _png(1024, 1024),
        'b.png': _png(1024, 1024),
        'c.png': _png(1024, 1024),
      }, maxBytes: cap);
      final a = await c.request('a.png', 1024, 1024);
      await c.request('b.png', 1024, 1024);
      expect(c.bytes, 8 * 1024 * 1024);
      await c.request('c.png', 1024, 1024);
      expect(c.bytes, lessThanOrEqualTo(cap));
      expect(c.lookup('a.png', 1024, 1024), isNull);
      expect(c.lookup('b.png', 1024, 1024), isNotNull);
      expect(c.lookup('c.png', 1024, 1024), isNotNull);
      expect(a!.debugDisposed, isTrue);
      c.dispose();
    });
  });

  testWidgets('lookup renova o uso (LRU)', (t) async {
    await t.runAsync(() async {
      final c = make({
        'a.png': _png(1024, 1024),
        'b.png': _png(1024, 1024),
        'c.png': _png(1024, 1024),
      }, maxBytes: 10 * 1024 * 1024);
      await c.request('a.png', 1024, 1024);
      await c.request('b.png', 1024, 1024);
      c.lookup('a.png', 1024, 1024);
      await c.request('c.png', 1024, 1024);
      expect(c.lookup('a.png', 1024, 1024), isNotNull);
      expect(c.lookup('b.png', 1024, 1024), isNull);
      c.dispose();
    });
  });

  testWidgets('dois request simultâneos da mesma chave leem 1 vez', (t) async {
    await t.runAsync(() async {
      var reads = 0;
      final c = make({'a.png': _png(2, 2)}, onRead: (_) => reads++);
      final f1 = c.request('a.png', 2, 2);
      final f2 = c.request('a.png', 2, 2);
      expect(identical(f1, f2), isTrue);
      expect(identical(await f1, await f2), isTrue);
      expect(reads, 1);
      c.dispose();
    });
  });

  testWidgets('SVG: null, 1 layout.unsupported, sem ler nem decodificar', (
    t,
  ) async {
    await t.runAsync(() async {
      var reads = 0;
      final c = make(
        {'a.svg': Uint8List(4)},
        onRead: (_) => reads++,
        types: {'a.svg': 'image/svg+xml'},
      );
      expect(await c.request('a.svg', 4, 4), isNull);
      expect(await c.request('a.svg', 8, 8), isNull);
      expect(codes(), [DiagnosticCodes.layoutUnsupported]);
      expect(reads, 0);
      c.dispose();
    });
  });

  testWidgets('pedido de 10000x10000 fica com lado <= 4096', (t) async {
    await t.runAsync(() async {
      // Cobre o teto de bytes: o pedido é reduzido para caber em `cap`.
      const cap = 4 * 1024 * 1024;
      final c = make({'a.png': _png(2, 2)}, maxBytes: cap);
      final img = await c.request('a.png', 10000, 10000);
      expect(img, isNotNull);
      expect(img!.width, lessThanOrEqualTo(kMaxDecodeSide));
      expect(img.height, lessThanOrEqualTo(kMaxDecodeSide));
      expect(c.bytes, lessThanOrEqualTo(cap));
      expect(identical(c.lookup('a.png', 10000, 10000), img), isTrue);
      c.dispose();
    });
  });

  testWidgets('pedido que não cabe no teto é reduzido para caber', (t) async {
    await t.runAsync(() async {
      final c = make({'a.png': _png(2, 2)}, maxBytes: 1024);
      final img = await c.request('a.png', 100, 50);
      expect(img, isNotNull);
      expect(c.bytes, lessThanOrEqualTo(1024));
      expect(img!.width / img.height, closeTo(2, 0.3));
      c.dispose();
    });
  });

  testWidgets('dispose com pedido em andamento: resultado tardio descartado', (
    t,
  ) async {
    await t.runAsync(() async {
      final gate = Completer<Uint8List?>();
      final c = DecodedImageCache(read: (_) => gate.future, sink: sink);
      final f = c.request('a.png', 2, 2);
      c.dispose();
      gate.complete(_png(2, 2));
      expect(await f, isNull);
      expect(c.bytes, 0);
      expect(codes(), isEmpty);
      expect(await c.request('a.png', 2, 2), isNull);
    });
  });

  testWidgets('arrivals emite o caminho; clear descarta tudo', (t) async {
    await t.runAsync(() async {
      final c = make({'a.png': _png(2, 2)});
      final seen = <String>[];
      final sub = c.arrivals.listen(seen.add);
      final img = await c.request('a.png', 2, 2);
      await Future<void>.delayed(Duration.zero);
      expect(seen, ['a.png']);
      c.clear();
      expect(c.bytes, 0);
      expect(img!.debugDisposed, isTrue);
      expect(c.lookup('a.png', 2, 2), isNull);
      await sub.cancel();
      c.dispose();
    });
  });
}
