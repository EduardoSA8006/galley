import 'package:meta/meta.dart';

import '../json/metadata_json.dart';

/// The type of a collection (`collection-type`).
enum EpubCollectionType {
  /// A series.
  series,

  /// A set (box set, anthology).
  set,

  /// No type, or an unknown type.
  unspecified,
}

/// Where a series came from.
enum EpubSeriesSource {
  /// `belongs-to-collection` (EPUB 3).
  epub3,

  /// `calibre:series`.
  calibre,

  /// Both sources, reconciled.
  epub3AndCalibre,

  /// A `title-type=collection` title (last resort).
  titleCollection,
}

/// A series or collection reconciled from the raw sources ([EpubRawSeries]).
@immutable
final class EpubSeries {
  /// Creates a series.
  const EpubSeries({
    required this.name,
    this.position,
    this.positionLabel,
    this.type = EpubCollectionType.unspecified,
    required this.source,
    this.id,
    this.parentId,
  });

  /// The series name.
  final String name;

  /// The numeric position (`group-position` or `calibre:series_index`).
  final double? position;

  /// The position as written ("1", "1.5", "11"), to display without a "1.0".
  final String? positionLabel;

  /// The collection type.
  final EpubCollectionType type;

  /// The series source.
  final EpubSeriesSource source;

  /// The collection `id`.
  final String? id;

  /// The `id` of the collection this one refines (nested).
  final String? parentId;

  /// Reads a series from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubSeries.fromJson(Map<String, Object?> json) => decodeSeries(json);

  /// The JSON form of this view, without a `v` key. It is never part of the
  /// `EpubMetadata` JSON, which stores [EpubRawSeries] instead.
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

/// A raw series source, stored in the JSON; [EpubSeries] is the reconciled
/// view.
@immutable
final class EpubRawSeries {
  /// Creates a raw source; [source] is `epub3`, `calibre` or
  /// `titleCollection`.
  const EpubRawSeries({
    required this.source,
    required this.name,
    this.rawType,
    this.rawPosition,
    this.id,
    this.parentId,
  });

  /// The origin (`epub3`, `calibre` or `titleCollection`).
  final EpubSeriesSource source;

  /// The name as written.
  final String name;

  /// The `collection-type` as written.
  final String? rawType;

  /// The `group-position` or `calibre:series_index` as written.
  final String? rawPosition;

  /// The collection `id`.
  final String? id;

  /// The `id` of the collection this one refines.
  final String? parentId;

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubRawSeries.fromJson(Map<String, Object?> json) =>
      decodeRawSeries(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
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
