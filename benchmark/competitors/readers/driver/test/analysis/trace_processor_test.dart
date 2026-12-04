import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:galley_bench_readers/src/analysis/cpu.dart';
import 'package:galley_bench_readers/src/analysis/presentations.dart';
import 'package:galley_bench_readers/src/analysis/trace_processor.dart';
import 'package:galley_bench_readers/src/build/build_host.dart' show runProcess;
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/frames.dart' show thresholds;
import '../support/perfetto_trace.dart';

String sha(List<int> b) => sha256.convert(b).toString();

void main() {
  group('parseQueryCsv', () {
    test('aspas sem escape, vírgula dentro do texto e [NULL]', () {
      const csv =
          '"ts","name","n","f"\n'
          '1000,"a, "b"","[NULL]",1.500000\n'
          '2000,"c","x",2\n';
      final rows = parseQueryCsv(csv);
      expect(rows, [
        {'ts': '1000', 'name': 'a, "b"', 'n': null, 'f': '1.500000'},
        {'ts': '2000', 'name': 'c', 'n': 'x', 'f': '2'},
      ]);
    });

    test('só o cabeçalho → lista vazia; texto vazio → FormatException', () {
      expect(parseQueryCsv('"ts"\n'), isEmpty);
      expect(() => parseQueryCsv(''), throwsFormatException);
    });

    test('linha com nº de campos errado → FormatException', () {
      expect(() => parseQueryCsv('"a","b"\n1\n'), throwsFormatException);
    });
  });

  group('renderSql', () {
    test('texto escapado, inteiros e listas', () {
      expect(
        renderSql(
          r"SELECT * FROM t WHERE n = $pkg AND ts > $startNs "
          r"AND pid IN ($pids) AND re = '[0-9]+$'",
          {
            'pkg': "a.b'c",
            'startNs': 12,
            'pids': [3, 4],
          },
        ),
        "SELECT * FROM t WHERE n = 'a.b''c' AND ts > 12 "
        "AND pid IN (3, 4) AND re = '[0-9]+\$'",
      );
      expect(renderSql(r'IN ($pids)', {'pids': <int>[]}), 'IN (-1)');
    });

    test('parâmetro ausente → ArgumentError', () {
      expect(() => renderSql(r'SELECT $pkg', {}), throwsArgumentError);
    });

    test(r'$nome em linha de comentário não exige valor', () {
      expect(
        renderSql('-- usa \$naoExiste\nSELECT \$pkg', {'pkg': 'a'}),
        "SELECT 'a'",
      );
    });

    test('os SQL do harness existem e só usam parâmetros conhecidos', () {
      for (final name in perfettoSqlFiles) {
        final sql = loadPerfettoSql(name);
        expect(
          () => renderSql(sql, {
            'pkg': 'online.eduardoalves.galleybench.galley',
            'pids': [1],
            'startNs': 0,
            'endNs': 1,
            'txEdge': -1,
            'txMinGapNs': 8335000,
          }),
          returnsNormally,
          reason: name,
        );
      }
    });
  });

  group('query', () {
    test('chama o subcomando query em CSV, sem modo agente', () async {
      final calls = <List<String>>[];
      String? sent;
      const sql = '-- comentário\nSELECT 1';
      final out = await query(
        File('/x/tp'),
        File('/t/trace.pftrace'),
        sql,
        run: (exe, args, {workingDirectory}) async {
          calls.add([exe, ...args]);
          sent = File(args[args.indexOf('-f') + 1]).readAsStringSync();
          return ProcessResult(1, 0, '"x"\n1\n', '');
        },
      );
      expect(out, '"x"\n1\n');
      final args = calls.single;
      expect(args.take(6), [
        '/x/tp',
        'query',
        '--quiet',
        '--no-agent',
        '--format',
        'csv',
      ]);
      expect(args[6], '-f');
      expect(args.last, '/t/trace.pftrace');
      // SQL por arquivo: um `--` no começo não vira opção.
      expect(sent, sql);
      expect(File(args[7]).existsSync(), false);
    });

    test('saída ≠ 0 → StateError com o stderr', () {
      expect(
        query(
          File('/x/tp'),
          File('/t/trace.pftrace'),
          'SELECT',
          run: (exe, args, {workingDirectory}) async =>
              ProcessResult(1, 1, '', 'erro de sintaxe'),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('erro de sintaxe'),
          ),
        ),
      );
    });
  });

  group('ensureTraceProcessor', () {
    late Directory tmp;
    late Directory cache;
    late HttpServer server;
    late Uint8List zip;
    var hits = 0;
    final binary = utf8.encode('#!/bin/sh\necho falso\n');

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('tp_test');
      cache = Directory(p.join(tmp.path, '.tools'));
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('linux-amd64/LICENSE', utf8.encode('x')))
        ..addFile(
          ArchiveFile.bytes('linux-amd64/trace_processor_shell', binary),
        );
      zip = ZipEncoder().encodeBytes(archive);
      hits = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        hits++;
        req.response
          ..add(zip)
          ..close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      tmp.deleteSync(recursive: true);
    });

    ToolsSpec spec({String? zipSha, String? binSha, String? url}) => ToolsSpec(
      traceProcessorVersion: 'v0.1',
      traceProcessorUrl:
          url ?? 'http://127.0.0.1:${server.port}/linux-amd64.zip',
      traceProcessorZipSha256: zipSha ?? sha(zip),
      traceProcessorSha256: binSha ?? sha(binary),
    );

    List<String> cached() => cache.existsSync()
        ? [for (final f in cache.listSync()) p.basename(f.path)]
        : const [];

    test(
      'baixa, confere, extrai e marca executável; depois usa o cache',
      () async {
        final f = await ensureTraceProcessor(spec(), cache);
        expect(p.basename(f.path), 'trace_processor_shell-v0.1');
        expect(sha(f.readAsBytesSync()), sha(binary));
        expect(f.statSync().mode & 0x40, isNonZero); // u+x
        expect(hits, 1);
        await ensureTraceProcessor(spec(), cache);
        expect(hits, 1);
        expect(cached(), ['trace_processor_shell-v0.1']);
      },
    );

    test('origem file:// também serve', () async {
      final local = File(p.join(tmp.path, 'linux-amd64.zip'))
        ..writeAsBytesSync(zip);
      final f = await ensureTraceProcessor(
        spec(url: local.uri.toString()),
        cache,
      );
      expect(f.existsSync(), true);
      expect(hits, 0);
    });

    test('sha256 do zip errado → StateError e cache vazio', () async {
      await expectLater(
        ensureTraceProcessor(spec(zipSha: '0' * 64), cache),
        throwsStateError,
      );
      expect(cached(), isEmpty);
    });

    test('sha256 do binário errado → StateError e cache vazio', () async {
      await expectLater(
        ensureTraceProcessor(spec(binSha: '0' * 64), cache),
        throwsStateError,
      );
      expect(cached(), isEmpty);
    });

    test('binário adulterado e download falho → cache vazio', () async {
      cache.createSync(recursive: true);
      File(p.join(cache.path, 'trace_processor_shell-v0.1'))
          .writeAsStringSync('adulterado');
      await expectLater(
        ensureTraceProcessor(spec(zipSha: '0' * 64), cache),
        throwsStateError,
      );
      expect(cached(), isEmpty);
    });

    test('binário em cache adulterado → baixa de novo', () async {
      cache.createSync(recursive: true);
      File(p.join(cache.path, 'trace_processor_shell-v0.1'))
          .writeAsStringSync('adulterado');
      final f = await ensureTraceProcessor(spec(), cache);
      expect(sha(f.readAsBytesSync()), sha(binary));
      expect(hits, 1);
    });

    test('tools sem preencher → StateError', () {
      expect(
        ensureTraceProcessor(
          const ToolsSpec(
            traceProcessorVersion: '',
            traceProcessorUrl: '',
            traceProcessorZipSha256: '',
            traceProcessorSha256: '',
          ),
          cache,
        ),
        throwsStateError,
      );
    });
  });

  group('trace_processor_shell de verdade', tags: ['tools'], () {
    File? tp;
    late Directory tmp;
    late File trace;

    const pkg = 'online.eduardoalves.galleybench.galley';
    const sv = 'SurfaceView[$pkg/$pkg.MainActivity]#12(BLAST Consumer)12';
    const win = '$pkg/$pkg.MainActivity#10';
    const other = 'com.android.systemui/StatusBar#3';
    const appPid = 300;
    const ms = 1000000;

    setUpAll(() async {
      final root = readersRoot();
      final config = CampaignConfig.load(campaignYamlPath());
      try {
        tp = await ensureTraceProcessor(
          config.tools,
          Directory(p.join(root.path, '.tools')),
        );
      } on IOException catch (e) {
        // Sem rede e sem o binário no cache: os testes abaixo pulam.
        printOnFailure('sem trace_processor_shell: $e');
      }
      tmp = Directory.systemTemp.createTempSync('tp_real');
      final b = TraceBuilder()
        ..clockSnapshot(1 * ms, 1764800000000000000)
        ..process(
          1 * ms,
          appPid,
          pkg,
          threads: [(appPid, 'ui'), (301, '1.raster')],
        )
        ..process(1 * ms, 400, '/system/bin/surfaceflinger')
        ..process(1 * ms, 500, 'com.android.systemui');
      // 7 quadros a 60 Hz na SurfaceView, um deles descartado; 1 na janela;
      // 1 de outro app.
      for (var i = 0; i < 7; i++) {
        final present = 1000 * ms + (i * 16.67 * ms).round();
        b.surfaceFrame(
          pid: appPid,
          layer: sv,
          startNs: present - 12 * ms,
          presentNs: present,
          presentType: i == 3 ? 4 : 1,
          jankType: i == 3 ? 1024 : 1,
        );
      }
      b
        ..surfaceFrame(
          pid: appPid,
          layer: win,
          startNs: 1005 * ms,
          presentNs: 1020 * ms,
        )
        ..surfaceFrame(
          pid: 500,
          layer: other,
          startNs: 1005 * ms,
          presentNs: 1021 * ms,
        )
        ..ftrace(0, [
          cpuFrequency(900 * ms, cpu: 0, khz: 546000),
          printEvent(950 * ms, appPid, 'B|$appPid|gesture-0'),
          printEvent(951 * ms, appPid, 'E|$appPid'),
          schedSwitch(960 * ms, prevPid: 0, nextPid: appPid),
          printEvent(
            980 * ms,
            appPid,
            'B|$appPid|deliverInputEvent src=0x1002 eventTimeNano=1 id=0x1',
          ),
          printEvent(981 * ms, appPid, 'E|$appPid'),
          printEvent(990 * ms, 400, 'C|400|BufferTX - $sv|1'),
          printEvent(1000 * ms, 400, 'C|400|BufferTX - $sv|0'),
          cpuFrequency(1000 * ms, cpu: 0, khz: 2002000),
          // Dois buffers entregues e travados a 3 ms um do outro (mesmo
          // commit): contam como uma apresentação só.
          printEvent(1005 * ms, 400, 'C|400|BufferTX - $sv|1'),
          printEvent(1006 * ms, 400, 'C|400|BufferTX - $sv|2'),
          printEvent(1016 * ms, 400, 'C|400|BufferTX - $sv|1'),
          printEvent(1019 * ms, 400, 'C|400|BufferTX - $sv|0'),
          schedSwitch(1040 * ms, prevPid: appPid, nextPid: 0),
          printEvent(1050 * ms, 400, 'C|400|BufferTX - $other|1'),
          printEvent(1060 * ms, 400, 'C|400|BufferTX - $other|0'),
        ]);
      trace = File(p.join(tmp.path, 'mini.pftrace'))
        ..writeAsBytesSync(b.toBytes());
    });

    tearDownAll(() => tmp.deleteSync(recursive: true));

    // Só chamado depois de cada teste conferir `tp != null`.
    Future<String> run(String name, [Map<String, Object> extra = const {}]) {
      return query(
        tp!,
        trace,
        renderSql(loadPerfettoSql(name), {'pkg': pkg, ...extra}),
        run: runProcess,
      );
    }

    test('--version da versão fixada', () async {
      if (tp == null) return markTestSkipped('sem trace_processor_shell');
      final r = await Process.run(tp!.path, ['--version']);
      expect(r.stdout, contains('v59.1'));
    });

    test('layers.sql: ts + dur, sem Dropped Frame, só o pacote', () async {
      if (tp == null) return markTestSkipped('sem trace_processor_shell');
      final ps = parsePresentations(
        await run('layers.sql'),
        source: JankSource.frameTimeline,
      );
      final svTs = [
        for (var i = 0; i < 7; i++)
          if (i != 3) 1000 * ms + (i * 16.67 * ms).round(),
      ];
      expect(
        ps.where((x) => x.layer == sv).map((x) => x.presentTsNs).toList(),
        svTs,
      );
      expect(ps.where((x) => x.layer == win).single.presentTsNs, 1020 * ms);
      expect(ps.any((x) => x.layer == other), false);
      expect(ps.first.jankType, 'None');
      final g = analyzeGesture(
        ps,
        inputTsNs: 980 * ms,
        windowEndNs: 1200 * ms,
        t: thresholds,
      );
      expect(g.contentLayer, sv);
      expect(g.presented, 6);
      expect(g.dropped, 1); // 33,3 ms onde estava o quadro descartado
    });

    Future<List<Presentation>> bufferTx(BufferTxEdge edge) async =>
        parsePresentations(
          await query(
            tp!,
            trace,
            presentationSql(
              JankSource.bufferTx,
              pkg: pkg,
              t: thresholds,
              edge: edge,
            ),
            run: runProcess,
          ),
          source: JankSource.bufferTx,
        );

    test(
      'buffer_tx.sql: cada descida, duplicadas a < meio vsync juntas',
      () async {
        if (tp == null) return markTestSkipped('sem trace_processor_shell');
        expect(bufferTxEdge, BufferTxEdge.decrement);
        final ps = await bufferTx(bufferTxEdge);
        expect(ps.map((x) => (x.presentTsNs, x.layer)), [
          (1000 * ms, sv),
          (1016 * ms, sv),
        ]);
      },
    );

    test('buffer_tx.sql com a borda de subida (I3)', () async {
      if (tp == null) return markTestSkipped('sem trace_processor_shell');
      final ps = await bufferTx(BufferTxEdge.increment);
      // A 1ª amostra (990 ms) não tem valor anterior e não conta; 1005 e
      // 1006 ms (1 ms) viram uma.
      expect(ps.map((x) => x.presentTsNs), [1005 * ms]);
    });

    test('markers.sql e input.sql', () async {
      if (tp == null) return markTestSkipped('sem trace_processor_shell');
      final ms0 = parseMarkers(await run('markers.sql'));
      expect(ms0.single.name, 'gesture-0');
      expect(ms0.single.tsNs, 950 * ms);
      expect(parseInputs(await run('input.sql')), [980 * ms]);
    });

    test('clock.sql: deslocamento REALTIME → trace', () async {
      if (tp == null) return markTestSkipped('sem trace_processor_shell');
      expect(
        realtimeToTraceOffsetNs(await run('clock.sql')),
        1 * ms - 1764800000000000000,
      );
    });

    test(
      'cpu.sql: CPU por pid na janela e residência por frequência',
      () async {
        if (tp == null) return markTestSkipped('sem trace_processor_shell');
        final csv = await run('cpu.sql', {
          'pids': <int>[],
          'startNs': 970 * ms,
          'endNs': 2000 * ms,
        });
        // O app roda de 960 a 1040 ms; a janela corta em 970.
        expect(parseCpuMs(csv), {appPid: 70.0});
        expect(parseFreqResidencyMs(csv), {546000: 30.0, 2002000: 40.0});
      },
    );
  });
}
