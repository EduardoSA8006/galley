/// Frases do livro para a fala (spec §7b, TTS): a vista filtrada de um
/// bloco do [ReadingText] (sem links de volta, notas e ruby, conforme as
/// [SpeechOptions]), a segmentação sobre ela e a posição de partida.
library;

import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../layout/domain/document_position.dart';
import 'reading_text.dart';
import 'search_options.dart';
import 'sentences.dart';

/// Unidades do texto de leitura varridas por chamada antes de ceder (I6):
/// um capítulo só de notas puladas não prende o isolate raiz.
const int kSpeechScanBudget = 64 * 1024;

/// A sentence to speak: its text and its place in the document.
///
/// Comes from a `SentenceReader`; it has no public constructor.
final class Sentence {
  Sentence._(this._reading, this._view, this._start, this._end, this.language)
    : text = _view.text.substring(_start, _end);

  final ReadingText _reading;
  final SpeechView _view;
  final int _start;
  final int _end;

  /// The text to speak: with note calls, note bodies, ruby annotations and back
  /// links skipped, whitespace collapsed, and image alternative text included,
  /// according to the [SpeechOptions].
  final String text;

  /// The sentence's language: the `xml:lang` or `lang` of the node where it
  /// starts, otherwise the book's language (`null` if neither is set).
  final String? language;

  /// The position of the first character of the sentence.
  late final DocumentPosition start = _reading.positionAt(
    _view.toOriginal[_start],
  );

  /// The position just after the last character of the sentence (exclusive).
  late final DocumentPosition end = _reading.endPositionAt(
    _view.toOriginal[_end - 1] + 1,
  );

  /// The position of the character at [textOffset] in [text], for example the
  /// offset a speech engine reports for word highlighting. `text.length` gives
  /// [end]. Throws a [RangeError] outside `[0, text.length]`.
  DocumentPosition positionAt(int textOffset) {
    RangeError.checkValueInInterval(textOffset, 0, text.length, 'textOffset');
    if (textOffset == text.length) return end;
    return _reading.positionAt(_view.toOriginal[_start + textOffset]);
  }

  @override
  String toString() => 'Sentence("$text", $start–$end, $language)';
}

// Papéis pulados, em bits.
const int _backlinkBit = 1;
const int _noteRefBit = 2;
const int _noteBodyBit = 4;
const int _rubyBit = 8;

int _bitOf(TextRole role) => switch (role) {
  TextRole.backlink => _backlinkBit,
  TextRole.noteRef => _noteRefBit,
  TextRole.noteBody => _noteBodyBit,
  TextRole.rubyAnnotation => _rubyBit,
  TextRole.link => 0,
};

int _skipMask(SpeechOptions o) =>
    _backlinkBit |
    (o.skipNotes ? _noteRefBit | _noteBodyBit : 0) |
    (o.skipRubyAnnotations ? _rubyBit : 0);

/// As faixas fundidas por máscara de papéis, uma vez por texto (A3: os
/// papéis aninhados, como um link dentro de um corpo de nota, não deixam
/// buscar direto nos `roles`).
final Expando<Map<int, Int32List>> _intervalCache = Expando(
  'speech ranges by role',
);

/// As faixas `[início, fim)` que a busca pula: anotações de ruby e chamadas
/// de nota, as mesmas que a fala pula com as opções padrão (o corpo das
/// notas e os links de volta continuam buscáveis). Fundidas e guardadas
/// com as da fala.
@internal
Int32List searchSkipRanges(ReadingText text) =>
    _intervals(text, _noteRefBit | _rubyBit);

/// As faixas `[início, fim)` do [text] com algum papel de [mask], fundidas
/// (sem sobreposição, crescentes), em pares.
Int32List _intervals(ReadingText text, int mask) {
  final cache = _intervalCache[text] ??= <int, Int32List>{};
  return cache[mask] ??= _merge(text.roles, mask);
}

Int32List _merge(List<({int start, int end, TextRole role})> roles, int mask) {
  final out = <int>[];
  var s = -1;
  var e = -1;
  for (final r in roles) {
    if (_bitOf(r.role) & mask == 0) continue;
    if (s < 0) {
      s = r.start;
      e = r.end;
    } else if (r.start <= e) {
      if (r.end > e) e = r.end;
    } else {
      out
        ..add(s)
        ..add(e);
      s = r.start;
      e = r.end;
    }
  }
  if (s >= 0) {
    out
      ..add(s)
      ..add(e);
  }
  return Int32List.fromList(out);
}

/// A primeira faixa de [iv] com fim depois de [offset] (o número de
/// faixas se nenhuma).
int _firstEndingAfter(Int32List iv, int offset) {
  var lo = 0;
  var hi = iv.length >> 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (iv[2 * mid + 1] <= offset) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// A vista de fala de um bloco do [ReadingText]: o texto que a fala lê,
/// de um ponto até o fim do bloco (ou até a primeira quebra de linha
/// depois do orçamento, num bloco enorme), e o mapa de cada unidade dele
/// para o texto de leitura.
///
/// As faixas puladas saltam inteiras (faixas fundidas por papel, nunca
/// caractere a caractere): links de volta sempre; chamadas e corpos de
/// nota com `skipNotes`; anotações de ruby com `skipRubyAnnotations`. Um
/// corpo de nota que cobre blocos inteiros salta para o fim dele. O
/// U+FFFC de uma imagem vira ` alt ` com `readImageAlt` (e texto
/// alternativo), senão some. Os brancos colapsam num espaço (num `\n` se
/// a corrida tem quebra de linha de `br` ou `pre`), sem brancos nas
/// pontas.
@internal
final class SpeechView {
  SpeechView._(
    this.text,
    this.toOriginal,
    this.rawStart,
    this.rawEnd,
    this.scanned,
    this._closers,
  );

  /// A vista do bloco que contém [blockStart], a partir dele.
  ///
  /// Um ponto dentro de uma faixa pulada vai ao próximo texto lido (A6).
  /// Blocos sem nada a ler (só notas puladas, só imagens) são atravessados
  /// até um com texto, ou até [budget] unidades varridas: então a vista
  /// fica vazia e [rawEnd] diz onde continuar.
  ///
  /// Um bloco enorme (`<pre>`, `<p>` com `<br/>`) para na primeira quebra
  /// de linha (de `br` ou `pre`) depois de [budget] unidades varridas: a
  /// frase já quebra ali, então as frases são as mesmas, e [rawEnd] é a
  /// quebra. Um bloco sem quebra de linha (um `<p>` gigante só de frases)
  /// segue inteiro numa vista.
  factory SpeechView.of(
    ReadingText text,
    int blockStart,
    SpeechOptions options, {
    int budget = kSpeechScanBudget,
  }) {
    final raw = text.text;
    final n = raw.length;
    final iv = _intervals(text, _skipMask(options));
    final refs = options.skipNotes ? null : _intervals(text, _noteRefBit);
    final units = <int>[];
    final map = <int>[];
    final closers = refs == null || refs.isEmpty ? null : <int>[];
    var i = blockStart < 0 ? 0 : (blockStart > n ? n : blockStart);
    var k = _firstEndingAfter(iv, i);
    var kc = refs == null ? 0 : _firstEndingAfter(refs, i);
    var pending = -1;
    var pendingBreak = false;
    // A primeira quebra de linha da corrida pendente: onde cortar.
    var breakAt = -1;
    var scanned = 0;

    void space(int c, int at) {
      if (pending < 0) pending = at;
      if (!pendingBreak && isSentenceLineBreak(c)) {
        pendingBreak = true;
        breakAt = at;
      }
    }

    // Bloco enorme (`<pre>`, `<p>` com `<br/>`): passado o orçamento, a
    // vista para na quebra de linha pendente, onde a frase já quebra
    // (`nextSentence`), e a seguinte continua dali (o branco do começo
    // some), com as mesmas frases. Corta na própria quebra, não no começo
    // da corrida: este pode ser o U+FFFC de uma imagem cujo alt já entrou
    // (relido, e a vista não sairia do lugar).
    bool cut() => pendingBreak && units.isNotEmpty && scanned >= budget;

    void put(int c, int at) {
      if (pending >= 0) {
        if (units.isNotEmpty) {
          units.add(pendingBreak ? 0x0A : 0x20);
          map.add(pending);
          closers?.add(0);
        }
        pending = -1;
        pendingBreak = false;
      }
      units.add(c);
      map.add(at);
      if (closers != null) {
        while (kc < refs!.length >> 1 && refs[2 * kc + 1] <= at) {
          kc++;
        }
        closers.add(kc < refs.length >> 1 && refs[2 * kc] <= at ? 1 : 0);
      }
    }

    final count = iv.length >> 1;
    while (i < n) {
      if (k < count && iv[2 * k] <= i) {
        i = iv[2 * k + 1];
        k++;
        scanned++;
        continue;
      }
      final c = raw.codeUnitAt(i);
      scanned++;
      if (c == 0x0A && text.isBlockBreak(i)) {
        i++;
        if (units.isNotEmpty) break;
        pending = -1;
        pendingBreak = false;
        if (scanned >= budget) break;
        continue;
      }
      if (isSentenceSpace(c)) {
        space(c, i);
      } else if (c == 0xFFFC) {
        final alt = options.readImageAlt ? text.imageAlts[i] : null;
        if (alt != null && alt.trim().isNotEmpty) {
          if (cut()) {
            i = breakAt;
            break;
          }
          space(0x20, i);
          for (var j = 0; j < alt.length; j++) {
            final a = alt.codeUnitAt(j);
            if (isSentenceSpace(a)) {
              space(0x20, i);
            } else {
              put(a, i);
            }
          }
          space(0x20, i);
        }
      } else {
        if (cut()) {
          i = breakAt;
          break;
        }
        put(c, i);
      }
      i++;
    }
    return SpeechView._(
      String.fromCharCodes(units),
      Int32List.fromList(map),
      blockStart,
      i,
      scanned,
      closers == null ? null : Uint8List.fromList(closers),
    );
  }

  /// O texto a falar.
  final String text;

  /// O índice no texto de leitura de cada unidade de [text] (um branco
  /// colapsado aponta para o primeiro da corrida; o texto alternativo,
  /// para o U+FFFC da imagem).
  final Int32List toOriginal;

  /// Onde a vista começou no texto de leitura.
  final int rawStart;

  /// Onde a vista acaba no texto de leitura (exclusivo): o começo da
  /// próxima.
  final int rawEnd;

  /// Unidades do texto de leitura varridas para montá-la (cada salto de
  /// faixa pulada conta uma).
  final int scanned;

  final Uint8List? _closers;

  /// `true` se a unidade [i] é de uma chamada de nota lida (com
  /// `skipNotes: false`): conta como fechamento depois do terminador (I4).
  bool isCloser(int i) {
    final c = _closers;
    return c != null && c[i] != 0;
  }
}

/// Percorre as frases de um [ReadingText] a partir de um ponto, guardando
/// a vista do bloco corrente: o custo é O(bloco) por bloco, não por frase.
@internal
final class SpeechScanner {
  /// Varre [text] a partir do índice [from] do texto de leitura.
  SpeechScanner(this.text, int from, this.options, {this.bookLanguage})
    : _raw = from < 0 ? 0 : (from > text.text.length ? text.text.length : from);

  /// O texto de leitura.
  final ReadingText text;

  /// O que pular.
  final SpeechOptions options;

  /// O idioma do livro, para as frases sem idioma declarado.
  final String? bookLanguage;

  SpeechView? _view;
  int _pos = 0;
  int _raw;

  /// Unidades varridas na última chamada de [next].
  int scanned = 0;

  /// Onde a varredura está no texto de leitura.
  int get offset {
    final v = _view;
    if (v == null) return _raw;
    if (_pos >= v.text.length) return v.rawEnd;
    final o = v.toOriginal[_pos];
    // No meio do texto alternativo de uma imagem: depois dela.
    if (_pos > 0 && o <= v.toOriginal[_pos - 1]) return o + 1;
    return o;
  }

  /// A próxima frase. `done` no fim do texto; `sentence` nula sem `done`
  /// quando [budget] unidades foram varridas sem achar frase (quem chama
  /// cede e chama de novo).
  ({Sentence? sentence, bool done}) next({int budget = kSpeechScanBudget}) {
    scanned = 0;
    final n = text.text.length;
    while (true) {
      final v = _view;
      if (v != null) {
        final s = _sentenceIn(v);
        if (s != null) return (sentence: s, done: false);
        _raw = v.rawEnd;
        _view = null;
      }
      if (_raw >= n) return (sentence: null, done: true);
      if (scanned >= budget) return (sentence: null, done: false);
      final nv = SpeechView.of(text, _raw, options, budget: budget - scanned);
      scanned += nv.scanned;
      _view = nv;
      _pos = 0;
    }
  }

  Sentence? _sentenceIn(SpeechView v) {
    final s = v.text;
    var p = _pos;
    while (p < s.length && isSentenceSpace(s.codeUnitAt(p))) {
      p++;
    }
    if (p >= s.length) {
      _pos = s.length;
      return null;
    }
    final declared = text.languageAt(v.toOriginal[p]);
    final language = declared == null || declared.isEmpty
        ? bookLanguage
        : declared;
    final r = nextSentence(
      s,
      p,
      language: language,
      isCloser: v._closers == null ? null : v.isCloser,
    );
    if (r == null) {
      _pos = s.length;
      return null;
    }
    _pos = r.end;
    return Sentence._(text, v, r.start, r.end, language);
  }
}

/// A primeira frase de [text] a partir do índice [from] do texto de
/// leitura, e onde continuar (`next`).
///
/// - Idioma: `text.languageAt(início)`; `null` ou `''` (o `lang=""` do
///   HTML, "desconhecido") → [bookLanguage].
/// - Bloco sem frase → o seguinte, até [budget] unidades varridas (I6);
///   estourado o orçamento, `(sentence: null, next: onde parou)`, e quem
///   chama cede antes de continuar.
/// - `null` no fim do capítulo.
@internal
({Sentence? sentence, int next})? sentenceFrom(
  ReadingText text,
  int from,
  SpeechOptions options, {
  String? bookLanguage,
  int budget = kSpeechScanBudget,
}) {
  final scanner = SpeechScanner(
    text,
    from,
    options,
    bookLanguage: bookLanguage,
  );
  final r = scanner.next(budget: budget);
  if (r.done) return null;
  return (sentence: r.sentence, next: scanner.offset);
}

/// Onde começar a fala a partir do índice [offset] de [text] ([U 12-03],
/// I5): o início da palavra.
///
/// Só recua de dentro de uma palavra, e só sobre letras, marcas e dígitos de
/// escritas com espaço entre palavras (latino, grego, cirílico, árabe,
/// hebraico), parando em branco, pontuação ou `\n`, com teto de 32 unidades.
/// Em Han, Kana, Hangul e tailandês (sem espaço entre palavras) começa no
/// próprio caractere: o recuo nunca vai ao início do parágrafo.
///
/// Hífen e apóstrofo entre duas letras ou dígitos são da palavra
/// (`guarda-chuva`, `d'água`), mas só são atravessados se a parte antes deles
/// começa em [limit] ou depois: o início da página, para a fala não voltar à
/// anterior.
@internal
int speechStartOffset(String text, int offset, {int limit = 0}) {
  RangeError.checkValueInInterval(offset, 0, text.length, 'offset');
  var o = offset;
  if (o > 0 &&
      o < text.length &&
      _isLow(text.codeUnitAt(o)) &&
      _isHigh(text.codeUnitAt(o - 1))) {
    o--;
  }
  // Fora de uma palavra (branco, pontuação, fim) ou em escrita sem
  // espaço: começa ali mesmo.
  if (o >= text.length) return o;
  final letter = _isSpacedWordUnit(text.codeUnitAt(o));
  if (_isUnspaced(_codePointAt(text, o)) || !letter && !_isJoiner(text, o)) {
    return o;
  }
  final floor = o - 32 < 0 ? 0 : o - 32;
  int back(int from) {
    var b = from;
    while (b > floor && _isSpacedWordUnit(text.codeUnitAt(b - 1))) {
      b--;
    }
    return b;
  }

  var b = letter ? back(o) : o;
  for (var j = letter ? b - 1 : o; j > floor && _isJoiner(text, j); j = b - 1) {
    final part = back(j);
    if (part < limit) break;
    b = part;
  }
  return b;
}

/// A unidade [i] liga duas partes de uma palavra: hífen (também o opcional)
/// ou apóstrofo entre duas letras ou dígitos.
bool _isJoiner(String text, int i) {
  final c = text.codeUnitAt(i);
  return (c == 0x2D || // -
          c == 0x27 || // '
          c == 0x2019 || // ’
          c == 0xAD || // hífen opcional
          c == 0x2010 || // hífen
          c == 0x2011) && // hífen que não quebra
      i > 0 &&
      i + 1 < text.length &&
      _isSpacedWordUnit(text.codeUnitAt(i - 1)) &&
      _isSpacedWordUnit(text.codeUnitAt(i + 1));
}

bool _isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;

bool _isLow(int c) => c >= 0xDC00 && c <= 0xDFFF;

int _codePointAt(String s, int i) {
  final c = s.codeUnitAt(i);
  if (_isHigh(c) && i + 1 < s.length) {
    final d = s.codeUnitAt(i + 1);
    if (_isLow(d)) return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
  }
  return c;
}

/// Escritas sem espaço entre palavras (e a pontuação CJK).
bool _isUnspaced(int c) =>
    (c >= 0x0E00 && c <= 0x0EFF) || // tailandês, laosiano
    (c >= 0x1100 && c <= 0x11FF) || // jamo
    (c >= 0x2E80 && c <= 0x2FDF) || // radicais
    (c >= 0x3000 && c <= 0x303F) || // pontuação CJK
    (c >= 0x3040 && c <= 0x30FF) || // hiragana, katakana
    (c >= 0x3130 && c <= 0x318F) || // jamo de compatibilidade
    (c >= 0x31F0 && c <= 0x31FF) ||
    (c >= 0x3400 && c <= 0x4DBF) ||
    (c >= 0x4E00 && c <= 0x9FFF) ||
    (c >= 0xAC00 && c <= 0xD7AF) || // hangul
    (c >= 0xF900 && c <= 0xFAFF) ||
    (c >= 0xFF66 && c <= 0xFF9F) || // katakana de meia largura
    (c >= 0x20000 && c <= 0x3FFFF);

/// Letras, marcas e dígitos das escritas com espaço entre palavras.
bool _isSpacedWordUnit(int c) {
  if (c < 0x80) {
    return (c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A);
  }
  return c == 0xAA ||
      c == 0xB5 ||
      c == 0xBA ||
      (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7) ||
      (c >= 0x250 && c <= 0x36F) || // IPA, modificadoras, marcas
      (c >= 0x370 && c <= 0x3FF && c != 0x37E && c != 0x387) || // grego
      (c >= 0x400 && c <= 0x52F) || // cirílico
      (c >= 0x591 && c <= 0x5C7 && c != 0x5BE && c != 0x5C0 && c != 0x5C3) ||
      (c >= 0x5D0 && c <= 0x5F2) || // hebraico
      (c >= 0x610 && c <= 0x61A) ||
      (c >= 0x620 && c <= 0x669) || // árabe: letras, harakat, dígitos
      (c >= 0x66E && c <= 0x6D3) ||
      (c >= 0x6D5 && c <= 0x6FF && c != 0x6DD && c != 0x6DE && c != 0x6E9) ||
      (c >= 0x750 && c <= 0x77F) ||
      (c >= 0x1E00 && c <= 0x1FFF) || // latino e grego estendidos
      (c >= 0x2C60 && c <= 0x2C7F) ||
      (c >= 0x2DE0 && c <= 0x2DFF) ||
      (c >= 0xA640 && c <= 0xA69F) ||
      (c >= 0xA720 && c <= 0xA7FF) ||
      (c >= 0xFB00 && c <= 0xFDFF) || // ligaduras, formas hebraicas e árabes
      (c >= 0xFE70 && c <= 0xFEFC);
}
