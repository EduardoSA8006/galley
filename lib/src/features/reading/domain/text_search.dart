/// Busca exata num capítulo: o texto de leitura normalizado (caixa e
/// acentos dobrados, brancos colapsados) com um mapa de volta ao original,
/// para devolver posições exatas e um trecho de contexto.
library;

import 'dart:typed_data';

import '../../../core/text/windows_1252.dart';
import '../../layout/domain/document_position.dart';
import 'reading_text.dart';
import 'text_fold.dart';

/// Texto normalizado para a busca e o mapa de cada unidade dele para o
/// texto original.
final class NormalizedText {
  /// Cria o texto; use [normalizeForSearch].
  NormalizedText(this.text, this.toOriginal, [this.skipped]);

  /// O texto normalizado.
  final String text;

  /// Para cada unidade do [text], o índice da unidade original de onde ela
  /// veio; tem `text.length + 1` posições, e a última é o tamanho do
  /// original. Não decrescente: as unidades de uma expansão (`ß` → `ss`)
  /// repetem a origem.
  final Int32List toOriginal;

  /// As faixas `[início, fim)` do original puladas na normalização (em
  /// pares, crescentes), ou `null`.
  final Int32List? skipped;

  /// O início no original de um intervalo que começa em [i] do [text].
  ///
  /// Um branco colapsado sobre uma faixa pulada ([skipped]) começa depois
  /// dela, como o fim em [originalEnd]: `" depois"` em `"antes ¹ depois"`
  /// não cobre o `¹`.
  int originalStart(int i) {
    final start = toOriginal[i];
    final iv = skipped;
    if (iv == null || iv.isEmpty || text.codeUnitAt(i) != 0x20) return start;
    final next = toOriginal[i + 1];
    // A primeira faixa que começa depois de `start`.
    var lo = 0;
    var hi = iv.length >> 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (iv[2 * mid] <= start) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var out = start;
    for (var k = lo; k < iv.length >> 1 && iv[2 * k + 1] <= next; k++) {
      out = iv[2 * k + 1];
    }
    return out;
  }

  /// O fim (exclusivo) no original de um intervalo que acaba em [b] do
  /// [text] (`b ≥ 1`): o primeiro `toOriginal[j]`, `j ≥ b`, maior que
  /// `toOriginal[b − 1]`. Um fim dentro de uma expansão cobre o caractere
  /// original inteiro, e as marcas removidas logo depois entram.
  /// Uma faixa pulada ([skipped]) logo depois não entra: o fim para no
  /// começo dela (`frase` em `frase¹.` não cobre o `¹`).
  int originalEnd(int b) {
    final last = toOriginal[b - 1];
    var j = b;
    while (toOriginal[j] <= last) {
      j++;
    }
    final end = toOriginal[j];
    final iv = skipped;
    if (iv == null || iv.isEmpty) return end;
    // A primeira faixa que começa depois de `last` (nenhuma contém `last`,
    // que foi emitido).
    var lo = 0;
    var hi = iv.length >> 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (iv[2 * mid] <= last) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo < iv.length >> 1 && iv[2 * lo] < end) return iv[2 * lo];
    return end;
  }

  /// Bytes retidos (estimativa).
  int get retainedBytes =>
      32 +
      text.length * 2 +
      toOriginal.lengthInBytes +
      (skipped?.lengthInBytes ?? 0);
}

const int _blockSentinel = 0x0000;
const int _combiningBreve = 0x0306;
const int _cyrillicShortI = 0x0439;
const int _cyrillicCapitalShortI = 0x0419;

/// `true` se [c] é marca combinante (`Mn`/`Me`) das escritas cobertas
/// pela busca: as faixas gerais (U+0300–036F, U+1AB0–1AFF, U+1DC0–1DFF,
/// U+20D0–20FF, U+FE20–FE2F), as do cirílico, do hebraico e do árabe e as
/// de som sonoro do kana (U+3099–309A).
bool isCombiningMark(int c) {
  if (c < 0x0300) return false;
  if (c <= 0x036F) return true;
  if (c < 0x0483) return false;
  if (c <= 0x0489) return true;
  if (c >= 0x0591 && c <= 0x05C7) {
    return c <= 0x05BD ||
        c == 0x05BF ||
        c == 0x05C1 ||
        c == 0x05C2 ||
        c == 0x05C4 ||
        c == 0x05C5 ||
        c == 0x05C7;
  }
  if (c >= 0x0610 && c <= 0x061A) return true;
  if (c >= 0x064B && c <= 0x065F) return true;
  if (c == 0x0670) return true;
  if (c >= 0x06D6 && c <= 0x06ED) {
    return c <= 0x06DC ||
        (c >= 0x06DF && c <= 0x06E4) ||
        c == 0x06E7 ||
        c == 0x06E8 ||
        c >= 0x06EA;
  }
  return (c >= 0x1AB0 && c <= 0x1AFF) ||
      (c >= 0x1DC0 && c <= 0x1DFF) ||
      (c >= 0x20D0 && c <= 0x20FF) ||
      (c >= 0x3099 && c <= 0x309A) ||
      (c >= 0xFE20 && c <= 0xFE2F) ||
      c == 0xFB1E;
}

/// Normaliza [text] para a busca, com a dobra de [table]:
///
/// - cada unidade passa pela dobra ([FoldTable.foldUnit]), que pode
///   removê-la (marca) ou expandi-la (`ß` → `ss`);
/// - com [foldDiacritics], `и`/`И` seguido de U+0306 (breve combinante,
///   `й` em NFD) vira `й`/`Й` (a dobra de caixa vale), como o `й` em NFC:
///   `й` e `и` são letras distintas no russo;
/// - uma sequência de brancos Unicode (`\n` que não é bloco, U+00A0, tab)
///   vira um `' '`; uma sequência que contém um `\n` de bloco
///   ([isBlockBreak] dá o deslocamento no [text]; só é consultado em
///   `\n`, como em `ReadingText.isBlockBreak`) vira só U+0000, que
///   nenhuma consulta contém;
/// - U+FFFC fica como está; pares substitutos passam inteiros;
/// - aspas e apóstrofos de qualquer tipo viram os retos
///   ([foldSearchQuote]), e os invisíveis de largura zero
///   ([isSearchIgnorable]) não emitem nada nem encerram uma sequência de
///   brancos, com qualquer opção. Só aqui: [normalizeForQuote] os
///   distingue, para as citações salvas acharem o mesmo lugar.
///
/// - as faixas de [skip] (`[início, fim)` em pares, crescentes e sem
///   sobreposição, como as de `searchSkipRanges`) não emitem nada: o texto
///   de cada lado fica colado (`漢字` + `が` sem o `rt`), e um branco logo
///   depois de uma faixa pulada não se repete se o último emitido já é
///   `' '`. Elas ficam em [NormalizedText.skipped] para o fim dos
///   resultados não as cobrir.
///
/// Para casar citações, com outras regras de blocos e de U+FFFC, veja
/// [normalizeForQuote].
NormalizedText normalizeForSearch(
  String text,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
  bool Function(int offset)? isBlockBreak,
  Int32List? skip,
}) {
  if (skip == null || skip.isEmpty) {
    return _normalize(
      text,
      table,
      foldCase: foldCase,
      foldDiacritics: foldDiacritics,
      isBlockBreak: isBlockBreak,
      dropControls: false,
      quote: false,
    );
  }
  // O texto sem as faixas puladas, normalizado pelo mesmo laço (que já
  // colapsa os brancos que ficam colados), e o mapa composto de volta ao
  // original: o laço por unidade não muda para quem não tem faixa pulada.
  final n = text.length;
  final kept = StringBuffer();
  final map = Int32List(n + 1);
  var length = 0;
  var from = 0;
  for (var k = 0; k <= skip.length >> 1; k++) {
    final end = k < skip.length >> 1 ? skip[2 * k] : n;
    if (from < end) {
      kept.write(text.substring(from, end));
      for (var i = from; i < end; i++) {
        map[length++] = i;
      }
    }
    if (2 * k + 1 < skip.length) from = skip[2 * k + 1];
  }
  map[length] = n;
  final inner = _normalize(
    kept.toString(),
    table,
    foldCase: foldCase,
    foldDiacritics: foldDiacritics,
    isBlockBreak: isBlockBreak == null ? null : (o) => isBlockBreak(map[o]),
    dropControls: false,
    quote: false,
  );
  final toOriginal = inner.toOriginal;
  for (var i = 0; i < toOriginal.length; i++) {
    toOriginal[i] = map[toOriginal[i]];
  }
  return NormalizedText(inner.text, toOriginal, skip);
}

/// Normaliza [text] (o capítulo) para casar citações (seletores
/// `TextQuote`): como [normalizeForSearch], com estas diferenças.
///
/// - a quebra de bloco vira `' '`, não U+0000, para a citação casar entre
///   parágrafos;
/// - U+FFFC (imagem em linha) é descartado sem emitir nada e sem encerrar
///   uma sequência de brancos;
/// - um branco não é emitido se a última unidade emitida já é `' '`;
/// - um controle U+0080–U+009F vale o caractere windows-1252 do mesmo byte
///   (U+0093 → `“`; U+0085 → `…`, não branco), porque as citações salvas
///   até a 0.2.3 em livros iso-8859-1 e windows-1252 os guardam no lugar
///   dele;
/// - os outros controles (com os cinco daquela faixa sem caractere) e
///   U+00AD são descartados, como em [normalizeQuote].
///
/// O mapa [NormalizedText.toOriginal] continua não decrescente e exato
/// para as unidades descartadas.
NormalizedText normalizeForQuote(
  String text,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
}) => _normalize(
  text,
  table,
  foldCase: foldCase,
  foldDiacritics: foldDiacritics,
  isBlockBreak: null,
  dropControls: true,
  quote: true,
);

/// A citação [text] (`exact`, `prefix` ou `suffix`) no mesmo modo de
/// [normalizeForQuote], com controles, U+00AD e U+FFFC descartados e as
/// pontas aparadas.
String normalizeQuote(
  String text,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
}) => _trimSpaces(
  _normalize(
    text,
    table,
    foldCase: foldCase,
    foldDiacritics: foldDiacritics,
    isBlockBreak: null,
    dropControls: true,
    quote: true,
  ).text,
);

/// A consulta [query] com a mesma dobra de [normalizeForSearch], os
/// brancos colapsados, as pontas aparadas e os controles removidos.
String normalizeQuery(
  String query,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
}) {
  final text = _normalize(
    query,
    table,
    foldCase: foldCase,
    foldDiacritics: foldDiacritics,
    isBlockBreak: null,
    dropControls: true,
    quote: false,
  ).text;
  return _trimSpaces(text);
}

/// [text] sem os `' '` das pontas.
String _trimSpaces(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && text.codeUnitAt(start) == 0x20) {
    start++;
  }
  while (end > start && text.codeUnitAt(end - 1) == 0x20) {
    end--;
  }
  return text.substring(start, end);
}

NormalizedText _normalize(
  String text,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
  required bool Function(int offset)? isBlockBreak,
  required bool dropControls,
  required bool quote,
}) {
  final n = text.length;
  final out = _UnitBuffer(n + 16);
  final single = table.singleUnitFolds(
    foldCase: foldCase,
    foldDiacritics: foldDiacritics,
    quote: quote,
  );
  var i = 0;
  while (i < n) {
    var c = text.codeUnitAt(i);
    // O caso comum primeiro, com uma consulta só e sem olhar as opções (a
    // tabela já as resolve e marca com 0xFFFF tudo o que vem abaixo).
    if (c < 0x2000) {
      final f = single[c];
      if (f != 0xFFFF) {
        out.add(f, i);
        i++;
        continue;
      }
    }
    if (isFoldSpace(c)) {
      final start = i;
      var block = false;
      while (i < n) {
        final s = text.codeUnitAt(i);
        if (!isFoldSpace(s)) break;
        // Na citação, U+0085 é `…` (ver [normalizeForQuote]). No começo ele
        // sai pela tabela; `i > start` garante que o laço sempre avança.
        if (quote && s == 0x85 && i > start) break;
        // Só o `\n` é quebra de bloco (ver `ReadingText.isBlockBreak`).
        if (!block && s == 0x0A && isBlockBreak != null && isBlockBreak(i)) {
          block = true;
        }
        i++;
      }
      if (!quote) {
        out.add(block ? _blockSentinel : 0x20, start);
      } else if (out.lastUnit != 0x20) {
        out.add(0x20, start);
      }
      continue;
    }
    if (quote) {
      if (c == 0xFFFC) {
        i++;
        continue;
      }
    } else if (isSearchIgnorable(c)) {
      i++;
      // Logo depois de um branco, a sequência dele continua: os seguintes
      // não emitem outro `' '`, e uma quebra de bloco entre eles ainda vale.
      // Tratado aqui para o laço dos brancos não pagar por isso.
      if (i < 2 || !isFoldSpace(text.codeUnitAt(i - 2))) continue;
      while (i < n) {
        final s = text.codeUnitAt(i);
        if (!isFoldSpace(s) && !isSearchIgnorable(s)) break;
        if (s == 0x0A && isBlockBreak != null && isBlockBreak(i)) {
          out.lastUnit = _blockSentinel;
        }
        i++;
      }
      continue;
    } else {
      final q = foldSearchQuote(c);
      if (q != c) {
        out.add(q, i);
        i++;
        continue;
      }
    }
    if (dropControls && isFoldControl(c)) {
      // Na citação, os que valem uma letra que a dobra expande (`Š`, `Ž`,
      // `Ÿ`); os de uma unidade já saíram pela tabela.
      final letter = quote ? windows1252OfControl(c) : c;
      if (letter == c) {
        i++;
        continue;
      }
      c = letter;
    }
    if (foldDiacritics &&
        (c == kCyrillicI || c == kCyrillicCapitalI) &&
        i + 1 < n &&
        text.codeUnitAt(i + 1) == _combiningBreve) {
      out.add(
        c == kCyrillicI || foldCase ? _cyrillicShortI : _cyrillicCapitalShortI,
        i,
      );
      i += 2;
      continue;
    }
    final folded = table.foldUnit(
      c,
      foldCase: foldCase,
      foldDiacritics: foldDiacritics,
    );
    if (folded == null) {
      out.add(c, i);
    } else {
      for (var k = 0; k < folded.length; k++) {
        final u = folded.codeUnitAt(k);
        // `ŉ` expande para `ʼn`: o apóstrofo dele também fica reto.
        out.add(quote ? u : foldSearchQuote(u), i);
      }
    }
    i++;
  }
  return out.build(n);
}

/// Buffer crescente das unidades normalizadas e da origem de cada uma.
final class _UnitBuffer {
  _UnitBuffer(int capacity)
    : _units = Uint16List(capacity),
      _origin = Int32List(capacity + 1);

  Uint16List _units;
  Int32List _origin;
  int _length = 0;

  /// A última unidade emitida, ou -1 se não há nenhuma.
  int get lastUnit => _length == 0 ? -1 : _units[_length - 1];

  /// Troca a última unidade emitida, sem mudar a origem dela.
  set lastUnit(int unit) => _units[_length - 1] = unit;

  /// Emite [unit], vinda de [origin]. Em linha no laço da normalização (uma
  /// chamada por unidade do capítulo); o crescimento fica fora.
  @pragma('vm:prefer-inline')
  void add(int unit, int origin) {
    final at = _length;
    if (at == _units.length) _grow();
    _units[at] = unit;
    _origin[at] = origin;
    _length = at + 1;
  }

  @pragma('vm:never-inline')
  void _grow() {
    final units = Uint16List(_units.length * 2);
    final origins = Int32List(units.length + 1);
    units.setRange(0, _length, _units);
    origins.setRange(0, _length, _origin);
    _units = units;
    _origin = origins;
  }

  NormalizedText build(int originalLength) {
    final map = Int32List(_length + 1)..setRange(0, _length, _origin);
    map[_length] = originalLength;
    return NormalizedText(
      String.fromCharCodes(Uint16List.sublistView(_units, 0, _length)),
      map,
    );
  }
}

/// [needle] em [hay] a partir de [from], ou -1; como `String.indexOf`.
///
/// O `indexOf` da VM chama `_substringMatches` em cada posição (~50
/// instruções por unidade); aqui [_pairIndexOf] procura só as duas
/// primeiras unidades, e o resto é conferido ao achá-las.
int _indexOf(String hay, String needle, int from) {
  final m = needle.length;
  if (m == 0) return from;
  final first = needle.codeUnitAt(0);
  final second = m > 1 ? needle.codeUnitAt(1) : -1;
  final last = hay.length - m;
  for (var i = from; ; i++) {
    i = _pairIndexOf(hay, first, second, i, last);
    if (i < 0) return -1;
    var k = 2;
    while (k < m && hay.codeUnitAt(i + k) == needle.codeUnitAt(k)) {
      k++;
    }
    if (k >= m) return i;
  }
}

/// A primeira posição de [from] a [last] (inclusive) em que [hay] tem
/// [first] seguida de [second] (-1 = qualquer coisa), ou -1. Com [second],
/// `last + 1` precisa caber em [hay].
///
/// Função à parte, sem outro laço nem chamada, para o compilador manter a
/// posição num registrador: guardada e relida na pilha a cada unidade, o
/// tempo da busca oscilava com o endereço do código (gate `ab`).
@pragma('vm:never-inline')
int _pairIndexOf(String hay, int first, int second, int from, int last) {
  for (var i = from; i <= last; i++) {
    if (hay.codeUnitAt(i) == first &&
        (second < 0 || hay.codeUnitAt(i + 1) == second)) {
      return i;
    }
  }
  return -1;
}

/// Um resultado da busca num capítulo.
final class ChapterMatch {
  /// Resultado de [start] a [end], com o [excerpt] e o termo em
  /// `[matchStart, matchEnd)` dele.
  const ChapterMatch({
    required this.start,
    required this.end,
    required this.excerpt,
    required this.matchStart,
    required this.matchEnd,
  });

  /// Início do termo no documento.
  final DocumentPosition start;

  /// Fim (exclusivo) do termo no documento.
  final DocumentPosition end;

  /// Trecho de contexto (ver [buildExcerpt]).
  final String excerpt;

  /// Início do termo no [excerpt].
  final int matchStart;

  /// Fim (exclusivo) do termo no [excerpt].
  final int matchEnd;

  @override
  bool operator ==(Object other) =>
      other is ChapterMatch &&
      other.start == start &&
      other.end == end &&
      other.excerpt == excerpt &&
      other.matchStart == matchStart &&
      other.matchEnd == matchEnd;

  @override
  int get hashCode => Object.hash(start, end, excerpt, matchStart, matchEnd);

  @override
  String toString() =>
      'ChapterMatch($start, $end, "$excerpt", $matchStart, $matchEnd)';
}

/// Os resultados da busca no capítulo [spine], para o pedido [token].
final class ChapterSearchResult {
  /// Resultado com [matches] e [more].
  const ChapterSearchResult({
    required this.spine,
    required this.token,
    required this.matches,
    required this.more,
    this.failed = false,
  });

  /// O item do spine.
  final int spine;

  /// O token do pedido (para descartar respostas de uma busca cancelada).
  final int token;

  /// Os resultados, em ordem do texto.
  final List<ChapterMatch> matches;

  /// `true` se o capítulo tem mais resultados além do limite.
  final bool more;

  /// `true` se o capítulo não pôde ser lido: [matches] vazio não quer dizer
  /// que ele não tem o texto. Posto pela supervisão, nunca pelo worker.
  final bool failed;
}

/// Busca [query] (já normalizada por [normalizeQuery] com as mesmas opções
/// de [normalized]) no capítulo [text], cujo texto normalizado é
/// [normalized].
///
/// `indexOf` em laço, sem sobreposição; um casamento que começa no
/// original antes do fim do anterior é descartado (as duas metades de
/// `ß`), e também o seguido de marca combinante ([isCombiningMark]: o
/// acento da última letra, que com acentos considerados distingue `ê` de
/// `e`). Para em [limit] resultados, e [ChapterSearchResult.more] diz se
/// há outro. Consulta vazia → nenhum resultado.
ChapterSearchResult searchChapter(
  ReadingText text,
  NormalizedText normalized,
  String query, {
  required int limit,
  int token = 0,
}) {
  final matches = <ChapterMatch>[];
  var more = false;
  if (query.isNotEmpty) {
    final haystack = normalized.text;
    var from = 0;
    var previousEnd = 0;
    while (true) {
      final at = _indexOf(haystack, query, from);
      if (at < 0) break;
      final after = at + query.length;
      // Uma marca combinante logo depois é parte da última letra (`voce`
      // em `vo-c-e-^`, quando os acentos não são ignorados): não casa.
      if (after < haystack.length &&
          isCombiningMark(haystack.codeUnitAt(after))) {
        from = at + 1;
        continue;
      }
      from = after;
      final start = normalized.originalStart(at);
      if (start < previousEnd) continue;
      if (matches.length >= limit) {
        more = true;
        break;
      }
      var end = normalized.originalEnd(from);
      // Os invisíveis ignorados logo depois do termo não são dele.
      while (isSearchIgnorable(text.text.codeUnitAt(end - 1))) {
        end--;
      }
      previousEnd = end;
      final excerpt = buildExcerpt(text.text, start, end);
      matches.add(
        ChapterMatch(
          start: text.positionAt(start),
          end: text.endPositionAt(end),
          excerpt: excerpt.excerpt,
          matchStart: excerpt.matchStart,
          matchEnd: excerpt.matchEnd,
        ),
      );
    }
  }
  return ChapterSearchResult(
    spine: text.spine,
    token: token,
    matches: matches,
    more: more,
  );
}

/// Distância máxima, em unidades, do corte da janela ao branco para onde
/// ele recua.
const int _wordSearch = 10;
const String _ellipsis = '…';

bool _isCjkTerminator(int c) => c == 0x3002 || c == 0xFF01 || c == 0xFF1F;

bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

bool _isLowSurrogate(int c) => c >= 0xDC00 && c <= 0xDFFF;

/// O trecho de contexto do intervalo `[start, end)` de [text].
///
/// Janela `[start − before, end + after)`. Cada ponta cortada encolhe até
/// o branco mais próximo para dentro, se houver branco a até 10 unidades;
/// sem branco (CJK), corta na própria ponta, sem partir par substituto e
/// sem passar de um terminador CJK (`。！？`) para o lado de fora. `…` em
/// cada ponta cortada; `\n` e U+FFFC viram `' '`. [matchStart] e
/// [matchEnd] são o intervalo no trecho.
({String excerpt, int matchStart, int matchEnd}) buildExcerpt(
  String text,
  int start,
  int end, {
  int before = 40,
  int after = 80,
}) {
  final n = text.length;
  var ws = start - before;
  if (ws <= 0) {
    ws = 0;
  } else if (!isFoldSpace(text.codeUnitAt(ws - 1))) {
    var space = -1;
    for (var k = ws; k <= ws + _wordSearch && k < start; k++) {
      if (isFoldSpace(text.codeUnitAt(k))) {
        space = k;
        break;
      }
    }
    if (space >= 0) {
      ws = space + 1;
    } else {
      if (_isLowSurrogate(text.codeUnitAt(ws))) ws++;
      for (var k = start - 1; k >= ws; k--) {
        if (_isCjkTerminator(text.codeUnitAt(k))) {
          ws = k + 1;
          break;
        }
      }
    }
  }
  var we = end + after;
  if (we >= n) {
    we = n;
  } else if (!isFoldSpace(text.codeUnitAt(we))) {
    var space = -1;
    for (var k = we - 1; k >= we - _wordSearch && k >= end; k--) {
      if (isFoldSpace(text.codeUnitAt(k))) {
        space = k;
        break;
      }
    }
    if (space >= 0) {
      we = space;
    } else {
      if (_isHighSurrogate(text.codeUnitAt(we - 1))) we--;
      for (var k = end; k < we; k++) {
        if (_isCjkTerminator(text.codeUnitAt(k))) {
          we = k + 1;
          break;
        }
      }
    }
  }
  final out = StringBuffer();
  final prefix = ws > 0 ? _ellipsis.length : 0;
  if (ws > 0) out.write(_ellipsis);
  for (var k = ws; k < we; k++) {
    final c = text.codeUnitAt(k);
    out.writeCharCode(c == 0x0A || c == 0xFFFC ? 0x20 : c);
  }
  if (we < n) out.write(_ellipsis);
  return (
    excerpt: out.toString(),
    matchStart: prefix + start - ws,
    matchEnd: prefix + end - ws,
  );
}
