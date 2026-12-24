import '../models/epub_date.dart';

/// Data W3CDTF interpretada: instante em UTC e a precisão declarada.
typedef W3cdtf = ({DateTime value, EpubDatePrecision precision});

/// Interpreta uma data W3CDTF: `YYYY`, `YYYY-MM`, `YYYY-MM-DD` ou
/// `YYYY-MM-DDThh:mm[:ss[.f+]][Z|±hh:mm]`, com trim.
///
/// Sem fuso vale UTC; o [W3cdtf.value] é sempre UTC. Devolve `null` para texto
/// fora do formato, mês, dia ou hora fora da faixa, e para a data sentinela
/// `0101-01-01` que alguns geradores gravam como "sem data".
W3cdtf? parseW3cdtf(String raw) {
  final s = raw.trim();
  final year = _digits(s, 0, 4);
  if (year < 0) return null;
  var end = 4;
  var month = 1;
  var day = 1;
  var precision = EpubDatePrecision.year;
  if (_isAt(s, end, _hyphen)) {
    month = _digits(s, 5, 2);
    if (month < 0) return null;
    end = 7;
    precision = EpubDatePrecision.month;
    if (_isAt(s, end, _hyphen)) {
      day = _digits(s, 8, 2);
      if (day < 0) return null;
      end = 10;
      precision = EpubDatePrecision.day;
    }
  }

  var hour = 0;
  var minute = 0;
  var second = 0;
  var micros = 0;
  var offset = Duration.zero;
  if (precision == EpubDatePrecision.day && _isAt(s, end, _letterT)) {
    precision = EpubDatePrecision.dateTime;
    hour = _digits(s, 11, 2);
    minute = _digits(s, 14, 2);
    if (hour < 0 || !_isAt(s, 13, _colon) || minute < 0) return null;
    end = 16;
    if (_isAt(s, end, _colon)) {
      second = _digits(s, 17, 2);
      if (second < 0) return null;
      end = 19;
      if (_isAt(s, end, _dot) || _isAt(s, end, _comma)) {
        // Vale até o microssegundo; os algarismos seguintes são lidos e
        // descartados.
        final from = ++end;
        for (var digit = _digits(s, end, 1); digit >= 0;) {
          if (end - from < 6) micros = micros * 10 + digit;
          digit = _digits(s, ++end, 1);
        }
        if (end == from) return null;
        for (var n = end - from; n < 6; n++) {
          micros *= 10;
        }
      }
    }
    final negative = _isAt(s, end, _hyphen);
    if (_isAt(s, end, _letterZ)) {
      end++;
    } else if (negative || _isAt(s, end, _plus)) {
      final hours = _digits(s, end + 1, 2);
      final minutes = _digits(s, end + 4, 2);
      if (hours < 0 || !_isAt(s, end + 3, _colon) || minutes < 0) return null;
      if (hours > 23 || minutes > 59) return null;
      end += 6;
      offset = Duration(hours: hours, minutes: minutes);
      if (negative) offset = -offset;
    }
  }
  if (end != s.length) return null;

  if (month < 1 || month > 12 || day < 1) return null;
  if (day > DateTime.utc(year, month + 1, 0).day) return null;
  if (year == 101 && month == 1 && day == 1) return null;
  if (hour > 23 || minute > 59 || second > 59) return null;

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
  return (value: local.subtract(offset), precision: precision);
}

const int _hyphen = 0x2D;
const int _colon = 0x3A;
const int _dot = 0x2E;
const int _comma = 0x2C;
const int _plus = 0x2B;
const int _letterT = 0x54;
const int _letterZ = 0x5A;

bool _isAt(String s, int i, int c) => i < s.length && s.codeUnitAt(i) == c;

/// O número dos [count] algarismos ASCII em [i], ou −1 se não há tantos.
int _digits(String s, int i, int count) {
  if (i + count > s.length) return -1;
  var value = 0;
  for (var k = i; k < i + count; k++) {
    final digit = s.codeUnitAt(k) - 0x30;
    if (digit < 0 || digit > 9) return -1;
    value = value * 10 + digit;
  }
  return value;
}
