import 'package:meta/meta.dart';

import '../json/metadata_json.dart';

/// The rendition layout.
enum RenditionLayout {
  /// Reflowable text.
  reflowable,

  /// Fixed-layout pages.
  prePaginated,
}

/// The rendition orientation.
enum RenditionOrientation {
  /// No preference.
  auto,

  /// Portrait.
  portrait,

  /// Landscape.
  landscape,
}

/// The spread behavior (double-page layouts).
enum RenditionSpread {
  /// No preference.
  auto,

  /// Never use a spread.
  none,

  /// A spread in landscape.
  landscape,

  /// A spread in any orientation.
  both,
}

/// The `rendition:*` properties of the book.
@immutable
final class EpubRendition {
  /// Creates the rendition; the defaults are reflowable, auto and auto.
  const EpubRendition({
    this.layout = RenditionLayout.reflowable,
    this.orientation = RenditionOrientation.auto,
    this.spread = RenditionSpread.auto,
  });

  /// The layout.
  final RenditionLayout layout;

  /// The orientation.
  final RenditionOrientation orientation;

  /// The spread behavior.
  final RenditionSpread spread;

  /// Reads a rendition from [json], as produced by [toJson]; a missing field
  /// takes its default.
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubRendition.fromJson(Map<String, Object?> json) =>
      decodeRendition(json);

  /// The JSON form, without a `v` key, with all three fields.
  Map<String, Object?> toJson() => encodeRendition(this);

  @override
  bool operator ==(Object other) =>
      other is EpubRendition &&
      other.layout == layout &&
      other.orientation == orientation &&
      other.spread == spread;

  @override
  int get hashCode => Object.hash(layout, orientation, spread);

  @override
  String toString() =>
      'EpubRendition(layout: $layout, orientation: $orientation, '
      'spread: $spread)';
}
