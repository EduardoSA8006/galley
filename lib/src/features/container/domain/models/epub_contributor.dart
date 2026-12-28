import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';
import '../metadata/shared_roles.dart';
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
  }) : _shared = null,
       _ownRole = null,
       _rawRoles = List.unmodifiable(rawRoles),
       _roles = List.unmodifiable(normalizeRoles(rawRoles)),
       alternateScripts = List.unmodifiable(alternateScripts);

  /// Like the default constructor, but without copying what comes from
  /// refinements, which elements with the same `id` share: [sharedRoles],
  /// followed by [ownRole], and [alternateScripts], already unmodifiable.
  @internal
  EpubContributor.shared({
    required this.name,
    this.fileAs,
    required SharedRoles sharedRoles,
    this._ownRole,
    this.displaySeq,
    required this.alternateScripts,
  }) : _shared = sharedRoles,
       _rawRoles = null,
       _roles = null;

  // Os papéis: as duas listas, ou os partilhados e o próprio.
  final SharedRoles? _shared;
  final String? _ownRole;
  final List<String>? _rawRoles;
  final List<String>? _roles;

  /// The name as written.
  final String name;

  /// The `file-as` sort form ("Surname, Name").
  final String? fileAs;

  /// The roles as written, one per refinement or `opf:role`.
  late final List<String> rawRoles = _rawRoles ?? _shared!.rawWith(_ownRole);

  /// The MARC role codes, lowercased and trimmed, without empty or duplicate
  /// entries.
  late final List<String> roles = _roles ?? _shared!.normalizedWith(_ownRole);

  /// `display-seq`.
  final int? displaySeq;

  /// The name in other writing systems, such as kanji.
  final List<EpubAlternateScript> alternateScripts;

  /// Whether this contributor is an author: no role declared, or the `aut`
  /// role.
  bool get isAuthor => switch (_shared) {
    null => roles.isEmpty || roles.contains('aut'),
    final shared =>
      shared.isEmpty(_ownRole) || shared.contains('aut', _ownRole),
  };

  /// Whether [role] is one of [roles], without building the list.
  @internal
  bool hasRole(String role) =>
      _shared?.contains(role, _ownRole) ?? roles.contains(role);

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
