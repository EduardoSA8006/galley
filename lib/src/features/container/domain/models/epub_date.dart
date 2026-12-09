import 'package:meta/meta.dart';

import '../json/metadata_json.dart';
import '../metadata/w3cdtf.dart';

/// The precision of a date declared in the OPF (W3CDTF).
enum EpubDatePrecision {
  /// Year only (`2001`).
  year,

  /// Year and month (`2001-05`).
  month,

  /// Year, month and day (`2001-05-03`).
  day,

  /// Date and time (`2001-05-03T10:20:30Z`).
  dateTime,
}

/// A `dc:date` (or `dcterms:modified`) entry.
@immutable
final class EpubDate {
  /// Creates a date; [value] and [precision] are derived from [raw].
  EpubDate({required this.raw, String? event})
    : event = event?.trim(),
      _parsed = parseW3cdtf(raw);

  /// The text as written.
  final String raw;

  /// The `opf:event` (EPUB 2): publication, creation, modification...
  final String? event;

  final W3cdtf? _parsed;

  /// The instant in UTC; `null` if the date is invalid or a Calibre
  /// placeholder.
  DateTime? get value => _parsed?.value;

  /// The declared precision; `null` when [value] is `null`.
  EpubDatePrecision? get precision => _parsed?.precision;

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubDate.fromJson(Map<String, Object?> json) => decodeDate(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeDate(this);

  @override
  bool operator ==(Object other) =>
      other is EpubDate && other.raw == raw && other.event == event;

  @override
  int get hashCode => Object.hash(raw, event);

  @override
  String toString() => 'EpubDate(raw: $raw, event: $event)';
}
