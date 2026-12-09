import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/w3cdtf.dart';
import 'package:galley/src/features/container/domain/models/epub_date.dart';

void main() {
  group('parseW3cdtf', () {
    test('ano', () {
      expect(parseW3cdtf('2001'), (
        value: DateTime.utc(2001),
        precision: EpubDatePrecision.year,
      ));
    });

    test('mês', () {
      expect(parseW3cdtf('2001-05'), (
        value: DateTime.utc(2001, 5),
        precision: EpubDatePrecision.month,
      ));
    });

    test('dia, com trim', () {
      expect(parseW3cdtf(' 2001-05-03 '), (
        value: DateTime.utc(2001, 5, 3),
        precision: EpubDatePrecision.day,
      ));
    });

    test('data e hora com Z e com deslocamento dão o mesmo instante UTC', () {
      final z = parseW3cdtf('2001-05-03T10:20:30Z')!;
      final off = parseW3cdtf('2001-05-03T07:20:30-03:00')!;
      expect(z.value, DateTime.utc(2001, 5, 3, 10, 20, 30));
      expect(z.precision, EpubDatePrecision.dateTime);
      expect(off.value, z.value);
      expect(off.value.isUtc, isTrue);
      expect(off.precision, EpubDatePrecision.dateTime);
    });

    test('sem fuso é UTC', () {
      expect(parseW3cdtf('2001-05-03T10:20'), (
        value: DateTime.utc(2001, 5, 3, 10, 20),
        precision: EpubDatePrecision.dateTime,
      ));
    });

    test('frações de segundo', () {
      expect(
        parseW3cdtf('2001-05-03T10:20:30.5Z')!.value,
        DateTime.utc(2001, 5, 3, 10, 20, 30, 500),
      );
    });

    test('inválidos viram null', () {
      expect(parseW3cdtf('0101-01-01T00:00:00+00:00'), isNull);
      expect(parseW3cdtf('2001-13-01'), isNull);
      expect(parseW3cdtf('2001-02-30'), isNull);
      expect(parseW3cdtf('2001-05-03T25:00Z'), isNull);
      expect(parseW3cdtf('ontem'), isNull);
      expect(parseW3cdtf(''), isNull);
    });
  });
}
