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
