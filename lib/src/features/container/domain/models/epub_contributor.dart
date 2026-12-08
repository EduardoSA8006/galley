import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';
import 'epub_title.dart';

/// Um `dc:creator` ou `dc:contributor` com seus refinamentos.
@immutable
final class EpubContributor {
  /// Cria um colaborador; [roles] é deduzido de [rawRoles].
  EpubContributor({
    required this.name,
    this.fileAs,
    List<String> rawRoles = const [],
    this.displaySeq,
    List<EpubAlternateScript> alternateScripts = const [],
  }) : rawRoles = List.unmodifiable(rawRoles),
       roles = List.unmodifiable(_normalizeRoles(rawRoles)),
       alternateScripts = List.unmodifiable(alternateScripts);

  /// Nome como escrito.
  final String name;

  /// `file-as`: forma de ordenação ("Sobrenome, Nome").
  final String? fileAs;

  /// Papéis como escritos (um por refinamento ou `opf:role`).
  final List<String> rawRoles;

  /// Códigos MARC em minúsculas, sem espaço nas pontas, sem vazios nem
  /// repetidos.
  final List<String> roles;

  /// `display-seq`.
  final int? displaySeq;

  /// Nome em outros sistemas de escrita (ex.: kanji).
  final List<EpubAlternateScript> alternateScripts;

  /// Se é autor: sem papel declarado, ou com o papel `aut`.
  bool get isAuthor => roles.isEmpty || roles.contains('aut');

  static List<String> _normalizeRoles(List<String> raw) {
    final seen = <String>{};
    for (final r in raw) {
      final role = r.trim().toLowerCase();
      if (role.isNotEmpty) seen.add(role);
    }
    return seen.toList();
  }

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubContributor.fromJson(Map<String, Object?> json) =>
      decodeContributor(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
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
