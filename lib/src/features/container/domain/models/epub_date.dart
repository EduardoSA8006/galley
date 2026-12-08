/// Precisão de uma data de publicação declarada no OPF (W3CDTF).
enum EpubDatePrecision {
  /// Só o ano (`2001`).
  year,

  /// Ano e mês (`2001-05`).
  month,

  /// Ano, mês e dia (`2001-05-03`).
  day,

  /// Data e hora (`2001-05-03T10:20:30Z`).
  dateTime,
}
