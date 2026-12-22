/// Segmentação de frases por regras, sem dependência (spec §7b, TTS):
/// terminadores, fechamentos, abreviações por idioma e partição das frases
/// longas para o limite dos motores de fala.
library;

import 'package:meta/meta.dart';

/// Tamanho máximo de uma frase, em unidades UTF-16; acima dele a frase é
/// partida (limite dos motores de TTS).
const int kMaxSentenceChars = 300;

/// Abreviações que não terminam frase, pela subtag primária do idioma.
///
/// A comparação é exata, com a palavra sem o ponto final (`e.g`, `z.B`
/// guardam os pontos internos). Idioma ausente ou fora da lista usa a união
/// de todas: juntar duas frases é melhor que partir num `Sr.`.
///
/// `etc` e `ex` ficam de fora: antes de minúscula o ponto já não encerra
/// ([nextSentence]), e antes de maiúscula quase sempre encerra ("arroz,
/// feijão etc. Depois", "meu ex. Ele"). `No` só vale antes de número
/// ("No. 5", "No. #5", "No. IV"; `"No." He left.` são duas frases). `av` e os
/// títulos (`Capt`, `Col`, `Gen`…) não valem para um idioma declarado sem
/// lista: lá podem ser palavra comum e terminar frase (em sueco, "Han stängde
/// av.").
const Map<String, Set<String>> kSentenceAbbreviations = {
  'pt': {
    'Sr', 'Sra', 'Srta', 'Dr', 'Dra', 'Prof', 'Profa', 'Exmo', 'Exma', //
    'pág', 'págs', 'cap', 'fig', 'vol', 'núm', 'art', 'obs', 'aprox', 'tel',
    'p', 'pp', 'séc', 'sec', 'n', 'av', 'col', 'ed',
    'Cel', 'Gen',
  },
  'en': {
    'Mr', 'Mrs', 'Ms', 'Dr', 'Prof', 'St', 'Jr', 'Sr', 'vs', 'e.g', 'i.e', //
    'cf', 'Fig', 'No', 'Vol', 'p', 'pp', 'approx',
    'Capt', 'Rev', 'Gen', 'Lt', 'Col', 'Mt', 'Sgt',
  },
  'es': {'Sr', 'Sra', 'Srta', 'Dr', 'Dra', 'Ud', 'Uds', 'pág', 'núm'},
  'fr': {'M', 'Mme', 'Mlle', 'Dr', 'Pr', 'p'},
  'de': {'Hr', 'Fr', 'Dr', 'Prof', 'Nr', 'z.B', 'bzw', 'ca', 'S', 'vgl'},
};

/// A união de [kSentenceAbbreviations], para idioma ausente ou sem lista.
final Set<String> _allAbbreviations = {
  for (final set in kSentenceAbbreviations.values) ...set,
};

/// A união para idioma declarado sem lista (ver [kSentenceAbbreviations]).
final Set<String> _unlistedAbbreviations = _allAbbreviations.difference({
  'av', 'Capt', 'Rev', 'Gen', 'Lt', 'Col', 'Mt', 'Sgt', 'Cel', //
});

Set<String> _abbreviationsFor(String? language) {
  if (language == null) return _allAbbreviations;
  var end = language.length;
  for (var i = 0; i < language.length; i++) {
    final c = language.codeUnitAt(i);
    if (c == 0x2D || c == 0x5F) {
      end = i;
      break;
    }
  }
  final primary = language.substring(0, end).toLowerCase();
  if (primary.isEmpty || primary == 'und') return _allAbbreviations;
  return kSentenceAbbreviations[primary] ?? _unlistedAbbreviations;
}

/// A próxima frase de [text] a partir de [from], ou `null` se só restam
/// brancos.
///
/// Pula os brancos (inclusive `\n`) a partir de [from]; `end` é exclusivo e
/// não inclui brancos finais. Quebra em `\n`, e depois de um terminador
/// (`.` `!` `?` `…` `...` `。` `！` `？` `．` `｡` `؟` `۔` `।` `॥` `։`)
/// seguido dos fechamentos (aspas, parênteses, colchetes e as unidades em
/// que [isCloser] é verdadeiro, como a chamada de nota) e de branco ou fim;
/// `'` `“` `‘` `«` colados ao terminador e `»` depois de um espaço também
/// fecham, se depois deles vem branco ou fim (`„Hallo.“`, `« Viens. »`);
/// com `,` `;` `:` ou `.` depois desse `»`, a frase segue
/// (`« Viens ! », dit-il.`);
/// os terminadores de CJK (`。` `！` `？` `．` `｡`) quebram também sem branco
/// depois.
///
/// Não quebra:
///
/// - num `.` depois de uma abreviação de [language] ou de uma inicial
///   maiúscula, ou antes de `º`/`ª` que não seja [isCloser];
/// - num `.` ou `．` entre dígitos (inclusive os de largura inteira), se o
///   segundo não começa um trecho [isCloser], num `．` depois de uma inicial (`Ｊ．Ｋ．`) ou
///   de uma frase que até ali só tem números (`１．はじめに`,
///   `１．２．はじめに`), nem em `．．．` sem branco depois;
/// - em `.` `!` `?` ou reticências seguidos, na mesma linha, de branco e
///   minúscula, com ou sem travessão (`—` `–` `―`, ou `-` seguido de
///   branco) e aspas de abertura antes dela
///   (`— Olá! — disse ele.`). Só vale em escritas com caixa, e só se a
///   minúscula está a menos de [maxChars] do começo da frase.
///
/// Uma frase com mais de [maxChars] unidades é partida, entre
/// `maxChars ~/ 2` e `maxChars`, depois do último terminador (com os
/// fechamentos) que não a encerrou por causa da minúscula; senão no último
/// `;`, `:`, `,` ou branco; sem nenhum, em `maxChars`, recuando uma
/// unidade para não cortar um par substituto.
({int start, int end})? nextSentence(
  String text,
  int from, {
  String? language,
  int maxChars = kMaxSentenceChars,
  bool Function(int offset)? isCloser,
}) {
  assert(maxChars >= 2, 'maxChars precisa de pelo menos duas unidades');
  final n = text.length;
  var start = from < 0 ? 0 : from;
  while (start < n && _isSpace(text.codeUnitAt(start))) {
    start++;
  }
  if (start >= n) return null;

  final limit = start + maxChars;
  Set<String>? abbreviations;
  // Fim do último terminador pulado por causa da minúscula: o melhor lugar
  // para partir, se a frase juntada passar do limite.
  var soft = -1;
  var i = start;
  while (i < n) {
    if (i >= limit) {
      // Branco até a quebra de linha ou o fim: a frase termina em limit.
      var j = i;
      while (j < n && _isSpace(text.codeUnitAt(j)) && !_isLineBreak(text, j)) {
        j++;
      }
      if (j >= n || _isLineBreak(text, j)) {
        return (start: start, end: _trimEnd(text, start, i));
      }
      return _partition(text, start, maxChars, soft);
    }
    final c = text.codeUnitAt(i);
    // Caminho rápido: letras latinas, gregas e cirílicas e o espaço (quase
    // todo o texto) não são terminador nem quebra de linha.
    if (c > 0x3F ? c < 0x0589 : c == 0x20) {
      i++;
      continue;
    }
    if (_isLineBreak(text, i)) {
      return (start: start, end: _trimEnd(text, start, i));
    }
    if (!_isTerminator(c)) {
      i++;
      continue;
    }

    // Sequência de terminadores (`?!`, `...`, `…`).
    final runStart = i;
    var dots = 0;
    var wideDots = 0;
    var hard = false; // encerra mesmo antes de minúscula
    var cjk = false;
    while (i < n && _isTerminator(text.codeUnitAt(i))) {
      final t = text.codeUnitAt(i);
      if (t == 0x2E) {
        dots++;
      } else if (t == 0xFF0E) {
        wideDots++;
      } else if (t != 0x2026 && t != 0x21 && t != 0x3F) {
        hard = true;
        if (_isCjkTerminator(t)) cjk = true;
      }
      i++;
      // Passou do limite: a frase será partida de qualquer jeito, e varrer
      // o resto da sequência a cada pedaço seria quadrático.
      if (i > limit) return _partition(text, start, maxChars, soft);
    }
    // Um `．` sozinho é ponto final; `．．．` são reticências.
    if (wideDots == 1) hard = cjk = true;
    final single = i - runStart == 1;
    final singleDot = single && dots == 1;

    if (single && wideDots == 1 && runStart > start && i < n) {
      final prev = text.codeUnitAt(runStart - 1);
      if (_isDigit(prev) &&
          _isDigit(text.codeUnitAt(i)) &&
          !_closerStarts(isCloser, runStart, i)) {
        continue;
      }
      final alone =
          runStart - 1 == start || !_isCased(text.codeUnitAt(runStart - 2));
      if (alone && _isUpper(prev)) continue;
      if (_onlyNumbering(text, start, runStart)) continue; // `１．はじめに`
    }

    if (singleDot) {
      final next = i < n ? text.codeUnitAt(i) : -1;
      final prev = runStart > 0 ? text.codeUnitAt(runStart - 1) : -1;
      // A chamada de nota (`1990.¹`) fecha a frase em vez de seguir o número;
      // o ponto de dentro do rótulo dela (`1.2`), não.
      if ((next == 0xBA ||
              next == 0xAA ||
              (_isDigit(prev) && _isDigit(next))) &&
          !_closerStarts(isCloser, runStart, i)) {
        continue;
      }
      final word = _wordBefore(text, start, runStart);
      if (word.isNotEmpty) {
        if (_isIsolatedUpper(word)) continue;
        abbreviations ??= _abbreviationsFor(language);
        if (abbreviations.contains(word) &&
            (word != 'No' || _numberFollows(text, i, limit))) {
          continue;
        }
      }
    }

    // Fechamentos depois do terminador. Caminho rápido: seguido do espaço
    // comum (quase toda frase), só um `»` ainda pode fechar.
    final spaced =
        i < n &&
        text.codeUnitAt(i) == 0x20 &&
        (i + 1 >= n || text.codeUnitAt(i + 1) != 0xBB) &&
        !(isCloser?.call(i) ?? false);
    if (!spaced) {
      while (i < n &&
          (_isClosing(text.codeUnitAt(i)) || (isCloser?.call(i) ?? false))) {
        i++;
        if (i > limit) return _partition(text, start, maxChars, soft);
      }
      final late = i;
      if (i < n) i = _skipLateClosing(text, i, limit, isCloser);
      // Parou na pontuação depois do `»` (`« Viens ! », dit-il.`): a frase
      // segue nela.
      if (i > late && i < n && !_isSpace(text.codeUnitAt(i))) continue;
    }
    final end = i;

    final atBoundary = spaced || i >= n || _isSpace(text.codeUnitAt(i));
    if (!atBoundary) {
      if (cjk) return _finish(text, start, end, maxChars, soft);
      continue;
    }

    if (!hard && _lowercaseFollows(text, spaced ? i + 1 : i, limit)) {
      soft = end;
      continue;
    }
    return _finish(text, start, end, maxChars, soft);
  }
  return _finish(text, start, n, maxChars, soft);
}

({int start, int end}) _finish(
  String text,
  int start,
  int end,
  int max,
  int soft,
) {
  final e = _trimEnd(text, start, end);
  if (e - start > max) return _partition(text, start, max, soft);
  return (start: start, end: e);
}

/// Parte uma frase longa (M9): em [soft], o fim do último terminador pulado
/// por causa da minúscula, se está em `[max ~/ 2, max]`; senão no
/// último `;`, `:`, `,` ou branco da janela
/// `[max ~/ 2, max)`; sem nenhum, corta em `max` sem partir um par
/// substituto.
({int start, int end}) _partition(String text, int start, int max, int soft) {
  final lo = start + max ~/ 2;
  final hi = start + max; // exclusivo; hi <= text.length (frase passou dele)
  if (soft >= lo && soft <= hi) return (start: start, end: soft);
  var semicolon = -1, colon = -1, comma = -1, space = -1;
  for (var p = lo; p < hi; p++) {
    final c = text.codeUnitAt(p);
    if (c == 0x3B || c == 0xFF1B) {
      semicolon = p;
    } else if (c == 0x3A || c == 0xFF1A) {
      colon = p;
    } else if (c == 0x2C || c == 0xFF0C || c == 0x3001 || c == 0x060C) {
      comma = p;
    } else if (_isSpace(c)) {
      space = p;
    }
  }
  final punct = semicolon >= 0
      ? semicolon
      : colon >= 0
      ? colon
      : comma;
  if (punct >= 0) return (start: start, end: punct + 1);
  if (space > start) {
    final e = _trimEnd(text, start, space);
    if (e > start) return (start: start, end: e);
  }
  var cut = hi;
  if (cut < text.length &&
      _isHighSurrogate(text.codeUnitAt(cut - 1)) &&
      _isLowSurrogate(text.codeUnitAt(cut))) {
    cut--;
  }
  return (start: start, end: cut);
}

/// A palavra logo antes do ponto em [dot]: unidades que não são branco nem
/// pontuação de abertura ou fechamento, a partir de [floor].
String _wordBefore(String text, int floor, int dot) {
  var b = dot;
  while (b > floor) {
    final c = text.codeUnitAt(b - 1);
    if (_isSpace(c) || _isClosing(c) || _isOpening(c)) break;
    b--;
  }
  return text.substring(b, dot);
}

bool _isIsolatedUpper(String word) {
  if (word.length != 1) return false;
  return word.toUpperCase() == word && word.toLowerCase() != word;
}

/// `true` se `[start, end)` só tem dígitos, com `．` entre eles
/// (`１`, `１．２`).
bool _onlyNumbering(String text, int start, int end) {
  for (var i = start; i < end; i++) {
    final c = text.codeUnitAt(i);
    if (_isDigit(c)) continue;
    final between =
        c == 0xFF0E &&
        i > start &&
        i + 1 < end &&
        _isDigit(text.codeUnitAt(i - 1)) &&
        _isDigit(text.codeUnitAt(i + 1));
    if (!between) return false;
  }
  return true;
}

/// Em [i], logo depois do ponto em [dot], começa uma unidade de fechamento
/// ([isCloser])? Não, se o próprio ponto já é parte dela.
bool _closerStarts(bool Function(int offset)? isCloser, int dot, int i) =>
    isCloser != null && isCloser(i) && !isCloser(dot);

/// Depois dos brancos a partir de [i], na mesma linha e antes de [limit], vem
/// um número: dígito, `#` ou numeral romano maiúsculo (de uma letra, só `V` e
/// `X`: `I` sozinho é o pronome inglês)?
bool _numberFollows(String text, int i, int limit) {
  final n = limit < text.length ? limit : text.length;
  var j = i;
  while (j < n && _isSpace(text.codeUnitAt(j)) && !_isLineBreak(text, j)) {
    j++;
  }
  if (j >= n) return false;
  final c = text.codeUnitAt(j);
  if (_isDigit(c) || c == 0x23) return true;
  final first = j;
  while (j < n && _isRomanNumeral(text.codeUnitAt(j))) {
    j++;
  }
  if (j == first) return false;
  if (j - first == 1 && c != 0x56 && c != 0x58) return false; // só V e X
  if (j >= text.length) return true;
  final next = text.codeUnitAt(j);
  return !_isCased(next) && !_isDigit(next);
}

bool _isRomanNumeral(int c) =>
    c == 0x49 || // I
    c == 0x56 || // V
    c == 0x58 || // X
    c == 0x4C || // L
    c == 0x43 || // C
    c == 0x44 || // D
    c == 0x4D; // M

/// O fim dos fechamentos que começam em [i], logo depois do terminador e dos
/// fechamentos comuns, com uma aspa que noutro idioma abre: `'`, `“`, `‘` ou
/// `«` colada, ou `»` depois de um espaço. Só fecham se a sequência termina
/// em branco ou no fim do texto, até [limit]; senão devolve [i].
///
/// Depois do `»` com espaço vale também `,` `;` `:` ou `.` seguido de branco
/// ou fim: devolve a posição da pontuação, que não é fechamento. Sem o branco
/// depois dela, o `»` abre (`»... Ja.«`).
int _skipLateClosing(
  String text,
  int i,
  int limit,
  bool Function(int offset)? isCloser,
) {
  final n = text.length;
  final c = text.codeUnitAt(i);
  var j = i;
  final spaced = !_isLateClosing(c);
  if (c == 0x20 || c == 0xA0 || c == 0x202F) {
    if (i + 1 >= n || text.codeUnitAt(i + 1) != 0xBB) return i;
    j += 2;
  } else if (spaced) {
    return i;
  }
  while (j < n &&
      j <= limit &&
      (_isClosing(text.codeUnitAt(j)) ||
          _isLateClosing(text.codeUnitAt(j)) ||
          (isCloser?.call(j) ?? false))) {
    j++;
  }
  if (j > limit) return i;
  if (j >= n) return j;
  final next = text.codeUnitAt(j);
  // `«` antes de espaço inseparável abre, à francesa (`partit.« Viens`).
  if ((next == 0xA0 || next == 0x202F) && text.codeUnitAt(j - 1) == 0xAB) {
    return i;
  }
  if (_isSpace(next)) return j;
  final punctuation =
      next == 0x2C || next == 0x3B || next == 0x3A || next == 0x2E;
  if (spaced &&
      punctuation &&
      (j + 1 >= n || _isSpace(text.codeUnitAt(j + 1)))) {
    return j;
  }
  return i;
}

/// `true` se a unidade [c] é uma letra maiúscula de uma escrita com caixa.
bool _isUpper(int c) {
  final ch = String.fromCharCode(c);
  return ch.toUpperCase() == ch && ch.toLowerCase() != ch;
}

/// `true` se a unidade [c] é uma letra de uma escrita com caixa.
bool _isCased(int c) {
  final ch = String.fromCharCode(c);
  return ch.toUpperCase() != ch.toLowerCase();
}

/// A partir de [i] (o branco depois da frase, ou logo após ele), na mesma
/// linha e antes de [limit], vem uma minúscula? Pula os brancos, os
/// travessões e as aspas de abertura.
///
/// O teto mantém a olhada em O(maxChars) por terminador; uma minúscula além
/// dele não caberia na frase, que seria partida em vez de quebrar aqui.
bool _lowercaseFollows(String text, int i, int limit) {
  final n = limit < text.length ? limit : text.length;
  while (i < n &&
      (_isSkippedBeforeCase(text.codeUnitAt(i)) || _isSpacedHyphen(text, i))) {
    if (_isLineBreak(text, i)) return false;
    i++;
  }
  if (i >= n) return false;
  final c = text.codeUnitAt(i);
  // ASCII, o caso comum, sem montar as strings da comparação de caixa.
  if (c < 0x80) return c >= 0x61 && c <= 0x7A;
  // O georgiano comum só usa as "minúsculas" (as maiúsculas são de títulos):
  // na prática, escrita sem caixa.
  if (c >= 0x10D0 && c <= 0x10FF) return false;
  final ch = _isHighSurrogate(c) && i + 1 < text.length
      ? text.substring(i, i + 2)
      : String.fromCharCode(c);
  return ch.toLowerCase() == ch && ch.toUpperCase() != ch;
}

/// Hífen no papel de travessão: só seguido de branco (`- disse ele`).
bool _isSpacedHyphen(String text, int i) =>
    text.codeUnitAt(i) == 0x2D &&
    i + 1 < text.length &&
    _isSpace(text.codeUnitAt(i + 1));

/// Branco, travessão ou aspas. Depois de um branco, também as aspas retas e
/// as que só fecham em português (`”`, `»`) abrem.
bool _isSkippedBeforeCase(int c) =>
    _isSpace(c) ||
    c == 0x2014 || // —
    c == 0x2013 || // –
    c == 0x2015 || // ―
    c == 0x22 || // "
    c == 0x27 || // '
    (c >= 0x2018 && c <= 0x201F) || // ‘ ’ ‚ ‛ “ ” „ ‟
    c == 0xAB || // «
    c == 0xBB || // »
    c == 0x2039 || // ‹
    c == 0x203A; // ›

int _trimEnd(String text, int start, int end) {
  while (end > start && _isSpace(text.codeUnitAt(end - 1))) {
    end--;
  }
  return end;
}

bool _isTerminator(int c) =>
    c == 0x2E || // .
    c == 0x21 || // !
    c == 0x3F || // ?
    c == 0x2026 || // …
    c == 0x061F || // ؟
    c == 0x06D4 || // ۔
    c == 0x0964 || // ।
    c == 0x0965 || // ॥
    c == 0x0589 || // ։
    _isCjkTerminator(c);

/// Terminadores que quebram também sem branco depois. O ponto do meio (`・`,
/// `･`) não entra: separa nomes (`ジョン・スミス`).
bool _isCjkTerminator(int c) =>
    c == 0x3002 || // 。
    c == 0xFF01 || // ！
    c == 0xFF1F || // ？
    c == 0xFF0E || // ．
    c == 0xFF61; // ｡

bool _isClosing(int c) =>
    c == 0x22 || // "
    c == 0x201D || // ”
    c == 0x2019 || // ’
    c == 0xBB || // »
    c == 0x29 || // )
    c == 0x5D || // ]
    c == 0x300D || // 」
    c == 0x300F || // 』
    c == 0xFF09; // ）

/// Aspas que fecham em alguns idiomas (`'Hello.'`, `„Hallo.“`,
/// `‚Hallo.‘`, `»Hallo.«`) e abrem em outros. Fora de [_isClosing], que
/// também delimita a palavra antes do ponto ([_wordBefore]).
bool _isLateClosing(int c) =>
    c == 0x27 || // '
    c == 0x201C || // “
    c == 0x2018 || // ‘
    c == 0xAB; // «

bool _isOpening(int c) =>
    c == 0x27 || // '
    c == 0x201C || // “
    c == 0x2018 || // ‘
    c == 0xAB || // «
    c == 0x28 || // (
    c == 0x5B || // [
    c == 0x7B || // {
    c == 0x300C || // 「
    c == 0x300E || // 『
    c == 0xFF08 || // （
    c == 0xBF || // ¿
    c == 0xA1 || // ¡
    c == 0x2014 || // —
    c == 0x2013; // –

/// Dígito ASCII ou de largura inteira.
bool _isDigit(int c) =>
    (c >= 0x30 && c <= 0x39) || (c >= 0xFF10 && c <= 0xFF19);

bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

bool _isLowSurrogate(int c) => c >= 0xDC00 && c <= 0xDFFF;

bool _isLineBreak(String text, int i) {
  final c = text.codeUnitAt(i);
  return c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;
}

/// `true` se [c] é branco para a segmentação (os brancos que
/// [nextSentence] pula e apara, inclusive as quebras de linha).
@internal
bool isSentenceSpace(int c) => _isSpace(c);

/// `true` se [c] quebra a linha para a segmentação (`\n`, `\r`, U+2028,
/// U+2029).
@internal
bool isSentenceLineBreak(int c) =>
    c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029;

bool _isSpace(int c) =>
    c == 0x20 ||
    (c >= 0x09 && c <= 0x0D) ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;
