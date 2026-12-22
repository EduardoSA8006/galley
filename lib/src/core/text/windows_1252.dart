// windows-1252 da WHATWG Encoding: a codificação que os rótulos `latin1`,
// `iso-8859-1`, `ascii` e afins designam na web (§4.2 "Names and labels").
// Usada pelo `decodeText` (declaração XML), pelo `decodeCss` (`@charset`) e
// pelas citações salvas antes dela (`normalizeForQuote`).

import 'dart:convert';
import 'dart:typed_data';

/// Rótulos do windows-1252 na tabela "Names and labels" da WHATWG Encoding,
/// em minúsculas.
const Set<String> windows1252Labels = {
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
};

/// Os rótulos de [windows1252Labels] que nomeiam o ASCII puro.
const Set<String> _asciiLabels = {'ansi_x3.4-1968', 'ascii', 'us-ascii'};

/// [bytes] lidos conforme o rótulo declarado [label], ou null se ele não
/// designa windows-1252. O rótulo é comparado como no "get an encoding" da
/// WHATWG Encoding: sem os espaços ASCII das pontas e sem diferença de caixa.
///
/// Desvio da WHATWG: com um rótulo de ASCII puro, um byte alto já contradiz
/// a declaração, então os bytes são lidos como UTF-8 se forem UTF-8 válido
/// (os navegadores mostram `“` como `â€œ`); senão, windows-1252. O texto só
/// ASCII sai igual nos dois, na mesma varredura do decodificador UTF-8.
String? decodeWindows1252Label(Uint8List bytes, String label) {
  final name = _trimAsciiWhitespace(label).toLowerCase();
  if (!windows1252Labels.contains(name)) return null;
  if (_asciiLabels.contains(name)) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      // Não é UTF-8: segue como windows-1252.
    }
  }
  return decodeWindows1252(bytes);
}

/// Tira das pontas os espaços ASCII da Infra (TAB, LF, FF, CR e espaço).
String _trimAsciiWhitespace(String s) {
  var start = 0;
  var end = s.length;
  while (start < end && _isAsciiWhitespace(s.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isAsciiWhitespace(s.codeUnitAt(end - 1))) {
    end--;
  }
  return start == 0 && end == s.length ? s : s.substring(start, end);
}

bool _isAsciiWhitespace(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D;

// windows-1252 nos bytes 0x80-0x9F (índice = byte - 0x80), do
// index-windows-1252.txt da WHATWG; os cinco indefinidos (0x81, 0x8D, 0x8F,
// 0x90, 0x9D) mapeiam para o controle C1 correspondente. Fora dessa faixa,
// o byte é o próprio code point.
const _high = [
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, //
  0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, //
];

/// O caractere windows-1252 do byte de valor [c], se [c] é um controle C1
/// (U+0080–U+009F): o que um texto lido como latin1 puro traz no lugar dele.
/// Fora da faixa, e nos cinco sem caractere, o próprio [c].
int windows1252OfControl(int c) => c >= 0x80 && c <= 0x9F ? _high[c - 0x80] : c;

/// Decodifica [bytes] como windows-1252. Todo byte tem code point: nunca
/// produz U+FFFD.
///
/// Sem byte em 0x80-0x9F, o texto é o próprio latin1: o
/// `String.fromCharCodes` de um [Uint8List] copia direto para uma string de
/// 1 byte. Com algum, as unidades vão para um [Uint16List] do tamanho exato.
String decodeWindows1252(Uint8List bytes) {
  var first = 0;
  while (first < bytes.length && (bytes[first] < 0x80 || bytes[first] > 0x9F)) {
    first++;
  }
  if (first == bytes.length) return String.fromCharCodes(bytes);
  final units = Uint16List(bytes.length);
  for (var i = 0; i < first; i++) {
    units[i] = bytes[i];
  }
  for (var i = first; i < bytes.length; i++) {
    final b = bytes[i];
    units[i] = (b >= 0x80 && b <= 0x9F) ? _high[b - 0x80] : b;
  }
  return String.fromCharCodes(units);
}
