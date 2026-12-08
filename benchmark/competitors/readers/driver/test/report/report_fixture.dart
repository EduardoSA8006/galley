// Campanha sintética do relatório (Task 15): dados em memória (runs.csv e
// RunDetail) cobrindo todas as seções; `writeCampaign` grava a mesma campanha
// em disco para o teste do comando.

import 'dart:convert';
import 'dart:io';

import 'package:galley_bench_readers/src/analysis/gestures_video.dart';
import 'package:galley_bench_readers/src/analysis/presentations.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:galley_bench_readers/src/data/run_record.dart';
import 'package:galley_bench_readers/src/data/runs_csv.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:galley_bench_readers/src/run/calibration_file.dart';
import 'package:galley_bench_readers/src/run/run_detail.dart';
import 'package:path/path.dart' as p;

import '../support/campaign_fixture.dart';

const other = 'flutter_epub_viewer';

/// `campaign.yaml`: galley, [other], epub_view (só rolagem), cosmos_epub
/// (build falho), flutter_readium (desabilitado). O livro `ar` entra nas
/// viradas de vídeo.
String fixtureYaml() =>
    testYaml([
          reader('galley'),
          reader(other),
          reader('epub_view', paginated: false),
          reader('cosmos_epub', scroll: false, persists: true),
          reader('flutter_readium', enabled: false),
        ])
        .replaceFirst(
          '  - id: large\n    corpusId: pg-war-and-peace\n',
          '  - id: large\n    corpusId: pg-war-and-peace\n'
              '  - id: ar\n    corpusId: es-regime\n',
        )
        .replaceFirst(
          '  - id: $other\n',
          '  - id: $other\n    webviewRenderer: true\n'
              '    conditionDifferences:\n'
              '      - "fontScale não igualável: só aceita fontSize inteiro"\n',
        )
        .replaceFirst(
          '  - id: cosmos_epub\n',
          '  - id: cosmos_epub\n    notes:\n'
              '      - "transição de rota própria incluída no tempo"\n',
        )
        .replaceFirst(
          '  c: {books: [large], readers: paginated',
          '  c: {books: [large, ar], readers: paginated',
        );

CampaignConfig fixtureConfig() => CampaignConfig.parse(fixtureYaml());

/// `n` valores crescentes: `base`, `base + step`, ...
List<double> ramp(double base, [double step = 1, int n = 10]) => [
  for (var i = 0; i < n; i++) base + i * step,
];

List<double> flat(double v, [int n = 10]) => List.filled(n, v);

/// Acumula linhas do runs.csv.
final class RunsBuilder {
  final List<RunRecord> rows = [];
  int _clock = 0;

  /// Execuções válidas: a execução `i` recebe o `i`-ésimo valor de cada
  /// métrica de [metrics] (nome → (valores, unidade)).
  void valid(
    String reader,
    Scenario sc,
    String book,
    Map<String, (List<double>, String)> metrics, {
    int session = 1,
  }) {
    final n = metrics.values.first.$1.length;
    for (var i = 0; i < n; i++) {
      final id = runIdOf(reader, sc, book, i);
      final ts = DateTime.utc(2026, 12, 7).add(Duration(seconds: _clock++));
      for (final e in metrics.entries) {
        rows.add(
          RunRecord(
            session: session,
            round: i,
            orderPos: 1,
            reader: reader,
            readerVersion: '1.0',
            book: book,
            scenario: sc,
            metric: e.key,
            value: e.value.$1[i],
            unit: e.value.$2,
            runId: id,
            valid: true,
            invalidReason: null,
            cpuTempStart: null,
            cpuTempEnd: null,
            battTempStart: null,
            battLevel: null,
            charging: null,
            timestamp: ts,
          ),
        );
      }
    }
  }

  void invalid(
    String reader,
    Scenario sc,
    String book,
    String reason,
    int count, {
    int firstIndex = 100,
  }) {
    for (var i = 0; i < count; i++) {
      rows.add(
        RunRecord.invalid(
          session: 1,
          round: firstIndex + i,
          orderPos: 1,
          reader: reader,
          readerVersion: '1.0',
          book: book,
          scenario: sc,
          runId: '${runIdOf(reader, sc, book, firstIndex + i)}-inv',
          reason: reason,
          timestamp: DateTime.utc(2026, 12, 7).add(Duration(seconds: _clock++)),
        ),
      );
    }
  }
}

String runIdOf(String reader, Scenario sc, String book, int i) =>
    '${sc.cliName}-$reader-$book-$i';

const _thermal = ThermalReading(
  cpuC: 35,
  battC: 30,
  thermalStatus: 0,
  scalingMaxFreqKhz: 2002000,
  cpuinfoMaxFreqKhz: 2002000,
);

RunDetail detail(
  String reader,
  Scenario sc,
  String book,
  int i, {
  List<GestureTiming>? gestures,
  List<GestureJank>? jank,
  JankSource? jankSource,
  String? contentLayer,
  bool pmCleared = true,
  String responseSource = 'video',
  Map<String, Object?> extra = const {},
  String? invalidReason,
}) => RunDetail(
  runId: runIdOf(reader, sc, book, i),
  scenario: sc,
  reader: reader,
  book: book,
  events: const [],
  stableWaits: const [],
  gestures: gestures,
  jank: jank,
  responseSource: responseSource,
  jankSource: jankSource,
  contentLayer: contentLayer,
  pidsStart: const [1],
  pidsEnd: const [1],
  thermalStart: _thermal,
  thermalEnd: _thermal,
  pmCleared: pmCleared,
  invalidReason: invalidReason,
  extra: extra,
);

GestureTiming gesture(
  int index, {
  bool lost = false,
  bool contaminated = false,
  bool censored = false,
  bool capture = false,
  int dropped = 1,
}) => GestureTiming(
  index: index,
  downMs: 1000.0 * index,
  responseMs: lost ? null : 50,
  responseLost: lost,
  responseContaminated: contaminated,
  upMs: 1000.0 * index + 150,
  settleMs: lost ? null : 300,
  settleCensored: censored,
  videoDropped: lost ? null : dropped,
  windowEndMs: 1000.0 * index + 900,
  windowEndFromNextDown: true,
  captureDuringSettle: capture,
);

GestureJank jankGesture({int dropped = 0, String layer = 'SurfaceView[x]'}) =>
    GestureJank(
      dropped: dropped,
      intervalsMs: const [16.7],
      jankTypes: {if (dropped > 0) 'App Deadline Missed': dropped},
      contentLayer: layer,
      presented: 12,
      expected: 12,
      animationMs: 200,
      responseMs: 40,
    );

/// A campanha completa.
final class Fixture {
  Fixture({this.withDay2 = false, bool lowExpected = false}) {
    cfg = fixtureConfig();
    final rb = RunsBuilder();

    // A / small: galley, other (+2 inválidas), epub_view, baseline.
    Map<String, (List<double>, String)> open(
      double cold, {
      double warm = 80,
      double firstInk = 0,
    }) => {
      'open-cold-text-stable': (ramp(cold), 'ms'),
      'open-warm-text-stable': (ramp(warm), 'ms'),
      'open-warm-first-ink': (flat(firstInk), 'ms'),
      'pss-after-open': (ramp(cold * 1000, 100), 'kB'),
    };
    rb.valid('galley', Scenario.a, 'small', open(100));
    rb.valid(other, Scenario.a, 'small', {
      ...open(300),
      'open-warm-text-stable': (ramp(80), 'ms'),
      'open-warm-first-ink': (ramp(5), 'ms'),
    });
    rb.invalid(other, Scenario.a, 'small', 'sem-quadro-estavel: 2', 2);
    rb.valid('epub_view', Scenario.a, 'small', open(150));
    rb.valid(baselineHostId, Scenario.a, 'small', {
      'pss-after-open': (ramp(60000, 10), 'kB'),
    });
    // A / large.
    rb.valid('galley', Scenario.a, 'large', open(200));
    rb.valid(other, Scenario.a, 'large', open(400));
    rb.valid('epub_view', Scenario.a, 'large', open(300));

    // B / small: 30 inválidas por temperatura no `other` (30% x 0%).
    rb.valid('galley', Scenario.b, 'small', {'open-cpu-ms': (ramp(400), 'ms')});
    rb.valid(other, Scenario.b, 'small', {'open-cpu-ms': (ramp(900), 'ms')});
    rb.invalid(other, Scenario.b, 'small', 'temperatura: 41', 30);

    // C / large e ar (virada, vídeo).
    for (final sc in [Scenario.c]) {
      rb.valid('galley', sc, 'large', {
        'turn-response': (ramp(60), 'ms'),
        'turn-settle': (ramp(300, 2), 'ms'),
        'video-dropped-per-gesture': (flat(1), 'frames'),
      });
      rb.valid(other, sc, 'large', {
        'turn-response': (ramp(180), 'ms'),
        'turn-settle': (ramp(900, 5), 'ms'),
        'video-dropped-per-gesture': (flat(1), 'frames'),
      });
      rb.valid('galley', sc, 'ar', {'turn-response': (ramp(60), 'ms')});
      rb.valid(other, sc, 'ar', {'turn-response': (ramp(180, 1, 3), 'ms')});
      rb.invalid(other, sc, 'ar', 'sem-texto', 17);
    }
    // D / large (virada, Perfetto).
    Map<String, (List<double>, String)> perfetto(
      double rate,
      double perGesture,
      double response, {
      double expected = 12,
    }) => {
      'dropped-rate': (
        [for (var i = 0; i < 10; i++) rate + (rate == 0 ? 0 : i * 0.05)],
        'pp',
      ),
      'dropped-per-gesture': (flat(perGesture), 'frames'),
      'presented': (flat(10), 'frames'),
      'expected': (flat(expected), 'frames'),
      'animation-ms': (flat(200), 'ms'),
      'turn-response': (flat(response), 'ms'),
      'cpu-ms-sequence': (ramp(rate == 0 ? 500 : 1500), 'ms'),
      'pss-after-turns': (ramp(rate == 0 ? 95000 : 160000, 10), 'kB'),
    };
    rb.valid('galley', Scenario.d, 'large', perfetto(0, 0, 45));
    rb.valid(
      other,
      Scenario.d,
      'large',
      perfetto(5, 2, 190, expected: lowExpected ? 3 : 12),
    );
    // E / large.
    rb.valid('galley', Scenario.eVideo, 'large', {
      'scroll-response': (ramp(70), 'ms'),
      'scroll-settle': (ramp(400), 'ms'),
      'scroll-px': (flat(1200), 'px'),
    });
    rb.valid(other, Scenario.eVideo, 'large', {
      'scroll-response': (ramp(70), 'ms'),
      'scroll-settle': (ramp(400), 'ms'),
      'scroll-px': (flat(900), 'px'),
    });
    rb.valid('epub_view', Scenario.eVideo, 'large', {
      'scroll-response': (ramp(70), 'ms'),
      'scroll-px': (flat(1100), 'px'),
    });
    Map<String, (List<double>, String)> scroll(double perGesture) => {
      'dropped-per-gesture': (flat(perGesture), 'frames'),
      'expected': (flat(20), 'frames'),
    };
    rb.valid('galley', Scenario.ePerfetto, 'large', scroll(0));
    rb.valid(other, Scenario.ePerfetto, 'large', scroll(3));
    rb.valid('epub_view', Scenario.ePerfetto, 'large', scroll(1));

    // F: APK.
    for (final (host, dl, file) in [
      ('galley', 5000000, 6000000),
      (other, 9000000, 10000000),
      ('epub_view', 7000000, 8000000),
      (baselineHostId, 3000000, 4000000),
    ]) {
      rb.valid(host, Scenario.f, 'apk', {
        'apk-file-bytes': ([file.toDouble()], 'bytes'),
        'apk-download-bytes': ([dl.toDouble()], 'bytes'),
      });
    }
    runs = rb.rows;

    // Detalhes: C (vídeo) e D (Perfetto) de galley e other, large.
    for (var i = 0; i < 10; i++) {
      details.addAll({
        for (final d in [
          detail(
            'galley',
            Scenario.c,
            'large',
            i,
            gestures: [gesture(1), gesture(2), gesture(3)],
          ),
          detail(
            other,
            Scenario.c,
            'large',
            i,
            gestures: [
              gesture(1, lost: true),
              gesture(2, contaminated: true),
              gesture(3, censored: true, capture: false),
              gesture(4, capture: true),
            ],
            extra: {'settleLowerBound': true, 'settleCensoredFraction': 0.25},
          ),
          detail(
            'galley',
            Scenario.d,
            'large',
            i,
            jank: [jankGesture(), jankGesture()],
            jankSource: JankSource.frameTimeline,
            contentLayer: 'SurfaceView[galley]',
            responseSource: 'perfetto',
          ),
          detail(
            other,
            Scenario.d,
            'large',
            i,
            jank: [
              jankGesture(dropped: 4),
              jankGesture(dropped: 4),
              const GestureJank.lost(GestureLoss.noInput),
            ],
            jankSource: JankSource.bufferTx,
            contentLayer: 'SurfaceView[other]',
            responseSource: 'perfetto',
            extra: {
              'captureDuringAnimation': [1],
            },
          ),
        ])
          d.runId: d,
      });
    }

    // Execução inválida com gestos (para a contagem separada).
    details['inv'] = detail(
      other,
      Scenario.c,
      'ar',
      100,
      gestures: [gesture(1, lost: true), gesture(2, lost: true)],
      invalidReason: 'respostas-limpas-insuficientes: 0 de 2',
    );

    calibration = CalibrationFile({
      'readers': {
        'galley': {'jankSource': 'frameTimeline', 'fontScale': 1.0},
        other: {'jankSource': 'bufferTx', 'fontScale': 1.0},
      },
    });

    info = CampaignInfo(
      device: {'model': 'SM-A135M', 'android': '14'},
      toolchain: {
        'flutter': '3.50.1',
        'dart': '3.14.0',
        'agp': '9.1.1',
        'gradle': '9.3.1',
        'kotlin': '2.4.20',
        'compileSdk': 37,
      },
      seed: 20261204,
      thresholds: cfg.thresholdsJson(),
      readerVersions: {for (final r in cfg.readers) r.id: r.version},
      galleyCommit: 'abc1234',
      galleyTag: 'bench-v1',
      targetPlatform: 'android-arm',
      targetAbi: 'armeabi-v7a',
      sessions: [
        SessionInfo(
          n: 1,
          kind: 'usb',
          startedAt: DateTime.utc(2026, 12, 7, 12),
          rest: const RestBaseline(cpuC: 35, battC: 30),
          conditions: const {'fontScale': 1.0},
        ),
      ],
      buildFailures: [
        const BuildFailure(
          host: 'cosmos_epub',
          reason: 'Isar gerado incompatível',
          log: 'builds/cosmos_epub-default.log',
        ),
      ],
      frozen: FrozenInputs(
        commit: 'frz0001',
        campaignYamlSha256: 'y',
        calibrationSha256: 'c',
        thresholdsSha256: cfg.thresholdsSha256(),
      ),
      thresholdOverrides: [
        ThresholdOverride(
          reason: 'diffThreshold ajustado após a calibração',
          timestamp: DateTime.utc(2026, 12, 8),
          thresholdsSha256: cfg.thresholdsSha256(),
        ),
      ],
    );

    builds = {
      'epub_view': {
        'host': 'epub_view',
        'outOfTheBox': {
          'ok': false,
          'error': 'flutter_html: Method not found matches (html 0.15.7)',
        },
        'constraints': {
          'html': '>=0.15.5 <0.15.7',
          'reason': 'API privada removida no html 0.15.7',
        },
      },
      'flutter_readium': {
        'host': 'flutter_readium',
        'nativeDependencies': {'org.readium.kotlin-toolkit': '3.4.0'},
      },
      'cosmos_epub': {
        'host': 'cosmos_epub',
        'nativeDependencies': {'x.y': null},
        'constraints': {'isar_community': '3.3.2'},
      },
    };

    if (withDay2) {
      final rb2 = RunsBuilder();
      for (final (host, base) in [
        ('galley', 200.0),
        (other, 400.0),
        ('epub_view', 300.0),
      ]) {
        rb2.valid(host, Scenario.a, 'large', {
          'open-cold-text-stable': (
            [for (final x in ramp(base)) x * 1.2],
            'ms',
          ),
        });
      }
      day2Runs = rb2.rows;
      day2Info = CampaignInfo(
        device: {},
        toolchain: {},
        seed: 1,
        thresholds: cfg.thresholdsJson(),
        galleyCommit: 'abc1234',
        sessions: [
          SessionInfo(n: 1, kind: 'usb', startedAt: DateTime.utc(2026, 12, 9)),
        ],
      );
    }
  }

  final bool withDay2;
  late final CampaignConfig cfg;
  late final CampaignInfo info;
  late final List<RunRecord> runs;
  final Map<String, RunDetail> details = {};
  late final Map<String, Map<String, Object?>> builds;
  late final CalibrationFile calibration;
  CampaignInfo? day2Info;
  List<RunRecord>? day2Runs;

  /// Grava a campanha como o `report` espera: `<root>/campaign.yaml`,
  /// `<root>/builds/*.json` e `<root>/results/c1/{campaign.json,runs.csv,runs/}`.
  void writeTo(Directory root, {Directory? day2Dir}) {
    File(p.join(root.path, 'campaign.yaml')).writeAsStringSync(fixtureYaml());
    final dir = p.join(root.path, 'results', 'c1');
    info.save(p.join(dir, 'campaign.json'));
    appendRuns(File(p.join(dir, 'runs.csv')), runs);
    File(p.join(dir, 'calibration.json'))
        .writeAsStringSync(jsonEncode(calibration.json));
    Directory(p.join(dir, 'runs')).createSync(recursive: true);
    for (final d in details.values) {
      File(p.join(dir, 'runs', '${d.runId}.json'))
          .writeAsStringSync(jsonEncode(d.toJson()));
    }
    Directory(p.join(root.path, 'builds')).createSync(recursive: true);
    for (final e in builds.entries) {
      File(p.join(root.path, 'builds', '${e.key}.json'))
          .writeAsStringSync(jsonEncode(e.value));
    }
    final d2 = day2Dir;
    if (d2 != null && day2Info != null) {
      day2Info!.save(p.join(d2.path, 'campaign.json'));
      appendRuns(File(p.join(d2.path, 'runs.csv')), day2Runs!);
    }
  }
}
