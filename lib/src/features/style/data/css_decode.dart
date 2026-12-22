import 'dart:convert';
import 'dart:typed_data';

import '../../../core/text/windows_1252.dart';

/// Decodifica os bytes de uma folha CSS para texto (CSS Syntax Level 3, §3.2).
///
/// A ordem de decisão é: BOM (UTF-8, UTF-16LE, UTF-16BE), depois a regra
/// `@charset "<rótulo>";` (com os bytes exatos da especificação, só aspas
/// duplas, no início da folha), depois UTF-8. Os rótulos do windows-1252 na
/// WHATWG Encoding (`iso-8859-1`, `latin1`, `ascii`, `us-ascii`,
/// `windows-1252`...) decodificam como windows-1252 (os de ASCII puro, só se
/// os bytes não são UTF-8 válido: [decodeWindows1252Label]); `utf-16*` e
/// rótulos desconhecidos caem em UTF-8 (a regra `@charset` de uma folha que já
/// foi lida como ASCII não pode ser UTF-16). Bytes inválidos viram U+FFFD.
String decodeCss(Uint8List bytes) {
  final n = bytes.length;
  if (n >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return _utf8(bytes, 3);
  }
  if (n >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _utf16(bytes, 2, littleEndian: true);
  }
  if (n >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _utf16(bytes, 2, littleEndian: false);
  }
  final label = _charsetLabel(bytes);
  if (label != null) {
    final text = decodeWindows1252Label(bytes, label);
    if (text != null) return text;
  }
  return _utf8(bytes, 0);
}

// Bytes de `@charset "`.
const _charsetPrefix = [
  0x40, 0x63, 0x68, 0x61, 0x72, 0x73, 0x65, 0x74, 0x20, 0x22, //
];

/// Rótulo da regra `@charset "...";` no começo, ou null.
String? _charsetLabel(Uint8List bytes) {
  const p = _charsetPrefix;
  if (bytes.length < p.length + 2) return null;
  for (var i = 0; i < p.length; i++) {
    if (bytes[i] != p[i]) return null;
  }
  // Limite generoso: rótulos reais têm menos de 40 bytes.
  final limit = bytes.length < p.length + 64 ? bytes.length : p.length + 64;
  for (var i = p.length; i < limit; i++) {
    final b = bytes[i];
    if (b == 0x22) {
      if (i + 1 < bytes.length && bytes[i + 1] == 0x3B) {
        final raw = bytes.sublist(p.length, i);
        for (final c in raw) {
          if (c >= 0x80) return null;
        }
        return String.fromCharCodes(raw);
      }
      return null;
    }
    if (b == 0x0A || b == 0x0D) return null;
  }
  return null;
}

String _utf8(Uint8List bytes, int start) => utf8.decode(
  start == 0 ? bytes : Uint8List.sublistView(bytes, start),
  allowMalformed: true,
);

String _utf16(Uint8List bytes, int start, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    units.add(
      littleEndian
          ? bytes[i] | (bytes[i + 1] << 8)
          : (bytes[i] << 8) | bytes[i + 1],
    );
  }
  final out = StringBuffer();
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u >= 0xD800 && u <= 0xDBFF) {
      if (i + 1 < units.length &&
          units[i + 1] >= 0xDC00 &&
          units[i + 1] <= 0xDFFF) {
        out.writeCharCode(u);
        out.writeCharCode(units[++i]);
      } else {
        out.writeCharCode(0xFFFD);
      }
    } else if (u >= 0xDC00 && u <= 0xDFFF) {
      out.writeCharCode(0xFFFD);
    } else {
      out.writeCharCode(u);
    }
  }
  // Byte sobrando no fim: sequência truncada.
  if ((bytes.length - start).isOdd) out.writeCharCode(0xFFFD);
  return out.toString();
}
