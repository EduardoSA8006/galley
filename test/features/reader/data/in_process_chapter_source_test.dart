import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';
import '../../../support/worker_faults.dart';
import 'chapter_source_contract.dart';
import 'support/manual_supervisor_clock.dart';

void main() {
  // No `group`: o `setUp`/`tearDown` do contrato não vale para os outros
  // testes do arquivo.
  group('contrato', () {
    chapterSourceContract(
      (book, {required preferences, required environment}) =>
          InProcessChapterSource.start(
            book,
            preferences: preferences,
            environment: environment,
            // Sem espera entre recriações: o contrato provoca 5 quedas sem
            // culpado; as esperas reais são do teste do vigia.
            respawnWaits: kNoRespawnWaits,
          ),
      (source, duringRequest) => (source as InProcessChapterSource)
          .crashForTest(duringRequest: duringRequest),
    );
  });

  test('timings: o capítulo informa o tempo de cálculo', () async {
    final book = await readerBook();
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
    final timings = <ChapterTiming>[];
    final sub = source.timings.listen(timings.add);
    final input = await source.chapter(0);
    expect(timings, hasLength(1));
    expect(timings.single.spine, 0);
    expect(timings.single.styleEpoch, input.styleEpoch);
    expect(timings.single.workerMicros, greaterThan(0));
    expect(
      timings.single.replyMicros,
      greaterThanOrEqualTo(timings.single.workerMicros),
    );
    await sub.cancel();
    await source.dispose();
    await book.close();
  });

  test('hangForTest: o pedido trava, o prazo derruba o worker e o pedido é '
      'repetido no novo; só o próximo pedido trava', () async {
    final book = await contractBook();
    final clock = ManualSupervisorClock();
    final source = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
      clock: clock,
      deadlines: const WatchdogDeadlines(
        base: Duration(seconds: 1),
        perMiB: Duration.zero,
        cap: Duration(seconds: 1),
        noChapter: Duration(seconds: 1),
      ),
      debugBuild: false,
    );
    final codes = <String>[];
    final sub = source.diagnostics.listen((d) => codes.add(d.code));
    source.hangForTest();
    var done = false;
    final f = source.chapter(1);
    unawaited(f.then((_) => done = true, onError: (Object _) => false));
    // Travado: sem o prazo, não responde.
    await clock.advanceAsync(const Duration(milliseconds: 999));
    expect(done, isFalse);
    expect(codes, isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
    await clock.advanceAsync(const Duration(milliseconds: 1));
    expect(await f, isA<ChapterInput>());
    expect(codes, contains(DiagnosticCodes.readerWorkerTimedOut));
    expect(codes, contains(DiagnosticCodes.readerWorkerRestarted));
    // A trava vale um pedido só: o seguinte responde sem o prazo andar.
    expect(await source.chapter(0), isA<ChapterInput>());
    expect(
      codes.where((c) => c == DiagnosticCodes.readerWorkerTimedOut),
      hasLength(1),
    );
    expect(clock.pending, 0);
    await sub.cancel();
    await source.dispose();
    await book.close();
  });
}
