import 'dart:io';

import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/data/run_record.dart';
import 'package:galley_bench_readers/src/data/runs_csv.dart';
import 'package:test/test.dart';

RunRecord rec({
  String runId = 'r1',
  Scenario scenario = Scenario.a,
  int round = 1,
  String metric = 'text-stable',
  double? value = 1.5,
  bool valid = true,
  String? reason,
  String reader = 'galley',
  String book = 'small',
}) => RunRecord(
  session: 1,
  round: round,
  orderPos: 0,
  reader: reader,
  readerVersion: 'workspace',
  book: book,
  scenario: scenario,
  metric: metric,
  value: value,
  unit: 'ms',
  runId: runId,
  valid: valid,
  invalidReason: reason,
  cpuTempStart: 30.5,
  cpuTempEnd: 31,
  battTempStart: 28,
  battLevel: 90,
  charging: false,
  timestamp: DateTime.utc(2026, 12, 4, 10),
);

void main() {
  late Directory tmp;
  late File file;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('runs_csv_test');
    file = File('${tmp.path}/runs.csv');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('appendRuns duas vezes: um cabeçalho, linhas na ordem', () {
    appendRuns(file, [rec(runId: 'r1'), rec(runId: 'r2')]);
    appendRuns(file, [rec(runId: 'r3')]);
    final lines = file.readAsLinesSync();
    expect(lines.where((l) => l.startsWith('session,')), hasLength(1));
    expect(lines, hasLength(4));
    expect(readRuns(file).map((r) => r.runId), ['r1', 'r2', 'r3']);
  });

  test(
    'ida e volta preserva value nulo e invalidReason com vírgula e aspas',
    () {
      final invalid = RunRecord.invalid(
        session: 2,
        round: 3,
        orderPos: 1,
        reader: 'cosmos_epub',
        readerVersion: '1.0.1',
        book: 'large',
        scenario: Scenario.eVideo,
        runId: 'r9',
        reason: 'texto não estabilizou, "timeout"\nem 60 s',
        timestamp: DateTime.utc(2026, 12, 5),
      );
      appendRuns(file, [rec(), invalid]);
      final back = readRuns(file);
      expect(back, hasLength(2));
      expect(back[0].value, 1.5);
      expect(back[0].charging, isFalse);
      expect(back[0].battLevel, 90);
      expect(back[1].metric, 'run');
      expect(back[1].value, isNull);
      expect(back[1].valid, isFalse);
      expect(back[1].invalidReason, invalid.invalidReason);
      expect(back[1].scenario, Scenario.eVideo);
      expect(back[1].cpuTempStart, isNull);
      expect(back[1].charging, isNull);
      expect(back[1].timestamp, DateTime.utc(2026, 12, 5));
    },
  );

  test('validRuns conta runId distintos válidos e ignora inválido', () {
    final rs = [
      for (final id in ['r1', 'r2'])
        for (final m in ['text-stable', 'first-ink', 'am-start-w'])
          rec(runId: id, metric: m),
      rec(runId: 'r3', metric: 'run', value: null, valid: false, reason: 'x'),
      rec(runId: 'r4', reader: 'epub_view'),
    ];
    expect(
      validRuns(rs, reader: 'galley', book: 'small', scenario: Scenario.a),
      2,
    );
  });

  test('lastRound é por cenário', () {
    final rs = [
      for (var r = 1; r <= 5; r++) rec(round: r, runId: 'a$r'),
      for (var r = 1; r <= 2; r++)
        rec(round: r, runId: 'd$r', scenario: Scenario.d),
    ];
    expect(lastRound(rs, Scenario.a), 5);
    expect(lastRound(rs, Scenario.d), 2);
    expect(lastRound(rs, Scenario.c), 0);
  });

  test('rewriteRuns encolhe o arquivo e deixa um cabeçalho', () {
    appendRuns(file, [for (var i = 1; i <= 5; i++) rec(runId: 'r$i')]);
    final three = readRuns(file).take(3).toList();
    rewriteRuns(file, three);
    expect(readRuns(file).map((r) => r.runId), ['r1', 'r2', 'r3']);
    expect(
      file.readAsLinesSync().where((l) => l.startsWith('session,')),
      hasLength(1),
    );
    expect(File('${file.path}.tmp').existsSync(), isFalse);
  });

  test('readRuns de arquivo inexistente devolve lista vazia', () {
    expect(readRuns(file), isEmpty);
  });
}
