/// Images decoded at their target size, with an app hook and a cache.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/reader/domain/image_fit.dart';
import 'package:galley/src/features/style/domain/css_value.dart'
    show CssKeywords;
import 'package:meta/meta.dart';

/// Teto do cache de imagens decodificadas (bytes de `w × h × 4`); valor
/// inicial, a medir.
const int kImageCacheMaxBytes = 64 * 1024 * 1024;

/// Maior lado (px físicos) decodificado.
const int kMaxDecodeSide = 4096;

/// Tempo máximo que o gancho do app tem para decodificar; depois disso o
/// Flutter tenta e o resultado tardio do gancho é descartado.
const Duration kImageDecoderTimeout = Duration(seconds: 10);

/// An app-provided hook for image formats that Flutter cannot decode (for
/// example AVIF).
///
/// Pass an implementation as `GalleyController(imageDecoder: ...)`. It is
/// consulted before Flutter's own decoder and gets at most 10 seconds per
/// image.
abstract interface class GalleyImageDecoder {
  /// Whether this hook handles [mediaType]; only those types reach [decode].
  bool handles(String? mediaType);

  /// Decodes [bytes] at [targetWidth] x [targetHeight] physical pixels, or
  /// returns `null` to let Flutter try.
  ///
  /// The returned image becomes the cache's: it keeps it and disposes it on
  /// eviction, so the hook must not use or dispose it after returning it.
  Future<ui.Image?> decode(
    Uint8List bytes, {
    required String path,
    String? mediaType,
    required int targetWidth,
    required int targetHeight,
  });
}

class _Key {
  const _Key(this.path, this.width, this.height, this.fit);
  final String path;
  final int width;
  final int height;
  final int fit;

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other.path == path &&
      other.width == width &&
      other.height == height &&
      other.fit == fit;

  @override
  int get hashCode => Object.hash(path, width, height, fit);
}

/// Cache LRU (por bytes) de `ui.Image` decodificadas no tamanho pedido.
///
/// Dono das imagens que guarda: a despejada recebe `dispose` (continua viva
/// dentro dos `Picture` que já a desenharam). Falha de leitura ou
/// decodificação vira `null` com um `layout.imageUnreadable` por caminho; SVG
/// vira `null` com um `layout.unsupported` por caminho, sem decodificar.
final class DecodedImageCache {
  /// Cria o cache sobre [read].
  DecodedImageCache({
    required this._read,
    this._decoder,
    this._mediaTypeOf,
    DiagnosticSink? sink,
    this._maxBytes = kImageCacheMaxBytes,
    this._decoderTimeout = kImageDecoderTimeout,
    @visibleForTesting this.instantiateCodec = ui.instantiateImageCodec,
  }) : _sink = sink ?? const NullDiagnosticSink();

  final ResourceBytes _read;
  final GalleyImageDecoder? _decoder;
  final String? Function(String path)? _mediaTypeOf;
  final DiagnosticSink _sink;
  final int _maxBytes;
  final Duration _decoderTimeout;

  /// Criação do codec do Flutter; só os testes a trocam.
  @visibleForTesting
  final Future<ui.Codec> Function(
    Uint8List, {
    int? targetWidth,
    int? targetHeight,
  })
  instantiateCodec;

  // A ordem de inserção é a de uso (do menos ao mais recente).
  final LinkedHashMap<_Key, ui.Image> _images = LinkedHashMap();
  final Map<_Key, Future<ui.Image?>> _pending = {};
  final Set<String> _failed = {};
  final Set<String> _reportedUnreadable = {};
  final Set<String> _reportedUnsupported = {};
  final StreamController<String> _arrivals =
      StreamController<String>.broadcast();
  int _bytes = 0;
  bool _disposed = false;

  /// Caminho de cada imagem que entrou no cache.
  Stream<String> get arrivals => _arrivals.stream;

  /// Bytes ocupados (`w × h × 4` de cada imagem guardada).
  int get bytes => _bytes;

  _Key _key(String path, int width, int height, int fit) {
    final (w, h) = _capped(math.max(1, width), math.max(1, height));
    return _Key(path, w, h, fit);
  }

  /// Lado ≤ kMaxDecodeSide e área dentro do teto, mantendo a proporção.
  (int, int) _capped(int w, int h) {
    var scale = math.max(w, h) > kMaxDecodeSide
        ? kMaxDecodeSide / math.max(w, h)
        : 1.0;
    final maxPixels = math.max(1, _maxBytes ~/ 4);
    final area = w * h * scale * scale;
    if (area > maxPixels) scale *= math.sqrt(maxPixels / area);
    if (scale >= 1.0) return (w, h);
    return (math.max(1, (w * scale).floor()), math.max(1, (h * scale).floor()));
  }

  /// Imagem já decodificada, ou `null` (e marca como recente).
  ///
  /// A imagem é emprestada do cache: vale para uso síncrono (gravar o
  /// `Picture`); não chame `dispose` nela, o cache é o dono e a libera ao
  /// despejá-la, em [clear] ou em [dispose].
  ui.Image? lookup(
    String path,
    int width,
    int height, {
    int fit = CssKeywords.fill,
  }) {
    if (_disposed) return null;
    return _touch(_key(path, width, height, fit));
  }

  ui.Image? _touch(_Key key) {
    final image = _images.remove(key);
    if (image != null) _images[key] = image;
    return image;
  }

  /// Decodifica (ou devolve do cache) a imagem de [path] para uma caixa de
  /// [width] × [height] px físicos; `null` se não puder. Nunca lança.
  ///
  /// Com [fit] `fill` (o `object-fit`), sai do tamanho da caixa; com os
  /// outros, na proporção do arquivo e sem ampliar: o pintor a ajusta.
  ///
  /// A imagem é emprestada do cache (ver [lookup]): não chame `dispose` nela.
  Future<ui.Image?> request(
    String path,
    int width,
    int height, {
    int fit = CssKeywords.fill,
  }) {
    if (_disposed || _failed.contains(path)) return Future.value();
    final key = _key(path, width, height, fit);
    final cached = _touch(key);
    if (cached != null) return Future.value(cached);
    final inFlight = _pending[key];
    if (inFlight != null) return inFlight;
    final future = _load(key).whenComplete(() {
      // Bloco, não seta: devolver o Future removido faria a espera por si.
      _pending.remove(key);
    });
    _pending[key] = future;
    return future;
  }

  Future<ui.Image?> _load(_Key key) async {
    final path = key.path;
    try {
      final type = _mediaTypeOf?.call(path);
      if (_isSvg(path, type)) {
        _failed.add(path);
        _report(
          _reportedUnsupported,
          path,
          DiagnosticCodes.layoutUnsupported,
          DiagnosticSeverity.info,
          'SVG image is not decoded: $path',
        );
        return null;
      }
      final Uint8List? bytes;
      try {
        bytes = await _read(path);
      } on Object catch (e) {
        // E/S passageira: não marca o caminho como falho para sempre.
        return _fail(path, 'failed to read: $e', permanent: false);
      }
      if (_disposed) return null;
      if (bytes == null || bytes.isEmpty) return _fail(path, 'not found');
      ui.Image? image;
      final hook = _decoder;
      var hookHandles = false;
      if (hook != null) {
        try {
          hookHandles = hook.handles(type);
        } on Object {
          hookHandles = false;
        }
      }
      if (hook != null && hookHandles) {
        image = await _viaHook(hook, bytes, key, type);
        if (_disposed) {
          image?.dispose();
          return null;
        }
      }
      image ??= await _viaFlutter(bytes, key);
      if (image == null) return _fail(path, 'decoding failed');
      if (_sizeOf(image) > _maxBytes) {
        // Gancho que ignorou o tamanho pedido: não cabe no teto.
        image.dispose();
        return _fail(path, 'image larger than the cache limit');
      }
      if (_disposed) {
        image.dispose();
        return null;
      }
      _insert(key, image);
      return image;
    } on TimeoutException {
      // Codec lento: pode dar certo depois, não é falha determinística.
      return _fail(path, 'decoding timed out', permanent: false);
    } on Object catch (e) {
      return _fail(path, '$e');
    }
  }

  static bool _isSvg(String path, String? type) =>
      (type != null && type.contains('svg')) ||
      (type == null && path.toLowerCase().endsWith('.svg'));

  Future<ui.Image?> _viaHook(
    GalleyImageDecoder hook,
    Uint8List bytes,
    _Key key,
    String? type,
  ) async {
    final Future<ui.Image?> call;
    try {
      call = hook.decode(
        bytes,
        path: key.path,
        mediaType: type,
        targetWidth: key.width,
        targetHeight: key.height,
      );
    } on Object {
      return null;
    }
    var timedOut = false;
    try {
      // `Future<ui.Image?>.value` reabre o tipo: o gancho pode devolver um
      // `Future<ui.Image>` em tempo de execução.
      return await Future<ui.Image?>.value(call).timeout(
        _decoderTimeout,
        onTimeout: () {
          timedOut = true;
          return null;
        },
      );
    } on Object {
      return null;
    } finally {
      if (timedOut) {
        // Resultado tardio do gancho: nunca fica órfão.
        unawaited(
          call.then<void>((late) => late?.dispose(), onError: (Object _) {}),
        );
      }
    }
  }

  /// O codec no tamanho pintado pelo `object-fit` de [key], no máximo o do
  /// arquivo.
  Future<ui.Codec> _fittedCodec(Uint8List bytes, _Key key) async =>
      ui.instantiateImageCodecWithSize(
        // O codec libera o buffer.
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (width, height) {
          var (w, h) = fittedImageSize(
            key.fit,
            boxWidth: key.width.toDouble(),
            boxHeight: key.height.toDouble(),
            width: width.toDouble(),
            height: height.toDouble(),
          );
          if (w > width) (w, h) = (width.toDouble(), height.toDouble());
          final (tw, th) = _capped(
            math.max(1, w.round()),
            math.max(1, h.round()),
          );
          return ui.TargetImageSize(width: tw, height: th);
        },
      );

  /// Decodifica pelo Flutter. `null` = decodificação falhou de verdade;
  /// [TimeoutException] = prazo estourado (o resultado tardio é liberado).
  Future<ui.Image?> _viaFlutter(Uint8List bytes, _Key key) async {
    final codecFuture = key.fit == CssKeywords.fill
        ? instantiateCodec(
            bytes,
            targetWidth: key.width,
            targetHeight: key.height,
          )
        : _fittedCodec(bytes, key);
    final ui.Codec codec;
    try {
      codec = await codecFuture.timeout(_decoderTimeout);
    } on TimeoutException {
      // Codec tardio: nunca fica órfão (memória nativa).
      unawaited(
        codecFuture.then<void>((c) => c.dispose(), onError: (Object _) {}),
      );
      rethrow;
    } on Object {
      return null;
    }
    final frameFuture = codec.getNextFrame();
    try {
      final frame = await frameFuture.timeout(_decoderTimeout);
      return frame.image;
    } on TimeoutException {
      unawaited(
        frameFuture.then<void>(
          (f) => f.image.dispose(),
          onError: (Object _) {},
        ),
      );
      rethrow;
    } on Object {
      return null;
    } finally {
      codec.dispose();
    }
  }

  ui.Image? _fail(String path, String detail, {bool permanent = true}) {
    if (_disposed) return null;
    if (permanent) _failed.add(path);
    _report(
      _reportedUnreadable,
      path,
      DiagnosticCodes.layoutImageUnreadable,
      DiagnosticSeverity.warning,
      'unreadable image ($detail): $path',
    );
    return null;
  }

  void _report(
    Set<String> reported,
    String path,
    String code,
    DiagnosticSeverity severity,
    String message,
  ) {
    if (!reported.add(path)) return;
    try {
      _sink.report(
        Diagnostic(
          severity: severity,
          code: code,
          message: message,
          location: path,
        ),
      );
    } on Object {
      // Um sink defeituoso não derruba a decodificação.
    }
  }

  static int _sizeOf(ui.Image i) => i.width * i.height * 4;

  void _insert(_Key key, ui.Image image) {
    final old = _images.remove(key);
    if (old != null) {
      _bytes -= _sizeOf(old);
      old.dispose();
    }
    _images[key] = image;
    _bytes += _sizeOf(image);
    // A recém-chegada (a última) nunca é despejada: a chave já cabe no teto.
    while (_bytes > _maxBytes && _images.length > 1) {
      final oldest = _images.remove(_images.keys.first)!;
      _bytes -= _sizeOf(oldest);
      oldest.dispose();
    }
    if (!_arrivals.isClosed) _arrivals.add(key.path);
  }

  /// Descarta todas as imagens guardadas e esquece as falhas (os caminhos
  /// voltam a ser tentados; o diagnóstico continua sendo um por caminho).
  void clear() {
    for (final i in _images.values) {
      i.dispose();
    }
    _images.clear();
    _bytes = 0;
    _failed.clear();
  }

  /// Libera o cache; pedidos em andamento têm o resultado descartado.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
    unawaited(_arrivals.close());
  }
}
