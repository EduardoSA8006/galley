import 'package:meta/meta.dart';

import '../../../../core/equality/deep_equality.dart';
import '../json/metadata_json.dart';

/// Origem de uma [EpubMetaEntry].
enum EpubMetaKind {
  /// `<meta property>` (EPUB 3).
  property,

  /// `<meta name content>` (EPUB 2).
  name,

  /// `<link>`.
  link,

  /// Elemento Dublin Core sem campo próprio.
  dublinCore,
}

/// Escape cru: um `<meta>`, `<link>` ou elemento DC sem campo próprio.
@immutable
final class EpubMetaEntry {
  /// Cria uma entrada.
  EpubMetaEntry({
    required this.kind,
    required this.property,
    required this.value,
    this.id,
    this.refines,
    this.scheme,
    this.lang,
    Map<String, String> attributes = const {},
  }) : attributes = Map.unmodifiable(attributes);

  /// Origem da entrada.
  final EpubMetaKind kind;

  /// `property`, `name`, `rel` do link ou nome do elemento (`dc:source`).
  final String property;

  /// Conteúdo, `content` ou `href` do link.
  final String value;

  /// `id` do elemento.
  final String? id;

  /// Id alvo (sem `#`) quando a entrada refina outra.
  final String? refines;

  /// `scheme` do elemento.
  final String? scheme;

  /// `xml:lang` do elemento.
  final String? lang;

  /// Demais atributos (`media-type` do link etc.).
  final Map<String, String> attributes;

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubMetaEntry.fromJson(Map<String, Object?> json) =>
      decodeMetaEntry(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
  Map<String, Object?> toJson() => encodeMetaEntry(this);

  @override
  bool operator ==(Object other) =>
      other is EpubMetaEntry &&
      other.kind == kind &&
      other.property == property &&
      other.value == value &&
      other.id == id &&
      other.refines == refines &&
      other.scheme == scheme &&
      other.lang == lang &&
      deepMapEquals(other.attributes, attributes);

  @override
  int get hashCode => Object.hash(
    kind,
    property,
    value,
    id,
    refines,
    scheme,
    lang,
    deepMapHash(attributes),
  );

  @override
  String toString() =>
      'EpubMetaEntry(kind: $kind, property: $property, value: $value, '
      'id: $id, refines: $refines, scheme: $scheme, lang: $lang, '
      'attributes: $attributes)';
}
