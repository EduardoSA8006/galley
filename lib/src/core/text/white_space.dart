/// Espaço em branco separado e colapsado à mão, com o resultado exato dos
/// regex que estas funções substituem: compilar um regex no primeiro uso pesa
/// na abertura do livro.
library;

/// O `\s` do RegExp: inclui o U+FEFF e não inclui o U+0085.
bool isRegExpSpace(int c) {
  // O ASCII primeiro: é quase todo o texto.
  if (c < 0xA0) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  return c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;
}

/// O espaço do HTML: `[ \t\r\n\f]`.
bool isHtmlSpace(int c) =>
    c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D || c == 0x0C;

/// `s.replaceAll(RegExp(r'\s+'), ' ')`.
String collapseRegExpSpace(String s) => _collapse(s, isRegExpSpace);

/// `s.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ')`.
String collapseHtmlSpace(String s) => _collapse(s, isHtmlSpace);

/// `s.split(RegExp(r'\s+'))`, sem os vazios.
List<String> splitRegExpSpace(String s) => _split(s, isRegExpSpace);

/// `s.split(RegExp(r'[ \t\r\n\f]+'))`, sem os vazios.
List<String> splitHtmlSpace(String s) => _split(s, isHtmlSpace);

String _collapse(String s, bool Function(int) isSpace) {
  StringBuffer? out;
  var copied = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (!isSpace(c)) continue;
    var end = i + 1;
    while (end < s.length && isSpace(s.codeUnitAt(end))) {
      end++;
    }
    // Um U+0020 sozinho já está como deve ficar.
    if (c != 0x20 || end != i + 1) {
      (out ??= StringBuffer())
        ..write(s.substring(copied, i))
        ..write(' ');
      copied = end;
    }
    i = end - 1;
  }
  if (out == null) return s;
  out.write(s.substring(copied));
  return out.toString();
}

List<String> _split(String s, bool Function(int) isSpace) {
  final parts = <String>[];
  var start = -1;
  for (var i = 0; i < s.length; i++) {
    if (isSpace(s.codeUnitAt(i))) {
      if (start >= 0) parts.add(s.substring(start, i));
      start = -1;
    } else if (start < 0) {
      start = i;
    }
  }
  if (start >= 0) parts.add(s.substring(start));
  return parts;
}
