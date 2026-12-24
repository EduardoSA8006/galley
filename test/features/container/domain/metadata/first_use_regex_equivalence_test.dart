// Funções lidas à mão contra cópias congeladas das versões por regex, anteriores
// a 2026-12-24: têm de dar o mesmo resultado em qualquer texto.
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/language_tables.dart';
import 'package:galley/src/features/container/domain/metadata/language_tag.dart';
import 'package:galley/src/features/container/domain/metadata/w3cdtf.dart';
import 'package:galley/src/features/container/domain/models/epub_date.dart';

final RegExp _primaryPattern = RegExp(r'^[a-z]{2,3}$');
final RegExp _extlangPattern = RegExp(r'^[a-z]{3}$');
final RegExp _scriptPattern = RegExp(r'^[a-z]{4}$');
final RegExp _regionPattern = RegExp(r'^(?:[a-z]{2}|[0-9]{3})$');
final RegExp _variantPattern = RegExp(r'^(?:[a-z0-9]{5,8}|[0-9][a-z0-9]{3})$');
final RegExp _singletonPattern = RegExp(r'^[0-9a-wy-z]$');
final RegExp _extensionSubtagPattern = RegExp(r'^[a-z0-9]{2,8}$');
final RegExp _privateSubtagPattern = RegExp(r'^[a-z0-9]{1,8}$');

/// O `normalizeLanguageTag` por regex.
String? _legacyLanguageTag(String raw) {
  final parts = raw.trim().replaceAll('_', '-').toLowerCase().split('-');
  var i = 0;

  final primary = parts[i++];
  if (!_primaryPattern.hasMatch(primary) || primary == 'und') return null;
  final String language;
  if (primary.length == 2) {
    if (!kIso639_1.contains(primary)) return null;
    language = primary;
  } else {
    language = kIso639_2To1[primary] ?? primary;
  }
  final out = <String>[language];

  var extlangs = 0;
  while (i < parts.length &&
      extlangs < 3 &&
      _extlangPattern.hasMatch(parts[i])) {
    out.add(parts[i++]);
    extlangs++;
  }

  if (i < parts.length && _scriptPattern.hasMatch(parts[i])) {
    final script = parts[i++];
    out.add(script[0].toUpperCase() + script.substring(1));
  }

  if (i < parts.length && _regionPattern.hasMatch(parts[i])) {
    out.add(parts[i++].toUpperCase());
  }

  final variants = <String>{};
  while (i < parts.length && _variantPattern.hasMatch(parts[i])) {
    if (!variants.add(parts[i])) return null;
    out.add(parts[i++]);
  }

  final singletons = <String>{};
  while (i < parts.length &&
      parts[i] != 'x' &&
      _singletonPattern.hasMatch(parts[i])) {
    if (!singletons.add(parts[i])) return null;
    out.add(parts[i++]);
    var count = 0;
    while (i < parts.length && _extensionSubtagPattern.hasMatch(parts[i])) {
      out.add(parts[i++]);
      count++;
    }
    if (count == 0) return null;
  }

  if (i < parts.length && parts[i] == 'x') {
    out.add(parts[i++]);
    var count = 0;
    while (i < parts.length && _privateSubtagPattern.hasMatch(parts[i])) {
      out.add(parts[i++]);
      count++;
    }
    if (count == 0) return null;
  }

  return i == parts.length ? out.join('-') : null;
}

final RegExp _w3cdtf = RegExp(
  r'^(\d{4})(?:-(\d{2})(?:-(\d{2})'
  r'(?:T(\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d+))?)?(Z|[+-]\d{2}:\d{2})?)?)?)?$',
);

/// O `parseW3cdtf` por regex.
W3cdtf? _legacyW3cdtf(String raw) {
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

void main() {
  group('normalizeLanguageTag', () {
    void same(String raw) => expect(
      normalizeLanguageTag(raw),
      _legacyLanguageTag(raw),
      reason: jsonEncode(raw),
    );

    test('casos', () {
      final long = 'a' * 100000;
      for (final raw in [
        'pt_BR', 'pt-br', 'zh-hant-tw', '  pt-BR ', 'por-br', 'es-419', //
        'haw', 'de-DE-1996', 'en-u-ca-gregory', 'en-x-Priv', 'zh-cmn-Hans-CN',
        'zh-cmn-yue-hak-abc-CN', 'x-klingon', 'und', 'UND', 'Português', '',
        '  ', 'xx_YY', 'pt--BR', 'e', 'pt-', 'pt-B', 'pt-BR-BR-BR-x', '-',
        '\uFEFFpt-BR', 'pt\u00A0', '\u2003PT\u0085', 'pt-BR\n', 'pt\n-BR',
        'pt-\uFF11\uFF12\uFF13', 'pt-\u0663\u0663\u0663', 'pt-12', 'pt-1234',
        's\u212A', 'pt-\u212Aa', 'p\u0130', 'pt-41a', 'pt-a19', 'pt-l{tn',
        'pt-l`tn', 'pt-:19', 'pt-/19', 'en-Latn', 'en-Lat1', long, 'pt-$long',
        'pt${'-abc' * 30000}', 'pt${'-abcde' * 3}',
      ]) {
        same(raw);
      }
    });

    test('sorteados', () {
      const alphabet = 'aZ09é_-';
      const known = [
        'pt', 'EN', 'por', 'zh', 'cmn', 'Latn', 'BR', '419', 'x', 'u', //
        '1996', 'valencia', '\uFEFF',
      ];
      final random = Random(2);
      var valid = 0;
      for (var i = 0; i < 20000; i++) {
        final raw = [
          for (var n = 1 + random.nextInt(5); n > 0; n--)
            random.nextBool()
                ? known[random.nextInt(known.length)]
                : [
                    for (var k = 1 + random.nextInt(9); k > 0; k--)
                      alphabet[random.nextInt(alphabet.length)],
                  ].join(),
        ].join(random.nextBool() ? '-' : '_');
        same(raw);
        if (_legacyLanguageTag(raw) != null) valid++;
      }
      expect(valid, inInclusiveRange(500, 15000));
    });
  });

  group('parseW3cdtf', () {
    void same(String raw) =>
        expect(parseW3cdtf(raw), _legacyW3cdtf(raw), reason: jsonEncode(raw));
    const dates = [
      '2001', '2001-05', '2001-05-03', ' 2001-05-03 ', //
      '2001-05-03T10:20:30Z', '2001-05-03T07:20:30-03:00', '2001-05-03T10:20',
      '2001-05-03T10:20Z', '2001-05-03T10:20+05:30', '2001-05-03T10:20:30',
      '2001-05-03T10:20:30.5Z', '2001-05-03T10:20:30,1234567-23:59',
      '0101-01-01T00:00:00+00:00', '2001-13-01', '2001-02-30',
      '2001-05-03T25:00Z', '2000-02-29', 'ontem', '',
    ];

    test('casos', () {
      for (final raw in [
        ...dates,
        '\uFEFF2001-05\u00A0', '\u20032001\u0085', '2001\n', '2001-', //
        '2001-05-', '2001-5', '20010503', '2001-05-03T', '2001-05-03t10:20',
        '2001-05-03T10', '2001-05-03T10:20z', '2001-05-03T10:20:30.',
        '2001-05-03T10:20:30.Z', '2001-05-03T10:20.5', '2001-05-03T10:20+0530',
        '2001-05-03T10:20+05', '2001-05-03T10:20:30Z ', '2001-05-03T10:20ZZ',
        '٢٠٠١', '２００１', '-2001', '+2001', '12001', '0000', '0000-00-00',
        '2001-05-03T10:20:30.${'9' * 100000}Z',
        '2001-05-03T10:20:30.${'9' * 100000}', '2' * 100000,
      ]) {
        same(raw);
      }
    });

    test('sorteados', () {
      const alphabet = '0123456789-:TZ+.,\n٣tz ';
      final random = Random(3);
      var valid = 0;
      for (var i = 0; i < 20000; i++) {
        var raw = dates[random.nextInt(dates.length)];
        for (var n = random.nextInt(3); n > 0 && raw.isNotEmpty; n--) {
          final at = random.nextInt(raw.length);
          // Troca, insere ou apaga um caractere.
          final kind = random.nextInt(4);
          raw = raw.replaceRange(
            at,
            kind == 0 ? at : at + 1,
            kind == 1 ? '' : alphabet[random.nextInt(alphabet.length)],
          );
        }
        same(raw);
        if (_legacyW3cdtf(raw) != null) valid++;
      }
      expect(valid, inInclusiveRange(2000, 18000));
    });
  });
}
