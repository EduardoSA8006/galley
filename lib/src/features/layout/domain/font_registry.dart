/// Registro de `@font-face` sob demanda: só as faces usadas pelo capítulo
/// são lidas e entregues a um [FontLoader]; formatos que o motor de texto
/// não carrega (WOFF, WOFF2, EOT, SVG) são rejeitados.
library;

import 'dart:typed_data';

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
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

/// Registra, por livro, as faces `@font-face` que os capítulos usam.
///
/// Cada face é resolvida uma vez (sucesso ou falha), cada par
/// (família interna, caminho) é carregado uma vez e a falha de uma família
/// vira um único `layout.fontUnusable`. Nunca lança: bytes ausentes, lixo ou
/// truncados e erros do leitor/carregador apenas descartam a fonte.
final class FontRegistry {
  /// Cria o registro de um livro; [_read] lê recursos do EPUB.
  FontRegistry(this._loader, this._read, {DiagnosticSink? sink})
    : _sink = sink ?? const NullDiagnosticSink();

  final FontLoader _loader;
  final ResourceBytes _read;
  final DiagnosticSink _sink;

  final Set<String> _loadedPaths = {};
  final Set<String> _reportedFamilies = {};
  final Map<String, Future<void>> _faces = {};

  /// Garante o registro das [faces] cuja `internalFamily` está em
  /// [usedFamilies]; as demais não são lidas.
  Future<void> ensure(
    List<FontFaceRule> faces,
    Set<String> usedFamilies,
  ) async {
    for (final face in faces) {
      if (!usedFamilies.contains(face.internalFamily)) continue;
      await (_faces[_faceKey(face)] ??= _resolve(face));
    }
  }

  static String _faceKey(FontFaceRule face) {
    final b = StringBuffer(face.internalFamily);
    for (final s in face.sources) {
      if (s is FontUrlSource) b.write('\u0000${s.path}');
    }
    return b.toString();
  }

  Future<void> _resolve(FontFaceRule face) async {
    for (final source in face.sources) {
      if (source is! FontUrlSource || !isUsableFormat(source.format)) continue;
      final pathKey = '${face.internalFamily}\u0000${source.path}';
      if (_loadedPaths.contains(pathKey)) return;
      try {
        final bytes = await _read(source.path);
        if (bytes == null || !_isLoadableKind(sniffFont(bytes))) continue;
        if (await _loader.load(face.internalFamily, bytes)) {
          _loadedPaths.add(pathKey);
          return;
        }
      } on Object {
        // Leitor ou carregador falhou: tenta a próxima fonte.
      }
    }
    if (_reportedFamilies.add(face.internalFamily)) {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.info,
          code: DiagnosticCodes.layoutFontUnusable,
          message:
              'nenhuma fonte utilizável para "${face.family}"; vale o fallback',
        ),
      );
    }
  }
}
