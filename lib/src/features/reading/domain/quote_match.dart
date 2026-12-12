/// Casamento de citações (`TextQuote`) num capítulo e escolha entre os
/// candidatos de vários capítulos: a re-ancoragem das âncoras de texto.
library;

import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../layout/domain/document_position.dart';
import 'chapter_reading.dart';
import 'reading_text.dart';
import 'text_anchor.dart';
import 'text_fold.dart';
import 'text_search.dart';

/// Teto de candidatos contados por citação e capítulo: ao passar dele a
/// varredura para, e o melhor sai dos já vistos.
const int kQuoteCandidateLimit = 64;

/// Unidades de contexto de cada lado da citação de uma âncora nova (D3).
const int kAnchorContext = 32;

const int _objectReplacement = 0xFFFC;

/// A citação do trecho `[start, end)` de [text] (índices no texto), para
/// uma âncora nova: `exact` sem os U+FFFC das imagens; prefixo e sufixo com
/// até [kAnchorContext] unidades do capítulo, sem U+FFFC e sem partir par
/// substituto na borda da janela.
///
/// Trecho sem texto (vazio, só imagens ou só brancos) → [ArgumentError].
TextQuote anchorQuote(ReadingText text, int start, int end) {
  final s = text.text;
  final exact = start < end
      ? s.substring(start, end).replaceAll('\uFFFC', '')
      : '';
  if (exact.trim().isEmpty) {
    throw ArgumentError('intervalo sem texto ($start..$end)');
  }
  return TextQuote(
    exact,
    prefix: _contextBefore(s, start),
    suffix: _contextAfter(s, end),
  );
}

String _contextBefore(String s, int at) {
  final units = <int>[];
  var i = at - 1;
  while (i >= 0 && units.length < kAnchorContext) {
    final c = s.codeUnitAt(i--);
    if (c != _objectReplacement) units.add(c);
  }
  // A janela parou entre as duas metades de um par: a de baixo sai.
  if (units.isNotEmpty &&
      _isLowSurrogate(units.last) &&
      i >= 0 &&
      _isHighSurrogate(s.codeUnitAt(i))) {
    units.removeLast();
  }
  return String.fromCharCodes(units.reversed);
}

String _contextAfter(String s, int at) {
  final units = <int>[];
  var i = at;
  while (i < s.length && units.length < kAnchorContext) {
    final c = s.codeUnitAt(i++);
    if (c != _objectReplacement) units.add(c);
  }
  if (units.isNotEmpty &&
      _isHighSurrogate(units.last) &&
      i < s.length &&
      _isLowSurrogate(s.codeUnitAt(i))) {
    units.removeLast();
  }
  return String.fromCharCodes(units);
}

bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

bool _isLowSurrogate(int c) => c >= 0xDC00 && c <= 0xDFFF;

/// Uma citação a casar num capítulo.
final class QuoteQuery {
  /// Consulta de [quote]; [start] e [end] (os dois ou nenhum) só quando a
  /// conferência `exact` deve rodar neste capítulo; [progression] é a dica
  /// de lugar no capítulo, em `[0, 1]`.
  const QuoteQuery(this.quote, {this.start, this.end, this.progression})
    : assert(
        (start == null) == (end == null),
        'start e end vêm juntos ou não vêm',
      );

  /// A citação.
  final TextQuote quote;

  /// O início salvo, para a conferência `exact`.
  final DocumentPosition? start;

  /// O fim salvo, para a conferência `exact`.
  final DocumentPosition? end;

  /// A dica de lugar no capítulo, para desempatar candidatos.
  final double? progression;
}

/// O melhor candidato de uma citação num capítulo.
final class QuoteMatch {
  /// Candidato de [start] a [end].
  const QuoteMatch({
    required this.start,
    required this.end,
    required this.exact,
    required this.folded,
    required this.score,
    required this.ties,
    required this.progression,
  });

  /// Início no documento.
  final DocumentPosition start;

  /// Fim (exclusivo) no documento.
  final DocumentPosition end;

  /// `true` se as posições salvas ainda conferem com o texto.
  final bool exact;

  /// `true` se só casou com caixa e acentos dobrados.
  final bool folded;

  /// O contexto casado (prefixo + sufixo), em unidades normalizadas.
  final int score;

  /// Quantos candidatos do capítulo têm a mesma pontuação do escolhido
  /// (ele incluso), com teto em [kQuoteCandidateLimit].
  final int ties;

  /// O deslocamento do escolhido dividido pelo tamanho do texto do
  /// capítulo.
  final double progression;

  @override
  String toString() =>
      'QuoteMatch($start, $end, exact: $exact, folded: $folded, '
      'score: $score, ties: $ties, progression: $progression)';
}

/// Os casamentos de um pedido de citações no capítulo [spine].
final class ChapterQuoteResult {
  /// Resultado do pedido [token] no capítulo [spine].
  const ChapterQuoteResult({
    required this.spine,
    required this.token,
    required this.matches,
  });

  /// O item do spine.
  final int spine;

  /// O token do pedido (para descartar respostas de um lote cancelado).
  final int token;

  /// Um por consulta, na ordem do pedido; `null` sem candidato.
  final List<QuoteMatch?> matches;
}

/// Casa cada consulta de [queries] no capítulo [text]; um resultado por
/// consulta, `null` sem candidato.
///
/// [normalized] dá o capítulo em [normalizeForQuote], sem dobra (`false`)
/// ou com caixa e acentos dobrados (`true`); é chamada só quando preciso,
/// para quem chama usar um cache. [table] é a mesma dobra dela (o domínio
/// não enxerga a tabela de `data/`).
///
/// Por consulta:
/// 1. com posições salvas, cortadas ao capítulo ([clampToChapter]), o
///    texto entre elas é conferido com a citação (sem dobra); conferindo,
///    o resultado é `exact`. Se o corte ajustou as posições (nó oculto,
///    além do capítulo, outro capítulo), não há `exact`: segue para a
///    busca. Uma exceção na conferência conta como não confere;
/// 2. senão, a citação é procurada sem dobra e, só sem nenhum candidato
///    estrito, com dobra (`folded`). Dentro do capítulo, então, o estrito
///    vence o dobrado mesmo que o dobrado case mais contexto; entre
///    capítulos ([pickResolution]) a pontuação vem antes;
/// 3. casamentos sobrepostos (`ana` duas vezes em `banana`) contam como
///    candidatos distintos; um casamento que começa dentro de um caractere
///    expandido pela dobra (o segundo `s` de `ß` → `ss`) ou que é seguido
///    de marca combinante é descartado;
/// 4. cada candidato é pontuado pelo prefixo e sufixo casados;
/// 5. vence a maior pontuação; entre empatados, o mais perto da dica de
///    progression, ou o primeiro do texto sem dica;
/// 6. passando de [kQuoteCandidateLimit] candidatos, a varredura para e o
///    escolhido sai dos já vistos, mas `ties` vale o teto: o contexto não
///    chegou a decidir, então o resultado nunca é um `relocated` confiante
///    (o candidato certo pode estar além do teto).
///
/// Custo: uma varredura do capítulo por passe (estrito; dobrado só para as
/// citações sem candidato estrito) para todas as citações juntas
/// ([_findAll]), mais uma por comprimento curto (menos de
/// [_kWindow] unidades) presente no pedido.
List<QuoteMatch?> matchQuotes(
  ReadingText text,
  NormalizedText Function(bool folded) normalized,
  List<QuoteQuery> queries, {
  required FoldTable table,
}) {
  final out = List<QuoteMatch?>.filled(queries.length, null);
  // As consultas ainda sem resultado, na ordem do pedido.
  var todo = <int>[];
  for (final (i, q) in queries.indexed) {
    final exact = _exactMatch(text, q, table);
    if (exact != null) {
      out[i] = exact;
    } else {
      todo.add(i);
    }
  }
  for (final folded in const [false, true]) {
    if (todo.isEmpty) break;
    // As agulhas distintas e não vazias; −1 = vazia (sem candidato).
    final ids = <String, int>{};
    final needles = <String>[];
    final idOf = [
      for (final i in todo)
        switch (_norm(queries[i].quote.exact, table, folded: folded)) {
          '' => -1,
          final n => ids.putIfAbsent(n, () {
            needles.add(n);
            return needles.length - 1;
          }),
        },
    ];
    if (needles.isEmpty) continue;
    final haystack = normalized(folded);
    final hits = _findAll(haystack, needles);
    final rest = <int>[];
    for (final (k, i) in todo.indexed) {
      final id = idOf[k];
      final found = id < 0 ? null : hits[id];
      if (found == null || found.isEmpty) {
        rest.add(i);
      } else {
        out[i] = _best(
          text,
          queries[i],
          table,
          haystack,
          needles[id].length,
          found,
          folded: folded,
        );
      }
    }
    todo = rest;
  }
  return out;
}

/// O melhor candidato de [q] entre as posições válidas [hits] (em ordem
/// de texto, até [kQuoteCandidateLimit] + 1) de uma agulha de
/// [needleLength] unidades em [normalized]; as mesmas regras de [_search].
QuoteMatch _best(
  ReadingText text,
  QuoteQuery q,
  FoldTable table,
  NormalizedText normalized,
  int needleLength,
  List<int> hits, {
  required bool folded,
}) {
  final hay = normalized.text;
  final map = normalized.toOriginal;
  final prefix = _norm(q.quote.prefix, table, folded: folded);
  final suffix = _norm(q.quote.suffix, table, folded: folded);
  final hint = q.progression;
  final seen = hits.length < kQuoteCandidateLimit
      ? hits.length
      : kQuoteCandidateLimit;
  var bestAt = -1;
  var bestScore = -1;
  var bestDistance = double.infinity;
  var ties = 0;
  for (var k = 0; k < seen; k++) {
    final at = hits[k];
    final score =
        _commonBackward(prefix, hay, at) +
        _commonForward(suffix, hay, at + needleLength);
    final distance = hint == null
        ? 0.0
        : (_progression(text, map[at]) - hint).abs();
    if (score > bestScore) {
      bestScore = score;
      bestAt = at;
      bestDistance = distance;
      ties = 1;
    } else if (score == bestScore) {
      ties++;
      if (distance < bestDistance) {
        bestAt = at;
        bestDistance = distance;
      }
    }
  }
  // Teto atingido e há mais candidatos: o contexto não decidiu.
  if (hits.length > kQuoteCandidateLimit) ties = kQuoteCandidateLimit;
  final start = normalized.originalStart(bestAt);
  final end = normalized.originalEnd(bestAt + needleLength);
  return QuoteMatch(
    start: text.positionAt(start),
    end: text.endPositionAt(end),
    exact: false,
    folded: folded,
    score: bestScore,
    ties: ties,
    progression: _progression(text, start),
  );
}

/// Janela máxima do hash rolante de [_findAll], em unidades.
const int _kWindow = 8;

/// Base do hash rolante: as contas ficam abaixo de 2^53 (exatas também na
/// web) com o hash em 32 bits, e os bits baixos (a casa na tabela)
/// dependem de todas as unidades da janela.
const int _kBase = 65599;

const int _kMask32 = 0xFFFFFFFF;

/// As posições válidas de cada agulha de [needles] (distintas, não vazias)
/// em [normalized], em ordem de texto, até [kQuoteCandidateLimit] + 1 (a
/// última só diz que há mais além do teto). Casamentos sobrepostos contam;
/// um começo no meio de uma expansão da dobra ou um fim seguido de marca
/// combinante não valem (as regras de [_search]).
///
/// Rabin–Karp com várias agulhas: as agulhas são agrupadas pela janela
/// `w = min(comprimento, _kWindow)`; cada grupo varre o texto uma vez com
/// o hash das últimas `w` unidades, e um hash que bate numa tabela das
/// agulhas do grupo é conferido unidade a unidade. Uma agulha sai da
/// varredura ao chegar ao teto, e o grupo para quando todas saíram.
List<List<int>> _findAll(NormalizedText normalized, List<String> needles) {
  final hay = normalized.text;
  final map = normalized.toOriginal;
  final n = hay.length;
  final hits = [for (final _ in needles) <int>[]];
  final groups = <int, List<int>>{};
  for (final (i, needle) in needles.indexed) {
    final w = needle.length < _kWindow ? needle.length : _kWindow;
    (groups[w] ??= []).add(i);
  }
  for (final MapEntry(key: w, value: members) in groups.entries) {
    if (n < w) continue;
    // Uma entrada por janela distinta (agulhas com o mesmo começo
    // dividem a entrada), numa tabela esparsa: a maioria das posições do
    // texto cai numa casa vazia.
    final byWindow = <int, List<int>>{};
    for (final id in members) {
      (byWindow[_hashOf(needles[id], w)] ??= []).add(id);
    }
    final entries = byWindow.length;
    var size = 64;
    while (size < entries * 8) {
      size <<= 1;
    }
    final mask = size - 1;
    final heads = Int32List(size)..fillRange(0, size, -1);
    final chain = Int32List(entries);
    final hashes = Uint32List(entries);
    final ofEntry = List<List<int>>.filled(entries, const []);
    // Agulhas da entrada ainda abaixo do teto; em 0 a entrada sai da
    // tabela, e as posições que só casavam com ela voltam a custar nada.
    final entryLive = Int32List(entries);
    for (final (e, MapEntry(key: h, value: ids)) in byWindow.entries.indexed) {
      hashes[e] = h;
      ofEntry[e] = ids;
      entryLive[e] = ids.length;
      final slot = h & mask;
      chain[e] = heads[slot];
      heads[slot] = e;
    }
    // B^(w−1), para tirar a unidade que sai da janela.
    var high = 1;
    for (var k = 1; k < w; k++) {
      high = (high * _kBase) & _kMask32;
    }
    var live = members.length;
    var h = _hashOf(hay, w);
    for (var at = 0; ; at++) {
      for (var e = heads[h & mask]; e >= 0; e = chain[e]) {
        if (hashes[e] != h) continue;
        // Começo no meio de uma expansão (o segundo `s` de `ß`): não casa.
        if (at > 0 && map[at] == map[at - 1]) break;
        for (final id in ofEntry[e]) {
          final found = hits[id];
          if (found.length > kQuoteCandidateLimit) continue;
          final needle = needles[id];
          if (!hay.startsWith(needle, at)) continue;
          final after = at + needle.length;
          // Uma marca combinante logo depois é parte da última letra.
          if (after < n && isCombiningMark(hay.codeUnitAt(after))) continue;
          found.add(at);
          if (found.length > kQuoteCandidateLimit) {
            live--;
            if (--entryLive[e] == 0) _unlink(heads, chain, h & mask, e);
          }
        }
      }
      if (live == 0 || at + w >= n) break;
      final out = (h - hay.codeUnitAt(at) * high) & _kMask32;
      h = (out * _kBase + hay.codeUnitAt(at + w)) & _kMask32;
    }
  }
  return hits;
}

/// Tira a entrada [e] da lista da casa [slot] (o `chain[e]` fica, para
/// quem está percorrendo a lista seguir dela).
void _unlink(Int32List heads, Int32List chain, int slot, int e) {
  if (heads[slot] == e) {
    heads[slot] = chain[e];
    return;
  }
  var p = heads[slot];
  while (chain[p] != e) {
    p = chain[p];
  }
  chain[p] = chain[e];
}

/// O hash das primeiras [w] unidades de [s].
int _hashOf(String s, int w) {
  var h = 0;
  for (var k = 0; k < w; k++) {
    h = (h * _kBase + s.codeUnitAt(k)) & _kMask32;
  }
  return h;
}

/// O algoritmo anterior ao [matchQuotes] (uma busca por `indexOf` por
/// citação e por passe), mantido como referência para o teste
/// diferencial: os resultados dos dois são os mesmos.
@visibleForTesting
List<QuoteMatch?> matchQuotesReference(
  ReadingText text,
  NormalizedText Function(bool folded) normalized,
  List<QuoteQuery> queries, {
  required FoldTable table,
}) {
  final cache = <bool, NormalizedText>{};
  NormalizedText haystack(bool folded) =>
      cache.putIfAbsent(folded, () => normalized(folded));
  return [
    for (final q in queries)
      _exactMatch(text, q, table) ??
          _search(text, q, table, haystack, folded: false) ??
          _search(text, q, table, haystack, folded: true),
  ];
}

/// A conferência das posições salvas de [q]; `null` se não conferem.
QuoteMatch? _exactMatch(ReadingText text, QuoteQuery q, FoldTable table) {
  final a = q.start;
  final b = q.end;
  if (a == null || b == null) return null;
  try {
    final c = clampToChapter(a, b, text);
    // Posições que o corte mudou não conferem mais com o que foi salvo.
    if (c.adjusted) return null;
    final found = text.textBetween(c.start, c.end);
    final want = _norm(q.quote.exact, table, folded: false);
    if (want.isEmpty || _norm(found, table, folded: false) != want) {
      return null;
    }
    return QuoteMatch(
      start: c.start,
      end: c.end,
      exact: true,
      folded: false,
      score: 0,
      ties: 1,
      progression: _progression(text, text.offsetOf(c.start)),
    );
  } on ArgumentError {
    // Posição salva que não existe mais nesta edição: não confere
    // (`RangeError` é subtipo de `ArgumentError` e cai aqui também).
    return null;
  }
}

String _norm(String s, FoldTable table, {required bool folded}) =>
    normalizeQuote(s, table, foldCase: folded, foldDiacritics: folded);

double _progression(ReadingText text, int offset) =>
    text.text.isEmpty ? 0 : offset / text.text.length;

/// Procura [q] no capítulo normalizado com ou sem dobra e escolhe o melhor
/// candidato; `null` sem nenhum. Só do [matchQuotesReference].
QuoteMatch? _search(
  ReadingText text,
  QuoteQuery q,
  FoldTable table,
  NormalizedText Function(bool folded) haystackOf, {
  required bool folded,
}) {
  final needle = _norm(q.quote.exact, table, folded: folded);
  if (needle.isEmpty) return null;
  final normalized = haystackOf(folded);
  final hay = normalized.text;
  final map = normalized.toOriginal;
  final prefix = _norm(q.quote.prefix, table, folded: folded);
  final suffix = _norm(q.quote.suffix, table, folded: folded);
  final hint = q.progression;

  var count = 0;
  var bestAt = -1;
  var bestScore = -1;
  var bestDistance = double.infinity;
  var ties = 0;
  var from = 0;
  // O próximo candidato válido a partir de `from`, ou −1.
  int next() {
    while (true) {
      final at = hay.indexOf(needle, from);
      if (at < 0) return -1;
      from = at + 1;
      final after = at + needle.length;
      // Uma marca combinante logo depois é parte da última letra: não casa
      // (como no `searchChapter`).
      if (after < hay.length && isCombiningMark(hay.codeUnitAt(after))) {
        continue;
      }
      // Começo no meio de uma expansão (o segundo `s` de `ß`): não casa.
      if (at > 0 && map[at] == map[at - 1]) continue;
      return at;
    }
  }

  while (count < kQuoteCandidateLimit) {
    final at = next();
    if (at < 0) break;
    final after = at + needle.length;
    count++;
    final score =
        _commonBackward(prefix, hay, at) + _commonForward(suffix, hay, after);
    final distance = hint == null
        ? 0.0
        : (_progression(text, map[at]) - hint).abs();
    if (score > bestScore) {
      bestScore = score;
      bestAt = at;
      bestDistance = distance;
      ties = 1;
    } else if (score == bestScore) {
      ties++;
      if (distance < bestDistance) {
        bestAt = at;
        bestDistance = distance;
      }
    }
  }
  if (bestAt < 0) return null;
  // Teto atingido e há mais candidatos: o contexto não decidiu.
  if (count == kQuoteCandidateLimit && next() >= 0) {
    ties = kQuoteCandidateLimit;
  }
  final start = normalized.originalStart(bestAt);
  final end = normalized.originalEnd(bestAt + needle.length);
  return QuoteMatch(
    start: text.positionAt(start),
    end: text.endPositionAt(end),
    exact: false,
    folded: folded,
    score: bestScore,
    ties: ties,
    progression: _progression(text, start),
  );
}

/// Quantas unidades do fim de [prefix] casam com [hay] antes de [at], de
/// trás para frente; um `' '` de borda em [hay] (logo antes de [at]) é
/// pulado, porque o prefixo normalizado vem aparado.
int _commonBackward(String prefix, String hay, int at) {
  var j = at - 1;
  if (j >= 0 && hay.codeUnitAt(j) == 0x20) j--;
  var i = prefix.length - 1;
  var n = 0;
  while (i >= 0 && j >= 0 && prefix.codeUnitAt(i) == hay.codeUnitAt(j)) {
    i--;
    j--;
    n++;
  }
  return n;
}

/// Quantas unidades do começo de [suffix] casam com [hay] a partir de
/// [after]; um `' '` de borda em [hay] é pulado, como em
/// [_commonBackward].
int _commonForward(String suffix, String hay, int after) {
  var j = after;
  if (j < hay.length && hay.codeUnitAt(j) == 0x20) j++;
  var i = 0;
  var n = 0;
  while (i < suffix.length &&
      j < hay.length &&
      suffix.codeUnitAt(i) == hay.codeUnitAt(j)) {
    i++;
    j++;
    n++;
  }
  return n;
}

/// A resolução de [anchor] a partir dos candidatos [found] (capítulo e
/// melhor casamento de cada um), com [hintSpine] como dica de capítulo
/// (regra D8):
///
/// - algum `exact` → [AnchorStatus.exact];
/// - senão a chave de cada candidato é `(score, !folded)`, comparada em
///   ordem, e a maior vence; os `ties` dos empatados na chave máxima
///   somam: 1 → [AnchorStatus.relocated], mais → [AnchorStatus.ambiguous];
/// - entre empatados fica o mais perto da dica por
///   `(|spine − hintSpine|, |progression − anchor.progression|)`; sem dica
///   nenhuma, o primeiro de [found];
/// - vazio → [AnchorStatus.notFound].
///
/// É o [ResolutionPicker] com os candidatos na ordem de [found].
AnchorResolution pickResolution(
  TextAnchor anchor,
  List<(int spine, QuoteMatch match)> found, {
  int? hintSpine,
}) {
  final picker = ResolutionPicker(anchor, hintSpine: hintSpine);
  for (final (i, (spine, m)) in found.indexed) {
    picker.add(spine, m, order: i);
  }
  return picker.resolution;
}

/// A escolha do [pickResolution] feita aos poucos: cada candidato entra
/// com [add], em qualquer ordem, e [resolution] dá o mesmo resultado que
/// o [pickResolution] com os candidatos em ordem crescente de `order`.
/// Guarda só o melhor até aqui, não a lista: a re-ancoragem a usa por
/// resultado de capítulo, sem um trecho final que cresça com âncoras ×
/// capítulos.
final class ResolutionPicker {
  /// Escolha para [anchor] com [hintSpine] como dica de capítulo.
  ResolutionPicker(this.anchor, {this.hintSpine});

  /// A âncora.
  final TextAnchor anchor;

  /// A dica de capítulo.
  final int? hintSpine;

  QuoteMatch? _exact;
  var _exactOrder = 0;
  QuoteMatch? _best;
  var _bestScore = -1;
  var _bestStrict = false;
  var _bestOrder = 0;
  var _bestSpineDistance = 0;
  var _bestProgressionDistance = 0.0;
  var _ties = 0;

  /// `true` se nenhum candidato entrou.
  bool get isEmpty => _exact == null && _best == null;

  /// O candidato [m] do capítulo [spine]; [order] desempata como a posição
  /// na lista do [pickResolution] (o menor vence).
  void add(int spine, QuoteMatch m, {required int order}) {
    if (m.exact) {
      if (_exact == null || order < _exactOrder) {
        _exact = m;
        _exactOrder = order;
      }
      return;
    }
    final strict = !m.folded;
    final hint = hintSpine;
    final hintProgression = anchor.progression;
    final spineDistance = hint == null ? 0 : (spine - hint).abs();
    final progressionDistance = hintProgression == null
        ? 0.0
        : (m.progression - hintProgression).abs();
    if (_best == null ||
        m.score > _bestScore ||
        (m.score == _bestScore && strict && !_bestStrict)) {
      // Chave `(score, !folded)` nova e maior: recomeça.
      _bestScore = m.score;
      _bestStrict = strict;
      _ties = 0;
      _best = null;
    } else if (m.score != _bestScore || strict != _bestStrict) {
      return;
    }
    _ties += m.ties;
    final best = _best;
    if (best == null ||
        spineDistance < _bestSpineDistance ||
        (spineDistance == _bestSpineDistance &&
            (progressionDistance < _bestProgressionDistance ||
                (progressionDistance == _bestProgressionDistance &&
                    order < _bestOrder)))) {
      _best = m;
      _bestOrder = order;
      _bestSpineDistance = spineDistance;
      _bestProgressionDistance = progressionDistance;
    }
  }

  /// A resolução com os candidatos que entraram ([AnchorStatus.notFound]
  /// sem nenhum).
  AnchorResolution get resolution {
    final exact = _exact;
    if (exact != null) {
      return AnchorResolution(
        anchor: anchor,
        status: AnchorStatus.exact,
        start: exact.start,
        end: exact.end,
      );
    }
    final best = _best;
    if (best == null) {
      return AnchorResolution(anchor: anchor, status: AnchorStatus.notFound);
    }
    return AnchorResolution(
      anchor: anchor,
      status: _ties > 1 ? AnchorStatus.ambiguous : AnchorStatus.relocated,
      start: best.start,
      end: best.end,
    );
  }
}

/// O [pickResolution] anterior ao [ResolutionPicker] (a lista inteira de
/// uma vez), mantido como referência para o teste diferencial.
///
/// A resolução de [anchor] a partir dos candidatos [found] (capítulo e
/// melhor casamento de cada um), com [hintSpine] como dica de capítulo
/// (regra D8):
///
/// - algum `exact` → [AnchorStatus.exact];
/// - senão a chave de cada candidato é `(score, !folded)`, comparada em
///   ordem, e a maior vence; os `ties` dos empatados na chave máxima
///   somam: 1 → [AnchorStatus.relocated], mais → [AnchorStatus.ambiguous];
/// - entre empatados fica o mais perto da dica por
///   `(|spine − hintSpine|, |progression − anchor.progression|)`; sem dica
///   nenhuma, o primeiro de [found];
/// - vazio → [AnchorStatus.notFound].
@visibleForTesting
AnchorResolution pickResolutionReference(
  TextAnchor anchor,
  List<(int spine, QuoteMatch match)> found, {
  int? hintSpine,
}) {
  if (found.isEmpty) {
    return AnchorResolution(anchor: anchor, status: AnchorStatus.notFound);
  }
  for (final (_, m) in found) {
    if (m.exact) {
      return AnchorResolution(
        anchor: anchor,
        status: AnchorStatus.exact,
        start: m.start,
        end: m.end,
      );
    }
  }
  // Chave máxima `(score, !folded)`.
  var bestScore = -1;
  var bestStrict = false;
  for (final (_, m) in found) {
    if (m.score > bestScore ||
        (m.score == bestScore && !m.folded && !bestStrict)) {
      bestScore = m.score;
      bestStrict = !m.folded;
    }
  }
  final hintProgression = anchor.progression;
  QuoteMatch? best;
  var bestSpineDistance = 0;
  var bestProgressionDistance = 0.0;
  var ties = 0;
  for (final (spine, m) in found) {
    if (m.score != bestScore || m.folded == bestStrict) continue;
    ties += m.ties;
    final spineDistance = hintSpine == null ? 0 : (spine - hintSpine).abs();
    final progressionDistance = hintProgression == null
        ? 0.0
        : (m.progression - hintProgression).abs();
    if (best == null ||
        spineDistance < bestSpineDistance ||
        (spineDistance == bestSpineDistance &&
            progressionDistance < bestProgressionDistance)) {
      best = m;
      bestSpineDistance = spineDistance;
      bestProgressionDistance = progressionDistance;
    }
  }
  return AnchorResolution(
    anchor: anchor,
    status: ties > 1 ? AnchorStatus.ambiguous : AnchorStatus.relocated,
    start: best!.start,
    end: best.end,
  );
}
