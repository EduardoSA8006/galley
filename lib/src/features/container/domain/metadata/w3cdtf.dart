import '../models/epub_date.dart';

/// Data W3CDTF interpretada: instante em UTC e a precisão declarada.
typedef W3cdtf = ({DateTime value, EpubDatePrecision precision});

final RegExp _w3cdtf = RegExp(
  r'^(\d{4})(?:-(\d{2})(?:-(\d{2})'
  r'(?:T(\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?(Z|[+-]\d{2}:\d{2})?)?)?)?$',
);

/// Interpreta uma data W3CDTF: `YYYY`, `YYYY-MM`, `YYYY-MM-DD` ou
/// `YYYY-MM-DDThh:mm[:ss[.f+]][Z|±hh:mm]`, com trim.
///
/// Sem fuso vale UTC; o [W3cdtf.value] é sempre UTC. Devolve `null` para texto
/// fora do formato, mês, dia ou hora fora da faixa, e para a data sentinela
/// `0101-01-01` que alguns geradores gravam como "sem data".
W3cdtf? parseW3cdtf(String raw) {
  final m = _w3cdtf.firstMatch(raw.trim());
  if (m == null) return null;

  final year = int.parse(m[1]!);
  final month = m[2] == null ? 1 : int.parse(m[2]!);
  final day = m[3] == null ? 1 : int.parse(m[3]!);
  if (month < 1 || month > 12 || day < 1) return null;
  if (day > DateTime.utc(year, month + 1, 0).day) return null;
  if (year == 101 && month == 1 && day == 1) return null;

  if (m[4] == null) {
    return (
      value: DateTime.utc(year, month, day),
      precision: m[3] != null
          ? EpubDatePrecision.day
          : m[2] != null
          ? EpubDatePrecision.month
          : EpubDatePrecision.year,
    );
  }

  final hour = int.parse(m[4]!);
  final minute = int.parse(m[5]!);
  final second = m[6] == null ? 0 : int.parse(m[6]!);
  if (hour > 23 || minute > 59 || second > 59) return null;

  var micros = 0;
  final fraction = m[7];
  if (fraction != null) {
    micros = int.parse(fraction.padRight(6, '0').substring(0, 6));
  }

  var offset = Duration.zero;
  final zone = m[8];
  if (zone != null && zone != 'Z') {
    final oh = int.parse(zone.substring(1, 3));
    final om = int.parse(zone.substring(4, 6));
    if (oh > 23 || om > 59) return null;
    offset = Duration(hours: oh, minutes: om);
    if (zone.startsWith('-')) offset = -offset;
  }

  final local = DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
    micros ~/ 1000,
    micros % 1000,
  );
  return (value: local.subtract(offset), precision: EpubDatePrecision.dateTime);
}
