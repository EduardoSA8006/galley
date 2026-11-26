/// Registro real de fontes no motor de texto do Flutter
/// (`ui.loadFontFromList`). Um dos dois únicos arquivos do Galley que
/// importam `dart:ui`; o domínio só conhece [FontLoader].
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:galley/src/features/layout/domain/font_registry.dart';

/// [FontLoader] sobre `ui.loadFontFromList`.
///
/// O motor aceita bytes inválidos em silêncio (a família só cai na fonte
/// padrão), então os bytes são conferidos antes: cabeçalho TrueType,
/// OpenType ou coleção, e o diretório de tabelas (todas dentro do arquivo,
/// com `cmap`, `head`, `hhea`, `hmtx` e contornos `glyf`/`loca` ou
/// `CFF `/`CFF2`). Qualquer falha ou exceção → `false`.
final class FlutterFontLoader implements FontLoader {
  /// Carregador sem estado.
  const FlutterFontLoader();

  @override
  Future<bool> load(String internalFamily, Uint8List bytes) async {
    try {
      if (!looksLikeLoadableFont(bytes)) return false;
      await ui.loadFontFromList(bytes, fontFamily: internalFamily);
      return true;
    } on Object {
      return false;
    }
  }
}

/// Confere se [bytes] parecem uma fonte sfnt que o motor carrega: o
/// cabeçalho ([sniffFont]) e o diretório de tabelas da fonte (da primeira,
/// numa coleção). Nunca lança.
bool looksLikeLoadableFont(Uint8List bytes) {
  switch (sniffFont(bytes)) {
    case FontBytesKind.trueType || FontBytesKind.openType:
      return _validDirectory(bytes, 0);
    case FontBytesKind.collection:
      // ttcf: versão (4), número de fontes (4), deslocamentos (4 cada).
      if (bytes.length < 16) return false;
      final count = _u32(bytes, 8);
      if (count < 1 || 12 + 4 * count > bytes.length) return false;
      return _validDirectory(bytes, _u32(bytes, 12));
    case FontBytesKind.woff || FontBytesKind.woff2 || FontBytesKind.unknown:
      return false;
  }
}

/// Teto de tabelas num diretório (as fontes reais têm algumas dezenas).
const int _maxTables = 512;

bool _validDirectory(Uint8List bytes, int offset) {
  // Diretório: tag de versão (4), numTables (2), 3 campos de busca (6) e
  // 16 bytes por tabela (tag, checksum, deslocamento, tamanho).
  if (offset < 0 || offset + 12 > bytes.length) return false;
  final version = _u32(bytes, offset);
  if (version != 0x00010000 &&
      version != 0x74727565 && // 'true'
      version != 0x4F54544F) {
    // 'OTTO'
    return false;
  }
  final count = (bytes[offset + 4] << 8) | bytes[offset + 5];
  if (count < 1 || count > _maxTables) return false;
  if (offset + 12 + 16 * count > bytes.length) return false;
  final tags = <int>{};
  for (var i = 0; i < count; i++) {
    final record = offset + 12 + 16 * i;
    final tag = _u32(bytes, record);
    final start = _u32(bytes, record + 8);
    final length = _u32(bytes, record + 12);
    if (start + length > bytes.length) return false;
    tags.add(tag);
  }
  const cmap = 0x636D6170, head = 0x68656164, hhea = 0x68686561;
  const hmtx = 0x686D7478, glyf = 0x676C7966, loca = 0x6C6F6361;
  const cff = 0x43464620, cff2 = 0x43464632;
  if (!tags.containsAll(const [cmap, head, hhea, hmtx])) return false;
  return (tags.contains(glyf) && tags.contains(loca)) ||
      tags.contains(cff) ||
      tags.contains(cff2);
}

int _u32(Uint8List b, int at) =>
    (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];
