/// Registro de `@font-face` sob demanda: só as faces usadas pelo capítulo
/// são lidas e entregues a um [FontLoader]; formatos que o motor de texto
/// não carrega (WOFF, WOFF2, EOT, SVG) são rejeitados.
library;

import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/style/domain/stylesheet.dart';

/// Registra os bytes de uma fonte sob um nome de família interno.
///
/// A implementação real (com `loadFontFromList`) vem da camada de
/// plataforma; o domínio só conhece esta interface.
abstract interface class FontLoader {
  /// Registra [bytes] como [internalFamily]; `true` se a fonte foi aceita.
  Future<bool> load(String internalFamily, Uint8List bytes);
}

/// Formato de fonte reconhecido pelo cabeçalho dos bytes.
enum FontBytesKind {
  /// TrueType (`00 01 00 00` ou `true`).
  trueType,

  /// OpenType com contornos CFF (`OTTO`).
  openType,

  /// Coleção TrueType/OpenType (`ttcf`).
  collection,

  /// WOFF (`wOFF`).
  woff,

  /// WOFF2 (`wOF2`).
  woff2,

  /// Cabeçalho não reconhecido, ou bytes curtos demais.
  unknown,
}

/// Classifica [bytes] pelos quatro primeiros bytes; nunca lança.
FontBytesKind sniffFont(Uint8List bytes) {
  if (bytes.length < 4) return FontBytesKind.unknown;
  final tag = (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
  return switch (tag) {
    0x00010000 || 0x74727565 => FontBytesKind.trueType, // 00010000, 'true'
    0x4F54544F => FontBytesKind.openType, // 'OTTO'
    0x74746366 => FontBytesKind.collection, // 'ttcf'
    0x774F4646 => FontBytesKind.woff, // 'wOFF'
    0x774F4632 => FontBytesKind.woff2, // 'wOF2'
    _ => FontBytesKind.unknown,
  };
}

/// Se o `format()` declarado de uma fonte é um dos que o motor carrega.
///
/// `null` (sem `format()`) vale: quem decide é o cabeçalho dos bytes.
bool isUsableFormat(String? format) {
  if (format == null) return true;
  return switch (format.trim().toLowerCase()) {
    'truetype' ||
    'opentype' ||
    'truetype-variations' ||
    'opentype-variations' ||
    'collection' => true,
    _ => false,
  };
}

bool _isLoadableKind(FontBytesKind kind) =>
    kind == FontBytesKind.trueType ||
    kind == FontBytesKind.openType ||
    kind == FontBytesKind.collection;

/// Fontes já carregadas no motor, por (família interna, digest dos bytes).
///
/// O motor de texto nunca descarta uma fonte registrada; este cache evita
/// registrar de novo os mesmos bytes quando o livro é reaberto no processo.
final class FontLoadCache {
  /// Cria um cache vazio.
  FontLoadCache();

  /// Cache compartilhado por todo o processo.
  static final FontLoadCache process = FontLoadCache();

  final Set<String> _keys = {};

  static String _key(String family, String digest) => '$family\u0000$digest';

  /// Se (família, digest) já foi carregado.
  bool contains(String family, String digest) =>
      _keys.contains(_key(family, digest));

  /// Marca (família, digest) como carregado.
  void add(String family, String digest) => _keys.add(_key(family, digest));
}

/// Registra, por livro, as faces `@font-face` que os capítulos usam.
///
/// Cada face é resolvida uma vez (sucesso ou falha), cada par
/// (família interna, caminho) é carregado uma vez e a falha de uma família
/// vira um único `layout.fontUnusable`. Nunca lança: bytes ausentes, lixo ou
/// truncados e erros do leitor/carregador apenas descartam a fonte.
final class FontRegistry {
  /// Cria o registro de um livro; [_read] lê recursos do EPUB.
  ///
  /// Com [cache], o [digest] (hash dos bytes por caminho, calculado fora do
  /// isolate raiz) é obrigatório: é pedido antes de ler, e um par (família,
  /// digest) já carregado não é lido nem carregado de novo. Um [digest] que
  /// devolve `null` desliga o cache só para aquele caminho; se lançar, vale
  /// o tratamento de erro transitório da leitura. O digest do worker é
  /// `<crc32>-<tamanho descomprimido>` (diretório central do zip): com ele,
  /// uma fonte acima de [maxFontBytes] é recusada sem ser lida.
  FontRegistry(
    this._loader,
    this._read, {
    DiagnosticSink? sink,
    FontLoadCache? cache,
    Future<String?> Function(String path)? digest,
  }) : assert(
         cache == null || digest != null,
         'cache exige digest (o hash não é calculado aqui)',
       ),
       _sink = sink ?? const NullDiagnosticSink(),
       _cache = cache,
       _digest = digest;

  final FontLoader _loader;
  final ResourceBytes _read;
  final DiagnosticSink _sink;
  final FontLoadCache? _cache;
  final Future<String?> Function(String path)? _digest;

  /// Teto do tamanho de um arquivo de fonte (32 MiB).
  static const int maxFontBytes = 32 * 1024 * 1024;

  /// Teto de faces registradas por livro.
  static const int maxFaces = 512;

  final Set<String> _loadedPaths = {};
  final Set<String> _reportedFamilies = {};
  final Set<String> _reportedPaths = {};
  final Map<String, Future<bool>> _faces = {};
  bool _reportedFaceCap = false;

  /// Garante o registro das [faces] cuja `internalFamily` está em
  /// [usedFamilies]; as demais não são lidas.
  ///
  /// Uma [GalleyException] (ex.: livro fechado) propaga e não memoriza a
  /// face; outros erros de leitura/carga só descartam a fonte. `false` se
  /// algum deles foi transitório: a face não ficou memorizada, e um
  /// [ensure] seguinte tenta de novo.
  Future<bool> ensure(
    List<FontFaceRule> faces,
    Set<String> usedFamilies,
  ) async {
    var settled = true;
    for (final face in faces) {
      if (!usedFamilies.contains(face.internalFamily)) continue;
      final key = faceKey(face);
      var pending = _faces[key];
      if (pending == null) {
        if (_faces.length >= maxFaces) {
          if (!_reportedFaceCap) {
            _reportedFaceCap = true;
            _report('mais de $maxFaces faces @font-face; as demais ignoradas');
          }
          continue;
        }
        pending = _faces[key] = _resolve(face);
      }
      try {
        final memoize = await pending;
        if (!memoize) {
          settled = false;
          if (identical(_faces[key], pending)) _faces.remove(key);
        }
      } on Object {
        if (identical(_faces[key], pending)) _faces.remove(key);
        rethrow;
      }
    }
    return settled;
  }

  /// O tamanho descomprimido de um digest `<crc32>-<tamanho>` do worker,
  /// ou `null` se [digest] não tem essa forma.
  static int? _sizeOfDigest(String digest) {
    final dash = digest.lastIndexOf('-');
    return dash < 0 ? null : int.tryParse(digest.substring(dash + 1));
  }

  /// Identidade de [face] no livro: a família interna e os arquivos dela.
  static String faceKey(FontFaceRule face) {
    final b = StringBuffer(face.internalFamily);
    for (final s in face.sources) {
      if (s is FontUrlSource) b.write('\u0000${s.path}');
    }
    return b.toString();
  }

  void _report(String message, {String? location}) {
    _sink.report(
      Diagnostic(
        severity: DiagnosticSeverity.info,
        code: DiagnosticCodes.layoutFontUnusable,
        message: message,
        location: location,
      ),
    );
  }

  void _reportPath(String path, String why) {
    if (_reportedPaths.add(path)) {
      _report('fonte descartada: $why', location: path);
    }
  }

  /// Resolve a face; devolve `false` se houve erro transitório e a face não
  /// deve ser memorizada (nova tentativa no próximo `ensure`).
  Future<bool> _resolve(FontFaceRule face) async {
    var transient = false;
    for (final source in face.sources) {
      if (source is! FontUrlSource || !isUsableFormat(source.format)) continue;
      final pathKey = '${face.internalFamily}\u0000${source.path}';
      if (_loadedPaths.contains(pathKey)) return true;
      try {
        String? digest;
        final cache = _cache;
        if (cache != null) {
          digest = await _digest!(source.path);
          if (digest != null && cache.contains(face.internalFamily, digest)) {
            _loadedPaths.add(pathKey);
            return true;
          }
          final declared = digest == null ? null : _sizeOfDigest(digest);
          if (declared != null && declared > maxFontBytes) {
            _reportPath(source.path, 'arquivo maior que 32 MiB');
            continue;
          }
        }
        final bytes = await _read(source.path);
        if (bytes == null) continue;
        if (bytes.length > maxFontBytes) {
          _reportPath(source.path, 'arquivo maior que 32 MiB');
          continue;
        }
        if (!_isLoadableKind(sniffFont(bytes))) continue;
        if (await _loader.load(face.internalFamily, bytes)) {
          _loadedPaths.add(pathKey);
          if (digest != null) cache?.add(face.internalFamily, digest);
          return true;
        }
      } on GalleyException {
        rethrow;
      } on Object catch (e) {
        transient = true;
        _reportPath(source.path, 'erro ao ler/carregar ($e)');
      }
    }
    reportUnusable(face);
    return !transient;
  }

  /// A face [key] ([faceKey]) já foi resolvida (carregada ou descartada de
  /// vez): o [ensure] dela não lê nada. Vale entre chamadas de [ensure].
  bool isSettled(String key) => _faces.containsKey(key);

  /// Reporta (uma vez por família) que [face] não pôde ser usada.
  void reportUnusable(FontFaceRule face) {
    if (_reportedFamilies.add(face.internalFamily)) {
      _report(
        'nenhuma fonte utilizável para "${face.family}"; vale o fallback',
      );
    }
  }
}
