import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';

void main() {
  late EpubBook book;
  late ChapterWorkerCore core;

  setUp(() async {
    book = await readerBook(
      body: (i) => i == 1
          ? '<p>A ação começa aqui.</p><p>${wordsForLines(2)}</p>'
          : '<p>Nada por aqui.</p><p>${wordsForLines(2)}</p>',
    );
    core = await ChapterWorkerCore.forBook(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
  });

  tearDown(() async {
    await core.close();
    await book.close();
  });

  Future<List<bool>> found(QuoteRequest request) async {
    final reply = await core.execute(request);
    expect(reply.error, isNull);
    final result = reply.value! as ChapterQuoteResult;
    expect(result.spine, request.spine);
    expect(result.token, request.token);
    return [for (final m in result.matches) m != null];
  }

  final acao = [
    QuoteQuery(TextQuote('ação')),
    QuoteQuery(TextQuote('Nada por')),
  ];
  final nada = [QuoteQuery(TextQuote('Nada por'))];

  group('conjunto de citações', () {
    test('registrado no 1º pedido, usado pelos que só o referenciam: o '
        'mesmo resultado que com as consultas', () async {
      expect(core.quoteSetForTest, 0);
      expect(await found(QuoteRequest(0, acao, 1, set: 7)), [false, true]);
      expect(core.quoteSetForTest, 7);
      expect(await found(const QuoteRequest(1, null, 1, set: 7)), [
        true,
        false,
      ]);
      expect(await found(const QuoteRequest(2, null, 1, set: 7)), [
        false,
        true,
      ]);
      // Controle: as mesmas consultas avulsas.
      expect(await found(QuoteRequest(1, acao, 2)), [true, false]);
    });

    test('um conjunto novo solta o anterior: referenciar o antigo falha só '
        'aquele pedido, sem derrubar o worker', () async {
      await found(QuoteRequest(0, acao, 1, set: 7));
      await found(QuoteRequest(0, nada, 2, set: 8));
      expect(core.quoteSetForTest, 8);
      final stale = await core.execute(const QuoteRequest(1, null, 1, set: 7));
      expect(stale.value, isNull);
      expect(
        stale.error,
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', false),
      );
      // O guardado segue valendo.
      expect(await found(const QuoteRequest(0, null, 2, set: 8)), [true]);
      expect(await found(const QuoteRequest(1, null, 2, set: 8)), [false]);
    });

    test('consultas avulsas (set 0) não trocam o conjunto guardado', () async {
      await found(QuoteRequest(0, acao, 1, set: 7));
      expect(await found(QuoteRequest(1, nada, 2)), [false]);
      expect(core.quoteSetForTest, 7);
      expect(await found(const QuoteRequest(1, null, 1, set: 7)), [
        true,
        false,
      ]);
    });

    test(
      'pedido que referencia antes de qualquer registro: falha só ele',
      () async {
        final reply = await core.execute(
          const QuoteRequest(0, null, 1, set: 3),
        );
        expect(reply.error, isA<WorkerFailedException>());
        expect(core.quoteSetForTest, 0);
        // Controle: o worker segue atendendo.
        expect(await found(QuoteRequest(0, nada, 1, set: 3)), [true]);
      },
    );

    test('close solta o conjunto', () async {
      await found(QuoteRequest(0, acao, 1, set: 7));
      expect(core.quoteSetForTest, 7);
      await core.close();
      expect(core.quoteSetForTest, 0);
    });
  });
}
