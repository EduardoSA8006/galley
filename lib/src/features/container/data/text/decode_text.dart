import 'dart:convert';
import 'dart:typed_data';

import '../../../../core/text/windows_1252.dart';

/// Decodifica [bytes] de um documento de texto/XML sem lançar exceções.
///
/// Reconhece BOM UTF-8 (removido) e UTF-16 LE/BE; o BOM vence a declaração.
/// Sem BOM, se começa pela declaração XML e o rótulo do `encoding` é um dos
/// do windows-1252 na WHATWG Encoding (`windows-1252`, `iso-8859-1`,
/// `latin1`, `ascii`, `us-ascii`...), decodifica como windows-1252: a
/// Encoding não tem tabela própria para XML e proíbe outros rótulos, e os
/// navegadores leem assim o XHTML. Exceção: um rótulo de ASCII puro com
/// bytes UTF-8 válidos é lido como UTF-8 ([decodeWindows1252Label]). Caso
/// contrário, UTF-8 tolerante a bytes malformados. `<meta charset>` não
/// conta: em XML não tem efeito (HTML, §4.2.5.4).
String decodeText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2) {
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16(bytes, 2, littleEndian: true);
    }
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _decodeUtf16(bytes, 2, littleEndian: false);
    }
  }
  final label = _declaredEncoding(bytes);
  if (label != null) {
    final text = decodeWindows1252Label(bytes, label);
    if (text != null) return text;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// Até onde a declaração XML é procurada.
const _declarationWindow = 200;

/// Bytes de `encoding`.
const _encoding = [0x65, 0x6E, 0x63, 0x6F, 0x64, 0x69, 0x6E, 0x67];

/// O rótulo do `encoding` da declaração XML no início de [bytes] (`<?xml`
/// e um espaço; `encoding` depois de um espaço; até o primeiro `>` nos
/// [_declarationWindow] primeiros bytes), ou null. Feito à mão: um regex
/// custava ~140 mil instruções para compilar no primeiro uso.
String? _declaredEncoding(Uint8List bytes) {
  final limit = bytes.length < _declarationWindow
      ? bytes.length
      : _declarationWindow;
  if (limit < 6 ||
      bytes[0] != 0x3C ||
      bytes[1] != 0x3F ||
      bytes[2] != 0x78 ||
      bytes[3] != 0x6D ||
      bytes[4] != 0x6C ||
      !_isSpace(bytes[5])) {
    return null;
  }
  for (var i = 6; i + _encoding.length <= limit; i++) {
    if (bytes[i] == 0x3E) return null;
    // `encoding` precedido de espaço (o `S` da EncodingDecl): `xencoding=`
    // não é declaração. O byte 5 já é espaço, então `i - 1` existe.
    if (!_isSpace(bytes[i - 1]) || !_matchesEncoding(bytes, i)) continue;
    var j = i + _encoding.length;
    while (j < limit && _isSpace(bytes[j])) {
      j++;
    }
    if (j >= limit || bytes[j] != 0x3D) return null;
    j++;
    while (j < limit && _isSpace(bytes[j])) {
      j++;
    }
    if (j >= limit || (bytes[j] != 0x22 && bytes[j] != 0x27)) return null;
    final quote = bytes[j];
    final start = ++j;
    while (j < limit && bytes[j] != quote) {
      final b = bytes[j];
      if (b == 0x3E || b >= 0x80) return null;
      j++;
    }
    if (j >= limit) return null;
    return String.fromCharCodes(bytes, start, j);
  }
  return null;
}

/// `encoding` em [bytes] a partir de [at], sem diferença de caixa.
bool _matchesEncoding(Uint8List bytes, int at) {
  for (var k = 0; k < _encoding.length; k++) {
    if (bytes[at + k] | 0x20 != _encoding[k]) return false;
  }
  return true;
}

/// Espaço do XML (`S`): espaço, TAB, CR ou LF.
bool _isSpace(int b) => b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A;

/// Junta os pares de bytes a partir de [start] em unidades UTF-16 (um byte
/// ímpar no fim é ignorado).
///
/// Caso comum (texto ocidental): todas as unidades em U+0000..U+00FF, isto é,
/// todo byte alto é zero. Aí os bytes baixos vão para um [Uint8List] e o
/// `String.fromCharCodes` desse tipo copia direto para uma string de 1 byte.
/// Passar um [Uint16List] ao `String.fromCharCodes` varre e copia as
/// unidades chamando `[]` por elemento pela tabela de despacho
/// (`_scanCodeUnits`/`_createOneByteString`): mais lento e sensível ao
/// layout do código AOT (README do benchmark). Com alguma unidade acima de
/// U+00FF, as unidades vão para um [Uint16List] do tamanho exato.
///
/// Os buffers têm o tamanho exato, não uma lista que cresce: em documentos
/// grandes, a lista crescente realocava um array de 8 bytes por unidade
/// várias vezes, e essas alocações grandes disparavam mark-sweeps do heap
/// velho, cujo custo cresce com o tamanho do programa.
String _decodeUtf16(Uint8List bytes, int start, {required bool littleEndian}) {
  final count = (bytes.length - start) >> 1;
  final hi = littleEndian ? 1 : 0;
  final lo = 1 - hi;
  var wide = false;
  for (var u = 0, i = start + hi; u < count; u++, i += 2) {
    if (bytes[i] != 0) {
      wide = true;
      break;
    }
  }
  if (!wide) {
    final latin = Uint8List(count);
    for (var u = 0, i = start + lo; u < count; u++, i += 2) {
      latin[u] = bytes[i];
    }
    return String.fromCharCodes(latin);
  }
  final units = Uint16List(count);
  for (var u = 0, i = start; u < count; u++, i += 2) {
    units[u] = (bytes[i + hi] << 8) | bytes[i + lo];
  }
  return String.fromCharCodes(units);
}
