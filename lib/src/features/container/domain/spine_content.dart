import 'dart:typed_data';

import 'models/manifest.dart';
import 'models/spine.dart';

/// Media types of the documents a spine item can be read as.
const Set<String> _documentTypes = {
  'application/xhtml+xml',
  'text/html',
  'image/svg+xml',
  // OEB 1.x (antecessor do EPUB 2), ainda declarado em livros antigos.
  'text/x-oeb1-document',
};

/// Media types (with the common aliases) of the images that a spine item
/// with no document in its fallback chain shows as a page with just the
/// image (#34).
const Set<String> _imageTypes = {
  'image/jpeg',
  'image/jpg',
  'image/pjpeg',
  'image/png',
  'image/x-png',
  'image/gif',
  'image/webp',
};

/// [mediaType] in lowercase, without parameters or surrounding spaces.
String normalizeMediaType(String mediaType) {
  final semicolon = mediaType.indexOf(';');
  final type = semicolon < 0 ? mediaType : mediaType.substring(0, semicolon);
  return type.trim().toLowerCase();
}

/// What a spine item shows: the manifest [item] read as the chapter and
/// whether it is an [image] (a document is made around it).
typedef SpineContent = ({ManifestItem item, bool image});

/// What the spine [item] shows: the item itself when it is a document;
/// otherwise the first document of its fallback chain in [manifest]
/// (EPUB 3.3 "Manifest fallbacks"), or, with none, the first image of the
/// chain; `null` when the chain has neither. A cycle or a `fallback` to an
/// id missing from [manifest] ends the chain.
SpineContent? spineContentOf(
  ManifestItem item,
  Map<String, ManifestItem> manifest,
) {
  // O caso comum, sem percorrer a cadeia.
  if (_documentTypes.contains(normalizeMediaType(item.mediaType))) {
    return (item: item, image: false);
  }
  final seen = <String>{};
  ManifestItem? image;
  for (
    ManifestItem? i = item;
    i != null && seen.add(i.id);
    i = i.fallbackId == null ? null : manifest[i.fallbackId]
  ) {
    final type = normalizeMediaType(i.mediaType);
    if (_documentTypes.contains(type)) return (item: i, image: false);
    if (image == null && _imageTypes.contains(type)) image = i;
  }
  return image == null ? null : (item: image, image: true);
}

/// The spine index of each path that leads to a spine item: the path of
/// the item itself and, for a path outside the spine, the item that reads
/// it as its fallback document (the first one, in spine order).
Map<String, int> spineIndexByPath(
  List<SpineItem> spine,
  Map<String, ManifestItem> manifest,
) {
  final out = <String, int>{};
  for (final (i, s) in spine.indexed) {
    out.putIfAbsent(s.item.path, () => i);
  }
  for (final (i, s) in spine.indexed) {
    final content = spineContentOf(s.item, manifest);
    if (content != null && !content.image) {
      out.putIfAbsent(content.item.path, () => i);
    }
  }
  return out;
}

/// Quantos bytes do início [looksLikeXhtml] examina: basta ler este
/// prefixo do recurso.
const int kXhtmlSniffLength = 1024;

/// Se os [bytes] de um item do spine sem documento na cadeia de fallback
/// (media-type errado) são XHTML/HTML e podem ser lidos como tal.
///
/// Sim quando, depois do BOM UTF-8, de espaços, da declaração `<?xml`, de
/// comentários e do `<!DOCTYPE`, o primeiro elemento é `<html`; ou quando
/// [path] termina em `.xhtml`, `.html` ou `.htm` e o conteúdo começa por
/// `<`. Nos dois casos, um byte NUL no trecho examinado recusa: imagem,
/// PDF e binário nunca passam. Só ASCII é examinado (UTF-16 fica de fora).
bool looksLikeXhtml(Uint8List bytes, String path) {
  final end = bytes.length < kXhtmlSniffLength
      ? bytes.length
      : kXhtmlSniffLength;
  for (var i = 0; i < end; i++) {
    if (bytes[i] == 0) return false;
  }
  var i = 0;
  if (end >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    i = 3;
  }
  i = _skipSpace(bytes, i, end);
  if (i >= end || bytes[i] != 0x3C /* < */ ) return false;
  final lower = path.toLowerCase();
  if (lower.endsWith('.xhtml') ||
      lower.endsWith('.html') ||
      lower.endsWith('.htm')) {
    return true;
  }
  // Prólogo: declaração, instruções, comentários e doctype, em qualquer
  // ordem, até o primeiro elemento.
  while (i < end && bytes[i] == 0x3C) {
    final next = i + 1 < end ? bytes[i + 1] : 0;
    final String close;
    if (next == 0x3F /* ? */ ) {
      close = '?>';
    } else if (next == 0x21 /* ! */ ) {
      close = _startsWith(bytes, i, end, '<!--') ? '-->' : '>';
    } else {
      break;
    }
    final at = _indexOf(bytes, close, i + 2, end);
    if (at < 0) return false;
    i = _skipSpace(bytes, at + close.length, end);
  }
  if (!_startsWithIgnoreCase(bytes, i, end, '<html')) return false;
  final after = i + 5 < end ? bytes[i + 5] : -1;
  return after == 0x3E /* > */ || after == 0x2F /* / */ || _isSpace(after);
}

bool _isSpace(int b) =>
    b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C;

int _skipSpace(Uint8List bytes, int i, int end) {
  while (i < end && _isSpace(bytes[i])) {
    i++;
  }
  return i;
}

bool _startsWith(Uint8List bytes, int i, int end, String s) {
  if (i + s.length > end) return false;
  for (var k = 0; k < s.length; k++) {
    if (bytes[i + k] != s.codeUnitAt(k)) return false;
  }
  return true;
}

bool _startsWithIgnoreCase(Uint8List bytes, int i, int end, String s) {
  if (i + s.length > end) return false;
  for (var k = 0; k < s.length; k++) {
    final b = bytes[i + k];
    final lower = b >= 0x41 && b <= 0x5A ? b + 0x20 : b;
    if (lower != s.codeUnitAt(k)) return false;
  }
  return true;
}

int _indexOf(Uint8List bytes, String s, int from, int end) {
  for (var i = from; i + s.length <= end; i++) {
    if (_startsWith(bytes, i, end, s)) return i;
  }
  return -1;
}

/// O media-type com que ler um item aceito por [looksLikeXhtml]: `text/html`
/// para `.html`/`.htm` sem declaração `<?xml` (as regras de HTML do modo
/// tolerante: vazios, `<br>`), senão `application/xhtml+xml`.
String sniffedMediaType(Uint8List prefix, String path) {
  final lower = path.toLowerCase();
  if (!lower.endsWith('.html') && !lower.endsWith('.htm')) {
    return 'application/xhtml+xml';
  }
  final end = prefix.length;
  var i = 0;
  if (end >= 3 && prefix[0] == 0xEF && prefix[1] == 0xBB && prefix[2] == 0xBF) {
    i = 3;
  }
  i = _skipSpace(prefix, i, end);
  return _startsWith(prefix, i, end, '<?xml')
      ? 'application/xhtml+xml'
      : 'text/html';
}
