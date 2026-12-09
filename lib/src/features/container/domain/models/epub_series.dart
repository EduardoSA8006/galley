import 'package:meta/meta.dart';

import '../json/metadata_json.dart';

/// Tipo de uma coleção (`collection-type`).
enum EpubCollectionType {
  /// Série.
  series,

  /// Conjunto (box, antologia).
  set,

  /// Sem tipo, ou tipo desconhecido.
  unspecified,
}

/// De onde veio uma série.
enum EpubSeriesSource {
  /// `belongs-to-collection` (EPUB 3).
  epub3,

  /// `calibre:series`.
  calibre,

  /// As duas fontes, reconciliadas.
  epub3AndCalibre,

  /// Título `title-type=collection` (último recurso).
  titleCollection,
}

/// Série ou coleção reconciliada a partir das fontes cruas ([EpubRawSeries]).
@immutable
final class EpubSeries {
  /// Cria uma série.
  const EpubSeries({
    required this.name,
    this.position,
    this.positionLabel,
    this.type = EpubCollectionType.unspecified,
    required this.source,
    this.id,
    this.parentId,
  });

  /// Nome da série.
  final String name;

  /// Posição numérica (`group-position` ou `calibre:series_index`).
  final double? position;

  /// Posição como escrita ("1", "1.5", "11"), para exibir sem "1.0".
  final String? positionLabel;

  /// Tipo da coleção.
  final EpubCollectionType type;

  /// Fonte da série.
  final EpubSeriesSource source;

  /// `id` da coleção.
  final String? id;

  /// `id` da coleção que esta refina (aninhada).
  final String? parentId;

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubSeries.fromJson(Map<String, Object?> json) => decodeSeries(json);

  /// Forma JSON da vista, sem `v`; nunca entra no JSON de `EpubMetadata`.
  Map<String, Object?> toJson() => encodeSeries(this);

  @override
  bool operator ==(Object other) =>
      other is EpubSeries &&
      other.name == name &&
      other.position == position &&
      other.positionLabel == positionLabel &&
      other.type == type &&
      other.source == source &&
      other.id == id &&
      other.parentId == parentId;

  @override
  int get hashCode =>
      Object.hash(name, position, positionLabel, type, source, id, parentId);

  @override
  String toString() =>
      'EpubSeries(name: $name, position: $position, '
      'positionLabel: $positionLabel, type: $type, source: $source, '
      'id: $id, parentId: $parentId)';
}

/// Fonte crua de série, guardada no JSON; [EpubSeries] é a vista reconciliada.
@immutable
final class EpubRawSeries {
  /// Cria uma fonte crua; [source] é `epub3`, `calibre` ou `titleCollection`.
  const EpubRawSeries({
    required this.source,
    required this.name,
    this.rawType,
    this.rawPosition,
    this.id,
    this.parentId,
  });

  /// Origem (`epub3`, `calibre` ou `titleCollection`).
  final EpubSeriesSource source;

  /// Nome como escrito.
  final String name;

  /// `collection-type` como escrito.
  final String? rawType;

  /// `group-position` ou `calibre:series_index` como escritos.
  final String? rawPosition;

  /// `id` da coleção.
  final String? id;

  /// `id` da coleção que esta refina.
  final String? parentId;

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubRawSeries.fromJson(Map<String, Object?> json) =>
      decodeRawSeries(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
  Map<String, Object?> toJson() => encodeRawSeries(this);

  @override
  bool operator ==(Object other) =>
      other is EpubRawSeries &&
      other.source == source &&
      other.name == name &&
      other.rawType == rawType &&
      other.rawPosition == rawPosition &&
      other.id == id &&
      other.parentId == parentId;

  @override
  int get hashCode =>
      Object.hash(source, name, rawType, rawPosition, id, parentId);

  @override
  String toString() =>
      'EpubRawSeries(source: $source, name: $name, rawType: $rawType, '
      'rawPosition: $rawPosition, id: $id, parentId: $parentId)';
}
