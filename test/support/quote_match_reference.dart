/// Implementação de referência do casamento de citações: o algoritmo
/// anterior ao `matchQuotes` e ao `ResolutionPicker`, mantido só para os
/// testes diferenciais (os resultados dos dois são os mesmos).
library;

import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_fold.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

/// O algoritmo anterior ao [matchQuotes] (uma busca por `indexOf` por
/// citação e por passe), mantido como referência para o teste
/// diferencial: os resultados dos dois são os mesmos.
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
      exactQuoteMatch(text, q, table) ??
          _search(text, q, table, haystack, folded: false) ??
          _search(text, q, table, haystack, folded: true),
  ];
}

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

String _norm(String s, FoldTable table, {required bool folded}) =>
    normalizeQuote(s, table, foldCase: folded, foldDiacritics: folded);

double _progression(ReadingText text, int offset) =>
    text.text.isEmpty ? 0 : offset / text.text.length;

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
