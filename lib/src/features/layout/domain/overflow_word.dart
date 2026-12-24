/// Corte da palavra que não cabe na linha: onde o motor de texto a parte
/// entre dois caracteres, o layout de linhas escolhe outro ponto — uma
/// sílaba, com hífen, ou um caractere que não deixe uma letra sozinha.
///
/// Aqui só há texto: quem mede é o `line_layout.dart`. Toda varredura para
/// em [_maxReach] unidades, para que um texto sem espaço de muitos KiB não
/// custe o quadrado do tamanho.
library;

import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart'
    show kInlineSpace, kInlineSpaceStart;

/// Como partir uma palavra que não cabe na linha: na sílaba, com hífen, se
/// há [hyphenator]; senão entre dois caracteres.
typedef OverflowRule = ({Hyphenator? hyphenator});

/// Regra para a palavra no deslocamento dado; `null` deixa o corte do motor
/// (`pre`, `nowrap`).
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

/// Espaço, em branco ou sem largura, em que a linha pode quebrar.
bool isBreakingSpace(int unit) => _isSpace(unit);

/// Pontuação que nunca começa uma linha, também a de largura total.
bool neverStartsLine(int unit) =>
    unit > _space &&
    (_neverStarts.contains(String.fromCharCode(unit)) ||
        _closesWide.contains(String.fromCharCode(unit)));

/// Espaço que não quebra (U+00A0, U+202F): separa palavras, mas o motor junta
/// as duas numa só ao decidir se cabem.
bool _isGlue(int cp) => cp == 0xA0 || cp == 0x202F;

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
    '._,:;@&=#%+\$\'"*~^`<>([{\\\u2019\u201C\u201D'
    '\u00AB\u00BB';

/// Pontuação que nunca começa uma linha (UAX #14, sem espaço antes dela).
const String _neverStarts = ')]}!?.,:;/\u2019\u201D';

/// O mesmo, na escrita CJK.
const String _closesWide = '、。，．：；！？）］｝」』】〉》〕…·・';

/// Uma linha que termina em [end] parte uma palavra (ou endereço, número,
/// código) de [text]: ali não há quebra possível, só o corte do motor quando
/// a palavra não cabe.
bool cutsWord(String text, int end) {
  if (end <= 0 || end >= text.length) return false;
  final before = text.codeUnitAt(end - 1);
  // Depois de uma quebra forçada, a palavra começa a linha dela, mesmo com
  // um caractere que nunca começa linha (`<br/>’Tis`).
  if (before == _space || before == 0x0A) return false;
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
  return _neverStarts.contains(String.fromCharCode(next)) ||
      ((_isAlnum(next) || next == last) &&
          _joinsAfter.contains(String.fromCharCode(last)));
}

/// Há quebra possível entre `i − 1` e `i` pelos caracteres (espaço, hífen,
/// U+00AD, objeto, escrita sem espaço), ou um limite de palavra num espaço que
/// não quebra.
bool _opportunity(String text, int i) {
  final before = _codePointBefore(text, i);
  final after = _codePointAt(text, i);
  return _isSpace(before) ||
      _isSpace(after) ||
      _isGlue(before) ||
      _isGlue(after) ||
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

/// O corte em [cut] deixa uma letra (ou número) só, ou nenhuma, do lado de
/// lá até [to]: no resto da palavra partida ou, num corte ao lado de
/// pontuação, no trecho todo.
bool _strandsAfter(String text, int cut, int to) {
  if (_alnumUpTo2(text, cut, to) < 2) return true;
  if (!_isAlnum(_codePointAt(text, cut)) || cut == 0) return false;
  final before = _codePointBefore(text, cut);
  if (!_isAlnum(before) && !_isMark(before)) return false;
  var i = cut + _width(_codePointAt(text, cut));
  while (i < to && _isMark(_codePointAt(text, i))) {
    i += _width(_codePointAt(text, i));
  }
  return i < to && !_isAlnum(_codePointAt(text, i));
}

/// Há em `[from, to)` algo que se vê além de caixas embutidas (o recuo da
/// primeira linha é uma) e do espaço de um elemento em linha: a linha pode
/// terminar em [to].
bool hasTextBefore(String text, int from, int to) {
  for (var i = from; i < to; i++) {
    final c = text.codeUnitAt(i);
    if (!_isSpace(c) &&
        c != _objectReplacement &&
        c != kSoftHyphen &&
        c != kInlineSpace &&
        c != kInlineSpaceStart) {
      return true;
    }
  }
  return false;
}

/// Fim melhor para a linha `[start, end)`, cortada pelo motor numa palavra
/// com espaço de elemento em linha; `null` se não há. O espaço do começo vai
/// com o texto dele para a linha seguinte. Os do fim ([endsElement]) que não
/// cabem ficam pendurados no fim da linha, todos os seguidos, com os espaços
/// em branco e a quebra que os seguem; também os de elementos vazios, se
/// nada mais vem na linha ([isMark]: recuo ou espaço de elemento).
int? inlineSpaceCut(
  String text,
  int start,
  int end, {
  required bool Function(int) endsElement,
  required bool Function(int) isMark,
}) {
  for (var i = end - 1; i > start && end - i < _maxReach; i--) {
    if (text.codeUnitAt(i) == kInlineSpaceStart &&
        hasTextBefore(text, start, i)) {
      return i;
    }
    if (_opportunity(text, i)) break;
  }
  if (!endsElement(end)) return null;
  final n = text.length;
  var to = end + 1;
  while (to < n && (text.codeUnitAt(to) == _space || endsElement(to))) {
    to++;
  }
  var rest = to;
  while (rest < n && (text.codeUnitAt(rest) == _space || isMark(rest))) {
    rest++;
  }
  if (rest == n) return n;
  return text.codeUnitAt(rest) == 0x0A ? rest + 1 : to;
}

/// [i], o começo de uma palavra, recuado para antes da pontuação que a abre
/// (`…`, `“`): ela não fica sozinha no fim da linha. Se o que vem antes da
/// pontuação é outra palavra (`fim…começo`) ou um travessão, depois do qual a
/// linha pode terminar, é [i] mesmo.
int beforeOpening(String text, int i) {
  var s = i;
  while (s > 0) {
    final cp = _codePointBefore(text, s);
    if (_isSpace(cp) || _isGlue(cp) || cp == _objectReplacement) break;
    if (i - s >= _maxReach ||
        _isLetter(cp) ||
        _isDigit(cp) ||
        _isMark(cp) ||
        _isDash(cp) ||
        _breaksAnywhere(cp)) {
      return i;
    }
    s -= _width(cp);
  }
  return s;
}

/// A linha `[start, end)` só tem a pontuação que abre a palavra seguinte
/// (`…`, `«…`, `...`): o motor pode quebrar ali.
bool holdsOnlyOpening(String text, int start, int end) {
  final last = text.codeUnitAt(end - 1);
  if (last != 0x2026 && last != _dot) return false;
  return end < text.length &&
      _isLetter(_codePointAt(text, end)) &&
      beforeOpening(text, end) <= start;
}

/// A palavra que contém [at], numa linha que começa em [start], até onde há
/// quebra possível.
(int, int) _wordAround(String text, int start, int at) {
  var from = at;
  while (from > start &&
      at - from < _maxReach &&
      (from == at || !_opportunity(text, from))) {
    from--;
  }
  var to = at;
  while (to < text.length &&
      to - at < _maxReach &&
      (to == at || !_opportunity(text, to))) {
    to++;
  }
  return (from, to);
}

/// Cortar em [cut] a linha que começa em [start] deixa uma letra (ou só a
/// pontuação) sozinha de um dos lados.
bool strandsLetter(String text, int start, int cut) {
  final (from, to) = _wordAround(text, start, cut);
  return _alnumUpTo2(text, from, cut) < 2 || _strandsAfter(text, cut, to);
}

/// Corte por caractere da linha `[start, end)`, que parte uma palavra em
/// [end]: o do motor, recuado quando uma letra (ou só a pontuação) ficaria
/// sozinha de um dos lados. Devolve [end] se não há corte melhor; sempre
/// maior que [start].
int characterCut(String text, int start, int end) {
  final (from, to) = _wordAround(text, start, end);
  // Só um começo de palavra no fim da linha: vai inteiro com o resto.
  int wholeWord() {
    final word = beforeOpening(text, from);
    return hasTextBefore(text, start, word) ? word : end;
  }

  if (_alnumUpTo2(text, from, end) < 2) return wholeWord();
  var cut = end;
  while (_strandsAfter(text, cut, to)) {
    cut = graphemeStart(text, cut);
    if (cut <= from || _alnumUpTo2(text, from, cut) < 2) return wholeWord();
  }
  return cut;
}

// ----------------------------------------------------------------- sílabas

/// Pontos em que a palavra de [text] partida em [end] aceita um hífen, em
/// ordem crescente, e o início dela ([start], onde a linha pode terminar se
/// nenhum couber). [notation]: onde começa a notação colada ao fim da palavra
/// (`[1]`, `(es)`, `¹`), ou −1: a linha pode terminar ali, com a palavra
/// inteira.
typedef Syllables = ({int start, List<int> points, int notation});

const int _dot = 0x2E;

/// Três pontos seguidos que começam em [i]: reticências em ASCII.
bool _dotsAt(String text, int i) =>
    i >= 0 &&
    i + 2 < text.length &&
    text.codeUnitAt(i) == _dot &&
    text.codeUnitAt(i + 1) == _dot &&
    text.codeUnitAt(i + 2) == _dot;

/// As sílabas, por [h], da palavra que o corte em [end] parte; `null` se não
/// é palavra de texto corrido — endereço, e-mail, código, número, onde um
/// hífen mudaria o sentido — ou se ela não tem ponto de quebra. Um corte na
/// pontuação colada à palavra (`palavra[1]`) usa as sílabas dela.
Syllables? syllablesAt(String text, int end, Hyphenator h) {
  // O trecho sem espaço, travessão nem reticências em volta do corte.
  bool edge(int cp) =>
      _isSpace(cp) ||
      _isGlue(cp) ||
      _isDash(cp) ||
      cp == 0x2026 ||
      cp == _objectReplacement ||
      _breaksAnywhere(cp);
  var from = end;
  while (from > 0) {
    final cp = _codePointBefore(text, from);
    if (edge(cp) || (cp == _dot && _dotsAt(text, from - 3))) break;
    from -= _width(cp);
    if (end - from > _maxReach) return null;
  }
  var to = end;
  while (to < text.length) {
    final cp = _codePointAt(text, to);
    if (edge(cp) || (cp == _dot && _dotsAt(text, to))) break;
    to += _width(cp);
    if (to - end > _maxReach) return null;
  }
  if (!_isPlain(text, from, to) || _besideAddress(text, from, to)) return null;

  bool inWord(int cp) =>
      _isLetter(cp) || _isMark(cp) || cp == kSoftHyphen || _isApostrophe(cp);
  // Da palavra do corte para trás, até uma com sílaba que a linha possa usar.
  for (var at = end; at > from;) {
    var a = at;
    while (a > from) {
      final cp = _codePointBefore(text, a);
      if (!inWord(cp)) break;
      a -= _width(cp);
    }
    var b = at;
    while (b < to) {
      final cp = _codePointAt(text, b);
      if (!inWord(cp)) break;
      b += _width(cp);
    }
    final points = _pointsOf(text, a, b, h);
    final afterHyphen = a > from && _isHyphen(_codePointBefore(text, a));
    if (points.isNotEmpty && (at == end || points.first <= end)) {
      return (
        start: afterHyphen ? a : from,
        points: points,
        notation: b < to && _startsNotation(_codePointAt(text, b)) ? b : -1,
      );
    }
    // Num hífen do livro a linha já pode terminar.
    if (a == from || afterHyphen) return null;
    at = a - _width(_codePointBefore(text, a));
  }
  return null;
}

/// Começo de chamada de nota ou de flexão: `[`, `(`, algarismo sobrescrito.
bool _startsNotation(int cp) => cp == 0x5B || cp == 0x28 || _isDigit(cp);

/// Endereço, e-mail ou caminho num trecho vizinho: `/`, `\`, `@`, `www.` ou
/// domínio. Abreviatura (`S.A.`, `a.C.`) e número não são.
final RegExp _address = RegExp(
  r'[/\\@]|[\p{L}\p{N}]{2}\.[\p{Ll}]',
  unicode: true,
);

/// O trecho `[from, to)` de [text] está colado, por travessão ou reticências,
/// a um endereço: o hífen pareceria parte dele. Na dúvida é prosa: `...` e
/// `--` são reticências e travessão em muitos livros.
bool _besideAddress(String text, int from, int to) {
  bool stop(int cp) =>
      _isSpace(cp) ||
      _isGlue(cp) ||
      cp == _objectReplacement ||
      _breaksAnywhere(cp);
  var a = from;
  while (a > 0 && from - a < _maxReach) {
    final cp = _codePointBefore(text, a);
    if (stop(cp)) break;
    a -= _width(cp);
  }
  var b = to;
  while (b < text.length && b - to < _maxReach) {
    final cp = _codePointAt(text, b);
    if (stop(cp)) break;
    b += _width(cp);
  }
  if (a == from && b == to) return false;
  for (final side in [text.substring(a, from), text.substring(to, b)]) {
    for (final part in side.split(_joints)) {
      if (_address.hasMatch(part) && !_isPlain(part, 0, part.length)) {
        return true;
      }
    }
  }
  return false;
}

final RegExp _joints = RegExp(r'[\u2013\u2014\u2026]|\.{3}');

/// Os pontos de quebra da palavra `[a, b)` de [text], em ordem crescente.
List<int> _pointsOf(String text, int a, int b, Hyphenator h) {
  // Apóstrofos (e U+00AD) só valem entre letras.
  while (a < b && !_isLetter(_codePointAt(text, a))) {
    a++;
  }
  while (b > a) {
    final cp = _codePointBefore(text, b);
    if (_isLetter(cp) || _isMark(cp)) break;
    b--;
  }
  if (a >= b) return const [];

  // A palavra sem os U+00AD, com a posição de cada unidade em [text].
  final word = StringBuffer();
  final at = <int>[];
  for (var i = a; i < b; i++) {
    final c = text.codeUnitAt(i);
    if (c == kSoftHyphen) continue;
    word.writeCharCode(c);
    at.add(i);
  }
  return [
    for (final p in h.breakpoints(word.toString()))
      // Num U+00AD o motor já quebra; dentro de um grafema, nunca.
      if (at[p] == at[p - 1] + 1 && !splitsGrapheme(text, at[p])) at[p],
  ];
}

/// Marcas que só aparecem em endereço, código ou expressão.
const String _codeLike = r'/\@_#$%&+=<>{}|~^`';

/// Chamadas de nota no fim do trecho: `[1]`, `[12][13]`, `¹`. `[0]` é índice.
final RegExp _noteMarks = RegExp(
  r'(?:(?:\[[1-9][0-9]{0,2}\])+|[\u00B9\u00B2\u00B3\u2070\u2074-\u2079]+)'
  r'(?=[^\p{L}\p{N}\[(]*$)',
  unicode: true,
);

/// Flexão entre parênteses colada à palavra: `programador(es)`. Só estas
/// terminações: `nome(x)` é chamada.
final RegExp _inflection = RegExp(
  r'(?<=\p{Ll})\((?:a|o|e|s|n|as|os|es|is|en|in|ões|ães|eis)\)(?=[^\p{N}\[(]*$)',
  unicode: true,
);

/// Ênfase de texto puro em volta da palavra: `_palavra_`. Só de um lado, ou
/// dobrado, é identificador.
final RegExp _emphasis = RegExp(
  r'^([^\p{L}\p{N}_]*)_([^_]+)_([^\p{L}\p{N}_]*)$',
  unicode: true,
);

/// Prefixos de sobrenome seguidos de maiúscula (`MacGregor`): não é
/// identificador.
final RegExp _namePrefix = RegExp(r'^(?:Ma?c|Fitz)$');

/// Aspas de abertura que podem vir coladas a um apóstrofo ou hífen
/// (`dell’«Indipendenza»`).
bool _isOpeningQuote(int cp) => cp == 0xAB || cp == 0x201C || cp == 0x201E;

/// `[from, to)` é texto corrido: palavras com apóstrofos e hífens, e
/// pontuação só nas pontas.
bool _isPlain(String text, int from, int to) {
  if (_isPlainText(text, from, to)) return true;
  // Raro: o que parece código mas é notação de texto, sem ela.
  final whole = text.substring(from, to);
  final bare = whole
      .replaceFirstMapped(_emphasis, (m) => '${m[1]}${m[2]}${m[3]}')
      .replaceFirst(_noteMarks, '')
      .replaceFirst(_inflection, '');
  return bare.length != whole.length && _isPlainText(bare, 0, bare.length);
}

bool _isPlainText(String text, int from, int to) {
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
  // Início da palavra (entre apóstrofos e hífens) e o caractere anterior.
  var word = first;
  var previous = 0;
  for (var i = from; i < to;) {
    final cp = _codePointAt(text, i);
    if (_isDigit(cp) || (cp < 0x80 && _codeLike.contains(text[i]))) {
      return false;
    }
    if (i < first) {
      // `.nome`, `:nome`: um seletor, uma extensão.
      if (cp == _dot || cp == 0x3A) return false;
    } else if (i < last) {
      if (_isLetter(cp)) {
        final c = String.fromCharCode(cp);
        final isLower = c != c.toUpperCase();
        // `nomeComposto`: identificador.
        if (lower &&
            !isLower &&
            c != c.toLowerCase() &&
            !_namePrefix.hasMatch(text.substring(word, i))) {
          return false;
        }
        lower = isLower;
      } else if (!_isMark(cp) && cp != kSoftHyphen) {
        final joins = _isApostrophe(cp) || _isHyphen(cp) || cp == 0x2011;
        final opens =
            _isOpeningQuote(cp) &&
            (_isApostrophe(previous) || _isHyphen(previous));
        if (!joins && !opens) return false;
        lower = false;
        word = i + 1;
      }
    } else if (cp == 0x28 || cp == 0x5B) {
      // `nome(`, `nome[`: chamada, índice.
      return false;
    }
    previous = cp;
    i += _width(cp);
  }
  return true;
}
