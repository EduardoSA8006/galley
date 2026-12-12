import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/anchors/anchor_resolver.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';

/// Fonte de citações em memória: cada capítulo é um texto, e uma consulta
/// casa (sem contexto, um candidato) se o `exact` está nele. [lost] diz,
/// por lote (0 = o primeiro), os capítulos cujo pedido "se perdeu" (todos
/// `null`, como numa queda não fatal).
final class _FakeSource implements ChapterSource {
  _FakeSource(
    this.chapters, {
    this.lost = const {},
    this.misdelivered = const {},
  });

  final List<String> chapters;
  final Map<int, Set<int>> lost;

  /// Lotes cujos resultados saem com um `spine` errado (+ 100): violação
  /// do protocolo da fonte.
  final Set<int> misdelivered;
  final List<Map<int, List<QuoteQuery>>> calls = [];

  @override
  Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine) {
    final batch = calls.length;
    calls.add(bySpine);
    final out = StreamController<ChapterQuoteResult>();
    scheduleMicrotask(() {
      for (final MapEntry(key: spine, value: queries) in bySpine.entries) {
        final dropped = lost[batch]?.contains(spine) ?? false;
        out.add(
          ChapterQuoteResult(
            spine: misdelivered.contains(batch) ? spine + 100 : spine,
            token: batch,
            matches: [
              for (final q in queries)
                dropped ? null : _match(spine, q.quote.exact),
            ],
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

void main() {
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
