import 'dart:convert';
import 'dart:typed_data';

import 'package:galley/src/core/text/windows_1252.dart';

final Map<int, int> _byteOf = {
  for (var b = 0; b < 0x100; b++)
    decodeWindows1252(Uint8List.fromList([b])).codeUnitAt(0): b,
};

/// [text] em bytes windows-1252 (o inverso de [decodeWindows1252]); lança
/// [ArgumentError] num caractere fora dela.
Uint8List encodeWindows1252(String text) => Uint8List.fromList([
  for (final c in text.codeUnits)
    _byteOf[c] ?? (throw ArgumentError.value(c, 'text')),
]);

/// [text] como o galley até a 0.2.3 o lia de um arquivo iso-8859-1 ou
/// windows-1252: os bytes 0x80–0x9F viram os controles U+0080–U+009F.
String asReadUntil023(String text) => latin1.decode(encodeWindows1252(text));
