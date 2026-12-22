import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';

/// Um worker no isolate atual que pode perder o conjunto de citações sem
/// morrer: [forgetAfterNextQuote] troca o núcleo por um novo logo depois
/// do próximo `QuoteRequest`.
final class _ForgetfulChannel implements WorkerChannel {
  _ForgetfulChannel(this._book, this._core);

  final EpubBook _book;
  ChapterWorkerCore _core;
  bool forgetAfterNextQuote = false;

  @override
  set onDeath(void Function() callback) {}

  @override
  Future<WorkerReply> execute(
    WorkerRequest request, {
    bool crash = false,
    bool hang = false,
  }) async {
    final reply = await _core.execute(request);
    if (request is QuoteRequest && forgetAfterNextQuote) {
      forgetAfterNextQuote = false;
      final old = _core;
      _core = await ChapterWorkerCore.forBook(
        _book,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
      );
      await old.close();
    }
    return reply;
  }

  @override
  void crash() {}

  @override
  void kill() {}

  @override
  Future<void> close() => _core.close();
}

final class _Source extends SupervisedChapterSource {
  _Source(
    super.channel, {
    required super.spawn,
    required super.spineLength,
    required super.preferences,
    required super.environment,
    required super.chapterBytes,
  });
}

void main() {
  test('o worker perde o conjunto sem cair: a referência que falha sai com '
      'nulls e o pedido seguinte registra de novo e casa', () async {
    final book = await readerBook(
      chapters: 5,
      body: (i) => '<p>A ação começa aqui.</p><p>${wordsForLines(2)}</p>',
    );
    final channel = _ForgetfulChannel(
      book,
      await ChapterWorkerCore.forBook(
        book,
        preferences: ReaderPreferences.none,
        environment: kLayoutTestEnvironment,
      ),
    );
    Future<WorkerChannel> spawn(ReaderPreferences p, StyleEnvironment e) =>
        Future.error(StateError('sem recriar'));
    final source = _Source(
      channel,
      spawn: spawn,
      spineLength: 5,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
      chapterBytes: spineContentSizes(book),
    );
    try {
      final sends = <QuoteRequest>[];
      source.onSendForTest = (r) {
        if (r is QuoteRequest) sends.add(r);
      };
      channel.forgetAfterNextQuote = true;
      final shared = [QuoteQuery(TextQuote('ação'))];
      final results = await source.matchQuotes({
        for (var s = 0; s < 5; s++) s: shared,
      }).toList();
      final got = {for (final r in results) r.spine: r.matches.single};
      expect(sends.map((r) => r.queries != null), [
        true, // registra
        false, // referência: o worker já não tem o conjunto
        true, // registra de novo
        false,
        false,
      ]);
      expect(got[sends[1].spine], isNull);
      for (final r in sends.where((r) => r != sends[1])) {
        expect(got[r.spine], isNotNull, reason: '${r.spine}');
      }
    } finally {
      await source.dispose();
      await book.close();
    }
  });

  test('a lista num capítulo válido e em outros fora do spine: avulsa, sem '
      'conjunto; com dois válidos, conjunto', () async {
    final book = await readerBook(
      body: (i) => '<p>A ação começa aqui.</p><p>${wordsForLines(2)}</p>',
    );
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
    try {
      final sends = <QuoteRequest>[];
      source.onSendForTest = (r) {
        if (r is QuoteRequest) sends.add(r);
      };
      final shared = [QuoteQuery(TextQuote('ação'))];
      final one = await source.matchQuotes({
        -1: shared,
        0: shared,
        7: shared,
      }).toList();
      expect(one, hasLength(3));
      expect(sends.single.set, 0);
      expect(sends.single.queries, hasLength(1));
      // Controle: dois capítulos válidos com a mesma lista viram conjunto.
      sends.clear();
      await source.matchQuotes({0: shared, 1: shared}).toList();
      expect(sends.map((r) => r.set != 0), [true, true]);
      expect(sends.map((r) => r.queries != null), [true, false]);
    } finally {
      await source.dispose();
      await book.close();
    }
  });
}
