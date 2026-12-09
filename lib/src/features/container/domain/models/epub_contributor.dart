import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';
import 'epub_title.dart';

/// A `dc:creator` or `dc:contributor` entry with its refinements.
@immutable
final class EpubContributor {
  /// Creates a contributor; [roles] is derived from [rawRoles].
  EpubContributor({
    required this.name,
    this.fileAs,
    List<String> rawRoles = const [],
    this.displaySeq,
    List<EpubAlternateScript> alternateScripts = const [],
  }) : rawRoles = List.unmodifiable(rawRoles),
       roles = List.unmodifiable(_normalizeRoles(rawRoles)),
       alternateScripts = List.unmodifiable(alternateScripts);

  /// The name as written.
  final String name;

  /// The `file-as` sort form ("Surname, Name").
  final String? fileAs;

  /// The roles as written, one per refinement or `opf:role`.
  final List<String> rawRoles;

  /// The MARC role codes, lowercased and trimmed, without empty or duplicate
  /// entries.
  final List<String> roles;

  /// `display-seq`.
  final int? displaySeq;

  /// The name in other writing systems, such as kanji.
  final List<EpubAlternateScript> alternateScripts;

  /// Whether this contributor is an author: no role declared, or the `aut`
  /// role.
  bool get isAuthor => roles.isEmpty || roles.contains('aut');

  static List<String> _normalizeRoles(List<String> raw) {
    final seen = <String>{};
    for (final r in raw) {
      final role = r.trim().toLowerCase();
      if (role.isNotEmpty) seen.add(role);
    }
    return seen.toList();
  }

  /// Reads an instance from [json], as produced by [toJson].
  ///
  /// Throws a [FormatException] on invalid data.
  factory EpubContributor.fromJson(Map<String, Object?> json) =>
      decodeContributor(json);

  /// The JSON form, holding only the raw data and no `v` version key.
  ///
  /// It is the nested part of the stable v1 format used by
  /// [EpubMetadata.toJson].
  Map<String, Object?> toJson() => encodeContributor(this);

  @override
  bool operator ==(Object other) =>
      other is EpubContributor &&
      other.name == name &&
      other.fileAs == fileAs &&
      other.displaySeq == displaySeq &&
      deepListEquals(other.rawRoles, rawRoles) &&
      deepListEquals(other.alternateScripts, alternateScripts);

  @override
  int get hashCode => Object.hash(
    name,
    fileAs,
    displaySeq,
    deepListHash(rawRoles),
    deepListHash(alternateScripts),
  );

  @override
  String toString() =>
      'EpubContributor(name: $name, fileAs: $fileAs, rawRoles: $rawRoles, '
      'displaySeq: $displaySeq, alternateScripts: $alternateScripts)';
}
