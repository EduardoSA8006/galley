import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../json/info_json.dart';

/// Where the cover came from: the step of the cover lookup that found it.
enum EpubCoverSource {
  /// A manifest item with the `cover-image` token in `properties`.
  coverImage,

  /// `<meta name="cover">`.
  metaCover,

  /// A `cover` reference (or the Microsoft variant) in the `guide`.
  guide,

  /// The first linear spine item is an image.
  spineImage,

  /// An image extracted from an XHTML cover page (declared, or the first
  /// linear spine item); the page is in [EpubCover.pagePath].
  coverPage,

  /// The file name or manifest item id (`cover.jpg`, `capa.png`...).
  manifestName,
}

/// How far the cover can be trusted.
enum EpubCoverConfidence {
  /// An image the book itself declares as its cover.
  declared,

  /// An image taken from a cover page the book declares.
  derived,

  /// Found heuristically (spine, spine page or file name).
  heuristic,
}

/// A reference to the cover image in the package, without its bytes.
///
/// [path] is always an image, never XHTML. To get the validated bytes, use
/// `EpubBook.readCover()`.
@immutable
final class EpubCover {
  /// Creates the reference.
  const EpubCover({
    required this.path,
    required this.mediaType,
    required this.source,
    required this.confidence,
    this.pagePath,
  });

  /// The resolved path of the image inside the zip.
  final String path;

  /// The media type declared in the manifest; for an image outside the
  /// manifest, inferred from the extension (or `application/octet-stream`).
  final String mediaType;

  /// The lookup step that found the cover.
  final EpubCoverSource source;

  /// How far the cover can be trusted.
  final EpubCoverConfidence confidence;

  /// The XHTML cover page the image came from, if any.
  final String? pagePath;

  /// Reads a reference from the JSON produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubCover.fromJson(Map<String, Object?> json) => decodeCover(json);

  /// The JSON form of the reference, without a `v` key and without bytes.
  Map<String, Object?> toJson() => encodeCover(this);

  @override
  bool operator ==(Object other) =>
      other is EpubCover &&
      other.path == path &&
      other.mediaType == mediaType &&
      other.source == source &&
      other.confidence == confidence &&
      other.pagePath == pagePath;

  @override
  int get hashCode =>
      Object.hash(path, mediaType, source, confidence, pagePath);

  @override
  String toString() =>
      'EpubCover(path: $path, mediaType: $mediaType, source: $source, '
      'confidence: $confidence, pagePath: $pagePath)';
}

/// The cover bytes, validated by sniffing the image format.
@immutable
final class EpubCoverImage {
  /// Creates the image; [bytes] is not copied, only wrapped in an
  /// unmodifiable view.
  EpubCoverImage({
    required Uint8List bytes,
    required this.mediaType,
    required this.declaredMediaType,
    this.width,
    this.height,
    required this.isRaster,
    required this.cover,
  }) : bytes = bytes.asUnmodifiableView();

  /// The image bytes as stored in the package, as an unmodifiable view:
  /// writing to it throws [UnsupportedError].
  final Uint8List bytes;

  /// The media type sniffed from the bytes; it wins over the declared one.
  final String mediaType;

  /// The declared media type ([EpubCover.mediaType]).
  final String declaredMediaType;

  /// The width in pixels, from the header; `null` if unknown (SVG, AVIF).
  final int? width;

  /// The height in pixels, from the header; `null` if unknown.
  final int? height;

  /// `false` for SVG.
  final bool isRaster;

  /// The candidate actually used, which may come after `EpubBook.cover`.
  final EpubCover cover;

  @override
  bool operator ==(Object other) =>
      other is EpubCoverImage &&
      other.mediaType == mediaType &&
      other.declaredMediaType == declaredMediaType &&
      other.width == width &&
      other.height == height &&
      other.isRaster == isRaster &&
      other.cover == cover &&
      _bytesEqual(other.bytes, bytes);

  @override
  int get hashCode => Object.hash(
    mediaType,
    declaredMediaType,
    width,
    height,
    isRaster,
    cover,
    bytes.length,
    // Só o começo: a capa pode ter megabytes e o hash não precisa de tudo.
    Object.hashAll(bytes.take(64)),
  );

  @override
  String toString() =>
      'EpubCoverImage(${bytes.length} bytes, mediaType: $mediaType, '
      'declaredMediaType: $declaredMediaType, width: $width, '
      'height: $height, isRaster: $isRaster, cover: $cover)';
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
