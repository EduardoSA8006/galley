import 'package:meta/meta.dart';

import '../json/metadata_json.dart';
import '../metadata/identifier_view.dart';

/// Esquema de um identificador da publicação (`dc:identifier`).
enum EpubIdentifierScheme {
  /// ISBN (normalizado em ISBN-13 quando válido).
  isbn,

  /// UUID.
  uuid,

  /// DOI.
  doi,

  /// URI ou URL.
  uri,

  /// Identificador interno do Calibre.
  calibre,

  /// ASIN da Amazon (inclui `MOBI-ASIN`).
  amazon,

  /// Qualquer outro esquema, ou nenhum reconhecido.
  other,
}

/// Um `dc:identifier`.
@immutable
final class EpubIdentifier {
  /// Cria um identificador; [scheme], [normalized] e [isValidIsbn] saem de
  /// [value] e [rawScheme].
  EpubIdentifier({required this.value, this.id, this.rawScheme})
    : _view = identifierView(value, rawScheme);

  /// Valor como veio.
  final String value;

  /// `id` do elemento.
  final String? id;

  /// `opf:scheme`, ou `identifier-type` do refinamento.
  final String? rawScheme;

  final IdentifierView _view;

  /// Esquema deduzido.
  EpubIdentifierScheme get scheme => _view.scheme;

  /// Valor sem prefixo (`urn:isbn:`, `urn:uuid:`, `doi:`); ISBN só com dígitos.
  String get normalized => _view.normalized;

  /// Se o valor é um ISBN com dígito verificador correto.
  bool get isValidIsbn => _view.isValidIsbn;

  /// Lê de [json] (spec §10); dado inválido lança [FormatException].
  factory EpubIdentifier.fromJson(Map<String, Object?> json) =>
      decodeIdentifier(json);

  /// Forma JSON só com os dados crus, sem `v` (spec §10).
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
