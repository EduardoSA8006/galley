/// Contrato da hifenização: o layout só fala com [Hyphenator] e com uma
/// [HyphenatorLookup]; o motor (Liang, padrões TeX) e o catálogo de padrões
/// ficam em `data/` e são injetados de fora.
library;

/// Hifenizador de um idioma.
abstract interface class Hyphenator {
  /// Mínimo de letras antes do primeiro ponto de quebra.
  int get leftMin;

  /// Mínimo de letras depois do último ponto de quebra.
  int get rightMin;

  /// Índices UTF-16 **dentro de [word]** onde cabe um hífen, em ordem
  /// crescente; o índice `i` quer dizer "entre `word[i - 1]` e `word[i]`".
  ///
  /// Comparação sem distinção de maiúsculas. Palavra com algo que não seja
  /// letra (ou apóstrofo interno) devolve `[]`; também nenhuma posição a
  /// menos de [leftMin] letras do início ou [rightMin] do fim.
  List<int> breakpoints(String word);
}

/// Hifenizador para uma etiqueta de idioma BCP 47 (`pt-BR`, `en`…), ou
/// `null` se não houver padrões para ela.
typedef HyphenatorLookup = Hyphenator? Function(String languageTag);

/// Hífen condicional (U+00AD, `&shy;`).
const int kSoftHyphen = 0x00AD;

/// Palavra candidata: letras (`\p{L}`) com apóstrofos (`'` ou U+2019) só
/// entre letras. O U+00AD entra no casamento para que a palavra que já o
/// tenha seja reconhecida inteira e pulada.
final RegExp _word = RegExp(
  "[\\p{L}\u00AD]+(?:['\u2019][\\p{L}\u00AD]+)*",
  unicode: true,
);

/// Insere U+00AD em [text] nos pontos de quebra de [h].
///
/// Só em palavras de letras (com apóstrofos internos) que tenham pelo menos
/// `leftMin + rightMin` letras e nenhum U+00AD já presente (respeita a
/// hifenização manual do autor). Sem nenhuma inserção, devolve [text].
String insertSoftHyphens(String text, Hyphenator h) {
  final minLetters = h.leftMin + h.rightMin;
  StringBuffer? out;
  var copied = 0;
  for (final match in _word.allMatches(text)) {
    final start = match.start;
    final end = match.end;
    if (end - start < minLetters) continue;
    final word = text.substring(start, end);
    if (word.contains('\u00AD')) continue;
    final points = h.breakpoints(word);
    if (points.isEmpty) continue;
    out ??= StringBuffer();
    out.write(text.substring(copied, start));
    var last = 0;
    for (final p in points) {
      out
        ..write(word.substring(last, p))
        ..writeCharCode(kSoftHyphen);
      last = p;
    }
    out.write(word.substring(last));
    copied = end;
  }
  if (out == null) return text;
  out.write(text.substring(copied));
  return out.toString();
}
