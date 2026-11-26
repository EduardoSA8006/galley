import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/text/decode_text.dart';

void main() {
  group('decodeText', () {
    test('remove BOM UTF-8', () {
      expect(
        decodeText(
          Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode('ação')]),
        ),
        'ação',
      );
    });

    test('decodifica UTF-16 LE com BOM', () {
      expect(
        decodeText(Uint8List.fromList([0xFF, 0xFE, 0x61, 0x00, 0xE7, 0x00])),
        'aç',
      );
    });

    test('decodifica UTF-16 BE com BOM', () {
      expect(decodeText(Uint8List.fromList([0xFE, 0xFF, 0x00, 0x61])), 'a');
    });

    test('declaração ISO-8859-1 usa latin1', () {
      final bytes = Uint8List.fromList([
        ...ascii.encode('<?xml version="1.0" encoding="ISO-8859-1"?><a>'),
        0xE9,
      ]);
      expect(decodeText(bytes), endsWith('é'));
    });

    test('declaração windows-1252 usa latin1', () {
      final bytes = Uint8List.fromList([
        ...ascii.encode("<?xml version='1.0' encoding='windows-1252'?><a>"),
        0xE9,
      ]);
      expect(decodeText(bytes), endsWith('é'));
    });

    test('sem BOM e sem declaração usa UTF-8', () {
      expect(decodeText(Uint8List.fromList(utf8.encode('ação'))), 'ação');
    });

    test('UTF-8 malformado não lança', () {
      final result = decodeText(Uint8List.fromList([0x61, 0xFF, 0x62]));
      expect(result, startsWith('a'));
      expect(result, endsWith('b'));
    });

    test('UTF-16 truncado e vazio não lançam', () {
      expect(
        () => decodeText(Uint8List.fromList([0xFF, 0xFE, 0x61])),
        returnsNormally,
      );
      expect(decodeText(Uint8List(0)), '');
    });

    test('UTF-16 preserva pares substitutos e ignora o byte ímpar final', () {
      // 'é😀' + byte solto.
      expect(
        decodeText(
          Uint8List.fromList([
            0xFF, 0xFE, 0xE9, 0x00, 0x3D, 0xD8, 0x00, 0xDE, 0x41, //
          ]),
        ),
        'é😀',
      );
      expect(
        decodeText(Uint8List.fromList([0xFE, 0xFF, 0x20, 0xAC, 0xD8, 0x3D])),
        '€\uD83D',
      );
      expect(decodeText(Uint8List.fromList([0xFF, 0xFE])), '');
    });
  });

  group('decodeText UTF-16: faixa latina e unidades largas', () {
    /// [units] em UTF-16 com BOM, LE ou BE, e um byte ímpar opcional.
    Uint8List encode(List<int> units, {bool le = true, bool odd = false}) =>
        Uint8List.fromList([
          if (le) ...[0xFF, 0xFE] else ...[0xFE, 0xFF],
          for (final u in units)
            if (le) ...[u & 0xFF, u >> 8] else ...[u >> 8, u & 0xFF],
          if (odd) 0x7A,
        ]);

    final latin = [for (var i = 0; i < 300; i++) i % 256];
    final late = [...latin, 0x4E2D, 0x41, 0xD83D, 0xDE00, 0xDC00, 0xE9];
    for (final le in [true, false]) {
      final order = le ? 'LE' : 'BE';
      test('$order: só U+0000..U+00FF (inclui NUL e C1)', () {
        expect(decodeText(encode(latin, le: le)), String.fromCharCodes(latin));
        expect(
          decodeText(encode(latin, le: le, odd: true)),
          String.fromCharCodes(latin),
        );
      });
      test('$order: unidade larga depois de um prefixo latino', () {
        // Inclui par substituto e substituto solto, preservados como unidades.
        expect(decodeText(encode(late, le: le)), String.fromCharCodes(late));
        expect(
          decodeText(encode(late, le: le, odd: true)),
          String.fromCharCodes(late),
        );
      });
      test('$order: unidade larga logo na primeira posição', () {
        final units = [0x20AC, ...latin];
        expect(decodeText(encode(units, le: le)), String.fromCharCodes(units));
      });
    }
  });
}
