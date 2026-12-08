import 'dart:convert';

import 'package:galley_bench_readers/src/analysis/gestures_video.dart';
import 'package:galley_bench_readers/src/analysis/meminfo.dart';
import 'package:galley_bench_readers/src/analysis/presentations.dart';
import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/device/device.dart';
import 'package:galley_bench_readers/src/device/stable_wait.dart';
import 'package:galley_bench_readers/src/run/run_detail.dart';
import 'package:test/test.dart';

const _gesture = GestureTiming(
  index: 1,
  eventMs: 1000.5,
  downMs: 1016.67,
  downFromTimeline: false,
  responseMs: 50.25,
  responseSource: 'video',
  responseLost: false,
  responseContaminated: true,
  upMs: 1183.3,
  upFromScript: true,
  settleMs: 200,
  settleCensored: true,
  videoDropped: 2,
  windowEndMs: 2500,
  windowEndFromNextDown: true,
  scrollPx: 640,
);

const _jank = GestureJank(
  dropped: 3,
  intervalsMs: [16.67, 33.3],
  jankTypes: {'App Deadline Missed': 1},
  contentLayer: 'SurfaceView[online.eduardoalves.galleybench.galley]',
  presented: 12,
  expected: 14,
  animationMs: 216.7,
  responseMs: 42.1,
);

const _mem = MemInfo(
  totalPssKb: 123456,
  totalSwapPssKb: 789,
  graphicsKb: 1000,
  glMtrackKb: 200,
  nativeHeapKb: 30000,
);

const _thermal = ThermalReading(
  cpuC: 35.5,
  battC: 31.2,
  thermalStatus: 0,
  scalingMaxFreqKhz: 2002000,
  cpuinfoMaxFreqKhz: 2002000,
  scalingByPolicy: {'policy0': 2002000},
  cpuinfoByPolicy: {'policy0': 2002000},
);

RunDetail _detail() => RunDetail(
  runId: 'd-galley-large-1-3',
  scenario: Scenario.d,
  reader: 'galley',
  book: 'large',
  events: const [
    TimelineEvent('sync', 1000000000000),
    TimelineEvent('syncAfter', 1000100000000),
  ],
  offsetMs: -12.5,
  offsetMaxMs: 80.25,
  stableWaits: const [StableWait(stable: true, polls: 3, elapsedMs: 4000)],
  gestures: const [_gesture],
  jank: const [_jank, GestureJank.lost(GestureLoss.noInput)],
  responseSource: 'perfetto',
  jankSource: JankSource.bufferTx,
  contentLayer: 'SurfaceView',
  pssByPid: const {4242: _mem},
  pidsStart: const [4242, 5000],
  pidsEnd: const [4242, 5000],
  scrollPx: 640,
  thermalStart: _thermal,
  thermalEnd: _thermal,
  pmCleared: true,
  cpuOpenEndOffsetMs: 33.5,
  extra: const {'amStartTotalMs': 812, 'traceMarkerDenied': false},
);

void main() {
  test('ida e volta por JSON preserva tudo', () {
    final d = _detail();
    final text = jsonEncode(d.toJson());
    final back = RunDetail.fromJson(
      (jsonDecode(text) as Map).cast<String, Object?>(),
    );
    expect(jsonEncode(back.toJson()), text);
    expect(back.scenario, Scenario.d);
    expect(back.jankSource, JankSource.bufferTx);
    expect(back.pssByPid![4242]!.totalPssKb, 123456);
    expect(back.pmCleared, isTrue);
  });

  test('TimelineEvent', () {
    const e = TimelineEvent('amStart', 1234567890123);
    final b = timelineEventFromJson(timelineEventToJson(e));
    expect((b.name, b.deviceNs), (e.name, e.deviceNs));
  });

  test('GestureTiming', () {
    final b = gestureTimingFromJson(
      (jsonDecode(jsonEncode(gestureTimingToJson(_gesture))) as Map)
          .cast<String, Object?>(),
    );
    expect(gestureTimingToJson(b), gestureTimingToJson(_gesture));
    expect(b.scrollPx, 640);
    expect(b.settleCensored, isTrue);
  });

  test('GestureJank medido e perdido', () {
    for (final g in [
      _jank,
      const GestureJank.lost(GestureLoss.noPresentation),
    ]) {
      final b = gestureJankFromJson(
        (jsonDecode(jsonEncode(gestureJankToJson(g))) as Map)
            .cast<String, Object?>(),
      );
      expect(gestureJankToJson(b), gestureJankToJson(g));
      expect(b.lost, g.lost);
    }
  });

  test('MemInfo', () {
    final b = memInfoFromJson(memInfoToJson(_mem));
    expect(b.toString(), _mem.toString());
  });

  test('StableWait', () {
    const s = StableWait(stable: false, polls: 61, elapsedMs: 60000);
    final b = stableWaitFromJson(stableWaitToJson(s));
    expect((b.stable, b.polls, b.elapsedMs), (false, 61, 60000));
  });

  test('ThermalReading', () {
    final b = thermalReadingFromJson(thermalReadingToJson(_thermal));
    expect(b.toJson(), _thermal.toJson());
  });

  test('double não finito nunca é gravado', () {
    final d = RunDetail(
      runId: 'x',
      scenario: Scenario.a,
      reader: 'galley',
      book: 'small',
      events: const [],
      stableWaits: const [],
      responseSource: 'video',
      pidsStart: const [],
      pidsEnd: const [],
      thermalStart: _thermal,
      thermalEnd: _thermal,
      pmCleared: false,
      offsetMs: double.nan,
    );
    expect(d.toJson, throwsArgumentError);
    final inf = RunDetail(
      runId: 'x',
      scenario: Scenario.a,
      reader: 'galley',
      book: 'small',
      events: const [],
      stableWaits: const [],
      responseSource: 'video',
      pidsStart: const [],
      pidsEnd: const [],
      thermalStart: _thermal,
      thermalEnd: _thermal,
      pmCleared: false,
      extra: const {'x': double.infinity},
    );
    expect(inf.toJson, throwsArgumentError);
  });
}
