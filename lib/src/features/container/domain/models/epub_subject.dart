import 'package:meta/meta.dart';

import '../json/metadata_json.dart';

/// A `dc:subject` entry.
@immutable
final class EpubSubject {
  /// Creates a subject.
  const EpubSubject({required this.label, this.authority, this.code});

  /// The subject text.
  final String label;

  /// The authority (BISAC, THEMA, LCSH...), from the `authority` refinement or
  /// `opf:authority`.
  final String? authority;

  /// The code, from the `term` refinement.
  final String? code;

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubSubject.fromJson(Map<String, Object?> json) =>
      decodeSubject(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeSubject(this);

  @override
  bool operator ==(Object other) =>
      other is EpubSubject &&
      other.label == label &&
      other.authority == authority &&
      other.code == code;

  @override
  int get hashCode => Object.hash(label, authority, code);

  @override
  String toString() =>
      'EpubSubject(label: $label, authority: $authority, code: $code)';
}
