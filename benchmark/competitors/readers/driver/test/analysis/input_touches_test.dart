import 'dart:io';

import 'package:galley_bench_readers/src/analysis/input_touches.dart';
import 'package:galley_bench_readers/src/analysis/presentations.dart';
import 'package:galley_bench_readers/src/analysis/screenrecord_meta.dart';
import 'package:galley_bench_readers/src/analysis/trace_processor.dart';
import 'package:galley_bench_readers/src/build/build_host.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const csv =
      'ts,kind\n'
      '1000,motion\n1060,queue\n1500,motion\n1600,motion\n'
      '9000,queue\n9100,queue\n'
      '20000,motion\n20040,motion\n';

  test('parseInjections lê ts e kind em ordem', () {
    final inj = parseInjections(csv);
    expect(inj, hasLength(8));
    expect(inj.first, (tsNs: 1000, kind: 'motion'));
    expect(() => parseInjections('a,b\n1,2\n'), throwsFormatException);
  });

  test('touchIn: primeiro movimento = DOWN, último = UP, só na janela', () {
    final inj = parseInjections(csv);
    expect(touchIn(inj, startBootNs: 900, endBootNs: 9000), (
      downNs: 1000,
      upNs: 1600,
    ));
    expect(touchIn(inj, startBootNs: 19000, endBootNs: 30000), (
      downNs: 20000,
      upNs: 20040,
    ));
    // Só a tecla (BACK: subidas do `iq`) na janela → sem toque.
    expect(touchIn(inj, startBootNs: 8000, endBootNs: 10000), isNull);
  });

  group('trace real só-input do A13 (5 toques no "Abrir")', tags: ['tools'], () {
    File? tp;
    const trace = 'test/fixtures/perfetto/input_only_taps.pftrace';

    setUpAll(() async {
      try {
        tp = await ensureTraceProcessor(
          CampaignConfig.load(campaignYamlPath()).tools,
          Directory(p.join(readersRoot().path, '.tools')),
        );
      } on IOException catch (e) {
        printOnFailure('sem trace_processor_shell: $e');
      }
    });

    Future<String> q(String sql) =>
        query(tp!, File(trace), sql, run: runProcess);

    test(
      'input_inject.sql: DOWN e UP de cada toque dentro do marcador',
      () async {
        if (tp == null) return markTestSkipped('sem trace_processor_shell');
        final inj = parseInjections(
          await q(loadPerfettoSql('input_inject.sql')),
        );
        final marks = [
          for (final r in parseQueryCsv(
            await q("SELECT ts FROM slice WHERE name GLOB 'tap-*' ORDER BY ts"),
          ))
            requireInt(r, 'ts'),
        ];
        expect(marks, hasLength(5));
        expect(inj.where((i) => i.kind == 'motion'), hasLength(10));
        for (var i = 0; i < marks.length; i++) {
          final end = i + 1 < marks.length
              ? marks[i + 1]
              : marks[i] + 2000000000;
          final t = touchIn(inj, startBootNs: marks[i], endBootNs: end)!;
          // A injeção vem 60–80 ms depois do marcador (o `cmd input` subindo);
          // DOWN → UP do `input tap` em 5–31 ms.
          expect((t.downNs - marks[i]) / 1e6, inInclusiveRange(55, 90));
          expect((t.upNs - t.downNs) / 1e6, inInclusiveRange(4, 35));
        }
        // As voltas (BACK) só sobem o `iq`.
        expect(
          inj.where((i) => i.kind == 'queue').length,
          greaterThan(inj.where((i) => i.kind == 'motion').length),
        );
      },
    );

    test(
      'o offset do clock_snapshot bate com o do MP4 da mesma sessão',
      () async {
        if (tp == null) return markTestSkipped('sem trace_processor_shell');
        final bootMinusReal = realtimeToTraceOffsetNs(
          await q(loadPerfettoSql('clock.sql')),
        );
        final meta = readScreenrecordMeta(
          'test/fixtures/screenrecord/baseline_taps.mp4',
        );
        // REALTIME − BOOTTIME do screenrecord × o do trace: < 10 µs.
        expect(
          (meta.realToBootOffsetNs + bootMinusReal).abs(),
          lessThan(10000),
        );
      },
    );
  });
}
