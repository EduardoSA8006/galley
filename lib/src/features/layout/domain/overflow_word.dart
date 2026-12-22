/// Corte da palavra que não cabe na linha: onde o motor de texto a parte
/// entre dois caracteres, o layout de linhas escolhe outro ponto — uma
/// sílaba, com hífen, ou um caractere que não deixe uma letra sozinha.
///
/// Aqui só há texto: quem mede é o `line_layout.dart`. Toda varredura para
/// em [_maxReach] unidades, para que um texto sem espaço de muitos KiB não
/// custe o quadrado do tamanho.
library;

import 'package:galley/src/features/layout/domain/hyphenation.dart';

/// Como partir uma palavra que não cabe na linha: na sílaba, com hífen, se
/// há [hyphenator]; senão entre dois caracteres.
typedef OverflowRule = ({Hyphenator? hyphenator});

/// Regra para a palavra no deslocamento dado; `null` deixa o corte do motor
/// (`pre`, `nowrap`, `break-all`).
typedef OverflowRules = OverflowRule? Function(int offset);

/// Alcance das varreduras, em unidades UTF-16. Uma palavra maior que isso
/// não é de texto corrido: não ganha hífen.
const int _maxReach = 128;

const int _space = 0x20;
const int _zwj = 0x200D;
const int _objectReplacement = 0xFFFC;

final RegExp _letter = RegExp(r'^\p{L}$', unicode: true);
final RegExp _number = RegExp(r'^\p{N}$', unicode: true);
final RegExp _mark = RegExp(r'^\p{M}$', unicode: true);

bool _isLetter(int cp) => cp < 0x80
    ? (cp | 0x20) >= 0x61 && (cp | 0x20) <= 0x7A
    : _letter.hasMatch(String.fromCharCode(cp));

bool _isDigit(int cp) => cp < 0x80
    ? cp >= 0x30 && cp <= 0x39
    : _number.hasMatch(String.fromCharCode(cp));

bool _isMark(int cp) => cp >= 0x300 && _mark.hasMatch(String.fromCharCode(cp));

/// Escrita que quebra linha entre letras, sem espaço entre palavras
/// (tailandês, lao, birmanês, khmer, CJK, hangul, largura total): a quebra é
/// a do motor.
bool _breaksAnywhere(int cp) =>
    (cp >= 0x0E00 && cp <= 0x0EFF) ||
    (cp >= 0x1000 && cp <= 0x109F) ||
    (cp >= 0x1100 && cp <= 0x11FF) ||
    (cp >= 0x1780 && cp <= 0x17FF) ||
    (cp >= 0x2E80 && cp <= 0xA4CF) ||
    (cp >= 0xA960 && cp <= 0xA97F) ||
    (cp >= 0xAC00 && cp <= 0xD7FF) ||
    (cp >= 0xF900 && cp <= 0xFAFF) ||
    (cp >= 0xFF00 && cp <= 0xFFEF) ||
    (cp >= 0x1F000 && cp <= 0x1FAFF) ||
    (cp >= 0x20000 && cp <= 0x3FFFF);

bool _isAlnum(int cp) =>
    !_breaksAnywhere(cp) && (_isLetter(cp) || _isDigit(cp));

bool _isSpace(int cp) =>
    cp == _space ||
    (cp >= 0x09 && cp <= 0x0D) ||
    cp == 0x200B ||
    cp == 0x2028 ||
    cp == 0x2029;

bool _isHyphen(int cp) => cp == 0x2D || cp == 0x2010;

bool _isDash(int cp) => cp == 0x2013 || cp == 0x2014;

bool _isApostrophe(int cp) => cp == 0x27 || cp == 0x2019;

int _codePointAt(String s, int i) {
  final c = s.codeUnitAt(i);
  if ((c & 0xFC00) == 0xD800 && i + 1 < s.length) {
    final d = s.codeUnitAt(i + 1);
    if ((d & 0xFC00) == 0xDC00) {
      return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
    }
  }
  return c;
}

int _width(int cp) => cp > 0xFFFF ? 2 : 1;

int _codePointBefore(String s, int i) {
  final d = s.codeUnitAt(i - 1);
  if ((d & 0xFC00) == 0xDC00 && i >= 2) return _codePointAt(s, i - 2);
  return d;
}

// --------------------------------------------------------------- grafemas

bool _isRegionalIndicator(int cp) => cp >= 0x1F1E6 && cp <= 0x1F1FF;

/// Um corte de [text] em [i] parte um grafema: par substituto, marca
/// combinante, sequência com ZWJ, tom de pele, etiqueta ou bandeira.
bool splitsGrapheme(String text, int i) {
  if (i <= 0 || i >= text.length) return false;
  final unit = text.codeUnitAt(i);
  // Abaixo de U+0300 só o ZWJ antes junta alguma coisa.
  if (unit < 0x300) return text.codeUnitAt(i - 1) == _zwj && unit > _space;
  if ((unit & 0xFC00) == 0xDC00) {
    return (text.codeUnitAt(i - 1) & 0xFC00) == 0xD800;
  }
  final cp = _codePointAt(text, i);
  if (cp == _zwj ||
      (cp >= 0x1F3FB && cp <= 0x1F3FF) ||
      (cp >= 0xE0020 && cp <= 0xE007F) ||
      text.codeUnitAt(i - 1) == _zwj) {
    return true;
  }
  if (_isRegionalIndicator(cp)) {
    var before = 0;
    for (
      var k = i;
      k > 0 &&
          before < _maxReach &&
          _isRegionalIndicator(_codePointBefore(text, k));
      k -= 2
    ) {
      before++;
    }
    return before.isOdd;
  }
  return _isMark(cp);
}

/// Início do grafema que contém (ou termina em) [i], com [i] > 0.
int graphemeStart(String text, int i) {
  i--;
  for (var n = 0; n < _maxReach && splitsGrapheme(text, i); n++) {
    i--;
  }
  return i;
}

/// Fim do grafema que começa em [i], com [i] < `text.length`.
int graphemeEnd(String text, int i) {
  i++;
  for (var n = 0; n < _maxReach && splitsGrapheme(text, i); n++) {
    i++;
  }
  return i;
}

// ------------------------------------------------------------------ cortes

/// Pontuação que o Unicode não separa da letra ou do número antes dela
/// (UAX #14), fora da ASCII.
const String _joinsBefore =
    '\u2019\u201D\u201C\u00BB\u00AB\u203A\u2039\u2026'
    '\u2010\u2013\u2011\u00B7';

/// Pontuação que não se separa da letra ou do número depois dela.
const String _joinsAfter =
    '._,:;@&=#%+\$\'"*~^`<>(\\\u2019\u201C\u201D'
    '\u00AB\u00BB';

/// Uma linha que termina em [end] parte uma palavra (ou endereço, número,
/// código) de [text]: ali não há quebra possível, só o corte do motor quando
/// a palavra não cabe.
bool cutsWord(String text, int end) {
  if (end <= 0 || end >= text.length) return false;
  final before = text.codeUnitAt(end - 1);
  if (before == _space) return false;
  final next = _codePointAt(text, end);
  if (_isSpace(next) || next == _objectReplacement || _breaksAnywhere(next)) {
    return false;
  }
  final last = _codePointBefore(text, end);
  if (_isAlnum(last) || _isMark(last)) {
    return next < 0x7F
        ? next > _space
        : _isAlnum(next) || _joinsBefore.contains(String.fromCharCode(next));
  }
  return _isAlnum(next) && _joinsAfter.contains(String.fromCharCode(last));
}

/// Há quebra possível entre `i − 1` e `i` pelos caracteres (espaço, hífen,
/// U+00AD, objeto, escrita sem espaço).
bool _opportunity(String text, int i) {
  final before = _codePointBefore(text, i);
  final after = _codePointAt(text, i);
  return _isSpace(before) ||
      _isSpace(after) ||
      before == kSoftHyphen ||
      _isHyphen(before) ||
      _isDash(before) ||
      after == 0x2014 ||
      before == _objectReplacement ||
      after == _objectReplacement ||
      _breaksAnywhere(before) ||
      _breaksAnywhere(after);
}

/// Letras e números de `[from, to)`, um por grafema, contados até 2.
int _alnumUpTo2(String text, int from, int to) {
  var count = 0;
  for (var i = from; i < to && count < 2;) {
    final cp = _codePointAt(text, i);
    if (_isAlnum(cp)) count++;
    i += _width(cp);
  }
  return count;
}

/// Há em `[from, to)` algo que se vê além de caixas embutidas (o recuo da
/// primeira linha é uma): a linha pode terminar em [to].
bool hasTextBefore(String text, int from, int to) {
  for (var i = from; i < to; i++) {
    final c = text.codeUnitAt(i);
    if (!_isSpace(c) && c != _objectReplacement && c != kSoftHyphen) {
      return true;
    }
  }
  return false;
}

/// Corte por caractere da linha `[start, end)`, que parte uma palavra em
/// [end]: o do motor, recuado quando uma letra (ou só a pontuação) ficaria
/// sozinha de um dos lados. Devolve [end] se não há corte melhor; sempre
/// maior que [start].
int characterCut(String text, int start, int end) {
  // A palavra, até onde há quebra possível.
  var from = end;
  while (from > start &&
      end - from < _maxReach &&
      (from == end || !_opportunity(text, from))) {
    from--;
  }
  var to = end;
  while (to < text.length &&
      to - end < _maxReach &&
      (to == end || !_opportunity(text, to))) {
    to++;
  }
  // Só um começo de palavra no fim da linha: vai inteiro com o resto.
  final wholeWord = from > start && hasTextBefore(text, start, from)
      ? from
      : end;
  if (_alnumUpTo2(text, from, end) < 2) return wholeWord;
  var cut = end;
  while (_alnumUpTo2(text, cut, to) < 2) {
    cut = graphemeStart(text, cut);
    if (cut <= from || _alnumUpTo2(text, from, cut) < 2) return wholeWord;
  }
  return cut;
}

// ----------------------------------------------------------------- sílabas

/// Pontos em que a palavra de [text] partida em [end] aceita um hífen, em
/// ordem crescente, e o início dela ([start], onde a linha pode terminar se
/// nenhum couber).
typedef Syllables = ({int start, List<int> points});

/// As sílabas, por [h], da palavra que o corte em [end] parte; `null` se não
/// é palavra de texto corrido — endereço, e-mail, código, número, onde um
/// hífen mudaria o sentido — ou se ela não tem ponto de quebra.
Syllables? syllablesAt(String text, int end, Hyphenator h) {
  // O trecho sem espaço nem travessão em volta do corte.
  bool edge(int cp) =>
      _isSpace(cp) ||
      _isDash(cp) ||
      cp == 0x2026 ||
      cp == _objectReplacement ||
      _breaksAnywhere(cp);
  var from = end;
  while (from > 0) {
    final cp = _codePointBefore(text, from);
    if (edge(cp)) break;
    from -= _width(cp);
    if (end - from > _maxReach) return null;
  }
  var to = end;
  while (to < text.length) {
    final cp = _codePointAt(text, to);
    if (edge(cp)) break;
    to += _width(cp);
    if (to - end > _maxReach) return null;
  }
  if (!_isPlain(text, from, to)) return null;

  bool inWord(int cp) =>
      _isLetter(cp) || _isMark(cp) || cp == kSoftHyphen || _isApostrophe(cp);
  var a = end;
  while (a > from) {
    final cp = _codePointBefore(text, a);
    if (!inWord(cp)) break;
    a -= _width(cp);
  }
  var b = end;
  while (b < to) {
    final cp = _codePointAt(text, b);
    if (!inWord(cp)) break;
    b += _width(cp);
  }
  // Apóstrofos (e U+00AD) só valem entre letras.
  while (a < b && !_isLetter(_codePointAt(text, a))) {
    a++;
  }
  while (b > a) {
    final cp = _codePointBefore(text, b);
    if (_isLetter(cp) || _isMark(cp)) break;
    b--;
  }
  if (a >= b) return null;

  // A palavra sem os U+00AD, com a posição de cada unidade em [text].
  final word = StringBuffer();
  final at = <int>[];
  for (var i = a; i < b; i++) {
    final c = text.codeUnitAt(i);
    if (c == kSoftHyphen) continue;
    word.writeCharCode(c);
    at.add(i);
  }
  final points = [
    for (final p in h.breakpoints(word.toString()))
      // Num U+00AD o motor já quebra; dentro de um grafema, nunca.
      if (at[p] == at[p - 1] + 1 && !splitsGrapheme(text, at[p])) at[p],
  ];
  if (points.isEmpty) return null;
  final afterHyphen = a > from && _isHyphen(_codePointBefore(text, a));
  return (start: afterHyphen ? a : from, points: points);
}

/// Marcas que só aparecem em endereço, código ou expressão.
const String _codeLike = r'/\@_#$%&+=<>{}|~^`';

/// `[from, to)` é texto corrido: palavras com apóstrofos e hífens, e
/// pontuação só nas pontas.
bool _isPlain(String text, int from, int to) {
  var first = -1;
  var last = -1;
  for (var i = from; i < to;) {
    final cp = _codePointAt(text, i);
    if (_isLetter(cp)) {
      if (first < 0) first = i;
      last = i + _width(cp);
    }
    i += _width(cp);
  }
  if (first < 0) return false;
  var lower = false;
  for (var i = from; i < to;) {
    final cp = _codePointAt(text, i);
    if (_isDigit(cp) || (cp < 0x80 && _codeLike.contains(text[i]))) {
      return false;
    }
    if (i < first) {
      // `.nome`, `:nome`: um seletor, uma extensão.
      if (cp == 0x2E || cp == 0x3A) return false;
    } else if (i < last) {
      if (_isLetter(cp)) {
        final c = String.fromCharCode(cp);
        final isLower = c != c.toUpperCase();
        // `nomeComposto`: identificador.
        if (lower && !isLower && c != c.toLowerCase()) return false;
        lower = isLower;
      } else {
        if (!_isMark(cp) &&
            cp != kSoftHyphen &&
            cp != 0x2011 &&
            !_isApostrophe(cp) &&
            !_isHyphen(cp)) {
          return false;
        }
        if (!_isMark(cp) && cp != kSoftHyphen) lower = false;
      }
    } else if (cp == 0x28 || cp == 0x5B) {
      // `nome(`, `nome[`: chamada, índice.
      return false;
    }
    i += _width(cp);
  }
  return true;
}
