/// Implementação de referência da normalização e da busca no capítulo: o
/// algoritmo anterior à tabela de dobra de uma unidade e ao `_indexOf`
/// próprio (dobra por [FoldTable.foldUnit] em cada unidade, `isBlockBreak`
/// em todo branco e `String.indexOf`), mantido só para os testes
/// diferenciais (os resultados dos dois são os mesmos).
library;

import 'dart:typed_data';

import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_fold.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';

/// O [normalizeForSearch] anterior.
NormalizedText normalizeForSearchReference(
  String text,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
  bool Function(int offset)? isBlockBreak,
}) => _normalize(
  text,
  table,
  foldCase: foldCase,
  foldDiacritics: foldDiacritics,
  isBlockBreak: isBlockBreak,
  dropControls: false,
  quote: false,
);

/// O [normalizeForQuote] anterior.
NormalizedText normalizeForQuoteReference(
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

/// O `_normalize` da consulta anterior (sem aparar as pontas), para
/// [normalizeQuery] e [normalizeQuote].
String normalizeQueryUntrimmedReference(
  String text,
  FoldTable table, {
  required bool foldCase,
  required bool foldDiacritics,
  required bool quote,
}) => _normalize(
  text,
  table,
  foldCase: foldCase,
  foldDiacritics: foldDiacritics,
  isBlockBreak: null,
  dropControls: true,
  quote: quote,
).text;

/// O [searchChapter] anterior (`String.indexOf` em laço).
ChapterSearchResult searchChapterReference(
  ReadingText text,
  NormalizedText normalized,
  String query, {
  required int limit,
}) {
  final matches = <ChapterMatch>[];
  var more = false;
  if (query.isNotEmpty) {
    final haystack = normalized.text;
    var from = 0;
    var previousEnd = 0;
    while (true) {
      final at = haystack.indexOf(query, from);
      if (at < 0) break;
      final after = at + query.length;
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
      final end = normalized.originalEnd(from);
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
    token: 0,
    matches: matches,
    more: more,
  );
}

const int _blockSentinel = 0x0000;
const int _combiningBreve = 0x0306;
const int _cyrillicI = 0x0438;
const int _cyrillicCapitalI = 0x0418;
const int _cyrillicShortI = 0x0439;
const int _cyrillicCapitalShortI = 0x0419;

bool _isSpace(int c) {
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
      c == 0x3000;
}

bool _isControl(int c) => c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0xAD;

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
  final units = <int>[];
  final origin = <int>[];
  void add(int unit, int at) {
    units.add(unit);
    origin.add(at);
  }

  var i = 0;
  while (i < n) {
    final c = text.codeUnitAt(i);
    if (_isSpace(c)) {
      final start = i;
      var block = false;
      while (i < n && _isSpace(text.codeUnitAt(i))) {
        if (!block && isBlockBreak != null && isBlockBreak(i)) block = true;
        i++;
      }
      if (!quote) {
        add(block ? _blockSentinel : 0x20, start);
      } else if (units.isEmpty || units.last != 0x20) {
        add(0x20, start);
      }
      continue;
    }
    if (quote && c == 0xFFFC) {
      i++;
      continue;
    }
    if (dropControls && _isControl(c)) {
      i++;
      continue;
    }
    if (foldDiacritics &&
        (c == _cyrillicI || c == _cyrillicCapitalI) &&
        i + 1 < n &&
        text.codeUnitAt(i + 1) == _combiningBreve) {
      add(
        c == _cyrillicI || foldCase ? _cyrillicShortI : _cyrillicCapitalShortI,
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
      add(c, i);
    } else {
      for (var k = 0; k < folded.length; k++) {
        add(folded.codeUnitAt(k), i);
      }
    }
    i++;
  }
  return NormalizedText(
    String.fromCharCodes(units),
    Int32List.fromList([...origin, n]),
  );
}
