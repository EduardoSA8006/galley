import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/data/zip/zip_limits.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/estimate.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/data/chapter_supervisor.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/layout_fixture.dart' show kLayoutTestEnvironment;
import '../../../support/reader_fixture.dart';
import 'support/fault_worker.dart';
import 'support/manual_supervisor_clock.dart';

void main() {
  test('WatchdogDeadlines: 15 s + 4 s/MiB, teto 90 s, 15 s sem capítulo, '
      '×4 em depuração', () {
    const d = WatchdogDeadlines();
    expect(
      d.of(chapterBytes: 1 << 20, debugBuild: false),
      const Duration(seconds: 19),
    );
    expect(
      d.of(chapterBytes: 10 << 20, debugBuild: false),
      const Duration(seconds: 55),
    );
    expect(
      d.of(chapterBytes: 100 << 20, debugBuild: false),
      const Duration(seconds: 90),
    );
    expect(
      d.of(chapterBytes: null, debugBuild: false),
      const Duration(seconds: 15),
    );
    expect(
      d.of(chapterBytes: 100 << 20, debugBuild: true),
      const Duration(seconds: 360),
    );
    expect(
      d.of(chapterBytes: null, debugBuild: true),
      const Duration(seconds: 60),
    );
  });

  test('isDebugBuild: ligado com asserts (os testes rodam com eles)', () {
    expect(isDebugBuild, isTrue);
  });

  test('requestSpine: capítulo em todos os tipos com spine; null nos cinco '
      'sem', () async {
    const options = SearchOptions();
    // Representantes reais (o tipo não tem construtor público de teste).
    final core = await ChapterWorkerCore.forBook(
      await readerBook(chapters: 1, linesPerChapter: 2),
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
    );
    addTearDown(core.close);
    final chapter =
        (await core.execute(const ChapterRequest(0, 1))).value!
            as PipelineChapter;
    final withSpine = <WorkerRequest>[
      const ChapterRequest(3, 1),
      const ReadingRequest(3),
      const NoteFragmentRequest(3, 7, callSuperscript: true, epoch: 1),
      const TableFragmentRequest(3, 7, epoch: 1),
      const SummaryRequest(3),
      ColorsRequest(3, chapter.representatives),
      const StatsRequest(3),
      const LanguagesRequest(3),
      const NodeOfIdRequest(3, 'x'),
      const SearchRequest(3, 'q', options, 1, 2),
      const QuoteRequest(3, [], 1),
    ];
    for (final r in withSpine) {
      expect(requestSpine(r), 3, reason: '${r.runtimeType}');
    }
    final without = <WorkerRequest>[
      const RestyleRequest(ReaderPreferences.none, kLayoutTestEnvironment),
      const ImageSizesRequest(['a.png']),
      const ResourceRequest('a.png'),
      const DigestRequest('a.png'),
      const FlushRequest(),
    ];
    for (final r in without) {
      expect(requestSpine(r), isNull, reason: '${r.runtimeType}');
    }
  });

  group('vigia por pedido', () {
    late FaultPlan plan;
    late ManualSupervisorClock clock;
    late FaultChapterSource src;
    late List<Diagnostic> diags;

    List<String> codes() => [for (final d in diags) d.code];
    Diagnostic diag(String code) => diags.firstWhere((d) => d.code == code);

    Future<void> open({
      List<int>? chapterBytes,
      WatchdogDeadlines deadlines = const WatchdogDeadlines(),
      bool debugBuild = false,
    }) async {
      plan = FaultPlan();
      clock = ManualSupervisorClock();
      final book = await readerBook(chapters: 3, linesPerChapter: 5);
      src = await FaultChapterSource.open(
        book,
        plan,
        clock,
        chapterBytes: chapterBytes ?? const [20 << 10, 20 << 10, 20 << 10],
        deadlines: deadlines,
        debugBuild: debugBuild,
      );
      diags = [];
      src.diagnostics.listen(diags.add);
      addTearDown(src.dispose);
    }

    String chapterTimeout(int spine) =>
        'Request ChapterRequest for chapter $spine timed out; the chapter '
        'worker was killed.';

    test('resposta aos 50 s com prazo de 60 s, num avanço só de 70 s: sem '
        'timeout', () async {
      await open(
        deadlines: const WatchdogDeadlines(base: Duration(seconds: 60)),
      );
      plan.slowOn(0, const Duration(seconds: 50));
      final f = src.chapter(0);
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 70));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      expect(await f, isNotNull);
      expect(plan.spawns, 1);
      expect(clock.pending, 0);
    });

    test('resposta 1 ms antes do prazo, num avanço só: sem timeout', () async {
      await open(
        deadlines: const WatchdogDeadlines(base: Duration(seconds: 60)),
      );
      plan.slowOn(0, const Duration(seconds: 59, milliseconds: 999));
      final f = src.chapter(0);
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 70));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      expect(await f, isNotNull);
      expect(plan.spawns, 1);
    });

    test('trava 1×: prazo estoura, reader.workerTimedOut com capítulo e '
        'tipo, worker recriado e o pedido repetido entregue', () async {
      await open();
      plan.hangOn(1, times: 1);
      final f = src.chapter(1);
      await pumpEventQueue();
      expect(clock.pending, 1);
      // 20 KiB → ~15,08 s: antes disso, nada.
      await clock.advanceAsync(const Duration(seconds: 15));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(milliseconds: 100));
      final timedOut = diag(DiagnosticCodes.readerWorkerTimedOut);
      expect(timedOut.severity, DiagnosticSeverity.warning);
      expect(timedOut.message, chapterTimeout(1));
      expect(codes(), contains(DiagnosticCodes.readerWorkerRestarted));
      expect(plan.spawns, 2);
      expect(plan.spawnWaits, [Duration.zero]);
      expect(await f, isA<ChapterInput>());
      expect(src.debugPoisoned, isEmpty);
      expect(clock.pending, 0);
    });

    test('lento legítimo: 10 MiB com 50 s não é morto; 20 KiB com 16 s '
        'é', () async {
      await open(chapterBytes: const [20 << 10, 10 << 20, 20 << 10]);
      plan
        ..slowOn(1, const Duration(seconds: 50))
        ..slowOn(0, const Duration(seconds: 16));

      final big = src.chapter(1);
      await pumpEventQueue();
      // Um avanço só, além do prazo de 55 s.
      await clock.advanceAsync(const Duration(seconds: 110));
      expect(await big, isNotNull);
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      expect(plan.spawns, 1);

      final small = src.chapter(0)..ignore();
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(
        diag(DiagnosticCodes.readerWorkerTimedOut).message,
        chapterTimeout(0),
      );
      expect(plan.spawns, 2);
      // O repetido também é lento: 2ª queda, capítulo indisponível.
      await clock.advanceAsync(const Duration(seconds: 16));
      await expectLater(small, throwsA(unavailable(0)));
    });

    test('a espera na fila não conta: o 2º pedido enviado aos 14 s ganha '
        'prazo cheio', () async {
      await open();
      plan
        ..slowOn(0, const Duration(seconds: 14))
        ..hangOn(1, times: 1);
      final first = src.chapter(0);
      final second = src.chapter(1);
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 14));
      expect(await first, isNotNull);
      // O 2º foi enviado aos 14 s: o prazo dele vence aos ~29,08 s.
      await clock.advanceAsync(const Duration(seconds: 15));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(milliseconds: 100));
      expect(
        diag(DiagnosticCodes.readerWorkerTimedOut).message,
        chapterTimeout(1),
      );
      expect(await second, isA<ChapterInput>());
    });

    test('debugBuild: o prazo vale ×4 (20 KiB: ~60,31 s)', () async {
      await open(debugBuild: true);
      plan.hangOn(1, times: 1);
      src.chapter(1).ignore();
      await pumpEventQueue();
      // Fora de depuração, morreria aos ~15,08 s.
      await clock.advanceAsync(const Duration(seconds: 15, milliseconds: 100));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(seconds: 45, milliseconds: 200));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(milliseconds: 20));
      expect(
        diag(DiagnosticCodes.readerWorkerTimedOut).message,
        chapterTimeout(1),
      );
    });

    test('pedido sem capítulo travado: prazo de 15 s, mensagem sem '
        'capítulo; falha não fatal, sem culpado', () async {
      // Capítulos enormes: o prazo do restyle não depende deles.
      await open(chapterBytes: const [100 << 20, 100 << 20, 100 << 20]);
      plan.hangWithoutChapter(times: 1);
      final f = src.restyle(ReaderPreferences.none, kLayoutTestEnvironment)
        ..ignore();
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 14, milliseconds: 999));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(milliseconds: 1));
      final timedOut = diag(DiagnosticCodes.readerWorkerTimedOut);
      expect(timedOut.severity, DiagnosticSeverity.warning);
      expect(
        timedOut.message,
        'Request RestyleRequest timed out; the chapter worker was '
        'killed.',
      );
      expect(plan.spawns, 2);
      await expectLater(f, throwsA(nonFatal));
      expect(src.debugPoisoned, isEmpty);
    });

    test('5 prazos estourados sem culpado: falha fatal, fila rejeitada, '
        'nenhum timer vivo', () async {
      // Guarda: o `_onDeath` já desarma antes do `_fail`; o `_disarm` do
      // `_fail` é a segunda linha de defesa (recriação que falha).
      await open();
      plan.hangWithoutChapter();
      for (var i = 0; i < 4; i++) {
        src.restyle(ReaderPreferences.none, kLayoutTestEnvironment).ignore();
        await pumpEventQueue();
        await clock.advanceAsync(const Duration(seconds: 18));
      }
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      final again = src.restyle(ReaderPreferences.none, kLayoutTestEnvironment)
        ..ignore();
      final queued = src.chapter(1)..ignore();
      await pumpEventQueue();
      expect(clock.pending, 1);
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(
        codes().where((c) => c == DiagnosticCodes.readerWorkerTimedOut),
        hasLength(5),
      );
      expect(codes(), contains(DiagnosticCodes.readerWorkerFailed));
      expect(clock.pending, 0);
      await expectLater(again, throwsA(fatal));
      await expectLater(queued, throwsA(fatal));
      // Nada mais vence depois da falha.
      final before = diags.length;
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(diags, hasLength(before));
      expect(plan.spawns, 5);
    });

    test('sem pedido em voo, nenhum timer armado', () async {
      await open();
      expect(clock.pending, 0);
      final f = src.chapter(0);
      await pumpEventQueue();
      expect(await f, isNotNull);
      expect(clock.pending, 0);
      // Um pedido sem capítulo também desarma ao ser entregue.
      await src.restyle(ReaderPreferences.none, kLayoutTestEnvironment);
      expect(clock.pending, 0);
      // Resposta com erro (capítulo fora do spine) também desarma.
      await expectLater(src.summary(99), throwsA(anything));
      expect(clock.pending, 0);
    });

    test('queda durante o pedido desarma o prazo', () async {
      await open();
      plan.crashOn(0, times: 1);
      expect(await src.chapter(0), isA<ChapterInput>());
      await pumpEventQueue();
      expect(clock.pending, 0);
      expect(codes(), contains(DiagnosticCodes.readerWorkerRestarted));
      // Controle: o relógio anda bem além do prazo, e nada vence.
      await clock.advanceAsync(const Duration(minutes: 5));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
    });

    test('dispose com pedido em voo desarma o prazo', () async {
      await open();
      plan.hangOn(0);
      final f = src.chapter(0)..ignore();
      await pumpEventQueue();
      expect(clock.pending, 1);
      await src.dispose();
      expect(clock.pending, 0);
      await expectLater(f, throwsA(anything));
    });

    test('pedido sem capítulo também arma o prazo e o desarma na '
        'entrega', () async {
      await open();
      final f = src.restyle(ReaderPreferences.none, kLayoutTestEnvironment);
      expect(clock.pending, 1);
      await f;
      expect(clock.pending, 0);
    });
  });

  group('quedas por capítulo e orçamento da sessão', () {
    late FaultPlan plan;
    late ManualSupervisorClock clock;
    late FaultChapterSource src;
    late List<Diagnostic> diags;

    List<String> codes() => [for (final d in diags) d.code];
    int count(String code) => codes().where((c) => c == code).length;

    Future<void> open({int chapters = 3}) async {
      plan = FaultPlan();
      clock = ManualSupervisorClock();
      final book = await readerBook(chapters: chapters, linesPerChapter: 5);
      src = await FaultChapterSource.open(
        book,
        plan,
        clock,
        chapterBytes: List.filled(chapters, 20 << 10),
      );
      diags = [];
      src.diagnostics.listen(diags.add);
      addTearDown(src.dispose);
    }

    test('constantes', () {
      expect(kChapterDeathLimit, 2);
      expect(kSessionDeathBudget, 4);
      expect(kRespawnWaits, const [
        Duration.zero,
        Duration(milliseconds: 250),
        Duration(seconds: 1),
        Duration(seconds: 2),
      ]);
      expect(kPoisonedChapterLimit, 12);
    });

    test('trava 1× e responde: pedido repetido entregue, capítulo não '
        'envenenado', () async {
      await open();
      plan.hangOn(1, times: 1);
      final f = src.chapter(1);
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(await f, isA<ChapterInput>());
      expect(src.debugPoisoned, isEmpty);
      expect(src.isUnavailable(1), isFalse);
    });

    test('trava 2×: capítulo 1 indisponível (fatal: false), capítulo 2 '
        'entregue, sem workerFailed', () async {
      await open();
      plan.hangOn(1, times: 2);
      final f1 = src.chapter(1);
      final f2 = src.chapter(2);
      final f1Failed = expectLater(f1, throwsA(unavailable(1)));
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 16));
      await clock.advanceAsync(const Duration(seconds: 16));
      await f1Failed;
      expect(await f2, isA<ChapterInput>());
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      expect(src.debugPoisoned, {1});
      expect(src.isUnavailable(1), isTrue);
      expect(count(DiagnosticCodes.readerWorkerRestarted), 2);
    });

    test('cai 1×: o pedido é repetido e entregue', () async {
      await open();
      plan.crashOn(1, times: 1);
      final f = src.chapter(1);
      expect(await f, isA<ChapterInput>());
      expect(plan.spawns, 2);
      expect(src.debugPoisoned, isEmpty);
      expect(count(DiagnosticCodes.readerWorkerRestarted), 1);
    });

    test('cai 2× (reading e depois chapter do mesmo capítulo): envenenado; '
        'o resto segue', () async {
      await open();
      plan.crashOn(1, times: 1);
      expect((await src.reading(1)).spine, 1);
      expect(src.debugPoisoned, isEmpty);
      plan.crashOn(1, times: 1);
      await expectLater(src.chapter(1), throwsA(unavailable(1)));
      expect(src.debugPoisoned, {1});
      expect(await src.chapter(2), isA<ChapterInput>());
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
    });

    test('2 quedas em capítulos distintos e 2 ociosas ≠ fatal', () async {
      await open();
      plan
        ..crashOn(0, times: 1)
        ..crashOn(1, times: 1);
      expect(await src.chapter(0), isA<ChapterInput>());
      expect(await src.chapter(1), isA<ChapterInput>());
      for (var i = 0; i < 2; i++) {
        src.crashForTest();
        await clock.advanceAsync(const Duration(seconds: 2));
      }
      expect(await src.chapter(2), isA<ChapterInput>());
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      expect(src.debugPoisoned, isEmpty);
      expect(count(DiagnosticCodes.readerWorkerRestarted), 4);
    });

    test('5 quedas ociosas = fatal; esperas 0/250 ms/1 s/2 s entre '
        'spawns', () async {
      await open();
      for (var i = 0; i < 5; i++) {
        src.crashForTest();
        await clock.advanceAsync(const Duration(seconds: 2));
      }
      expect(plan.spawnWaits, kRespawnWaits);
      expect(
        diags
            .singleWhere((d) => d.code == DiagnosticCodes.readerWorkerFailed)
            .message,
        'The chapter worker crashed more times than the session allows; the '
        'reader cannot continue.',
      );
      await expectLater(src.chapter(0), throwsA(fatal));
    });

    test(
      'dispose durante a espera de recriação: a recriação não sai',
      () async {
        await open();
        src.crashForTest();
        await pumpEventQueue();
        expect(plan.spawns, 2);
        // 2ª ociosa: espera de 250 ms, com um pedido na fila.
        src.crashForTest();
        final queued = src.chapter(0)..ignore();
        expect(clock.pending, 1);
        await src.dispose();
        expect(clock.pending, 0);
        await clock.advanceAsync(const Duration(seconds: 5));
        expect(plan.spawns, 2);
        await expectLater(queued, throwsA(isA<BookClosedException>()));
      },
    );

    test('a recriação só sai depois da espera', () async {
      await open();
      src.crashForTest();
      await pumpEventQueue();
      expect(plan.spawns, 2);
      src.crashForTest();
      await clock.advanceAsync(const Duration(milliseconds: 249));
      expect(plan.spawns, 2);
      // Pedido feito durante a espera: vai ao worker novo.
      final f = src.chapter(0);
      await clock.advanceAsync(const Duration(milliseconds: 1));
      expect(plan.spawns, 3);
      expect(await f, isA<ChapterInput>());
    });

    test('falha ao recriar gasta o orçamento da sessão, não fatal na '
        '1ª', () async {
      await open();
      plan.failSpawns(1);
      src.crashForTest();
      await pumpEventQueue();
      expect(plan.spawns, 2);
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      final f = src.chapter(0);
      await clock.advanceAsync(const Duration(milliseconds: 250));
      expect(plan.spawns, 3);
      expect(plan.spawnWaits, const [
        Duration.zero,
        Duration(milliseconds: 250),
      ]);
      expect(await f, isA<ChapterInput>());
      // Orçamento: a queda e a falha ao recriar gastaram 2 de 4.
      for (var i = 0; i < 2; i++) {
        src.crashForTest();
        await clock.advanceAsync(const Duration(seconds: 2));
      }
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      src.crashForTest();
      await pumpEventQueue();
      expect(codes(), contains(DiagnosticCodes.readerWorkerFailed));
    });

    test('falhas seguidas ao recriar: a 5ª sem culpado é fatal', () async {
      await open();
      plan.failSpawns(100);
      src.crashForTest();
      final f = src.chapter(0)..ignore();
      await clock.advanceAsync(const Duration(seconds: 10));
      expect(codes(), contains(DiagnosticCodes.readerWorkerFailed));
      await expectLater(f, throwsA(fatal));
      // 1 queda + 4 falhas ao recriar = 5 quedas sem culpado.
      expect(plan.spawns, 5);
    });

    test('12º capítulo envenenado → reader.workerFailed', () async {
      await open(chapters: 13);
      for (var i = 0; i < 12; i++) {
        plan.crashOn(i, times: 2);
      }
      for (var i = 0; i < 11; i++) {
        await expectLater(src.chapter(i), throwsA(unavailable(i)));
      }
      expect(src.debugPoisoned, hasLength(11));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      expect(await src.chapter(12), isA<ChapterInput>());
      // O 12º falha como os outros (não fatal); o leitor cai pelo
      // diagnóstico, com a causa na mensagem.
      await expectLater(src.chapter(11), throwsA(unavailable(11)));
      expect(src.debugPoisoned, hasLength(12));
      expect(count(DiagnosticCodes.readerWorkerFailed), 1);
      expect(
        diags
            .singleWhere((d) => d.code == DiagnosticCodes.readerWorkerFailed)
            .message,
        '12 chapters became unavailable (the book seems corrupted); the '
        'reader cannot continue.',
      );
      await expectLater(src.chapter(12), throwsA(fatal));
    });

    test('quedas atribuídas não gastam o orçamento: 3 capítulos envenenados '
        '+ 4 ociosas ≠ fatal', () async {
      await open(chapters: 5);
      for (var i = 0; i < 3; i++) {
        plan.crashOn(i, times: 2);
        await expectLater(src.chapter(i), throwsA(unavailable(i)));
      }
      for (var i = 0; i < 4; i++) {
        src.crashForTest();
        await clock.advanceAsync(const Duration(seconds: 2));
      }
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      expect(await src.chapter(4), isA<ChapterInput>());
      expect(src.debugPoisoned, {0, 1, 2});
    });

    test(
      'pedido de capítulo envenenado já na fila não vai ao worker',
      () async {
        await open();
        final sent = <WorkerRequest>[];
        src.onSendForTest = sent.add;
        plan.hangOn(1, times: 2);
        final first = src.chapter(1)..ignore();
        // Na fila atrás do travado: do mesmo capítulo e de outro.
        final queued = src.summary(1)..ignore();
        final other = src.summary(2);
        await pumpEventQueue();
        await clock.advanceAsync(const Duration(seconds: 16));
        await clock.advanceAsync(const Duration(seconds: 16));
        await expectLater(first, throwsA(unavailable(1)));
        await expectLater(queued, throwsA(unavailable(1)));
        expect(await other, isNotNull);
        expect(
          [for (final r in sent) '${r.runtimeType}:${requestSpine(r)}'],
          ['ChapterRequest:1', 'ChapterRequest:1', 'SummaryRequest:2'],
        );
      },
    );

    test('resposta tardia da encarnação morta é descartada; o repetido '
        'entregue 1×', () async {
      await open();
      final readings = <int>[];
      src.readings.listen((r) => readings.add(r.spine));
      plan.stallOn(1, const Duration(seconds: 30));
      final f = src.chapter(1);
      var completions = 0;
      unawaited(f.then((_) => completions++));
      await pumpEventQueue();
      // O prazo (~15,08 s) mata a encarnação; o repetido sai no worker
      // novo; a resposta velha chega aos 30 s e é descartada.
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(await f, isA<ChapterInput>());
      await clock.advanceAsync(const Duration(seconds: 30));
      expect(completions, 1);
      expect(readings, [1]);
      expect(count(DiagnosticCodes.readerWorkerTimedOut), 1);
      expect(src.debugPoisoned, isEmpty);
      // O worker novo segue atendendo.
      expect(await src.chapter(2), isA<ChapterInput>());
    });

    test('restyle e espera de recriação: envenenado segue envenenado; '
        'pedidos da espera no worker novo com as preferências do último '
        'restyle', () async {
      await open();
      plan.crashOn(1, times: 2);
      await expectLater(src.chapter(1), throwsA(unavailable(1)));
      const dark = ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF000000,
            text: 0xFFFFFFFF,
            link: 0xFF00FF00,
          ),
        ),
      );
      await src.restyle(dark, kLayoutTestEnvironment);
      expect(src.debugPoisoned, {1});
      // 1ª ociosa: recria já; 2ª: espera 250 ms.
      src.crashForTest();
      await pumpEventQueue();
      src.crashForTest();
      final poisoned = src.chapter(1);
      final waiting = src.chapter(2);
      final poisonedFailed = expectLater(poisoned, throwsA(unavailable(1)));
      await clock.advanceAsync(const Duration(milliseconds: 250));
      await poisonedFailed;
      expect(await waiting, isA<ChapterInput>());
      expect(src.debugPoisoned, {1});
      // As encarnações recriadas depois do restyle nascem com `dark`.
      expect(plan.spawnPreferences.last, dark);
      expect(plan.spawnPreferences, hasLength(plan.spawns));
    });
  });

  group('capítulo envenenado em todo tipo de pedido', () {
    late FaultPlan plan;
    late ManualSupervisorClock clock;
    late FaultChapterSource src;
    late List<Diagnostic> diags;

    Future<void> open({int chapters = 4}) async {
      plan = FaultPlan();
      clock = ManualSupervisorClock();
      final book = await readerBook(chapters: chapters, linesPerChapter: 5);
      src = await FaultChapterSource.open(
        book,
        plan,
        clock,
        chapterBytes: List.filled(chapters, 20 << 10),
      );
      diags = [];
      src.diagnostics.listen(diags.add);
      addTearDown(src.dispose);
    }

    /// Envenena [spine]: duas quedas atribuídas no pedido de capítulo.
    Future<void> poison(int spine) async {
      plan.crashOn(spine, times: 2);
      await expectLater(src.chapter(spine), throwsA(unavailable(spine)));
      expect(src.isUnavailable(spine), isTrue);
      // O worker novo da 2ª queda já atende.
      await pumpEventQueue();
    }

    final q = QuoteQuery(TextQuote('palavra'));

    /// Um pedido de cada tipo com capítulo, para [spine]; os resultados
    /// de busca, citações e estatísticas do capítulo, e os erros dos
    /// outros (`null` = entregue).
    Future<
      ({
        Map<String, Object?> errors,
        ChapterSearchResult search,
        ChapterQuoteResult quote,
        ChapterStats stats,
      })
    >
    everyKind(int spine) async {
      final errors = <String, Object?>{};
      Future<void> run(String name, Future<Object?> Function() f) async {
        try {
          await f();
          errors[name] = null;
        } on Object catch (e) {
          errors[name] = e;
        }
      }

      // `reading` antes de `chapter`: senão sai do cache do raiz.
      await run('reading', () => src.reading(spine));
      await run('chapter', () => src.chapter(spine));
      await run(
        'noteFragment',
        () => src.noteFragment(spine, 0, callSuperscript: false),
      );
      await run('tableFragment', () => src.tableFragment(spine, 0));
      await run('summary', () => src.summary(spine));
      await run('languages', () => src.languages(spine));
      await run('nodeOfId', () => src.nodeOfId(spine, 'x'));
      final search = await src.search('a', const SearchOptions()).toList();
      final quotes = await src.matchQuotes({
        spine: [q],
      }).toList();
      final stats = await src.stats().toList();
      return (
        errors: errors,
        search: search[spine],
        quote: quotes.single,
        stats: stats.firstWhere((s) => s.$1 == spine).$2,
      );
    }

    String kindOf(WorkerRequest r) => '${r.runtimeType}';

    test('envenenado: nenhum pedido do capítulo 3 enviado, em nenhum '
        'tipo; os mesmos do capítulo 2 são', () async {
      await open();
      await poison(3);
      final sent = <WorkerRequest>[];
      src.onSendForTest = sent.add;
      final r = await everyKind(3);
      for (final MapEntry(:key, :value) in r.errors.entries) {
        expect(value, unavailable(3), reason: key);
      }
      expect(r.errors.keys, hasLength(7));
      expect(r.search.spine, 3);
      expect(r.search.matches, isEmpty);
      expect(r.quote.spine, 3);
      expect(r.quote.matches, [null]);
      expect((r.search.failed, r.quote.failed), (true, true));
      expect(r.stats, same(const ChapterStats([])));
      expect(sent.where((r) => requestSpine(r) == 3), isEmpty);
      // Controle positivo: os mesmos pedidos do capítulo 2 vão ao worker.
      sent.clear();
      await everyKind(2);
      expect(
        {
          for (final r in sent)
            if (requestSpine(r) == 2) kindOf(r),
        },
        {
          'ReadingRequest',
          'ChapterRequest',
          'NoteFragmentRequest',
          'TableFragmentRequest',
          'SummaryRequest',
          'LanguagesRequest',
          'NodeOfIdRequest',
          'SearchRequest',
          'QuoteRequest',
          'StatsRequest',
        },
      );
      expect(src.debugPoisoned, {3});
      expect([
        for (final d in diags) d.code,
      ], isNot(contains(DiagnosticCodes.readerWorkerFailed)));
    });

    test('colors do capítulo envenenado: fatal: false, sem envio', () async {
      await open();
      // Época válida tirada antes de envenenar.
      final input = await src.chapter(3);
      await poison(3);
      final sent = <WorkerRequest>[];
      src.onSendForTest = sent.add;
      await expectLater(
        src.colors(3, input.styleEpoch),
        throwsA(unavailable(3)),
      );
      expect(sent, isEmpty);
      // Controle positivo: a paleta de outro capítulo vai ao worker.
      final other = await src.chapter(2);
      sent.clear();
      expect(await src.colors(2, other.styleEpoch), isNotNull);
      expect([for (final r in sent) kindOf(r)], ['ColorsRequest']);
    });

    test('colors do capítulo envenenado com época desconhecida: '
        'indisponível (fatal: false), não StateError', () async {
      await open();
      await poison(3);
      await expectLater(src.colors(3, 9999), throwsA(unavailable(3)));
      // Guarda: capítulo são com época desconhecida segue StateError.
      await expectLater(src.colors(2, 9999), throwsStateError);
    });

    test('durante a espera de recriação, o pedido do envenenado falha já, '
        'sem esperar o worker novo', () async {
      await open();
      await poison(1);
      // 1ª ociosa: recria já; 2ª: espera 250 ms (estado de recriação).
      src.crashForTest();
      await pumpEventQueue();
      src.crashForTest();
      expect(clock.pending, 1);
      // Sem andar o relógio: antes do conserto, estes ficavam na fila até
      // a recriação (o teste estourava o tempo).
      await expectLater(src.chapter(1), throwsA(unavailable(1)));
      await expectLater(src.reading(1), throwsA(unavailable(1)));
      expect(clock.pending, 1, reason: 'a recriação ainda espera');
      final waiting = src.chapter(2);
      await pumpEventQueue();
      expect(src.queuedRequests, 1, reason: 'só o do capítulo 2 espera');
      await clock.advanceAsync(const Duration(milliseconds: 250));
      expect(await waiting, isA<ChapterInput>());
    });

    test('citações durante a espera de recriação: o envenenado sai vazio '
        'já; o outro espera o worker novo', () async {
      await open();
      await poison(1);
      src.crashForTest();
      await pumpEventQueue();
      src.crashForTest();
      final got = <ChapterQuoteResult>[];
      final done = src
          .matchQuotes({
            1: [q],
            2: [q],
          })
          .listen(got.add)
          .asFuture<void>();
      await pumpEventQueue();
      expect([for (final r in got) r.spine], [1]);
      expect(got.single.matches, [null]);
      expect(src.queuedRequests, 1);
      await clock.advanceAsync(const Duration(milliseconds: 250));
      await done;
      expect([for (final r in got) r.spine], [1, 2]);
    });
  });

  test('InProcessChapterSource: o prazo estourado mata o canal (kill), a '
      'resposta tardia some e cada queda é tratada uma vez', () async {
    final clock = ManualSupervisorClock();
    final book = await readerBook(chapters: 3, linesPerChapter: 5);
    // Prazo zero: vence no primeiro avanço, antes de o núcleo responder.
    final src = await InProcessChapterSource.start(
      book,
      preferences: ReaderPreferences.none,
      environment: kLayoutTestEnvironment,
      clock: clock,
      deadlines: const WatchdogDeadlines(
        base: Duration.zero,
        perMiB: Duration.zero,
        cap: Duration.zero,
        noChapter: Duration.zero,
      ),
      debugBuild: false,
    );
    addTearDown(src.dispose);
    final diags = <Diagnostic>[];
    src.diagnostics.listen(diags.add);
    final f = src.chapter(0)..ignore();
    clock.fireDueNow();
    // O repetido no worker novo: o prazo zero vence de novo ou não,
    // conforme o núcleo responda antes.
    await pumpEventQueue(times: 100);
    clock.fireDueNow();
    await pumpEventQueue(times: 100);
    final codes = [for (final d in diags) d.code];
    expect(codes.take(2), [
      DiagnosticCodes.readerWorkerTimedOut,
      DiagnosticCodes.readerWorkerRestarted,
    ]);
    expect(
      diags.first.message,
      'Request ChapterRequest for chapter 0 timed out; the chapter worker '
      'was killed.',
    );
    // Cada prazo estourado dá exatamente uma recriação (o `kill` não
    // chama `onDeath` de novo), e nenhuma é fatal.
    expect(
      codes.where((c) => c == DiagnosticCodes.readerWorkerRestarted).length,
      codes.where((c) => c == DiagnosticCodes.readerWorkerTimedOut).length,
    );
    expect(codes, isNot(contains(DiagnosticCodes.readerWorkerFailed)));
    // O repetido ou foi entregue (o núcleo novo venceu o prazo zero) ou
    // deixou o capítulo indisponível: nunca fatal.
    try {
      await f;
    } on WorkerFailedException catch (e) {
      expect(e.fatal, isFalse);
    }
  });

  group('tetos de conteúdo (A4)', () {
    late FaultPlan plan;
    late ManualSupervisorClock clock;
    late FaultChapterSource src;
    late List<Diagnostic> diags;

    List<String> codes() => [for (final d in diags) d.code];

    /// [big] capítulos com ~16 KiB; os outros, curtos. O teto de tamanho
    /// do livro é 8 KiB.
    Future<void> open({
      int chapters = 3,
      Set<int> big = const {1},
      String Function(int spine)? body,
    }) async {
      plan = FaultPlan();
      clock = ManualSupervisorClock();
      final book = await readerBook(
        chapters: chapters,
        body:
            body ?? (i) => '<p>${wordsForLines(big.contains(i) ? 320 : 5)}</p>',
        limits: const ZipLimits(maxContentDocumentSize: 8 << 10),
      );
      src = await FaultChapterSource.open(book, plan, clock);
      diags = [];
      src.diagnostics.listen(diags.add);
      addTearDown(src.dispose);
    }

    test('supervisão: ArchiveLimitExceeded num pedido de capítulo envenena '
        'já, sem queda', () async {
      await open();
      final sent = <WorkerRequest>[];
      src.onSendForTest = sent.add;
      await expectLater(
        src.chapter(1),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
      expect(src.debugPoisoned, {1});
      expect(plan.spawns, 1);
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerRestarted)));
      // Envenenado: o pedido seguinte do capítulo não vai ao worker.
      sent.clear();
      await expectLater(src.chapter(1), throwsA(unavailable(1)));
      expect(sent, isEmpty);
      // Controle positivo: o capítulo curto é enviado e entregue.
      expect(await src.chapter(0), isA<ChapterInput>());
      expect(sent, hasLength(1));
    });

    test('nota num arquivo acima do teto: o capítulo da chamada não é '
        'envenenado', () async {
      await open(
        body: (i) => switch (i) {
          0 =>
            '<p>Texto<a epub:type="noteref" href="ch1.xhtml#n1" '
                'id="r1">1</a>.</p>',
          1 =>
            '<p>${wordsForLines(320)}</p>'
                '<aside epub:type="footnote" id="n1"><p>Nota.</p></aside>',
          _ => '<p>curto</p>',
        },
      );
      final call = (await src.nodeOfId(0, 'r1'))!;
      final note = await src.noteFragment(0, call, callSuperscript: true);
      expect(note, isNull);
      expect(src.debugPoisoned, isNot(contains(0)));
      expect(await src.chapter(0), isA<ChapterInput>());
      // Guarda: o arquivo de notas, acima do teto, pedido como capítulo,
      // continua envenenado.
      await expectLater(
        src.chapter(1),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
      expect(src.debugPoisoned, {1});
      expect(plan.spawns, 1);
    });

    test(
      'o teto em pedido que não é de layout (summary) também envenena',
      () async {
        await open();
        await expectLater(
          src.summary(1),
          throwsA(isA<ArchiveLimitExceededException>()),
        );
        expect(src.debugPoisoned, {1});
        expect(plan.spawns, 1);
      },
    );

    test('outra GalleyException respondida não envenena (guarda)', () async {
      await open();
      // Spine fora do livro: InvalidPositionException respondida pelo
      // worker, com capítulo no pedido.
      await expectLater(
        src.chapter(99),
        throwsA(isA<InvalidPositionException>()),
      );
      expect(src.debugPoisoned, isEmpty);
      expect(plan.spawns, 1);
    });

    test('12 capítulos acima do teto → reader.workerFailed', () async {
      await open(chapters: 13, big: {for (var i = 0; i < 12; i++) i});
      for (var i = 0; i < 11; i++) {
        await expectLater(
          src.chapter(i),
          throwsA(isA<ArchiveLimitExceededException>()),
        );
      }
      expect(src.debugPoisoned, hasLength(11));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
      await expectLater(
        src.chapter(11),
        throwsA(isA<ArchiveLimitExceededException>()),
      );
      expect(codes(), contains(DiagnosticCodes.readerWorkerFailed));
      expect(plan.spawns, 1);
    });
  });

  group('vigia pausado com o app oculto (A5)', () {
    late FaultPlan plan;
    late ManualSupervisorClock clock;
    late FaultChapterSource src;
    late List<Diagnostic> diags;

    List<String> codes() => [for (final d in diags) d.code];

    Future<void> open() async {
      plan = FaultPlan();
      clock = ManualSupervisorClock();
      final book = await readerBook(chapters: 3, linesPerChapter: 5);
      src = await FaultChapterSource.open(
        book,
        plan,
        clock,
        chapterBytes: const [20 << 10, 20 << 10, 20 << 10],
      );
      diags = [];
      src.diagnostics.listen(diags.add);
      addTearDown(src.dispose);
    }

    test('pausado: prazo não estoura; na volta recomeça do zero', () async {
      await open();
      plan.hangOn(1, times: 1);
      final f = src.chapter(1);
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 10));
      src.pauseWatchdog();
      expect(src.debugWatchdogPaused, isTrue);
      expect(clock.pending, 0);
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      src.resumeWatchdog();
      expect(src.debugWatchdogPaused, isFalse);
      // 20 KiB → ~15,08 s, contados de novo desde a volta.
      await clock.advanceAsync(const Duration(seconds: 14));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(seconds: 2));
      expect(codes(), contains(DiagnosticCodes.readerWorkerTimedOut));
      expect(await f, isA<ChapterInput>());
      expect(clock.pending, 0);
    });

    test('pedido enviado durante a pausa: sem prazo até '
        'resumeWatchdog', () async {
      await open();
      src.pauseWatchdog();
      plan.hangOn(1, times: 1);
      final sent = <WorkerRequest>[];
      src.onSendForTest = sent.add;
      final f = src.chapter(1);
      await pumpEventQueue();
      // Enviado (o worker segue trabalhando), mas sem prazo armado.
      expect(sent.map(requestSpine), [1]);
      expect(clock.pending, 0);
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      expect(plan.spawns, 1);
      src.resumeWatchdog();
      expect(clock.pending, 1);
      await clock.advanceAsync(const Duration(seconds: 15));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      await clock.advanceAsync(const Duration(milliseconds: 100));
      expect(codes(), contains(DiagnosticCodes.readerWorkerTimedOut));
      expect(await f, isA<ChapterInput>());
    });

    test('pausado: entrega normal desarma; a volta sem pedido em voo não '
        'arma nada', () async {
      await open();
      src.pauseWatchdog();
      expect(await src.chapter(0), isA<ChapterInput>());
      expect(clock.pending, 0);
      src.resumeWatchdog();
      expect(clock.pending, 0);
      // Controle: depois da volta, o pedido seguinte arma o prazo.
      final f = src.restyle(ReaderPreferences.none, kLayoutTestEnvironment);
      expect(clock.pending, 1);
      await f;
      expect(clock.pending, 0);
    });

    test('pause e resume idempotentes: um prazo só, um timeout só', () async {
      await open();
      plan.hangOn(1, times: 1);
      final f = src.chapter(1);
      await pumpEventQueue();
      src
        ..pauseWatchdog()
        ..pauseWatchdog();
      expect(clock.pending, 0);
      src
        ..resumeWatchdog()
        ..resumeWatchdog();
      expect(clock.pending, 1);
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(
        codes().where((c) => c == DiagnosticCodes.readerWorkerTimedOut),
        hasLength(1),
      );
      expect(plan.spawns, 2);
      expect(await f, isA<ChapterInput>());
    });

    test('espera de recriação pausada: o relógio além da espera não recria; '
        'na volta, a espera cheia recria', () async {
      await open();
      src.crashForTest();
      await pumpEventQueue();
      expect(plan.spawns, 2);
      // 2ª ociosa: espera de 250 ms, com um pedido na fila.
      src.crashForTest();
      final queued = src.chapter(0);
      await clock.advanceAsync(const Duration(milliseconds: 200));
      src.pauseWatchdog();
      expect(clock.pending, 0);
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(plan.spawns, 2);
      src.resumeWatchdog();
      expect(clock.pending, 1);
      // A espera recomeça cheia: 250 ms desde a volta, não 50 ms.
      await clock.advanceAsync(const Duration(milliseconds: 249));
      expect(plan.spawns, 2);
      await clock.advanceAsync(const Duration(milliseconds: 1));
      expect(plan.spawns, 3);
      expect(await queued, isA<ChapterInput>());
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
    });

    test('queda com o app pausado: nenhum worker nasce até a volta, nem '
        'com espera zero', () async {
      await open();
      src.pauseWatchdog();
      plan.crashOn(1, times: 1);
      final f = src.chapter(1);
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(plan.spawns, 1);
      // Sem worker novo, nada de "recriado" ainda.
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerRestarted)));
      src.resumeWatchdog();
      await pumpEventQueue();
      expect(plan.spawns, 2);
      expect(
        codes().where((c) => c == DiagnosticCodes.readerWorkerRestarted),
        hasLength(1),
      );
      // O repetido no worker novo ganha prazo (e o entrega).
      expect(await f, isA<ChapterInput>());
      expect(src.debugPoisoned, isEmpty);
    });

    test('recriação que falha com o app pausado: a espera seguinte também '
        'fica retida e recomeça cheia na volta', () async {
      await open();
      plan.failSpawns(1);
      final queued = src.chapter(0);
      await pumpEventQueue();
      // Ociosa: o spawn sai já (espera zero) e a pausa chega com ele em
      // curso; ele falha durante a pausa.
      src.crashForTest();
      expect(plan.spawns, 2);
      src.pauseWatchdog();
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(plan.spawns, 2);
      expect(clock.pending, 0);
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerRestarted)));
      src.resumeWatchdog();
      // A espera da falha (2ª sem culpado: 250 ms), cheia desde a volta.
      await clock.advanceAsync(const Duration(milliseconds: 249));
      expect(plan.spawns, 2);
      await clock.advanceAsync(const Duration(milliseconds: 1));
      expect(plan.spawns, 3);
      expect(await queued, isA<ChapterInput>());
      expect(
        codes().where((c) => c == DiagnosticCodes.readerWorkerRestarted),
        hasLength(1),
      );
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerFailed)));
    });

    test('pausa com uma recriação já em curso: o worker nasce, mas o pedido '
        'segue sem prazo até a volta', () async {
      await open();
      src.crashForTest();
      expect(plan.spawns, 2);
      src.pauseWatchdog();
      await pumpEventQueue();
      // A recriação em curso termina (não há como interrompê-la).
      expect(
        codes().where((c) => c == DiagnosticCodes.readerWorkerRestarted),
        hasLength(1),
      );
      plan.hangOn(0, times: 1);
      final f = src.chapter(0);
      await pumpEventQueue();
      expect(plan.spawns, 2);
      expect(clock.pending, 0);
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(codes(), isNot(contains(DiagnosticCodes.readerWorkerTimedOut)));
      src.resumeWatchdog();
      expect(clock.pending, 1);
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(codes(), contains(DiagnosticCodes.readerWorkerTimedOut));
      expect(await f, isA<ChapterInput>());
    });

    test(
      'dispose com a recriação retida pela pausa: a volta não recria',
      () async {
        await open();
        src.pauseWatchdog();
        src.crashForTest();
        final queued = src.chapter(0)..ignore();
        await pumpEventQueue();
        await src.dispose();
        src.resumeWatchdog();
        await clock.advanceAsync(const Duration(seconds: 5));
        expect(plan.spawns, 1);
        expect(clock.pending, 0);
        await expectLater(queued, throwsA(isA<BookClosedException>()));
      },
    );
  });

  // O flutter_test falha com timer vivo depois do corpo do teste: o desarme
  // tem de valer já na volta do `dispose`, sem esperar o `Future` dele.
  group('dispose desarma o vigia na hora (síncrono)', () {
    late FaultPlan plan;
    late ManualSupervisorClock clock;
    late FaultChapterSource src;

    Future<void> open() async {
      plan = FaultPlan();
      clock = ManualSupervisorClock();
      src = await FaultChapterSource.open(
        await readerBook(chapters: 3, linesPerChapter: 5),
        plan,
        clock,
      );
      addTearDown(src.dispose);
    }

    /// Descarta sem esperar: nada armado já, nem depois de muito tempo, e
    /// nenhum worker novo.
    Future<void> disposeAndCheck() async {
      final spawns = plan.spawns;
      unawaited(src.dispose());
      expect(clock.pending, 0, reason: 'logo depois do dispose');
      src
        ..pauseWatchdog()
        ..resumeWatchdog();
      expect(clock.pending, 0, reason: 'a volta do app não rearma');
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(clock.pending, 0);
      expect(plan.spawns, spawns);
    }

    test('restyle em voo', () async {
      await open();
      final f = src.restyle(ReaderPreferences.none, kLayoutTestEnvironment);
      expect(clock.pending, 1);
      final failed = expectLater(f, throwsA(isA<BookClosedException>()));
      await disposeAndCheck();
      await failed;
    });

    test(
      'pedido em voo e outros na fila: os da fila não vão ao worker',
      () async {
        await open();
        plan.hangOn(0);
        final failed = [
          for (var i = 0; i < 3; i++)
            expectLater(src.chapter(i), throwsA(isA<BookClosedException>())),
        ];
        expect(clock.pending, 1);
        expect(src.queuedRequests, 2);
        await disposeAndCheck();
        expect(src.requestsSent, 1);
        await Future.wait(failed);
      },
    );

    test('espera de recriação', () async {
      await open();
      src.crashForTest();
      await pumpEventQueue();
      src.crashForTest();
      expect(clock.pending, 1, reason: 'a 2ª queda ociosa espera 250 ms');
      await disposeAndCheck();
    });

    test('recriação em curso: o worker que nasce depois não atende', () async {
      await open();
      src.crashForTest();
      final failed = expectLater(
        src.chapter(0),
        throwsA(isA<BookClosedException>()),
      );
      expect(plan.spawns, 2);
      await disposeAndCheck();
      expect(src.requestsSent, 0);
      await failed;
    });

    test('vigia pausado com pedido em voo', () async {
      await open();
      plan.hangOn(0);
      final failed = expectLater(
        src.chapter(0),
        throwsA(isA<BookClosedException>()),
      );
      src.pauseWatchdog();
      expect(clock.pending, 0);
      await disposeAndCheck();
      await failed;
    });

    test('dispose de dentro do aviso de prazo estourado', () async {
      await open();
      plan.hangOn(0);
      final failed = expectLater(
        src.chapter(0),
        throwsA(isA<BookClosedException>()),
      );
      // Os diagnósticos são síncronos: o dispose roda no meio do
      // tratamento do prazo.
      src.diagnostics.listen((_) => unawaited(src.dispose()));
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(clock.pending, 0);
      expect(plan.spawns, 1);
      await failed;
    });
  });

  test(
    'spineContentSizes: o tamanho declarado de cada item do spine',
    () async {
      final book = await readerBook(
        chapters: 2,
        body: (i) => i == 0 ? '<p>curto</p>' : '<p>${'x' * 5000}</p>',
      );
      final sizes = spineContentSizes(book);
      expect(sizes, hasLength(2));
      expect(sizes[0], greaterThan(0));
      expect(sizes[1], greaterThan(sizes[0] + 4000));
    },
  );
}

Matcher unavailable(int spine) => isA<WorkerFailedException>()
    .having((e) => e.fatal, 'fatal', isFalse)
    .having((e) => e.message, 'message', 'chapter $spine unavailable');

final Matcher nonFatal = isA<WorkerFailedException>().having(
  (e) => e.fatal,
  'fatal',
  isFalse,
);

final Matcher fatal = isA<WorkerFailedException>().having(
  (e) => e.fatal,
  'fatal',
  isTrue,
);
