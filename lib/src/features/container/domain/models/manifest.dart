import 'package:meta/meta.dart';

/// Item do manifest do OPF.
@immutable
final class ManifestItem {
  /// Cria um item do manifest.
  ManifestItem({
    required this.id,
    required this.path,
    required this.mediaType,
    Set<String> properties = const {},
    this.fallbackId,
  }) : properties = Set.unmodifiable(properties);

  /// Identificador único no manifest.
  final String id;

  /// Caminho do recurso no zip, já resolvido.
  final String path;

  /// Tipo de mídia declarado.
  final String mediaType;

  /// Propriedades (`properties`), como `nav`, `cover-image`, `scripted`.
  final Set<String> properties;

  /// Id do item de fallback, se houver.
  final String? fallbackId;

  /// Igual quando todos os campos são iguais; [properties] comparado como
  /// conjunto (a ordem não conta).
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
