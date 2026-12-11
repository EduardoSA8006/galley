/// A sonda `ProbeChapterSource` do `reader_fixture.dart`: os contadores do
/// `matchQuotes` que os testes de re-ancoragem usam.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import 'layout_fixture.dart' show kLayoutTestEnvironment;
import 'reader_fixture.dart';

void main() {
  test(
    'ProbeChapterSource.matchQuotes: registra o lote e conta as '
    'assinaturas abertas e canceladas; o cancelamento esvazia a fila',
    () async {
      final book = await readerBook(chapters: 10);
      final inner = await InProcessChapterSource.start(
        book,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
      );
      final probe = ProbeChapterSource(inner);
      Map<int, List<QuoteQuery>> batch() => {
        for (var i = 0; i < 10; i++) i: [QuoteQuery(TextQuote('aaaa'))],
      };
      try {
        final all = await probe.matchQuotes(batch()).toList();
        expect(all, hasLength(10));
        expect(all.every((r) => r.matches.single != null), isTrue);
        expect(probe.matchQuotesCalls, hasLength(1));
        expect(probe.matchQuotesCalls.single.keys, hasLength(10));
        expect(probe.matchQuotesActive, 0);
        expect(probe.matchQuotesCancelled, 0);

        final first = Completer<void>();
        final sub = probe.matchQuotes(batch()).listen((_) {
          if (!first.isCompleted) first.complete();
        });
        expect(probe.matchQuotesActive, 1);
        await first.future;
        await sub.cancel();
        expect(probe.matchQuotesActive, 0);
        expect(probe.matchQuotesCancelled, 1);
        expect(inner.queuedRequests, 0);
      } finally {
        await probe.dispose();
        await book.close();
      }
    },
  );
}
