// Campanha de teste do orquestrador: `campaign.yaml` mínimo, `campaign.json`
// com uma sessão aberta, `calibration.json` e um `FakeDevice` roteirizado.

import 'dart:io';

import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:galley_bench_readers/src/data/run_record.dart';
import 'package:galley_bench_readers/src/data/runs_csv.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:galley_bench_readers/src/device/thermal_gate.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:galley_bench_readers/src/run/calibration_file.dart';
import 'package:galley_bench_readers/src/run/runner.dart';
import 'package:path/path.dart' as p;

import 'fake_clock.dart';
import 'fake_device.dart';
import 'fake_media.dart';

/// Um leitor do `campaign.yaml` de teste.
typedef TestReader = ({
  String id,
  bool paginated,
  bool scroll,
  bool persists,
  bool enabled,
});

TestReader reader(
  String id, {
  bool paginated = true,
  bool scroll = true,
  bool persists = false,
  bool enabled = true,
}) => (
  id: id,
  paginated: paginated,
  scroll: scroll,
  persists: persists,
  enabled: enabled,
);

/// `campaign.yaml` de teste (os limiares do de verdade; 5 gestos por
/// sequência para os testes andarem rápido).
String testYaml(
  List<TestReader> readers, {
  int repetitions = 10,
  int gestures = 5,
  double iouStable = 0.90,
}) {
  final b = StringBuffer('targetPlatform: android-arm\nreaders:\n');
  for (final r in readers) {
    b
      ..writeln('  - id: ${r.id}')
      ..writeln('    version: "1.0"')
      ..writeln('    paginated: ${r.paginated}')
      ..writeln('    scroll: ${r.scroll}')
      ..writeln('    persistsPosition: ${r.persists}');
    if (!r.enabled) {
      b
        ..writeln('    enabled: false')
        ..writeln('    disabledReason: não compilou');
    }
  }
  b.write('''
books:
  - id: small
    corpusId: pg-frankenstein
  - id: large
    corpusId: pg-war-and-peace
scenarios:
  a: {books: [small, large], readers: all, withBaseline: true}
  b: {books: [small], readers: all, withBaseline: false}
  c: {books: [large], readers: paginated, withBaseline: false}
  d: {books: [large], readers: paginated, withBaseline: false}
  e-video: {books: [large], readers: scroll, withBaseline: false}
  e-perfetto: {books: [large], readers: scroll, withBaseline: false}
  f: {books: [], readers: all, withBaseline: true}
repetitions: $repetitions
thresholds:
  iouStable: $iouStable
  iouReference: 0.85
  inkFraction: 0.005
  stableHoldMs: 3000
  settleQuietMs: 300
  animationGapMs: 200
  vsyncMs: 16.67
  dropFactor: 1.5
  minAnimationFrames: 6
  touchBoxHalfPx: 40
  pressMs: 80
  stablePollMs: 1000
  stableMinFirstPollMs: 2000
  stableFirstPollFactor: 1.5
  stableTimeoutMs: 60000
  diffThreshold: 2.0
  inkChangeFraction: 0.001
  maxLostGestureFraction: 0.1
  droppedMarginPp: 1.0
gestures:
  turn: {distancePx: 720, durationMs: 150}
  scroll: {distancePx: 1200, durationMs: 200}
  cadenceMs: 1500
  gesturesPerSequence: $gestures
  bandHalfPx: 80
thermal:
  cpuDeltaC: 3
  battDeltaC: 2
  pollS: 15
  maxWaitS: 600
  minRestS: 30
  minBatteryPct: 80
stats:
  resamples: 10000
  seed: 20261204
  marginHi: 1.10
  marginLo: 0.91
  day2Rule: scale-by-deviation
tools:
  traceProcessorVersion: v59.1
  traceProcessorUrl: file:///nada
  traceProcessorZipSha256: x
  traceProcessorSha256: x
''');
  return b.toString();
}

Map<String, Object?> _rect(int l, int t, int w, int h) => {
  'left': l,
  'top': t,
  'width': w,
  'height': h,
};

Map<String, Object?> _geometry() => {
  'roi': _rect(20, 60, 500, 1000),
  'bars': [_rect(0, 0, 540, 35)],
  'band': _rect(0, 520, 540, 81),
  'touchBoxes': {
    'sync': _rect(250, 630, 41, 41),
    'button': _rect(250, 1055, 41, 41),
    'gestureStart': _rect(430, 540, 41, 41),
    'gestureEnd': _rect(70, 540, 41, 41),
  },
};

/// `calibration.json` de teste para [readers] × [books].
Map<String, Object?> testCalibration(
  List<String> readers,
  List<String> books,
) => {
  'videoScale': 0.5,
  'baseline': {
    'stableRoi': _rect(0, 70, 1080, 2296),
    'buttonPoint': {'x': 540, 'y': 2150},
    'geometry': _geometry(),
    'luminanceThreshold': 128,
  },
  'readers': {
    for (final r in readers)
      r: {
        'jankSource': 'frameTimeline',
        'books': {
          for (final b in books)
            b: {
              'geometry': _geometry(),
              'luminanceThreshold': 128,
              'turnsToFirstChapter': 2,
              'animationMs': 200.0,
            },
        },
      },
  },
};

/// Leitura térmica fria (portão aberto, teto intacto).
const ThermalReading coolReading = ThermalReading(
  cpuC: 35,
  battC: 30,
  thermalStatus: 0,
  scalingMaxFreqKhz: 2002000,
  cpuinfoMaxFreqKhz: 2002000,
);

final String _meminfo = File('test/fixtures/dumpsys/meminfo_android14.txt')
    .readAsStringSync();

/// Pid estável de cada pacote.
int pidOfPackage(String pkg) => 1000 + pkg.codeUnits.fold(0, (a, c) => a + c);

/// Campanha de teste montada num diretório temporário.
final class TestCampaign {
  TestCampaign(
    List<TestReader> readers, {
    int repetitions = 10,
    int gestures = 5,
    String sessionKind = 'usb',
  }) : root = Directory.systemTemp.createTempSync('runner_test') {
    yaml = testYaml(readers, repetitions: repetitions, gestures: gestures);
    cfg = CampaignConfig.parse(yaml);
    dir = p.join(root.path, 'results', 'c1');
    CampaignInfo(
      device: {'model': 'SM-A135M'},
      toolchain: {},
      seed: 1,
      thresholds: cfg.thresholdsJson(),
      sessions: [
        SessionInfo(
          n: 1,
          kind: sessionKind,
          startedAt: DateTime.utc(2026, 12, 7),
          rest: const RestBaseline(cpuC: 35, battC: 30),
          conditions: const {restScalingMaxFreqKey: 2002000},
        ),
      ],
    ).save(p.join(dir, 'campaign.json'));
    cal = CalibrationFile(
      testCalibration(
        [for (final r in readers) r.id],
        const ['small', 'large'],
      ),
    );
    cal.save(p.join(dir, 'calibration.json'));
    // As configurações de verdade (o driver deriva a duração delas).
    final perfetto = Directory(p.join(root.path, 'perfetto'))
      ..createSync(recursive: true);
    for (final f in Directory(
      p.join(readersRoot().path, 'perfetto'),
    ).listSync().whereType<File>()) {
      if (f.path.endsWith('.pbtxt')) {
        f.copySync(p.join(perfetto.path, p.basename(f.path)));
      }
    }
    device = FakeDevice(clock: clock)
      ..writePulledFiles = true
      ..shellFallback = ''
      ..pidOf = pidOfPackage
      ..meminfoOf = ((_) => _meminfo)
      ..appProcessesOf = ((pkg) => (
        ps:
            'USER PID PPID NAME\n'
            'u0_a100 ${pidOfPackage(pkg)} 1 $pkg\n',
        activityProcesses: '',
        services:
            '  * ServiceRecord{1 u0 com.outro/.S}\n'
            '    app=ProcessRecord{2 999:com.outro/u0a9}\n',
      ))
      ..thermalsOf = (() => coolReading)
      ..batteryOf = (() =>
          const Battery(levelPct: 90, tempC: 30, plugged: ['usb']))
      ..roiHashOf = ((_) => 'h')
      ..procStatOf = ((pid) => '$pid (app) S 1 2 3 4 5 6 7 8 9 10 100 50 0 0');
    device.shellReplies['sha256sum '] = (String c) =>
        '${c.contains('large') ? 'sha-large' : 'sha-small'}  x\n';
    device.shellReplies['test -d '] = 'ok\n';
  }

  final Directory root;
  late final String yaml;
  late final CampaignConfig cfg;
  late final String dir;
  late final CalibrationFile cal;
  final FakeClock clock = FakeClock(1000000000);
  late final FakeDevice device;
  final FakeMedia media = FakeMedia();
  final List<String> said = [];

  File get runsFile => File(p.join(dir, 'runs.csv'));
  List<RunRecord> get runs => readRuns(runsFile);
  String get calibrationPath => p.join(dir, 'calibration.json');

  Future<void> run(
    Scenario s, {
    bool resume = false,
    Set<String>? readers,
    Set<String>? books,
    int? repetitions,
    CampaignConfig? config,
    int maxSegmentS = 170,
    int? maxAttemptsPerCell,
  }) => runCampaign(
    device,
    config ?? cfg,
    scenario: s,
    campaign: 'c1',
    resume: resume,
    readers: readers,
    books: books,
    repetitions: repetitions,
    readersDir: root.path,
    campaignDir: dir,
    clock: clock,
    calibration: cal,
    media: media,
    bookSha256: const {'small': 'sha-small', 'large': 'sha-large'},
    booksDir: p.join(root.path, '.books'),
    say: said.add,
    maxSegmentS: maxSegmentS,
    maxAttemptsPerCell: maxAttemptsPerCell,
  );

  void dispose() => root.deleteSync(recursive: true);
}

/// `run_id` distintos de [rs] que satisfazem [where].
Set<String> runIds(List<RunRecord> rs, bool Function(RunRecord) where) => {
  for (final r in rs)
    if (where(r)) r.runId,
};
