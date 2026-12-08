import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:galley_bench_readers/src/run/run_detail.dart';
import 'package:galley_bench_readers/src/run/runner.dart';
import 'package:galley_bench_readers/src/data/run_record.dart';
import 'package:galley_bench_readers/src/run/scenarios.dart';
import 'package:galley_bench_readers/src/run/schedule.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/campaign_fixture.dart';
import '../support/fake_media.dart';

void main() {
  late TestCampaign c;
  tearDown(() => c.dispose());

  group('cenário B (Task 18)', () {
    Future<List<RunRecord>> runB() async {
      c = TestCampaign([reader('a')]);
      await c.run(
        Scenario.b,
        readers: {'a'},
        books: {'small'},
        repetitions: 1,
        maxAttemptsPerCell: 1,
      );
      return c.runs.where((r) => r.reader == 'a').toList();
    }

    test('cauda de 10 s depois da página estável e flush antes do stop; '
        'mede a CPU da abertura', () async {
      final rs = await runB();
      expect(rs.map((r) => r.metric), contains('open-cpu-ms'));
      final run = rs.first.runId;
      final o = RunOutcome.load(p.join(c.dir, 'raw', '$run.events.json'));
      final lastCapture = o.events
          .where((e) => e.name == 'capture')
          .map((e) => e.deviceNs)
          .reduce((x, y) => x > y ? x : y);
      final stop = o.events.firstWhere((e) => e.name == 'stop').deviceNs;
      expect(
        (stop - lastCapture) / 1e6,
        greaterThanOrEqualTo(
          (openQuietTail + traceSettle).inMilliseconds.toDouble(),
        ),
      );
    });

    test('trace que acaba antes de 1 s parado → sem-fim-quieto', () async {
      FakeMedia.traceEndAfterLastMs = 500;
      addTearDown(() => FakeMedia.traceEndAfterLastMs = 3000);
      final rs = await runB();
      expect(rs.map((r) => r.invalidReason).toSet(), {'sem-fim-quieto'});
    });
  });

  group('cenário A', () {
    test('vídeo cujo 1º quadro vem depois do amStart → video-tardio '
        '(Task 18)', () async {
      FakeMedia.firstFrameLagMs = 5000;
      addTearDown(
        () => FakeMedia.firstFrameLagMs = FakeMedia.defaultFirstFrameLagMs,
      );
      c = TestCampaign([reader('a')]);
      await c.run(
        Scenario.a,
        readers: {'a'},
        books: {'small'},
        repetitions: 1,
        maxAttemptsPerCell: 1,
      );
      final a = c.runs.where((r) => r.reader == 'a').toList();
      expect(a.map((r) => r.invalidReason).toSet(), {'video-tardio'});
    });

    test(
      'o 1º quadro do vídeo não é mudança (abre o vídeo, Task 18)',
      () async {
        c = TestCampaign([reader('a')]);
        await c.run(
          Scenario.a,
          readers: {'a'},
          books: {'small'},
          repetitions: 1,
          maxAttemptsPerCell: 1,
        );
        final run = c.runs.firstWhere((r) => r.reader == 'a').runId;
        final csv = File(p.join(c.dir, 'frames', '$run.csv')).readAsLinesSync();
        expect(csv[1].split(',')[1], '0');
      },
    );

    test('3ª execução de b com pid diferente → 11 execuções, 10 válidas, '
        '1 pid-mudou', () async {
      c = TestCampaign([reader('a'), reader('b')]);
      const pkgB = 'online.eduardoalves.galleybench.b';
      var pidCallsB = 0;
      c.device.pidOf = (pkg) {
        if (pkg != pkgB) return pidOfPackage(pkg);
        pidCallsB++;
        // Duas leituras de pid por execução A: a 6ª é o fim da 3ª execução.
        return pidCallsB == 6 ? 9999 : pidOfPackage(pkg);
      };
      await c.run(Scenario.a, readers: {'a', 'b'}, books: {'small'});
      final rs = c.runs;
      final b = rs.where((r) => r.reader == 'b').toList();
      expect(runIds(b, (_) => true), hasLength(11));
      expect(runIds(b, (r) => r.valid), hasLength(10));
      final bad = b.where((r) => !r.valid).toList();
      expect(bad.map((r) => r.invalidReason), ['pid-mudou']);
      expect(bad.single.metric, 'run');
      expect(
        runIds(rs.where((r) => r.reader == 'a').toList(), (r) => r.valid),
        hasLength(10),
      );
      // A célula pediu mais uma rodada: a 11ª.
      expect(rs.map((r) => r.round).reduce((x, y) => x > y ? x : y), 11);
      final metrics = {
        for (final r in rs)
          if (r.valid && r.reader == 'a') r.metric,
      };
      expect(
        metrics,
        containsAll([
          'open-cold-text-stable',
          'open-warm-text-stable',
          'am-start-total',
          'pss-after-open',
        ]),
      );
      final pss = rs.firstWhere((r) => r.metric == 'pss-after-open');
      expect(pss.value, 123456); // TOTAL PSS, sem o swap.
      expect(pss.unit, 'kB');
    });

    test('prelúdio uniforme (I4): todo host faz pm clear → push → sha256sum '
        '→ abertura de aquecimento → force-stop, e só depois o portão e o '
        'am start medido', () async {
      c = TestCampaign([
        reader('galley'),
        reader('cosmos_epub', persists: true),
      ]);
      await c.run(
        Scenario.a,
        readers: {'galley', 'cosmos_epub', 'baseline'},
        books: {'small'},
        repetitions: 1,
      );
      final log = c.device.log;
      for (final host in ['galley', 'cosmos_epub', 'baseline']) {
        final pkg = 'online.eduardoalves.galleybench.$host';
        final clear = log.indexOf('pm clear $pkg');
        expect(clear, greaterThanOrEqualTo(0), reason: host);
        final push = log.indexWhere(
          (l) => l.startsWith('push ') && l.contains('/$pkg/'),
          clear,
        );
        final sha = log.indexWhere((l) => l.startsWith('sha256sum '), push);
        bool open(String l) =>
            l.contains('$pkg/.MainActivity') && l.contains('autoOpen true');
        final warmup = log.indexWhere(open, sha);
        final stop = log.indexOf('am force-stop $pkg', warmup);
        final gate = log.indexOf('thermals', stop);
        final killAll = log.indexOf('am kill-all', gate);
        final measured = log.indexWhere(open, warmup + 1);
        expect(push, greaterThan(clear), reason: host);
        expect(sha, greaterThan(push), reason: host);
        expect(warmup, greaterThan(sha), reason: host);
        expect(stop, greaterThan(warmup), reason: host);
        // O portão vem depois do aquecimento (que esquenta o aparelho).
        expect(gate, greaterThan(stop), reason: host);
        expect(killAll, greaterThan(gate), reason: host);
        expect(measured, greaterThan(killAll), reason: host);
      }
      expect(log.where((l) => l.startsWith('pm clear')), hasLength(3));
      for (final r in runIds(c.runs, (_) => true)) {
        final d = _detail(c, r);
        expect(d.pmCleared, isTrue, reason: r);
        expect((d.extra['warmup']! as Map)['stable'], isTrue, reason: r);
      }
      expect(
        _detail(
          c,
          runIds(c.runs, (r) => r.reader == 'cosmos_epub').single,
        ).extra['readerNotes'],
        isA<List<Object?>>(),
      );
    });

    test(
      'baseline: pss-after-open no runs.csv e todas as posições num ciclo',
      () async {
        c = TestCampaign([reader('a'), reader('b')]);
        // k = 3 (a, b, baseline): ciclo de 6 rodadas.
        await c.run(Scenario.a, books: {'small'}, repetitions: 6);
        final rs = c.runs;
        final base = rs.where((r) => r.reader == 'baseline').toList();
        expect(runIds(base, (r) => r.valid), hasLength(6));
        expect(
          base.where((r) => r.metric == 'pss-after-open').map((r) => r.value),
          everyElement(123456),
        );
        expect({for (final r in base) r.orderPos}, {1, 2, 3});
        expect(roundOrder(['a', 'b', 'baseline'], 1).last, 'baseline');
      },
    );

    test(
      'RunDetail com perfetto, record, amStart, meminfo, back, warmPress, '
      'stop em ordem; sem toque de sincronia; vídeo + trace só-input',
      () async {
        c = TestCampaign([reader('a')]);
        await c.run(
          Scenario.a,
          readers: {'a'},
          books: {'small'},
          repetitions: 1,
        );
        final id = runIds(c.runs, (_) => true).single;
        expect(id, 'a-a-small-1-1');
        final d = _detail(c, id);
        const want = [
          'perfetto',
          'record',
          'amStart',
          'meminfo',
          'back',
          'warmPress',
          'stop',
        ];
        final ns = [
          for (final n in want)
            d.events.firstWhere((e) => e.name == n).deviceNs,
        ];
        for (var i = 1; i < ns.length; i++) {
          expect(ns[i], greaterThan(ns[i - 1]), reason: want[i]);
        }
        expect(eventNames(d.events), isNot(contains('sync')));
        expect(
          c.device.log.where((l) => l.startsWith('input swipe')),
          hasLength(1),
        );
        expect(
          c.device.log.where((l) => l.startsWith('perfetto ')).single,
          endsWith('input_only.pbtxt a-a-small-1-1'),
        );
        expect(File(p.join(c.dir, 'raw', '$id.pftrace')).existsSync(), isTrue);
        // O trace só-input para depois do vídeo e de 2 flushes periódicos.
        final log = c.device.log;
        expect(
          log.indexOf('kill -TERM perfetto'),
          greaterThan(log.indexOf('kill -INT screenrecord')),
        );
        expect(c.clock.delays, contains(traceSettle));
        // A quente começa no UP injetado (+150 ms do `date`); o texto vem a
        // +250: 100 ms.
        expect(
          c.runs.firstWhere((r) => r.metric == 'open-warm-text-stable').value,
          closeTo(100, 1e-6),
        );
        expect(
          c.runs.firstWhere((r) => r.metric == 'open-cold-text-stable').value,
          closeTo(250, 1e-6),
        );
        expect(d.pssByPid, isNotEmpty);
        expect(d.offsetMs, isNotNull);
        // Ida e volta do detalhe gravado.
        expect(
          jsonEncode(RunDetail.fromJson(d.toJson()).toJson()),
          jsonEncode(d.toJson()),
        );
        expect(File(p.join(c.dir, 'raw', '$id-s0.mp4')).existsSync(), isTrue);
        expect(
          File(p.join(c.dir, 'raw', '$id.events.json')).existsSync(),
          isTrue,
        );
        expect(File(p.join(c.dir, 'frames', '$id.csv')).existsSync(), isTrue);
      },
    );

    test(
      'waitStable que estoura → sem-pagina-estavel e a célula pede mais uma',
      () async {
        c = TestCampaign([reader('a')]);
        var n = 0;
        c.device.roiHashOf = (_) {
          // O aquecimento (2 capturas) estabiliza; a espera medida da 1ª
          // execução, não.
          n++;
          return n > 2 && n <= 2 + 61 ? 'h$n' : 'h';
        };
        await c.run(
          Scenario.a,
          readers: {'a'},
          books: {'small'},
          repetitions: 2,
        );
        final rs = c.runs;
        expect(runIds(rs, (_) => true), hasLength(3));
        expect(runIds(rs, (r) => r.valid), hasLength(2));
        expect(rs.where((r) => !r.valid).map((r) => r.invalidReason), [
          'sem-pagina-estavel',
        ]);
      },
    );

    test(
      'portão fechado por mais de 10 min → código 3, runs.csv intacto',
      () async {
        c = TestCampaign([reader('a')]);
        c.device.thermalsOf = () => const ThermalReading(
          cpuC: 45,
          battC: 30,
          thermalStatus: 0,
          scalingMaxFreqKhz: 2002000,
          cpuinfoMaxFreqKhz: 2002000,
        );
        await expectLater(
          c.run(Scenario.a, readers: {'a'}, books: {'small'}),
          throwsA(
            isA<SessionPaused>()
                .having((e) => e.exitCode, 'exitCode', 3)
                .having((e) => '$e', 'mensagem', contains('sessão pausada')),
          ),
        );
        expect(c.runsFile.existsSync(), isFalse);
      },
    );

    test('bateria < 80% pausa a sessão usb; a wifi só avisa', () async {
      c = TestCampaign([reader('a')]);
      c.device.batteryOf = () =>
          const Battery(levelPct: 55, tempC: 30, plugged: ['usb']);
      await expectLater(
        c.run(Scenario.a, readers: {'a'}, books: {'small'}, repetitions: 1),
        throwsA(
          isA<SessionPaused>().having(
            (e) => e.reason,
            'motivo',
            'bateria 55% < 80%',
          ),
        ),
      );
      expect(c.runsFile.existsSync(), isFalse);
      c.dispose();
      c = TestCampaign([reader('a')], sessionKind: 'wifi');
      c.device.batteryOf = () =>
          const Battery(levelPct: 55, tempC: 30, plugged: ['usb']);
      await c.run(Scenario.a, readers: {'a'}, books: {'small'}, repetitions: 1);
      expect(runIds(c.runs, (r) => r.valid), hasLength(1));
      expect(c.said, contains(startsWith('aviso: bateria 55%')));
    });

    test('sem resume com runs.csv existente → StateError', () async {
      c = TestCampaign([reader('a')]);
      await c.run(Scenario.a, readers: {'a'}, books: {'small'}, repetitions: 1);
      final before = c.runsFile.readAsStringSync();
      await expectLater(
        c.run(Scenario.a, readers: {'a'}, books: {'small'}, repetitions: 2),
        throwsStateError,
      );
      expect(c.runsFile.readAsStringSync(), before);
    });

    test('retomada: 5 rodadas, depois resume → 10 válidas, sem run_id '
        'repetido, rodadas 6..10', () async {
      c = TestCampaign([reader('a'), reader('b')]);
      await c.run(Scenario.a, books: {'small'}, repetitions: 5);
      await c.run(Scenario.a, books: {'small'}, resume: true);
      final rs = c.runs;
      for (final h in ['a', 'b', 'baseline']) {
        expect(
          runIds(rs, (r) => r.valid && r.reader == h),
          hasLength(10),
          reason: h,
        );
      }
      final ids = [
        for (final r in rs)
          if (r.metric == 'pss-after-open') r.runId,
      ];
      expect(ids.toSet(), hasLength(ids.length));
      expect({for (final r in rs) r.round}, {for (var i = 1; i <= 10; i++) i});
    });
  });

  test('retomar o d continua na rodada dele (d parado na 2, a na 5)', () async {
    c = TestCampaign([reader('a'), reader('b')]);
    await c.run(Scenario.a, books: {'small'}, repetitions: 5);
    await c.run(Scenario.d, repetitions: 2);
    await c.run(Scenario.d, resume: true, repetitions: 3);
    final d = c.runs.where((r) => r.scenario == Scenario.d).toList();
    expect({for (final r in d) r.round}, {1, 2, 3});
    expect(runIds(d, (r) => r.round == 3), {'d-a-large-1-3', 'd-b-large-1-3'});
    // Nenhum run_id repetido: 3 execuções por leitor, uma linha de PSS cada.
    final pssIds = [
      for (final r in d)
        if (r.metric == 'pss-after-turns') r.runId,
    ];
    expect(pssIds, hasLength(6));
    expect(pssIds.toSet(), hasLength(6));
    expect(
      {for (final r in d) r.metric},
      containsAll([
        'dropped-per-gesture',
        'dropped-rate',
        'turn-response',
        'cpu-ms-sequence',
        'cpu-ms-per-gesture',
        'pss-after-turns',
        'frame-interval-p99',
      ]),
    );
    expect(d.every((r) => r.valid), isTrue);
    final rate = d.firstWhere((r) => r.metric == 'dropped-rate');
    // 1 perdido em 13 esperados por gesto.
    expect(rate.value, closeTo(100 / 13, 1e-9));
  });

  test('e-video: só scroll-* e leitor enabled: false nunca entra', () async {
    c = TestCampaign([
      reader('a'),
      reader('b', paginated: false),
      reader('x', enabled: false),
    ]);
    await c.run(Scenario.eVideo, repetitions: 2);
    final rs = c.runs;
    expect(rs, isNotEmpty);
    expect(rs.every((r) => r.scenario == Scenario.eVideo), isTrue);
    expect(rs.every((r) => r.valid), isTrue);
    final metrics = {for (final r in rs) r.metric};
    expect(
      metrics,
      containsAll(['scroll-response', 'scroll-settle', 'scroll-px']),
    );
    expect(metrics.where((m) => m.startsWith('turn-')), isEmpty);
    expect(rs.where((r) => r.reader == 'x'), isEmpty);
    expect(c.device.log.where((l) => l.contains('galleybench.x')), isEmpty);
    // Rolagem: modo scroll e swipe vertical.
    expect(
      c.device.log.where((l) => l.contains('gestures.sh')).first,
      contains('gestures.sh scroll '),
    );
    expect(c.device.log.any((l) => l.contains('--es mode scroll')), isTrue);
  });

  test(
    'c: turn-response e turn-settle; portão depois da navegação (M12)',
    () async {
      c = TestCampaign([reader('a')]);
      await c.run(Scenario.c, repetitions: 1);
      final rs = c.runs;
      expect(
        {for (final r in rs) r.metric},
        containsAll([
          'turn-response',
          'turn-settle',
          'video-dropped-per-gesture',
        ]),
      );
      final log = c.device.log;
      final nav = log.indexWhere((l) => l.contains('nav.log'));
      final gate = log.indexOf('thermals');
      final rec = log.indexWhere((l) => l.startsWith('screenrecord'));
      expect(nav, greaterThanOrEqualTo(0));
      expect(gate, greaterThan(nav));
      expect(rec, greaterThan(gate));
      final d = _detail(c, rs.first.runId);
      expect(d.gestures, hasLength(5));
      // Uma espera estável antes de cada gesto.
      expect(d.extra['stableWaitLog'], hasLength(greaterThanOrEqualTo(5)));
    },
  );

  group('vídeo em segmentos (C1)', () {
    test('sequência que pede 3 segmentos: costurada e válida', () async {
      c = TestCampaign([reader('a')]);
      // Troca de segmento depois de 75 − 60 − 10 = 5 s: a cada ~2 gestos.
      await c.run(Scenario.c, repetitions: 1, maxSegmentS: 75);
      final id = runIds(c.runs, (_) => true).single;
      expect(c.runs.every((r) => r.valid), isTrue);
      final starts = [
        for (final l in c.device.log)
          if (l.startsWith('screenrecord ')) l,
      ];
      expect(starts.length, greaterThanOrEqualTo(2));
      expect(starts, everyElement(contains('--time-limit 75 ')));
      final d = _detail(c, id);
      expect(d.extra['videoSegments'], starts.length);
      expect(d.gestures, hasLength(5));
      for (var k = 0; k < starts.length; k++) {
        expect(File(p.join(c.dir, 'raw', '$id-s$k.mp4')).existsSync(), isTrue);
      }
      // Cada troca fica entre gestos: record-<k> depois do gesto anterior e
      // antes da espera do seguinte.
      final names = eventNames(d.events);
      expect(
        names.where((n) => n.startsWith('record-')),
        hasLength(starts.length),
      );
    });

    test('screenrecord que parou sozinho → video-cortado', () async {
      c = TestCampaign([reader('a')]);
      c.device.screenrecordDied.add('c-a-large-1-1-s0');
      await c.run(Scenario.c, repetitions: 1);
      expect(
        c.runs.where((r) => r.runId == 'c-a-large-1-1').single.invalidReason,
        'video-cortado',
      );
    });
  });

  test('1ª captura depois do gesto só após max(animationMs + quietude, 2 s) '
      '(I3); capturas na linha do tempo', () async {
    c = TestCampaign([reader('a')]);
    // animationMs 2.500 → 2.800 ms; o padrão do fixture (200) dá 2.000.
    final books =
        ((c.cal.json['readers']! as Map)['a']! as Map)['books']! as Map;
    (books['large']! as Map)['animationMs'] = 2500.0;
    await c.run(Scenario.c, repetitions: 1);
    expect(
      c.clock.delays.where((x) => x == const Duration(milliseconds: 2800)),
      hasLength(greaterThanOrEqualTo(5)),
    );
    final d = _detail(c, runIds(c.runs, (_) => true).single);
    expect(eventNames(d.events).where((n) => n == 'capture'), isNotEmpty);
  });

  test('d: janela do Perfetto vai até o DOWN do gesto seguinte (I1)', () async {
    c = TestCampaign([reader('a')]);
    await c.run(Scenario.d, repetitions: 1);
    final id = runIds(c.runs, (_) => true).single;
    expect(c.runs.every((r) => r.valid), isTrue);
    final d = _detail(c, id);
    final w = (d.extra['windowMs']! as List).cast<num>();
    final downs = [
      for (final e in d.events)
        if (e.name.startsWith('gesture-')) e.deviceNs,
    ];
    // O DOWN injetado vem 60 ms depois de cada `gesture-<i>`: a janela é a
    // distância entre os gestos, muito além do roteiro + animação.
    for (var i = 0; i + 1 < downs.length; i++) {
      expect(w[i], closeTo((downs[i + 1] - downs[i]) / 1e6, 1e-6));
      expect(w[i], greaterThan(2000));
    }
  });

  test('célula que sempre falha: para em maxAttemptsPerCell e vira falhou '
      '(I2)', () async {
    c = TestCampaign([reader('a')]);
    var n = 0;
    // Pid diferente a cada leitura: toda execução é pid-mudou.
    c.device.pidOf = (_) => 100 + n++;
    await c.run(
      Scenario.a,
      readers: {'a'},
      books: {'small'},
      repetitions: 2,
      maxAttemptsPerCell: 3,
    );
    expect(runIds(c.runs, (_) => true), hasLength(3));
    expect(c.said, contains(contains('falhou com 0 de 2 válidas em 3')));
    final failed = jsonDecode(
      File(p.join(c.dir, 'failed_cells.json')).readAsStringSync(),
    ) as List;
    expect((failed.single as Map)['reasons'], {'pid-mudou': 3});
    // O analyze não manda completar com `run --resume` uma célula falhou.
    final out = await analyzeCampaign(
      campaignDir: c.dir,
      cfg: c.cfg,
      calibrationPath: c.calibrationPath,
      media: c.media,
      repetitions: 2,
      maxAttemptsPerCell: 3,
    );
    expect(out.exitCode, 4);
    expect(out.shortCells.single, contains('falhou'));
    expect(out.shortCells.single, isNot(contains('--resume')));
    // O padrão vem do campaign.yaml: 2 × repetições.
    expect(c.cfg.thresholds.maxAttemptsPerCell, 20);
  });

  test('trace sem eventos de entrada → sem-toque-no-trace', () async {
    c = TestCampaign([reader('a')]);
    c.media.noInput.add('c-a-large-1-1');
    await c.run(Scenario.c, repetitions: 1);
    expect(
      c.runs.where((r) => r.runId == 'c-a-large-1-1').single.invalidReason,
      'sem-toque-no-trace',
    );
  });

  group('analyze', () {
    test(
      'reanálise invalida 1 de 10 → sai 4, lista a célula, 9 válidas',
      () async {
        c = TestCampaign([reader('a'), reader('b')]);
        await c.run(Scenario.a, readers: {'a', 'b'}, books: {'small'});
        final victim = runIds(c.runs, (r) => r.reader == 'b').first;
        c.media.noWinscope.add(victim);
        final out = await analyzeCampaign(
          campaignDir: c.dir,
          cfg: c.cfg,
          calibrationPath: c.calibrationPath,
          media: c.media,
        );
        expect(out.exitCode, 4);
        expect(out.shortCells, [
          'a/b/small: 9 de 10 válidas (complete com '
              '`run --scenario a --resume`)',
        ]);
        final rs = c.runs;
        expect(runIds(rs, (r) => r.valid && r.reader == 'b'), hasLength(9));
        expect(runIds(rs, (r) => r.valid && r.reader == 'a'), hasLength(10));
        expect(
          rs.where((r) => r.runId == victim).single.invalidReason,
          'sem-trilha-winscope',
        );
      },
    );

    test('iouStable mudado depois do congelamento → 2; com --reason → '
        'reanalisa os 2 leitores e grava o motivo', () async {
      c = TestCampaign([reader('a'), reader('b')]);
      await c.run(
        Scenario.a,
        readers: {'a', 'b'},
        books: {'small'},
        repetitions: 2,
      );
      final infoPath = p.join(c.dir, 'campaign.json');
      final info = CampaignInfo.load(infoPath);
      info.frozen = FrozenInputs(
        commit: 'abc',
        campaignYamlSha256: 'x',
        calibrationSha256: _sha(c.calibrationPath),
        thresholdsSha256: c.cfg.thresholdsSha256(),
      );
      info.save(infoPath);
      final changed = CampaignConfig.parse(
        testYaml([reader('a'), reader('b')], iouStable: 0.95),
      );
      final before = c.runsFile.readAsStringSync();
      final refused = await analyzeCampaign(
        campaignDir: c.dir,
        cfg: changed,
        calibrationPath: c.calibrationPath,
        media: c.media,
      );
      expect(refused.exitCode, 2);
      expect(c.runsFile.readAsStringSync(), before);
      c.media.videos.clear();
      final ok = await analyzeCampaign(
        campaignDir: c.dir,
        cfg: changed,
        calibrationPath: c.calibrationPath,
        media: c.media,
        reason: 'x',
        repetitions: 2,
      );
      expect(ok.exitCode, 0);
      final read = {
        for (final v in c.media.videos) v.split('/').last.split('-')[1],
      };
      expect(read, {'a', 'b'});
      final after = CampaignInfo.load(infoPath);
      expect(after.thresholdOverrides.single.reason, 'x');
      expect(
        after.thresholdOverrides.single.thresholdsSha256,
        changed.thresholdsSha256(),
      );
    });
  });
}

RunDetail _detail(TestCampaign c, String id) => RunDetail.fromJson(
  (jsonDecode(
    File(p.join(c.dir, 'runs', '$id.json')).readAsStringSync(),
  ) as Map).cast<String, Object?>(),
);

String _sha(String path) =>
    sha256.convert(File(path).readAsBytesSync()).toString();
