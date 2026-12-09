import 'package:meta/meta.dart';

import '../json/metadata_json.dart';
import '../metadata/identifier_view.dart';

/// The scheme of a publication identifier (`dc:identifier`).
enum EpubIdentifierScheme {
  /// ISBN (normalized to ISBN-13 when valid).
  isbn,

  /// UUID.
  uuid,

  /// DOI.
  doi,

  /// A URI or URL.
  uri,

  /// An internal Calibre identifier.
  calibre,

  /// An Amazon ASIN (including `MOBI-ASIN`).
  amazon,

  /// Any other scheme, or none recognized.
  other,
}

/// A `dc:identifier` entry.
@immutable
final class EpubIdentifier {
  /// Creates an identifier; [scheme], [normalized] and [isValidIsbn] are
  /// derived from [value] and [rawScheme].
  EpubIdentifier({required this.value, this.id, this.rawScheme})
    : _view = identifierView(value, rawScheme);

  /// The value as found.
  final String value;

  /// The element `id`.
  final String? id;

  /// The `opf:scheme`, or the `identifier-type` of the refinement.
  final String? rawScheme;

  final IdentifierView _view;

  /// The scheme inferred from [value] and [rawScheme].
  EpubIdentifierScheme get scheme => _view.scheme;

  /// The value without its prefix (`urn:isbn:`, `urn:uuid:`, `doi:`); an ISBN
  /// keeps digits only.
  String get normalized => _view.normalized;

  /// Whether the value is an ISBN with a correct check digit.
  bool get isValidIsbn => _view.isValidIsbn;

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubIdentifier.fromJson(Map<String, Object?> json) =>
      decodeIdentifier(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeIdentifier(this);

  @override
  bool operator ==(Object other) =>
      other is EpubIdentifier &&
      other.value == value &&
      other.id == id &&
      other.rawScheme == rawScheme;

  @override
  int get hashCode => Object.hash(value, id, rawScheme);

  @override
  String toString() =>
      'EpubIdentifier(value: $value, id: $id, rawScheme: $rawScheme)';
}
