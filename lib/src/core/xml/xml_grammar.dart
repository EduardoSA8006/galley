/// Os caracteres de nome e de espaço como o `package:xml` e o `XmlTokenizer`
/// os leem, para os passes de preparo dos modos tolerantes (container e
/// capítulos).
///
/// O preparo decide o que a leitura do `XmlTokenizer` vai tratar como
/// marcação; se os dois discordam do que é um nome ou um espaço, o preparo
/// pula como tag um trecho que a leitura lê como conteúdo (ou o contrário),
/// e uma entrada forjada fica quadrática. Por isso a gramática é a mesma,
/// caractere a caractere.
library;

/// Espaço do `whitespace()` do petitparser, o que o `package:xml` aceita
/// dentro das tags.
bool isXmlSpace(int c) {
  // O ASCII primeiro: é quase todo o texto das tags.
  if (c <= 0x20) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  if (c < 0x85) return false;
  return c == 0x85 ||
      c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;
}

/// Fim do nome XML (a gramática do `package:xml`, com pares substitutos)
/// que começa em [i] de [s], ou −1 se ali não começa um.
int xmlNameEnd(String s, int i) {
  final n = s.length;
  var k = i;
  while (k < n) {
    var c = s.codeUnitAt(k);
    if (c < 0x80) {
      // Caminho do ASCII, sem os intervalos Unicode.
      final letter = (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A;
      final ok =
          letter ||
          c == 0x5F ||
          c == 0x3A ||
          (k != i && ((c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x2E));
      if (!ok) break;
      k++;
      continue;
    }
    var width = 1;
    if (c >= 0xD800 && c <= 0xDBFF && k + 1 < n) {
      final low = s.codeUnitAt(k + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        c = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00);
        width = 2;
      }
    }
    if (!(k == i ? _isNameStart(c) : _isNameChar(c))) break;
    k += width;
  }
  return k == i ? -1 : k;
}

/// `XmlToken.nameStartChars` do `package:xml`.
bool _isNameStart(int c) =>
    c == 0x3A ||
    (c >= 0x41 && c <= 0x5A) ||
    c == 0x5F ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0xD6) ||
    (c >= 0xD8 && c <= 0xF6) ||
    (c >= 0xF8 && c <= 0x2FF) ||
    (c >= 0x370 && c <= 0x37D) ||
    (c >= 0x37F && c <= 0x1FFF) ||
    (c >= 0x200C && c <= 0x200D) ||
    (c >= 0x2070 && c <= 0x218F) ||
    (c >= 0x2C00 && c <= 0x2FEF) ||
    (c >= 0x3001 && c <= 0xD7FF) ||
    (c >= 0xF900 && c <= 0xFDCF) ||
    (c >= 0xFDF0 && c <= 0xFFFD) ||
    (c >= 0x10000 && c <= 0xEFFFF);

/// `XmlToken.nameChars` do `package:xml`.
bool _isNameChar(int c) =>
    _isNameStart(c) ||
    c == 0x2D ||
    c == 0x2E ||
    (c >= 0x30 && c <= 0x39) ||
    c == 0xB7 ||
    (c >= 0x300 && c <= 0x36F) ||
    (c >= 0x203F && c <= 0x2040);
