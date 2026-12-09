import 'package:meta/meta.dart';

/// An item of the OPF manifest.
@immutable
final class ManifestItem {
  /// Creates a manifest item.
  ManifestItem({
    required this.id,
    required this.path,
    required this.mediaType,
    Set<String> properties = const {},
    this.fallbackId,
  }) : properties = Set.unmodifiable(properties);

  /// The unique identifier within the manifest.
  final String id;

  /// The resolved path of the resource inside the zip.
  final String path;

  /// The declared media type.
  final String mediaType;

  /// The `properties`, such as `nav`, `cover-image` or `scripted`.
  final Set<String> properties;

  /// The id of the fallback item, if any.
  final String? fallbackId;

  /// Equal when all fields are equal; [properties] is compared as a set, so
  /// order does not matter.
  @override
  bool operator ==(Object other) =>
      other is ManifestItem &&
      other.id == id &&
      other.path == path &&
      other.mediaType == mediaType &&
      other.fallbackId == fallbackId &&
      other.properties.length == properties.length &&
      other.properties.containsAll(properties);

  @override
  int get hashCode => Object.hash(
    id,
    path,
    mediaType,
    fallbackId,
    Object.hashAllUnordered(properties),
  );

  @override
  String toString() =>
      'ManifestItem(id: $id, path: $path, mediaType: $mediaType, '
      'properties: $properties, fallbackId: $fallbackId)';
}
