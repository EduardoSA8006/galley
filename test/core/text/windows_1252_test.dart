import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/text/windows_1252.dart';

void main() {
  group('decodeWindows1252', () {
    // index-windows-1252.txt da WHATWG, ponteiros 0-31 (bytes 0x80-0x9F).
    const high = [
      0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
      0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, //
      0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
      0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, //
    ];

    test('os 256 bytes', () {
      final bytes = Uint8List.fromList([for (var b = 0; b < 256; b++) b]);
      expect(decodeWindows1252(bytes).codeUnits, [
        for (var b = 0; b < 0x80; b++) b,
        ...high,
        for (var b = 0xA0; b < 0x100; b++) b,
      ]);
    });

    test('os cinco indefinidos viram o controle C1 de mesmo valor', () {
      final bytes = Uint8List.fromList([0x81, 0x8D, 0x8F, 0x90, 0x9D]);
      expect(decodeWindows1252(bytes), '\u0081\u008D\u008F\u0090\u009D');
    });

    test(
      'sem 0x80-0x9F é latin1; o primeiro remapeado em qualquer posição',
      () {
        final latin = Uint8List.fromList([0x41, 0xE9, 0xA0, 0xFF]);
        expect(decodeWindows1252(latin), 'Aé\u00A0ÿ');
        expect(decodeWindows1252(Uint8List(0)), '');
        for (var at = 0; at <= latin.length; at++) {
          final bytes = Uint8List.fromList([...latin]..insert(at, 0x93));
          expect(
            decodeWindows1252(bytes),
            String.fromCharCodes([...latin.toList()..insert(at, 0x201C)]),
            reason: 'posição $at',
          );
        }
      },
    );
  });

  test('windows1252OfControl: o caractere do byte em U+0080–U+009F; fora, '
      'o próprio', () {
    for (var c = 0; c < 0x100; c++) {
      expect(
        windows1252OfControl(c),
        decodeWindows1252(Uint8List.fromList([c])).codeUnitAt(0),
      );
    }
    for (final c in [0x100, 0x2019, 0xFFFF]) {
      expect(windows1252OfControl(c), c);
    }
  });

  group('decodeWindows1252Label: rótulos', () {
    bool known(String label) =>
        decodeWindows1252Label(Uint8List(1), label) != null;

    test('os 17 rótulos da WHATWG, em qualquer caixa', () {
      expect(windows1252Labels, hasLength(17));
      for (final l in windows1252Labels) {
        expect(known(l), isTrue, reason: l);
        expect(known(l.toUpperCase()), isTrue, reason: l);
      }
    });

    test('espaços ASCII nas pontas são ignorados; outros não', () {
      expect(known(' \t\n\f\rlatin1 \r\n'), isTrue);
      expect(known('\u00A0latin1'), isFalse);
      expect(known('lat in1'), isFalse);
    });

    test('outras codificações e rótulos desconhecidos', () {
      for (final l in ['utf-8', 'iso-8859-15', 'windows-1251', 'latin2', '']) {
        expect(known(l), isFalse, reason: l);
      }
    });
  });
}
