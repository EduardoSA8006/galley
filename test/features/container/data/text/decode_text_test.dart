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

    test('declaração ISO-8859-1: bytes acima de 0x9F como em latin1', () {
      final bytes = Uint8List.fromList([
        ...ascii.encode('<?xml version="1.0" encoding="ISO-8859-1"?><a>'),
        0xE9,
      ]);
      expect(decodeText(bytes), endsWith('é'));
    });

    test('declaração windows-1252: bytes acima de 0x9F como em latin1', () {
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

  group('decodeText windows-1252 (WHATWG Encoding)', () {
    /// Code points de 0x80-0x9F no índice windows-1252 da WHATWG
    /// (index-windows-1252.txt); os cinco indefinidos (0x81, 0x8D, 0x8F,
    /// 0x90, 0x9D) são o controle C1 de mesmo valor.
    const high = [
      0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
      0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, //
      0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
      0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, //
    ];
    final allBytes = [for (var b = 0x80; b <= 0xFF; b++) b];
    final allText = String.fromCharCodes([
      ...high,
      for (var b = 0xA0; b <= 0xFF; b++) b,
    ]);

    Uint8List doc(String head, List<int> body, [String tail = '</a>']) =>
        Uint8List.fromList([
          ...ascii.encode(head),
          ...body,
          ...ascii.encode(tail),
        ]);

    // Os rótulos do windows-1252 na tabela "Names and labels" (§4.2).
    const labels = [
      'ansi_x3.4-1968',
      'ascii',
      'cp1252',
      'cp819',
      'csisolatin1',
      'ibm819',
      'iso-8859-1',
      'iso-ir-100',
      'iso8859-1',
      'iso88591',
      'iso_8859-1',
      'iso_8859-1:1987',
      'l1',
      'latin1',
      'us-ascii',
      'windows-1252',
      'x-cp1252',
    ];

    for (final label in labels) {
      test('declaração XML "$label": 0x80-0xFF pela tabela', () {
        final head = '<?xml version="1.0" encoding="$label"?><a>';
        expect(decodeText(doc(head, allBytes)), '$head$allText</a>');
      });
    }

    group('rótulo ASCII com byte alto', () {
      String head(String label) => '<?xml version="1.0" encoding="$label"?><a>';
      const asciiLabels = ['ascii', 'us-ascii', 'ansi_x3.4-1968'];
      const phrase = '“Olá” — 3 € 日本 😀';

      test('UTF-8 válido é lido como UTF-8', () {
        for (final label in [...asciiLabels, ' US-ASCII ']) {
          final h = head(label);
          expect(
            decodeText(doc(h, utf8.encode(phrase))),
            '$h$phrase</a>',
            reason: label,
          );
        }
      });

      test('os rótulos que não são ASCII não mudam: windows-1252', () {
        for (final label in labels) {
          if (asciiLabels.contains(label)) continue;
          final h = head(label);
          expect(
            decodeText(doc(h, utf8.encode('“é”'))),
            '$hâ€œÃ©â€\u009D</a>',
            reason: label,
          );
        }
      });

      test('UTF-8 inválido em qualquer ponto: tudo windows-1252', () {
        for (final label in asciiLabels) {
          final h = head(label);
          for (final (body, text) in [
            // windows-1252 de verdade.
            ([0x93, 0x4F, 0x6C, 0xE1, 0x94], '“Olá”'),
            // UTF-8 válido e um byte solto depois.
            ([0xC3, 0xA9, 0x20, 0x97], 'Ã© —'),
            // Forma longa demais e substituto: o UTF-8 estrito recusa.
            ([0xC0, 0xAF], 'À¯'),
            ([0xED, 0xA0, 0x80], 'í\u00A0€'),
          ]) {
            expect(decodeText(doc(h, body)), '$h$text</a>', reason: label);
          }
          // Caractere cortado no fim do arquivo.
          expect(
            decodeText(doc(h, [0xC3, 0xA9, 0xE2, 0x80], '')),
            '$hÃ©â€',
            reason: label,
          );
        }
      });

      test('só ASCII e corpo vazio', () {
        for (final label in asciiLabels) {
          final h = head(label);
          expect(decodeText(doc(h, ascii.encode('ok'))), '${h}ok</a>');
          expect(decodeText(doc(h, const [], '')), h);
        }
      });
    });

    test('rótulo em caixa mista, aspas simples e espaços em volta', () {
      for (final decl in [
        "<?xml version='1.0' encoding='Windows-1252'?>",
        '<?xml version="1.0" encoding="ISO-8859-1" standalone="yes"?>',
        '<?xml version="1.0" encoding=" latin1 "?>',
        '<?xml version="1.0"\r\n  encoding = "US-ASCII"?>',
      ]) {
        final head = '$decl<a>';
        expect(decodeText(doc(head, allBytes)), '$head$allText</a>');
      }
    });

    test('pontuação de um parágrafo real', () {
      // “Olá” — disse… 3 €
      final bytes = doc('<?xml version="1.0" encoding="windows-1252"?><p>', [
        0x93, ...ascii.encode('Ol'), 0xE1, 0x94, 0x20, 0x97, //
        ...ascii.encode(' disse'), 0x85, ...ascii.encode(' 3 '), 0x80,
      ], '</p>');
      expect(
        decodeText(bytes),
        '<?xml version="1.0" encoding="windows-1252"?>'
        '<p>“Olá” — disse… 3 €</p>',
      );
    });

    test('<meta charset> sem declaração XML não vale: UTF-8', () {
      // HTML §4.2.5.4: em XML, `meta charset` não tem efeito; a codificação
      // vem do BOM ou da declaração XML.
      for (final head in [
        '<html><head><meta charset="windows-1252"/></head><body><p>',
        '<html><head><meta http-equiv="Content-Type" '
            'content="text/html; charset=iso-8859-1"/></head><body><p>',
      ]) {
        final bytes = doc(head, [0x93, 0xE9], '</p></body></html>');
        expect(
          decodeText(bytes),
          utf8.decode(bytes, allowMalformed: true),
          reason: head,
        );
      }
    });

    test('declaração UTF-8 com <meta charset="windows-1252">: UTF-8', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          '<?xml version="1.0" encoding="utf-8"?><html><head>'
          '<meta charset="windows-1252"/></head><body>“é”</body></html>',
        ),
      );
      expect(decodeText(bytes), utf8.decode(bytes));
    });

    test('BOM UTF-8 vence a declaração windows-1252', () {
      const text = '<?xml version="1.0" encoding="windows-1252"?><a>“é”</a>';
      final bytes = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(text),
      ]);
      expect(decodeText(bytes), text);
    });

    test('BOM UTF-16 vence a declaração windows-1252', () {
      const text = '<?xml version="1.0" encoding="windows-1252"?><a>“é”</a>';
      final le = <int>[0xFF, 0xFE];
      final be = <int>[0xFE, 0xFF];
      for (final u in text.codeUnits) {
        le.addAll([u & 0xFF, u >> 8]);
        be.addAll([u >> 8, u & 0xFF]);
      }
      expect(decodeText(Uint8List.fromList(le)), text);
      expect(decodeText(Uint8List.fromList(be)), text);
    });

    test('UTF-16 sem BOM continua lido como UTF-8 tolerante', () {
      const text = '<?xml version="1.0" encoding="windows-1252"?><a>é</a>';
      final le = <int>[];
      for (final u in text.codeUnits) {
        le.addAll([u & 0xFF, u >> 8]);
      }
      final bytes = Uint8List.fromList(le);
      expect(decodeText(bytes), utf8.decode(bytes, allowMalformed: true));
    });

    test('rótulo desconhecido ou de outra codificação: UTF-8', () {
      for (final label in ['utf-8', 'iso-8859-15', 'windows-1251', 'x-nada']) {
        final bytes = doc('<?xml version="1.0" encoding="$label"?><a>', [
          0xC3, 0xA9, 0x93, //
        ]);
        expect(
          decodeText(bytes),
          utf8.decode(bytes, allowMalformed: true),
          reason: label,
        );
      }
    });

    test('encoding fora da declaração XML não vale', () {
      for (final head in [
        '<?xml version="1.0"?><a encoding="windows-1252">',
        '<?xml-stylesheet encoding="windows-1252"?><a>',
        '<a><?xml version="1.0" encoding="windows-1252"?>',
        '<?xml version="1.0" xencoding="windows-1252"?><a>',
        '<?xml version="1.0"encoding="windows-1252"?><a>',
      ]) {
        final bytes = doc(head, [0xC3, 0xA9]);
        expect(decodeText(bytes), '$headé</a>', reason: head);
      }
    });
  });
}
