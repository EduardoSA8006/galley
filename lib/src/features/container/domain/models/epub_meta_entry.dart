import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';

/// The origin of an [EpubMetaEntry].
enum EpubMetaKind {
  /// `<meta property>` (EPUB 3).
  property,

  /// `<meta name content>` (EPUB 2).
  name,

  /// `<link>`.
  link,

  /// A Dublin Core element without a dedicated field.
  dublinCore,
}

/// A raw escape hatch: a `<meta>`, `<link>` or DC element without a dedicated
/// field.
@immutable
final class EpubMetaEntry {
  /// Creates an entry.
  EpubMetaEntry({
    required this.kind,
    required this.property,
    required this.value,
    this.id,
    this.refines,
    this.scheme,
    this.lang,
    Map<String, String> attributes = const {},
  }) : attributes = Map.unmodifiable(attributes);

  /// The origin of the entry.
  final EpubMetaKind kind;

  /// The `property`, `name`, the link `rel`, or the element name
  /// (`dc:source`).
  final String property;

  /// The content, the `content` attribute, or the link `href`.
  final String value;

  /// The element `id`.
  final String? id;

  /// The target id (without `#`) when the entry refines another one.
  final String? refines;

  /// The element `scheme`.
  final String? scheme;

  /// The element `xml:lang`.
  final String? lang;

  /// The remaining attributes (the link `media-type` and so on).
  final Map<String, String> attributes;

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubMetaEntry.fromJson(Map<String, Object?> json) =>
      decodeMetaEntry(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeMetaEntry(this);

  @override
  bool operator ==(Object other) =>
      other is EpubMetaEntry &&
      other.kind == kind &&
      other.property == property &&
      other.value == value &&
      other.id == id &&
      other.refines == refines &&
      other.scheme == scheme &&
      other.lang == lang &&
      deepMapEquals(other.attributes, attributes);

  @override
  int get hashCode => Object.hash(
    kind,
    property,
    value,
    id,
    refines,
    scheme,
    lang,
    deepMapHash(attributes),
  );

  @override
  String toString() =>
      'EpubMetaEntry(kind: $kind, property: $property, value: $value, '
      'id: $id, refines: $refines, scheme: $scheme, lang: $lang, '
      'attributes: $attributes)';
}
