import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';

import "../../../support/quote_match_reference.dart";

import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/style_fixture.dart';

/// Capítulo montado dos parágrafos [paragraphs] (texto já escapado).
ReadingText _rt(List<String> paragraphs) {
  final body = [for (final p in paragraphs) '<p>$p</p>'].join();
  final matched = matchSource(
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>n</title></head><body>$body</body></html>',
    defaultSheet: true,
  );
  final styled = restyleChecked(matched, ReaderPreferences.none);
  final links = linkPass(matched.tree, path: matched.path);
  return buildReadingText(0, matched.tree, styled, links);
}

/// Os pedaços do texto aleatório: letras repetidas (sobreposições e teto),
/// caixa, acentos pré-compostos e combinantes, `ß`, hífen opcional,
/// U+FFFC, pares substitutos e brancos.
const List<String> _pieces = [
  'a', 'a', 'a', 'b', 'b', 'n', 'an', 'ana', ' ', ' ', //
  '\u0093', '“', '\u0085', '…', '\u008A', 'Š', '\u0081', //
  'A', 'B', 'é', 'é', 'E', 'ß', 's', 'ss', 'SS', //
  '­', '￼', '😀', '\u{1D400}', 'ı', 'İ', ' ', //
  'й', 'й', 'x', 'ä', 'ä', '́',
];

String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;');

String _randomText(Random r, int pieces) =>
    [for (var i = 0; i < pieces; i++) _pieces[r.nextInt(_pieces.length)]]
        .join();

/// Uma citação: um trecho do texto, às vezes com a caixa trocada ou um
/// pedaço inventado, com contexto do texto ou aleatório.
QuoteQuery _randomQuery(Random r, ReadingText t) {
  final s = t.text;
  String exact;
  var from = 0;
  var to = 0;
  switch (r.nextInt(6)) {
    case 0:
      exact = _randomText(r, 1 + r.nextInt(4));
    case 1:
      exact = _randomText(r, 1 + r.nextInt(20));
    default:
      from = r.nextInt(s.length);
      to = min(s.length, from + 1 + r.nextInt(r.nextBool() ? 4 : 24));
      exact = s.substring(from, to);
  }
  if (r.nextInt(4) == 0) {
    exact = r.nextBool() ? exact.toUpperCase() : exact.toLowerCase();
  }
  if (exact.isEmpty) exact = 'a';
  String context(int a, int b) =>
      s.substring(max(0, min(a, s.length)), max(0, min(b, s.length)));
  final prefix = switch (r.nextInt(3)) {
    0 => '',
    1 => context(from - 1 - r.nextInt(12), from),
    _ => _randomText(r, r.nextInt(6)),
  };
  final suffix = switch (r.nextInt(3)) {
    0 => '',
    1 => context(to, to + 1 + r.nextInt(12)),
    _ => _randomText(r, r.nextInt(6)),
  };
  final quote = TextQuote(exact, prefix: prefix, suffix: suffix);
  final progression = r.nextBool() ? r.nextDouble() : null;
  if (r.nextInt(5) == 0 && s.isNotEmpty) {
    // Posições salvas: as do trecho ou outras quaisquer.
    final a = r.nextBool() ? from : r.nextInt(s.length);
    final b = r.nextBool() ? to : min(s.length, a + r.nextInt(8));
    return QuoteQuery(
      quote,
      start: t.positionAt(a),
      end: t.endPositionAt(max(a, b)),
      progression: progression,
    );
  }
  return QuoteQuery(quote, progression: progression);
}

void _expectSame(
  ReadingText t,
  List<QuoteQuery> queries, {
  required String reason,
}) {
  NormalizedText normalized(bool folded) => normalizeForQuote(
    t.text,
    kFoldTable,
    foldCase: folded,
    foldDiacritics: folded,
  );
  final want = matchQuotesReference(t, normalized, queries, table: kFoldTable);
  final got = matchQuotes(t, normalized, queries, table: kFoldTable);
  // Com a memória de normalização de um lote longo (compartilhada por
  // todos os capítulos e pedidos do arquivo): o mesmo resultado.
  final memoized = matchQuotes(
    t,
    normalized,
    queries,
    table: kFoldTable,
    memo: _memo,
  );
  expect(got.length, want.length, reason: reason);
  expect(memoized.length, want.length, reason: reason);
  for (var i = 0; i < want.length; i++) {
    expect(
      got[i].toString(),
      want[i].toString(),
      reason: '$reason, consulta $i: ${queries[i].quote}',
    );
    expect(
      memoized[i].toString(),
      want[i].toString(),
      reason: '$reason (com memória), consulta $i: ${queries[i].quote}',
    );
  }
}

/// A memória de normalização de [_expectSame], de um "lote" que dura o
/// arquivo inteiro.
final QuoteNormMemo _memo = QuoteNormMemo();

void main() {
  test('diferencial: capítulos e citações aleatórios dão os mesmos '
      'resultados que o algoritmo de referência', () {
    final r = Random(18);
    var compared = 0;
    var found = 0;
    for (var round = 0; round < 400; round++) {
      final t = _rt([
        for (var p = 0; p < 1 + r.nextInt(4); p++)
          _escape(_randomText(r, 1 + r.nextInt(round.isEven ? 40 : 400))),
      ]);
      if (t.text.isEmpty) continue;
      final queries = [
        for (var q = 0; q < 1 + r.nextInt(30); q++) _randomQuery(r, t),
      ];
      // Repetidas: a mesma citação duas vezes no pedido.
      if (queries.length > 1) queries.add(queries[r.nextInt(queries.length)]);
      _expectSame(t, queries, reason: 'rodada $round');
      compared += queries.length;
      found += matchQuotesReference(
        t,
        (f) => normalizeForQuote(
          t.text,
          kFoldTable,
          foldCase: f,
          foldDiacritics: f,
        ),
        queries,
        table: kFoldTable,
      ).nonNulls.length;
    }
    // O sorteio cobre os dois lados: com e sem candidato.
    expect(compared, greaterThan(2500));
    expect(found, greaterThan(compared ~/ 4));
    expect(found, lessThan(compared));
  });

  test('diferencial: a borda do teto de candidatos (63 a 66 ocorrências, '
      'sobrepostas ou não, estritas ou só dobradas)', () {
    final r = Random(64);
    for (final n in [
      kQuoteCandidateLimit - 1,
      kQuoteCandidateLimit,
      kQuoteCandidateLimit + 1,
      kQuoteCandidateLimit + 2,
    ]) {
      for (final unit in ['ab ', 'ab', 'aß', 'Ab', 'a­b']) {
        final t = _rt([unit * n, 'fim ${unit * 2}']);
        final queries = [
          for (final exact in ['ab', 'a', 'aba', 'b a', 'AB', 'ass', 'ss'])
            for (final hint in [null, 0.0, 0.5, 1.0])
              QuoteQuery(
                TextQuote(exact, prefix: 'fim ', suffix: ' '),
                progression: hint,
              ),
          QuoteQuery(TextQuote(unit.trim()), progression: r.nextDouble()),
        ];
        _expectSame(t, queries, reason: 'n = $n, "$unit"');
      }
    }
  });

  test('diferencial: agulhas longas e curtas no mesmo pedido, com e sem '
      'janela cheia, e texto mais curto que a janela', () {
    for (final text in ['a', 'ab', 'abcdefg', 'abcdefgh', 'abcdefghi a']) {
      final t = _rt([text]);
      final queries = [
        for (var a = 0; a < text.length; a++)
          for (var b = a + 1; b <= text.length; b++)
            QuoteQuery(TextQuote(text.substring(a, b))),
        QuoteQuery(TextQuote('abcdefghij')),
        QuoteQuery(TextQuote('zz')),
      ];
      _expectSame(t, queries, reason: '"$text"');
    }
  });

  test('diferencial: pickResolution e ResolutionPicker (em qualquer ordem '
      'de chegada) dão o mesmo que a escolha de referência', () {
    final r = Random(8);
    for (var round = 0; round < 5000; round++) {
      final anchor = TextAnchor.fromQuote(
        TextQuote('x'),
        progression: r.nextBool() ? r.nextInt(5) / 4 : null,
      );
      final hint = r.nextBool() ? r.nextInt(8) : null;
      QuoteMatch match(int spine) {
        final at = r.nextInt(4);
        return QuoteMatch(
          start: DocumentPosition(spine, 0, at),
          end: DocumentPosition(spine, 0, at + 1),
          exact: r.nextInt(12) == 0,
          folded: r.nextBool(),
          score: r.nextInt(3),
          ties: r.nextInt(5) == 0 ? kQuoteCandidateLimit : 1 + r.nextInt(2),
          progression: r.nextInt(5) / 4,
        );
      }

      // Uma lista qualquer (spines repetidos, fora de ordem).
      final any = [
        for (var k = r.nextInt(6); k > 0; k--)
          () {
            final spine = r.nextInt(8);
            return (spine, match(spine));
          }(),
      ];
      expect(
        pickResolution(anchor, any, hintSpine: hint).toString(),
        pickResolutionReference(anchor, any, hintSpine: hint).toString(),
        reason: 'rodada $round',
      );
      // Como na re-ancoragem: um por capítulo, chegando fora de ordem, e a
      // referência com a lista em ordem de spine.
      final spines = [for (var i = 0; i < 8; i++) i]..shuffle(r);
      final arrived = [
        for (final spine in spines.take(r.nextInt(8))) (spine, match(spine)),
      ];
      final picker = ResolutionPicker(anchor, hintSpine: hint);
      for (final (spine, m) in arrived) {
        picker.add(spine, m, order: spine);
      }
      final sorted = [...arrived]..sort((x, y) => x.$1.compareTo(y.$1));
      expect(
        picker.resolution.toString(),
        pickResolutionReference(anchor, sorted, hintSpine: hint).toString(),
        reason: 'rodada $round (chegada)',
      );
    }
  });

  test('diferencial: muitas agulhas que passam do teto e saem da varredura '
      '(casas da tabela divididas)', () {
    final r = Random(256);
    final t = _rt([
      for (var p = 0; p < 4; p++)
        [for (var i = 0; i < 6000; i++) r.nextBool() ? 'a' : 'b'].join(),
    ]);
    final queries = <QuoteQuery>[];
    for (final length in [3, 8, 9, 10, 12]) {
      for (var k = 0; k < (1 << (length < 10 ? length : 10)); k++) {
        final exact = [
          for (var b = 0; b < length; b++) (k >> (b % 10)) & 1 == 0 ? 'a' : 'b',
        ].join();
        queries.add(
          QuoteQuery(
            TextQuote(exact, prefix: 'ab', suffix: 'ba'),
            progression: r.nextBool() ? r.nextDouble() : null,
          ),
        );
      }
    }
    _expectSame(t, queries, reason: 'agulhas de a/b');
    // Uma entrada com duas agulhas (`X` e `Xa`): `X` passa do teto antes
    // do fim, e `Xa` segue casando depois.
    String gram(int k) =>
        [for (var b = 0; b < 8; b++) (k >> b) & 1 == 0 ? 'a' : 'b'].join();
    _expectSame(t, [
      for (var k = 0; k < 256; k++) ...[
        QuoteQuery(TextQuote(gram(k))),
        QuoteQuery(TextQuote('${gram(k)}a')),
      ],
    ], reason: 'X e Xa');
  });

  test('diferencial: colisão real do hash de 32 bits (`yictiexy` e '
      '`znlhayrh`, w = 8) na borda do teto', () {
    const x = 'yictiexy';
    const y = 'znlhayrh';
    for (final n in [1, 63, 64, 65, 66, 130]) {
      for (final layout in [0, 1, 2]) {
        final t = _rt([
          [
            for (var i = 0; i < n; i++)
              switch (layout) {
                0 => '$x ',
                1 => '$x$y',
                _ => '${x}q ',
              },
            ' $y fim ${y}z $x',
          ].join(),
        ]);
        _expectSame(t, [
          for (final e in [
            x,
            y,
            '${x}q',
            '${y}z',
            '$x$y',
            '${x}y',
            'YICTIEXY',
            'ZNLHAYRH',
            x,
            y,
          ])
            for (final hint in [null, 0.1, 0.9])
              QuoteQuery(
                TextQuote(e, prefix: 'fim ', suffix: ' '),
                progression: hint,
              ),
        ], reason: 'n = $n, disposição $layout');
      }
    }
  });

  test('diferencial: citações muito longas (centenas de unidades, e mais '
      'longas que o resto do texto)', () {
    final r = Random(500);
    for (var round = 0; round < 20; round++) {
      final t = _rt([
        for (var p = 0; p < 3; p++)
          _escape(_randomText(r, 200 + r.nextInt(400))),
      ]);
      final s = t.text;
      final queries = <QuoteQuery>[];
      for (var q = 0; q < 12; q++) {
        final from = r.nextInt(s.length);
        final length = 200 + r.nextInt(600);
        // Trecho do texto (cortado no fim), ou que passa do fim do texto.
        final inside = s.substring(from, min(s.length, from + length));
        final exact = q.isEven
            ? inside
            : inside + _randomText(r, 1 + r.nextInt(50));
        if (exact.trim().isEmpty) continue;
        queries.add(
          QuoteQuery(
            TextQuote(
              r.nextInt(4) == 0 ? exact.toUpperCase() : exact,
              prefix: s.substring(max(0, from - 20), from),
            ),
            progression: r.nextBool() ? r.nextDouble() : null,
          ),
        );
      }
      // Um texto inteiro, e ele mais uma unidade.
      queries
        ..add(QuoteQuery(TextQuote(s)))
        ..add(QuoteQuery(TextQuote('${s}a')));
      _expectSame(t, queries, reason: 'rodada $round');
    }
  });
}
