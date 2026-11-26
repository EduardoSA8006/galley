import 'dart:typed_data';

import '../../document/data/parse_document.dart';
import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import '../domain/image_size.dart';

export '../domain/image_size.dart';

/// Máximo lido de qualquer formato (exceto JPEG).
const int _maxHeaderBytes = 64 * 1024;

/// Máximo varrido num JPEG em busca do SOF.
const int _maxJpegBytes = 1024 * 1024;

/// Lê as dimensões de [bytes] pelo cabeçalho, sem decodificar a imagem.
///
/// Formatos: PNG, JPEG (com orientação EXIF 5–8 trocando largura e altura),
/// GIF, WebP (`VP8 `, `VP8L`, `VP8X`), BMP e SVG. O formato vem dos bytes;
/// [mediaType] só desempata texto que parece SVG. Conteúdo desconhecido,
/// corrompido, truncado, ou que é um documento (ex.: XHTML) e não uma
/// imagem, devolve `null`. Nunca lança. Lê no máximo 64 KiB (JPEG: 1 MiB),
/// sem recursão e com laços limitados pelo tamanho lido.
ImageSize? readImageSize(Uint8List bytes, {String? mediaType}) {
  try {
    final n = bytes.length;
    if (n < 2) return null;
    if (_isPng(bytes)) return _png(bytes);
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) return _jpeg(bytes);
    if (_startsWith(bytes, 'GIF8')) return _gif(bytes);
    if (_startsWith(bytes, 'RIFF') && _at(bytes, 8, 'WEBP')) {
      return _webp(bytes);
    }
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return _bmp(bytes);
    final head = n > _maxHeaderBytes
        ? Uint8List.sublistView(bytes, 0, _maxHeaderBytes)
        : bytes;
    final svgType = mediaType != null && mediaType.contains('svg');
    if (svgType || _containsSvgTag(head)) return _svg(head);
    return null;
  } on Object {
    return null;
  }
}

/// Dimensões de cada caminho de [paths] (chamado ao carregar o capítulo).
///
/// Recurso ausente, ilegível, que não é imagem (ex.: um documento XHTML com
/// `<svg>` embutido, cujo "caminho" é o próprio XHTML) ou cuja leitura
/// lança vira `null` na chave; nunca lança.
Future<Map<String, ImageSize?>> resolveImageSizes(
  Iterable<String> paths,
  ResourceBytes read,
) async {
  final result = <String, ImageSize?>{};
  for (final path in paths) {
    if (result.containsKey(path)) continue;
    try {
      final bytes = await read(path);
      result[path] = bytes == null ? null : readImageSize(bytes);
    } on Object {
      result[path] = null;
    }
  }
  return result;
}

// ---------------------------------------------------------------- utilidades

bool _startsWith(Uint8List b, String s) => _at(b, 0, s);

bool _at(Uint8List b, int offset, String s) {
  if (b.length < offset + s.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (b[offset + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

int _u16be(Uint8List b, int o) => (b[o] << 8) | b[o + 1];
int _u16le(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
int _u32be(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
int _u24le(Uint8List b, int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16);
int _i32le(Uint8List b, int o) =>
    ByteData.sublistView(b).getInt32(o, Endian.little);

ImageSize? _make(int w, int h) =>
    w > 0 && h > 0 ? ImageSize(w.toDouble(), h.toDouble()) : null;

// ----------------------------------------------------------------------- PNG

bool _isPng(Uint8List b) =>
    b.length >= 8 &&
    b[0] == 0x89 &&
    b[1] == 0x50 &&
    b[2] == 0x4E &&
    b[3] == 0x47 &&
    b[4] == 0x0D &&
    b[5] == 0x0A &&
    b[6] == 0x1A &&
    b[7] == 0x0A;

ImageSize? _png(Uint8List b) {
  if (b.length < 24 || !_at(b, 12, 'IHDR')) return null;
  return _make(_u32be(b, 16), _u32be(b, 20));
}

// ---------------------------------------------------------------------- JPEG

ImageSize? _jpeg(Uint8List b) {
  final end = b.length < _maxJpegBytes ? b.length : _maxJpegBytes;
  var orientation = 1;
  var i = 2;
  while (i + 4 <= end) {
    if (b[i] != 0xFF) {
      i++; // lixo entre segmentos: ressincroniza (avança sempre)
      continue;
    }
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++; // preenchimento
      continue;
    }
    if (marker == 0x00 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD8)) {
      i += 2; // sem comprimento
      continue;
    }
    if (marker == 0xD9) return null; // EOI antes de qualquer SOF
    final length = _u16be(b, i + 2);
    if (length < 2) return null;
    final isSof =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      if (i + 9 > end) return null;
      var h = _u16be(b, i + 5);
      var w = _u16be(b, i + 7);
      if (orientation >= 5 && orientation <= 8) {
        final t = w;
        w = h;
        h = t;
      }
      return _make(w, h);
    }
    if (marker == 0xE1) {
      final segEnd = i + 2 + length;
      final o = _exifOrientation(b, i + 4, segEnd < end ? segEnd : end);
      if (o != null) orientation = o;
    }
    i += 2 + length;
  }
  return null;
}

/// Orientação EXIF (1–8) do APP1 em `[start, end)`, ou `null`.
int? _exifOrientation(Uint8List b, int start, int end) {
  if (end - start < 14 || !_at(b, start, 'Exif\u0000\u0000')) return null;
  final tiff = start + 6;
  final Endian endian;
  if (b[tiff] == 0x49 && b[tiff + 1] == 0x49) {
    endian = Endian.little;
  } else if (b[tiff] == 0x4D && b[tiff + 1] == 0x4D) {
    endian = Endian.big;
  } else {
    return null;
  }
  final data = ByteData.sublistView(b, 0, end);
  final ifd = tiff + data.getUint32(tiff + 4, endian);
  if (ifd < tiff || ifd + 2 > end) return null;
  final count = data.getUint16(ifd, endian);
  for (var e = 0; e < count; e++) {
    final entry = ifd + 2 + e * 12;
    if (entry + 12 > end) return null;
    if (data.getUint16(entry, endian) == 0x0112) {
      final v = data.getUint16(entry + 8, endian);
      return v >= 1 && v <= 8 ? v : null;
    }
  }
  return null;
}

// ----------------------------------------------------------------------- GIF

ImageSize? _gif(Uint8List b) {
  if (b.length < 10) return null;
  return _make(_u16le(b, 6), _u16le(b, 8));
}

// ---------------------------------------------------------------------- WebP

ImageSize? _webp(Uint8List b) {
  if (b.length < 16) return null;
  if (_at(b, 12, 'VP8 ')) {
    if (b.length < 30 || b[23] != 0x9D || b[24] != 0x01 || b[25] != 0x2A) {
      return null;
    }
    return _make(_u16le(b, 26) & 0x3FFF, _u16le(b, 28) & 0x3FFF);
  }
  if (_at(b, 12, 'VP8L')) {
    if (b.length < 25 || b[20] != 0x2F) return null;
    final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
    return _make((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1);
  }
  if (_at(b, 12, 'VP8X')) {
    if (b.length < 30) return null;
    return _make(_u24le(b, 24) + 1, _u24le(b, 27) + 1);
  }
  return null;
}

// ----------------------------------------------------------------------- BMP

ImageSize? _bmp(Uint8List b) {
  if (b.length < 22) return null;
  final dib = _i32le(b, 14);
  if (dib == 12) return _make(_u16le(b, 18), _u16le(b, 20));
  if (dib < 40 || b.length < 26) return null;
  final h = _i32le(b, 22);
  return _make(_i32le(b, 18), h < 0 ? -h : h);
}

// ----------------------------------------------------------------------- SVG

bool _containsSvgTag(Uint8List head) {
  final end = head.length - 4;
  for (var i = 0; i <= end; i++) {
    if (head[i] == 0x3C && // "<svg"
        head[i + 1] == 0x73 &&
        head[i + 2] == 0x76 &&
        head[i + 3] == 0x67) {
      return true;
    }
  }
  return false;
}

ImageSize? _svg(Uint8List head) {
  final doc = parseDocumentBytes(
    head,
    path: 'image.svg',
    mediaType: 'image/svg+xml',
  );
  final tree = doc.tree;
  int? found;
  for (final c in tree.childrenOf(tree.documentNode)) {
    if (tree.kindOf(c) == NodeKind.element) {
      found = c;
      break;
    }
  }
  // Raiz que não é <svg> (ex.: XHTML com <svg> embutido): não é imagem.
  if (found == null || tree.localNameOf(found) != 'svg') return null;
  final root = found;
  if (tree.namespaceOf(root) != Namespaces.svg) return null;
  String? attr(String name) => tree.attribute(root, Namespaces.none, name);

  final vb = _viewBox(attr('viewBox'));
  var w = _length(attr('width'));
  var h = _length(attr('height'));
  if (vb != null) {
    if (w == null && h == null) {
      w = vb.$1;
      h = vb.$2;
    } else if (w == null) {
      w = h! * vb.$1 / vb.$2;
    } else {
      h ??= w * vb.$2 / vb.$1;
    }
  }
  if (w == null || h == null || !(w > 0) || !(h > 0)) return null;
  if (!w.isFinite || !h.isFinite) return null;
  final par = attr('preserveAspectRatio')?.trim();
  return ImageSize(
    w,
    h,
    preserveAspectRatio: par == null || par.isEmpty ? null : par,
  );
}

(double, double)? _viewBox(String? v) {
  if (v == null) return null;
  final parts = v.trim().split(RegExp(r'[\s,]+'));
  if (parts.length != 4) return null;
  final w = double.tryParse(parts[2]);
  final h = double.tryParse(parts[3]);
  if (w == null || h == null || !(w > 0) || !(h > 0)) return null;
  return (w, h);
}

final RegExp _lengthPattern = RegExp(
  r'^([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)([a-zA-Z%]*)$',
);

/// Comprimento CSS em px; `null` para ausente, `%` ou unidade desconhecida.
double? _length(String? v) {
  if (v == null) return null;
  final m = _lengthPattern.firstMatch(v.trim());
  if (m == null) return null;
  final value = double.tryParse(m.group(1)!);
  if (value == null) return null;
  final factor = switch (m.group(2)!.toLowerCase()) {
    '' || 'px' => 1.0,
    'pt' => 96 / 72,
    'pc' => 16.0,
    'em' => 16.0,
    'ex' => 8.0,
    'in' => 96.0,
    'cm' => 96 / 2.54,
    'mm' => 96 / 25.4,
    _ => null,
  };
  return factor == null ? null : value * factor;
}
