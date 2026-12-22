import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/style/data/css_decode.dart';

Uint8List b(List<int> v) => Uint8List.fromList(v);

void main() {
  group('decodeCss', () {
    test('BOM UTF-8', () {
      expect(decodeCss(b([0xEF, 0xBB, 0xBF, ...'a{}'.codeUnits])), 'a{}');
    });

    test('BOM UTF-16LE', () {
      final bytes = [0xFF, 0xFE];
      for (final c in 'a{}'.codeUnits) {
        bytes
          ..add(c)
          ..add(0);
      }
      expect(decodeCss(b(bytes)), 'a{}');
    });

    test('BOM UTF-16BE', () {
      final bytes = [0xFE, 0xFF];
      for (final c in 'a{}'.codeUnits) {
        bytes
          ..add(0)
          ..add(c);
      }
      expect(decodeCss(b(bytes)), 'a{}');
    });

    test('@charset iso-8859-1 decodifica como windows-1252', () {
      final head = '@charset "iso-8859-1";'.codeUnits;
      expect(decodeCss(b([...head, 0xE9])), '@charset "iso-8859-1";é');
      expect(decodeCss(b([...head, 0x93])), '@charset "iso-8859-1";“');
    });

    test('@charset em caixa mista e rótulos de windows-1252', () {
      for (final l in ['Latin1', 'US-ASCII', 'windows-1252']) {
        final bytes = [...'@charset "$l";'.codeUnits, 0xE9];
        expect(decodeCss(b(bytes)).endsWith('é'), isTrue, reason: l);
      }
    });

    test('@charset com os demais rótulos do windows-1252 (WHATWG)', () {
      // Os mesmos rótulos da declaração XML: uma tabela só.
      for (final l in ['ascii', 'cp1252', 'l1', 'x-cp1252', ' latin1 ']) {
        final bytes = [...'@charset "$l";'.codeUnits, 0x93, 0x81, 0xE9];
        expect(decodeCss(b(bytes)), '@charset "$l";“\u0081é', reason: l);
      }
    });

    test('@charset ASCII com byte alto: UTF-8 se for válido, senão '
        'windows-1252', () {
      for (final l in ['ascii', 'US-ASCII', 'ansi_x3.4-1968']) {
        final head = '@charset "$l";';
        const rule = 'q::before{content:"“é"}';
        expect(decodeCss(b(utf8.encode('$head$rule'))), '$head$rule');
        expect(decodeCss(b([...head.codeUnits, 0x93, 0xC3, 0xA9])), '$head“Ã©');
      }
      const latin = '@charset "latin1";';
      expect(decodeCss(b(utf8.encode('$latiné'))), '$latinÃ©');
    });

    test('@charset windows-1252: 0x80-0x9F pela tabela', () {
      final head = '@charset "windows-1252";'.codeUnits;
      expect(
        decodeCss(b([...head, 0x80, 0x85, 0x8D, 0x97, 0x9F])),
        '@charset "windows-1252";€…\u008D—Ÿ',
      );
    });

    test('@charset UTF-8 e utf-16 caem em UTF-8', () {
      expect(
        decodeCss(b([...'@charset "UTF-8";'.codeUnits, 0xC3, 0xA9])),
        '@charset "UTF-8";é',
      );
      expect(
        decodeCss(b('@charset "utf-16";a{}'.codeUnits)),
        '@charset "utf-16";a{}',
      );
    });

    test('@charset com aspas simples é ignorado (UTF-8)', () {
      final bytes = [...'@charset \'latin1\';'.codeUnits, 0xC3, 0xA9];
      expect(decodeCss(b(bytes)), '@charset \'latin1\';é');
    });

    test('byte inválido vira U+FFFD', () {
      expect(decodeCss(b([0x61, 0xFF, 0x62])), 'a�b');
    });
  });
}
