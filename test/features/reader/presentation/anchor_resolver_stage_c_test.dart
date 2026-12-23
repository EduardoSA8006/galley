import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/anchors/anchor_resolver.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';

/// Fonte de citações em memória: cada capítulo é um texto, e uma consulta
/// casa (sem contexto, um candidato) se o `exact` está nele. [lost] diz,
/// por lote (0 = o primeiro), os capítulos cujo pedido "se perdeu" (todos
/// `null` e `failed`, como numa queda não fatal).
final class _FakeSource implements ChapterSource {
  _FakeSource(
    this.chapters, {
    this.lost = const {},
    this.misdelivered = const {},
    this.reversed = false,
  });

  final List<String> chapters;
  final Map<int, Set<int>> lost;

  /// Lotes cujos resultados saem com um `spine` errado (+ 100): violação
  /// do protocolo da fonte.
  final Set<int> misdelivered;

  /// Os resultados de cada lote saem do último capítulo pedido ao primeiro
  /// (a fonte real emite por chegada, não em ordem).
  final bool reversed;
  final List<Map<int, List<QuoteQuery>>> calls = [];

  @override
  Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine) {
    final batch = calls.length;
    calls.add(bySpine);
    final out = StreamController<ChapterQuoteResult>();
    scheduleMicrotask(() {
      final entries = bySpine.entries.toList();
      for (final MapEntry(key: spine, value: queries)
          in reversed ? entries.reversed : entries) {
        final dropped = lost[batch]?.contains(spine) ?? false;
        out.add(
          ChapterQuoteResult(
            spine: misdelivered.contains(batch) ? spine + 100 : spine,
            token: batch,
            matches: [
              for (final q in queries)
                dropped ? null : _match(spine, q.quote.exact),
            ],
            failed: dropped,
          ),
        );
      }
      unawaited(out.close());
    });
    return out.stream;
  }

  QuoteMatch? _match(int spine, String exact) {
    final at = chapters[spine].indexOf(exact);
    if (at < 0) return null;
    return QuoteMatch(
      start: DocumentPosition(spine, 0, at),
      end: DocumentPosition(spine, 0, at + exact.length),
      exact: false,
      folded: false,
      score: 0,
      ties: 1,
      progression: at / chapters[spine].length,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<List<AnchorResolution>> _resolve(
  _FakeSource source,
  List<TextAnchor> anchors,
) => resolveAnchorsWith(
  source: source,
  spineHrefs: [for (var i = 0; i < source.chapters.length; i++) 'c$i.xhtml'],
  anchors: anchors,
  closed: Completer<void>().future,
).toList();

/// Os mesmos capítulos perdidos nas três etapas.
Map<int, Set<int>> _always(Set<int> spines) => {
  for (var batch = 0; batch < 3; batch++) batch: spines,
};

/// [count] capítulos sem nada, salvo os de [texts].
List<String> _texts(int count, [Map<int, String> texts = const {}]) => [
  for (var i = 0; i < count; i++) texts[i] ?? 'capítulo $i',
];

TextAnchor _alvo([int? spine, String exact = 'alvo']) =>
    TextAnchor.fromQuote(TextQuote(exact), spineIndex: spine);

void main() {
  _skippedTests();

  test('etapa C: uma lista de consultas só, a mesma em todos os capítulos, '
      'na ordem das pendentes', () async {
    final source = _FakeSource([for (var i = 0; i < 40; i++) 'capítulo $i']);
    final anchors = [
      for (var i = 0; i < 30; i++)
        TextAnchor.fromQuote(TextQuote('inexistente $i')),
      TextAnchor.fromQuote(TextQuote('também não'), spineIndex: 20),
    ];
    final results = await _resolve(source, anchors);
    expect(results, hasLength(31));
    expect(results.every((r) => r.status == AnchorStatus.notFound), isTrue);
    final c = source.calls.last;
    expect(c.keys, [for (var i = 0; i < 40; i++) i]);
    final shared = c[0]!;
    expect(c.values.every((l) => identical(l, shared)), isTrue);
    expect(
      [for (final q in shared) q.quote],
      [for (final a in anchors) a.quote],
    );
    expect(shared.every((q) => q.start == null && q.end == null), isTrue);
  });

  test('etapa C: o capítulo perto da dica (pedido perdido na etapa B) não '
      'conta, como quando a C não o pedia', () async {
    final source = _FakeSource(
      ['zero', 'um', 'dois', 'três alvo', 'quatro', 'cinco', 'seis'],
      // Lote 1 = etapa B: o pedido do capítulo 3 se perdeu.
      lost: {
        1: {3},
      },
    );
    final hinted = TextAnchor.fromQuote(TextQuote('alvo'), spineIndex: 2);
    final free = TextAnchor.fromQuote(TextQuote('alvo'));
    final results = await _resolve(source, [hinted, free]);
    final byAnchor = {for (final r in results) r.anchor: r};
    // A com dica: A (2) e B (0, 1, 3, 4) sem candidato; na C, só 5 e 6
    // contam, e o 3 que voltou na C é descartado.
    expect(byAnchor[hinted]!.status, AnchorStatus.notFound);
    // A sem dica casa no 3 pela C.
    expect(byAnchor[free]!.status, AnchorStatus.relocated);
    expect(byAnchor[free]!.start!.spineIndex, 3);
    expect(byAnchor[free]!.start!.href, 'c3.xhtml');
    expect(
      [for (final c in source.calls) c.keys.toSet()],
      [
        {2},
        {0, 1, 3, 4},
        {0, 1, 2, 3, 4, 5, 6},
      ],
    );
  });

  test(
    'etapa C só com dicas: os capítulos são os longe de alguma dica',
    () async {
      final source = _FakeSource([for (var i = 0; i < 12; i++) 'c $i']);
      final results = await _resolve(source, [
        TextAnchor.fromQuote(TextQuote('x'), spineIndex: 3),
        TextAnchor.fromQuote(TextQuote('y'), spineIndex: 4),
      ]);
      expect(results.every((r) => r.status == AnchorStatus.notFound), isTrue);
      // Longe de 3: 0 e 6–11; longe de 4: 0, 1 e 7–11.
      expect(source.calls.last.keys, [0, 1, 6, 7, 8, 9, 10, 11]);
    },
  );

  test('etapa A ou B: resultado de capítulo não pedido → StateError no '
      'fluxo, que fecha', () async {
    for (final batch in [0, 1]) {
      final source = _FakeSource(
        ['zero', 'um', 'dois', 'três', 'quatro'],
        misdelivered: {batch},
      );
      final stream = resolveAnchorsWith(
        source: source,
        spineHrefs: [for (var i = 0; i < 5; i++) 'c$i.xhtml'],
        anchors: [TextAnchor.fromQuote(TextQuote('alvo'), spineIndex: 2)],
        closed: Completer<void>().future,
      );
      await expectLater(
        stream,
        emitsInOrder([emitsError(isA<StateError>()), emitsDone]),
        reason: 'lote $batch',
      );
      expect(source.calls, hasLength(batch + 1));
    }
  });
}

void _skippedTests() {
  group('skippedChapters (#40)', () {
    test('capítulo da dica falha e o trecho só existe nele → notFound com '
        'ele na lista', () async {
      final source = _FakeSource(_texts(9, {2: 'o alvo'}), lost: _always({2}));
      final r = (await _resolve(source, [_alvo(2)])).single;
      expect(r.status, AnchorStatus.notFound);
      expect(r.skippedChapters, [2]);
    });

    test('capítulo da dica falha e o trecho existe em outro → relocated com '
        'ele na lista, com as posições e o href (etapas B e C)', () async {
      for (final other in [3, 7]) {
        final source = _FakeSource(
          _texts(9, {2: 'o alvo', other: 'outro alvo'}),
          lost: _always({2}),
        );
        final r = (await _resolve(source, [_alvo(2)])).single;
        expect(r.status, AnchorStatus.relocated, reason: '$other');
        expect(r.start!.spineIndex, other);
        expect(r.start!.href, 'c$other.xhtml');
        expect(r.skippedChapters, [2], reason: '$other');
      }
    });

    test('ambiguous também leva a lista', () async {
      final source = _FakeSource(
        _texts(9, {2: 'um alvo', 4: 'outro alvo'}),
        lost: _always({3}),
      );
      final r = (await _resolve(source, [_alvo(3)])).single;
      expect(r.status, AnchorStatus.ambiguous);
      expect(r.skippedChapters, [3]);
    });

    test('vizinho que falha na etapa B: só na lista das âncoras que o '
        'pediram', () async {
      final source = _FakeSource(
        _texts(13, {2: 'achado aqui', 3: 'o alvo', 9: 'outro alvo'}),
        lost: {
          1: {4},
        },
      );
      final onA = _alvo(2, 'achado');
      final onB = _alvo(2);
      final far = _alvo(10);
      final results = await _resolve(source, [onA, onB, far]);
      final by = {for (final r in results) r.anchor: r};
      // Achada na etapa A: nada além da dica foi pedido para ela.
      expect(by[onA]!.start!.spineIndex, 2);
      expect(by[onA]!.skippedChapters, isEmpty);
      expect(by[onB]!.start!.spineIndex, 3);
      expect(by[onB]!.skippedChapters, [4]);
      // Dica no 10: os vizinhos são 8, 9, 11 e 12.
      expect(by[far]!.start!.spineIndex, 9);
      expect(by[far]!.skippedChapters, isEmpty);
    });

    test('falha no capítulo só vale para a âncora daquele pedido: perdido '
        'na A de uma, lido na B da outra', () async {
      final source = _FakeSource(
        _texts(9),
        lost: {
          0: {2},
        },
      );
      final results = await _resolve(source, [_alvo(2, 'x'), _alvo(3, 'y')]);
      final by = {for (final r in results) r.anchor.quote.exact: r};
      expect(by['x']!.skippedChapters, [2]);
      expect(by['y']!.skippedChapters, isEmpty);
    });

    test('etapa C: capítulo perto da dica lido na B e perdido na C (pedido '
        'de outra âncora) não conta para a com dica', () async {
      final source = _FakeSource(
        _texts(9),
        lost: {
          2: {2, 3, 8},
        },
      );
      final hinted = _alvo(2);
      final free = _alvo();
      final results = await _resolve(source, [hinted, free]);
      final by = {for (final r in results) r.anchor: r};
      expect(by[hinted]!.skippedChapters, [8]);
      expect(by[free]!.skippedChapters, [2, 3, 8]);
    });

    test('etapa C: capítulo perdido na B e lido na C conta para a com dica, '
        'uma vez, em ordem; para a sem dica, não', () async {
      final source = _FakeSource(
        _texts(9, {3: 'o alvo'}),
        lost: {
          0: {4},
          1: {3, 6},
          2: {0, 8},
        },
      );
      final hinted = _alvo(4);
      final free = _alvo();
      final results = await _resolve(source, [hinted, free]);
      final by = {for (final r in results) r.anchor: r};
      expect(by[hinted]!.status, AnchorStatus.notFound);
      expect(by[hinted]!.skippedChapters, [0, 3, 4, 6, 8]);
      expect(by[free]!.start!.spineIndex, 3);
      expect(by[free]!.skippedChapters, [0, 8]);
    });

    test('resultados fora de ordem: a lista sai em ordem crescente', () async {
      final source = _FakeSource(
        _texts(12),
        lost: {
          0: {5},
          1: {4, 6},
          2: {0, 1, 5, 9, 11},
        },
        reversed: true,
      );
      final hinted = _alvo(5);
      final free = _alvo();
      final results = await _resolve(source, [hinted, free]);
      final by = {for (final r in results) r.anchor: r};
      expect(by[free]!.skippedChapters, [0, 1, 5, 9, 11]);
      expect(by[hinted]!.skippedChapters, [0, 1, 4, 5, 6, 9, 11]);
    });

    test('duas âncoras da mesma dica que saem em etapas diferentes: cada uma '
        'com a lista da sua etapa', () async {
      final source = _FakeSource(
        _texts(12, {2: 'achado aqui', 3: 'vizinho aqui'}),
        lost: {
          0: {9},
          1: {1},
          2: {7},
        },
      );
      final results = await _resolve(source, [
        _alvo(9, 'nada'),
        _alvo(2, 'achado'),
        _alvo(2, 'vizinho'),
        _alvo(2, 'nenhum'),
      ]);
      final by = {for (final r in results) r.anchor.quote.exact: r};
      expect(by['achado']!.skippedChapters, isEmpty);
      expect(by['vizinho']!.skippedChapters, [1]);
      expect(by['nenhum']!.skippedChapters, [1, 7]);
      // Pedido na B dela (raio 2) e lido: o 7 não conta.
      expect(by['nada']!.skippedChapters, [9]);
    });

    test('livro curto, sem etapa C: a lista da A e da B sai no '
        'notFound', () async {
      final source = _FakeSource(_texts(3), lost: _always({0, 1}));
      final r = (await _resolve(source, [_alvo(1)])).single;
      expect(source.calls, hasLength(2));
      expect(r.status, AnchorStatus.notFound);
      expect(r.skippedChapters, [0, 1]);
    });

    test('livro sadio: lista vazia em todos os status', () async {
      final source = _FakeSource(_texts(9, {2: 'alvo', 4: 'dois', 5: 'dois'}));
      final results = await _resolve(source, [
        _alvo(2),
        _alvo(3, 'dois'),
        _alvo(1, 'nada'),
        _alvo(),
      ]);
      expect(results.map((r) => r.status).toSet(), {
        AnchorStatus.relocated,
        AnchorStatus.ambiguous,
        AnchorStatus.notFound,
      });
      expect(results.every((r) => r.skippedChapters.isEmpty), isTrue);
    });

    test('a lista é imutável, vazia ou não', () async {
      final source = _FakeSource(_texts(9, {8: 'alvo'}), lost: _always({2}));
      final results = await _resolve(source, [_alvo(2), _alvo(8)]);
      for (final r in results) {
        expect(() => r.skippedChapters.add(1), throwsUnsupportedError);
      }
      expect(results.map((r) => r.skippedChapters.length).toSet(), {0, 1});
    });

    /// As listas distintas (por identidade) dos resultados, e o total de
    /// itens nelas: o que a resolução alocou.
    (int, int) allocated(List<AnchorResolution> results) {
      final lists = Set<List<int>>.identity()
        ..addAll([for (final r in results) r.skippedChapters]);
      return (lists.length, lists.fold(0, (n, l) => n + l.length));
    }

    test('custo: 3000 âncoras × 300 capítulos falhos dividem uma lista '
        'só', () async {
      const chapters = 300;
      final all = {for (var i = 0; i < chapters; i++) i};
      final source = _FakeSource(_texts(chapters), lost: _always(all));
      final results = await _resolve(source, [
        for (var i = 0; i < 3000; i++)
          _alvo(i % 7 == 0 ? null : i % chapters, 'x$i'),
      ]);
      expect(results, hasLength(3000));
      for (final r in results) {
        expect(r.skippedChapters, hasLength(chapters));
      }
      // Uma por âncora seriam 3000 listas e 900 mil itens.
      expect(allocated(results), (1, chapters));
    });

    test('custo: com falhas que mudam de etapa, uma lista por dica afetada, '
        'não por âncora', () async {
      const chapters = 300;
      final source = _FakeSource(
        _texts(chapters),
        lost: {
          1: {150},
          2: {for (var i = 0; i < 100; i++) i},
        },
      );
      final results = await _resolve(source, [
        for (var i = 0; i < 3000; i++) _alvo(148 + i % 5, 'x$i'),
        for (var i = 0; i < 3000; i++) _alvo(200 + i % 50, 'y$i'),
      ]);
      expect(results, hasLength(6000));
      final shared = [for (var i = 0; i < 100; i++) i];
      for (final r in results) {
        final hint = r.anchor.spineIndex!;
        expect(r.skippedChapters, [
          ...shared,
          // O 150 foi pedido na B pelos vizinhos dele; a dica 150 o leu
          // na A.
          if (hint < 153 && hint != 150) 150,
        ]);
      }
      // A comum e as das dicas 148, 149, 151 e 152.
      expect(allocated(results).$1, 5);
    });

    test('custo: na etapa B, as âncoras de uma dica dividem a '
        'lista', () async {
      final source = _FakeSource(
        _texts(9, {3: 'alvo'}),
        lost: {
          0: {2},
        },
      );
      final results = await _resolve(source, [
        for (var i = 0; i < 1000; i++) _alvo(2),
      ]);
      expect(results.every((r) => r.start!.spineIndex == 3), isTrue);
      expect(allocated(results), (1, 1));
    });

    /// A lista esperada, direto da regra: cada capítulo na etapa em que foi
    /// pedido para a dica.
    List<int> expected(List<Set<int>> failed, int count, int? hint) => [
      for (var s = 0; s < count; s++)
        if (failed[hint == null || (s - hint).abs() > kAnchorNeighborRadius
                ? 2
                : s == hint
                ? 0
                : 1]
            .contains(s))
          s,
    ];

    SkippedChapters skippedOf(List<Set<int>> failed, int count) {
      final skipped = SkippedChapters(count);
      for (final (stage, spines) in failed.indexed) {
        for (final s in spines) {
          skipped.add(stage, s);
        }
      }
      return skipped;
    }

    test('SkippedChapters: igual à regra em falhas sorteadas, e '
        'imutável', () {
      final random = Random(40);
      for (var round = 0; round < 500; round++) {
        final count = 1 + random.nextInt(14);
        final failed = [
          for (var stage = 0; stage < 3; stage++)
            {
              for (var i = random.nextInt(count + 1); i > 0; i--)
                random.nextInt(count),
            },
        ];
        final skipped = skippedOf(failed, count);
        for (final hint in [null, for (var i = 0; i < count; i++) i]) {
          final list = skipped.of(hint, 2);
          expect(list, expected(failed, count, hint), reason: '$failed $hint');
          expect(() => list.add(1), throwsUnsupportedError);
          expect(list.clear, throwsUnsupportedError);
        }
      }
    });

    test('custo: itens copiados não crescem com dicas × falhas', () {
      const count = 3000;
      final all = {for (var i = 0; i < count; i++) i};
      final tenth = {for (var i = 0; i < count; i += 10) i};
      final nextTenth = {for (var i = 1; i < count; i += 10) i};
      for (final (name, failed, near) in [
        // Todos falham só na C: cada dica tem a sua lista, sem nada perto.
        ('só na C', [<int>{}, <int>{}, all], 0),
        // Um em dez na B e outro na C: no máximo 1 perto de cada dica.
        ('B e C', [<int>{}, tenth, nextTenth], 1),
      ]) {
        final skipped = skippedOf(failed, count);
        for (var round = 0; round < 2; round++) {
          for (var hint = 0; hint < count; hint++) {
            final list = skipped.of(hint, 2);
            if (hint % 500 == 0) {
              expect(list, expected(failed, count, hint), reason: name);
            }
          }
        }
        // Uma cópia por dica seriam 9 milhões e ~900 mil itens.
        expect(
          skipped.debugCopiedItems,
          lessThanOrEqualTo(failed[2].length + near * count),
          reason: name,
        );
      }
    });
  });
}
