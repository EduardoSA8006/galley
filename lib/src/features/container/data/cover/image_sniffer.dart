import 'dart:convert';
import 'dart:typed_data';

/// Formato de imagem reconhecido pelos bytes, com as dimensões do cabeçalho
/// quando é possível lê-las sem decodificar.
final class SniffedImage {
  /// Cria o resultado do [sniffImage].
  const SniffedImage({
    required this.mediaType,
    this.width,
    this.height,
    this.isRaster = true,
    this.hasAlpha = false,
  });

  /// Media type farejado (`image/jpeg`, `image/png`, `image/svg+xml`...).
  final String mediaType;

  /// Largura em pixels; `null` se o cabeçalho estiver truncado ou o formato
  /// não for lido (AVIF/HEIC, SVG).
  final int? width;

  /// Altura em pixels; `null` nas mesmas condições de [width].
  final int? height;

  /// `false` só para SVG.
  final bool isRaster;

  /// PNG com tipo de cor 4 ou 6, ou com chunk `tRNS`.
  final bool hasAlpha;
}

/// Reconhece o formato de [bytes] pela assinatura (§9.2 do spec): JPEG, PNG,
/// GIF, WebP, BMP, AVIF/HEIC e SVG.
///
/// Devolve `null` se os bytes não forem imagem ou terminarem antes da
/// assinatura. Bytes truncados depois da assinatura dão o tipo com
/// dimensões `null`.
SniffedImage? sniffImage(Uint8List bytes) {
  final b = ByteData.sublistView(bytes);
  final n = bytes.length;

  bool at(int offset, List<int> sig) {
    if (offset + sig.length > n) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[offset + i] != sig[i]) return false;
    }
    return true;
  }

  if (at(0, const [0xFF, 0xD8, 0xFF])) return _jpeg(bytes, b);
  if (at(0, const [0x89, 0x50, 0x4E, 0x47])) return _png(bytes, b);
  if (at(0, const [0x47, 0x49, 0x46, 0x38])) {
    // GIF8: Logical Screen Descriptor logo depois dos 6 bytes de versão.
    return n >= 10
        ? SniffedImage(
            mediaType: 'image/gif',
            width: b.getUint16(6, Endian.little),
            height: b.getUint16(8, Endian.little),
          )
        : const SniffedImage(mediaType: 'image/gif');
  }
  if (at(0, _riffTag) && at(8, _webpTag)) return _webp(bytes, b);
  if (at(0, const [0x42, 0x4D])) return _bmp(b);
  if (at(4, _ftypTag)) {
    final type = _isoBrand(bytes, b);
    if (type != null) return SniffedImage(mediaType: type);
  }
  if (_isSvg(bytes)) {
    return const SniffedImage(mediaType: 'image/svg+xml', isRaster: false);
  }
  return null;
}

final List<int> _riffTag = ascii.encode('RIFF');
final List<int> _webpTag = ascii.encode('WEBP');
final List<int> _ftypTag = ascii.encode('ftyp');

SniffedImage _jpeg(Uint8List bytes, ByteData b) {
  const type = 'image/jpeg';
  final n = bytes.length;
  var i = 2;
  while (i + 1 < n) {
    if (bytes[i] != 0xFF) return const SniffedImage(mediaType: type);
    final marker = bytes[i + 1];
    if (marker == 0xFF) {
      i++; // byte de preenchimento
      continue;
    }
    // Marcadores sem comprimento: TEM, RSTn e SOI.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
      i += 2;
      continue;
    }
    // Fim da imagem ou início dos dados comprimidos: não houve SOF.
    if (marker == 0xD9 || marker == 0xDA) break;
    if (i + 4 > n) break;
    final length = b.getUint16(i + 2);
    if (length < 2) break;
    final isSof =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      // Comprimento(2), precisão(1), altura(2), largura(2).
      if (i + 9 > n) break;
      return SniffedImage(
        mediaType: type,
        height: b.getUint16(i + 5),
        width: b.getUint16(i + 7),
      );
    }
    i += 2 + length;
  }
  return const SniffedImage(mediaType: type);
}

SniffedImage _png(Uint8List bytes, ByteData b) {
  const type = 'image/png';
  final n = bytes.length;
  // Assinatura(8) + comprimento(4) + "IHDR"(4) + largura, altura, profundidade,
  // tipo de cor.
  if (n < 26 ||
      ascii.decode(bytes.sublist(12, 16), allowInvalid: true) != 'IHDR') {
    return const SniffedImage(mediaType: type);
  }
  final colorType = bytes[25];
  var alpha = colorType == 4 || colorType == 6;
  // O tRNS vem antes do IDAT; percorre os chunks até lá.
  var i = 8;
  while (!alpha && i + 8 <= n) {
    final chunk = ascii.decode(bytes.sublist(i + 4, i + 8), allowInvalid: true);
    if (chunk == 'tRNS') alpha = true;
    if (chunk == 'IDAT' || chunk == 'IEND') break;
    i += 12 + b.getUint32(i);
  }
  return SniffedImage(
    mediaType: type,
    width: b.getUint32(16),
    height: b.getUint32(20),
    hasAlpha: alpha,
  );
}

SniffedImage _webp(Uint8List bytes, ByteData b) {
  const type = 'image/webp';
  final n = bytes.length;
  if (n < 20) return const SniffedImage(mediaType: type);
  final chunk = ascii.decode(bytes.sublist(12, 16), allowInvalid: true);
  const data = 20;
  switch (chunk) {
    case 'VP8 ':
      // Frame tag(3) + código de início 9D 01 2A(3) + largura/altura em 14 bits.
      if (n < data + 10) break;
      return SniffedImage(
        mediaType: type,
        width: b.getUint16(data + 6, Endian.little) & 0x3FFF,
        height: b.getUint16(data + 8, Endian.little) & 0x3FFF,
      );
    case 'VP8L':
      // Assinatura 0x2F e depois largura-1 e altura-1 em 14 bits cada.
      if (n < data + 5 || bytes[data] != 0x2F) break;
      final bits = b.getUint32(data + 1, Endian.little);
      return SniffedImage(
        mediaType: type,
        width: (bits & 0x3FFF) + 1,
        height: ((bits >> 14) & 0x3FFF) + 1,
      );
    case 'VP8X':
      // Flags(1) + reservado(3) + largura-1 e altura-1 em 24 bits.
      if (n < data + 10) break;
      int u24(int o) => bytes[o] | (bytes[o + 1] << 8) | (bytes[o + 2] << 16);
      return SniffedImage(
        mediaType: type,
        width: u24(data + 4) + 1,
        height: u24(data + 7) + 1,
      );
  }
  return const SniffedImage(mediaType: type);
}

SniffedImage _bmp(ByteData b) {
  const type = 'image/bmp';
  // Cabeçalho de arquivo(14) + tamanho do cabeçalho DIB(4).
  if (b.lengthInBytes < 18) return const SniffedImage(mediaType: type);
  final dibSize = b.getUint32(14, Endian.little);
  if (dibSize == 12) {
    // BITMAPCOREHEADER: largura e altura em 16 bits.
    if (b.lengthInBytes < 22) return const SniffedImage(mediaType: type);
    return SniffedImage(
      mediaType: type,
      width: b.getUint16(18, Endian.little),
      height: b.getUint16(20, Endian.little),
    );
  }
  if (b.lengthInBytes < 26) return const SniffedImage(mediaType: type);
  return SniffedImage(
    mediaType: type,
    width: b.getInt32(18, Endian.little).abs(),
    // Altura negativa = linhas de cima para baixo.
    height: b.getInt32(22, Endian.little).abs(),
  );
}

/// `image/avif` ou `image/heic` pela marca principal ou compatível da caixa
/// `ftyp`; `null` para outros ISO-BMFF (vídeo MP4...).
String? _isoBrand(Uint8List bytes, ByteData b) {
  final n = bytes.length;
  if (n < 12) return null;
  final boxEnd = b.getUint32(0).clamp(12, n);
  final brands = <String>[
    ascii.decode(bytes.sublist(8, 12), allowInvalid: true),
    // Pula a versão menor (4 bytes) depois da marca principal.
    for (var i = 16; i + 4 <= boxEnd; i += 4)
      ascii.decode(bytes.sublist(i, i + 4), allowInvalid: true),
  ];
  if (brands.any((x) => x == 'avif' || x == 'avis')) return 'image/avif';
  if (brands.any((x) => x == 'heic' || x == 'heix' || x == 'mif1')) {
    return 'image/heic';
  }
  return null;
}

/// Janela onde o `<svg` precisa aparecer depois de prólogo, comentário ou
/// DOCTYPE.
const int _svgWindow = 1024;

/// Elemento raiz `svg`, com ou sem prefixo de namespace (`svg:svg`).
final RegExp _svgRoot = RegExp(r'^<(?:[A-Za-z_][\w.-]*:)?svg[\s/>]');
final RegExp _leadingBlank = RegExp(r'^[ \t\r\n]+');

/// SVG só se o primeiro elemento, depois de BOM, brancos, declaração XML,
/// instruções de processamento, comentários e DOCTYPE, for `<svg`. Um XHTML
/// com `<svg>` dentro do `body` não passa.
bool _isSvg(Uint8List bytes) {
  var start = 0;
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    start = 3;
  }
  final end = bytes.length < start + _svgWindow
      ? bytes.length
      : start + _svgWindow;
  var head = latin1.decode(bytes.sublist(start, end));
  while (true) {
    head = head.replaceFirst(_leadingBlank, '');
    final int close;
    if (head.startsWith('<?')) {
      close = _endOf(head, '?>');
    } else if (head.startsWith('<!--')) {
      close = _endOf(head, '-->');
    } else if (head.length >= 9 &&
        head.substring(0, 9).toUpperCase() == '<!DOCTYPE') {
      close = _doctypeEnd(head);
    } else {
      return _svgRoot.hasMatch(head);
    }
    if (close < 0) return false;
    head = head.substring(close);
  }
}

/// Posição logo depois de [terminator], ou -1 se não estiver na janela.
int _endOf(String s, String terminator) {
  final i = s.indexOf(terminator, 2);
  return i < 0 ? -1 : i + terminator.length;
}

/// Fim do DOCTYPE, pulando o subconjunto interno `[...]` se houver.
int _doctypeEnd(String s) {
  final gt = s.indexOf('>');
  final bracket = s.indexOf('[');
  if (bracket < 0 || (gt >= 0 && gt < bracket)) return gt < 0 ? -1 : gt + 1;
  final closeBracket = s.indexOf(']', bracket);
  if (closeBracket < 0) return -1;
  final end = s.indexOf('>', closeBracket);
  return end < 0 ? -1 : end + 1;
}
