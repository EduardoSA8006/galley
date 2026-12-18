import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/data/chapter_pipeline.dart';
import 'package:galley/src/features/reader/data/chapter_worker_protocol.dart';
import 'package:galley/src/features/reader/data/in_process_chapter_source.dart';
import 'package:galley/src/features/reader/data/worker_watchdog.dart';
import 'package:galley/src/features/reading/domain/search_options.dart';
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
        'O pedido ChapterRequest do capítulo $spine passou do prazo; o '
        'worker de capítulos foi derrubado.';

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
        'tipo, worker recriado', () async {
      await open();
      plan.hangOn(1, times: 1);
      final f = src.chapter(1);
      // A entrega do repetido é da Task A2; aqui só a queda importa.
      f.ignore();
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
      // O worker novo atende.
      final next = src.chapter(2);
      await pumpEventQueue();
      expect(await next, isNotNull);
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
      await expectLater(small, throwsA(isA<WorkerFailedException>()));
    });

    test('a espera na fila não conta: o 2º pedido enviado aos 14 s ganha '
        'prazo cheio', () async {
      await open();
      plan
        ..slowOn(0, const Duration(seconds: 14))
        ..hangOn(1, times: 1);
      final first = src.chapter(0);
      final second = src.chapter(1)..ignore();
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
      await expectLater(second, throwsA(isA<WorkerFailedException>()));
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
        'capítulo', () async {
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
        'O pedido RestyleRequest passou do prazo; o worker de capítulos foi '
        'derrubado.',
      );
      expect(plan.spawns, 2);
      await expectLater(f, throwsA(isA<WorkerFailedException>()));
    });

    test('2º prazo estourado: falha fatal, fila rejeitada, nenhum timer '
        'vivo', () async {
      // Guarda: o `_onDeath` já desarma antes do `_fail`; o `_disarm` do
      // `_fail` é a segunda linha de defesa (recriação que falha).
      await open();
      plan.hangOn(0, times: 2);
      src.chapter(0).ignore();
      await pumpEventQueue();
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(plan.spawns, 2);
      final again = src.chapter(0)..ignore();
      final queued = src.chapter(1)..ignore();
      await pumpEventQueue();
      expect(clock.pending, 1);
      await clock.advanceAsync(const Duration(seconds: 16));
      expect(
        codes().where((c) => c == DiagnosticCodes.readerWorkerTimedOut),
        hasLength(2),
      );
      expect(codes(), contains(DiagnosticCodes.readerWorkerFailed));
      expect(clock.pending, 0);
      await expectLater(
        again,
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', isTrue),
        ),
      );
      await expectLater(
        queued,
        throwsA(
          isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', isTrue),
        ),
      );
      // Nada mais vence depois da falha.
      final before = diags.length;
      await clock.advanceAsync(const Duration(minutes: 10));
      expect(diags, hasLength(before));
      expect(plan.spawns, 2);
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
      await expectLater(src.chapter(0), throwsA(anything));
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

  test('InProcessChapterSource: o prazo estourado mata o canal (kill), a '
      'resposta tardia some e a queda é tratada uma vez', () async {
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
    final f = src.chapter(0);
    final failed = expectLater(
      f,
      throwsA(
        isA<WorkerFailedException>().having((e) => e.fatal, 'fatal', isFalse),
      ),
    );
    await clock.advanceAsync(const Duration(milliseconds: 1));
    await failed;
    // Espera o núcleo morto terminar o que fazia: a resposta não sai.
    await pumpEventQueue(times: 100);
    expect(
      [for (final d in diags) d.code],
      [
        DiagnosticCodes.readerWorkerTimedOut,
        DiagnosticCodes.readerWorkerRestarted,
      ],
    );
    expect(
      diags.first.message,
      'O pedido ChapterRequest do capítulo 0 passou do prazo; o worker de '
      'capítulos foi derrubado.',
    );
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
