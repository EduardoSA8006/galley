import 'package:meta/meta.dart';

import '../../../../core/diagnostics/diagnostic.dart';
import '../json/info_json.dart';
import 'epub_cover.dart';
import 'epub_metadata.dart';
import 'rendition.dart';
import 'spine.dart';

/// A cheap summary of a book, meant for a library shelf: metadata, version,
/// rendition, reading direction and the cover reference, without a table of
/// contents.
///
/// It comes from `EpubBook.readInfo`/`readInfoFromBytes` (which open and close
/// the file, tolerate DRM and are safe to run in an isolate) or from
/// `EpubBook.info` on an already open book. Every field can be sent between
/// isolates.
///
/// The JSON form ([toJson]/[EpubInfo.fromJson]) is meant for caching the
/// summary. Do not use `metadata.uniqueIdentifier` as the key of a book in
/// your storage: books often share or omit it. Use [contentFingerprint] to
/// recognize the same content across copies of the file; if you need file
/// integrity instead, key books by a hash of the `.epub` file (for example
/// SHA-256 of its bytes).
@immutable
final class EpubInfo {
  /// Creates the summary; [diagnostics] is copied into an unmodifiable list.
  EpubInfo({
    required this.metadata,
    required this.version,
    required this.rendition,
    required this.direction,
    this.cover,
    this.coverImage,
    required this.drmProtected,
    this.contentFingerprint,
    List<Diagnostic> diagnostics = const [],
  }) : diagnostics = List.unmodifiable(diagnostics);

  /// Reads the JSON produced by [toJson]. It accepts any format version from
  /// 1 (the stable v1 format) up to the current one. The cover comes back as
  /// a reference only, so [coverImage] is `null`.
  ///
  /// Throws a [FormatException] on invalid data (the documented exception to
  /// the rule that only `GalleyException` escapes the package).
  factory EpubInfo.fromJson(Map<String, Object?> json) => decodeInfo(json);

  /// The publication metadata.
  final EpubMetadata metadata;

  /// The EPUB version.
  final EpubVersion version;

  /// The rendition properties.
  final EpubRendition rendition;

  /// The page progression direction, from the `<spine>`.
  final PageProgressionDirection direction;

  /// A reference to the cover. With `withCover: true` it is the candidate
  /// actually used (`coverImage?.cover`); without it, the one resolved when
  /// the book is opened. `null` for DRM-protected books.
  final EpubCover? cover;

  /// The cover bytes, only with `withCover: true`; never part of the JSON.
  final EpubCoverImage? coverImage;

  /// Whether the book is DRM-protected: the metadata still comes from the OPF,
  /// but the cover is not read.
  final bool drmProtected;

  /// The same value as `EpubBook.contentFingerprint`: 16 lowercase hex digits
  /// that identify the content of the book (package document plus manifest
  /// resources), not the file. Repacking keeps it; changing any manifest
  /// resource or the package document changes it. Not cryptographic.
  ///
  /// `null` only when the summary was read from JSON written before this
  /// field existed.
  final String? contentFingerprint;

  /// The diagnostics collected at read time; excluded from the JSON and from
  /// `==`.
  final List<Diagnostic> diagnostics;

  /// The versioned JSON form, with `v` at the root. The format is stable (v1)
  /// and excludes [coverImage] and [diagnostics]; read it back with
  /// [EpubInfo.fromJson].
  Map<String, Object?> toJson() => encodeInfo(this);

  /// Compares the fields that go into the JSON (ignoring [coverImage] and
  /// [diagnostics]), so that `fromJson(toJson(x)) == x`.
  @override
  bool operator ==(Object other) =>
      other is EpubInfo &&
      other.metadata == metadata &&
      other.version == version &&
      other.rendition == rendition &&
      other.direction == direction &&
      other.cover == cover &&
      other.drmProtected == drmProtected &&
      other.contentFingerprint == contentFingerprint;

  @override
  int get hashCode => Object.hash(
    metadata,
    version,
    rendition,
    direction,
    cover,
    drmProtected,
    contentFingerprint,
  );

  @override
  String toString() =>
      'EpubInfo(title: ${metadata.title}, version: $version, '
      'rendition: $rendition, direction: $direction, cover: $cover, '
      'coverImage: $coverImage, drmProtected: $drmProtected, '
      'contentFingerprint: $contentFingerprint, '
      '${diagnostics.length} diagnósticos)';
}
