// Dublê do `ffmpeg`/`trace_processor_shell` para os testes do orquestrador:
// sintetiza os quadros do vídeo e os CSVs do trace a partir da linha do tempo
// gravada pela própria execução (`raw/<run_id>.events.json`), como um
// aparelho bem-comportado mostraria.

import 'dart:typed_data';

import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/run/run_analysis.dart';
import 'package:galley_bench_readers/src/run/scenarios.dart';

const double _vsync = 16.67;

InkMask _mask(bool text) {
  const w = 8, h = 8;
  final px = Uint8List(w * h)..fillRange(0, w * h, 255);
  if (text) {
    for (var y = 1; y < h; y += 2) {
      for (var x = 0; x < 6; x++) {
        px[y * w + x] = 0;
      }
    }
  }
  return inkMask(
    GrayFrame(tMs: 0, width: w, height: h, pixels: px),
    const Rect(0, 0, w, h),
    luminanceThreshold: 128,
  );
}

final InkMask _blank = _mask(false);
final InkMask _text = _mask(true);

FrameSummary _f(
  double t, {
  bool changed = true,
  bool outsideBars = true,
  bool outsideBand = false,
  bool text = false,
  Set<String> touch = const {},
}) => FrameSummary(
  tMs: t,
  changed: changed,
  changedOutsideBars: outsideBars,
  changedOutsideBand: outsideBand,
  ink: text ? _text : _blank,
  touchIn: touch,
);

/// [MediaSource] sintético.
final class FakeMedia implements MediaSource {
  /// Execuções cujo vídeo não mostra o toque de sincronia.
  final Set<String> noSync = {};

  /// SQL de cada consulta, em ordem.
  final List<String> queries = [];

  /// Vídeos lidos, em ordem.
  final List<String> videos = [];

  static String _id(String path) =>
      path.split('/').last.replaceAll(RegExp(r'\.(mp4|pftrace)$'), '');

  static RunOutcome _outcome(String path) => RunOutcome.load(
    path.replaceAll(RegExp(r'\.(mp4|pftrace)$'), '.events.json'),
  );

  @override
  Future<List<FrameSummary>> frames(
    String video,
    AnalysisGeometry g,
    Thresholds t, {
    required int inkLuminance,
    required TouchSignature touch,
  }) async {
    videos.add(video);
    final o = _outcome(video);
    final ev = o.events;
    final origin = ev.first.deviceNs;
    double? ms(String name) {
      for (final e in ev) {
        if (e.name == name) return (e.deviceNs - origin) / 1e6;
      }
      return null;
    }

    final text = o.host != baselineHostId;
    final gestures = o.gestureKind != null;
    final out = <FrameSummary>[_f(0, text: gestures)];
    final sync = ms('syncAfter');
    if (sync != null && !noSync.contains(_id(video))) {
      out
        ..add(_f(sync + 20, text: gestures, touch: const {'sync'}))
        ..add(_f(sync + 100, text: gestures));
    }
    final am = ms('amStart');
    if (am != null && !gestures) {
      out
        ..add(_f(am + 150))
        ..add(_f(am + 400, text: text));
    }
    final back = ms('back');
    if (back != null) out.add(_f(back + 100));
    final warm = ms('warmPress');
    if (warm != null) {
      out
        ..add(_f(warm + 40, touch: const {'button'}))
        ..add(_f(warm + 120, text: text));
    }
    for (final e in ev) {
      if (!e.name.startsWith('gesture-')) continue;
      final s = (e.deviceNs - origin) / 1e6 + 40;
      out.add(_f(s + _vsync, text: true, touch: const {'gestureStart'}));
      for (var k = 0; k < 10; k++) {
        out.add(
          _f(
            s + 50 + k * _vsync,
            text: true,
            outsideBand: true,
            touch: k == 5 || k == 6 ? const {'gestureEnd'} : const {},
          ),
        );
      }
    }
    out.sort((a, b) => a.tMs.compareTo(b.tMs));
    return out;
  }

  @override
  Future<InkMask?> referenceMask(
    String image,
    AnalysisGeometry g, {
    required int inkLuminance,
  }) async => null;

  @override
  Future<String> query(String trace, String sql) async {
    queries.add(sql);
    final o = _outcome(trace);
    final pkg = '$hostPackagePrefix.${o.host}';
    final gestures = [
      for (final e in o.events)
        if (e.name.startsWith('gesture-')) e,
    ];
    const ms = 1000000;
    if (sql.contains('clock_snapshot')) {
      return 'snapshot_id,clock_id,clock_name,clock_value,ts\n'
          '1,1,REALTIME,0,0\n';
    }
    if (sql.contains("'gesture-")) {
      return 'ts,dur,name\n'
          '${[for (final g in gestures) '${g.deviceNs},$ms,${g.name}'].join('\n')}\n';
    }
    if (sql.contains('deliverInputEvent')) {
      return 'ts\n${[
        for (final g in gestures) ...[g.deviceNs + 30 * ms, g.deviceNs + 60 * ms, g.deviceNs + 150 * ms],
      ].join('\n')}\n';
    }
    final ft = sql.contains('actual_frame_timeline_slice');
    if (ft || sql.contains('BufferTX')) {
      final starts = gestures.isEmpty
          ? [
              o.events.firstWhere((e) => e.name == 'amStart').deviceNs +
                  300 * ms,
            ]
          : [for (final g in gestures) g.deviceNs + 70 * ms];
      final rows = <String>[];
      for (final s in starts) {
        var t = s;
        for (var k = 0; k < 12; k++) {
          // Uma lacuna de 2 vsyncs por gesto: 1 quadro perdido.
          t += ((k == 6 ? 2 : 1) * _vsync * ms).round();
          rows.add(
            ft
                ? '$t,SurfaceView[$pkg]#0,On-time Present,None'
                : '$t,SurfaceView[$pkg]#0',
          );
        }
      }
      return '${ft ? 'present_ts,layer_name,present_type,jank_type' : 'present_ts,layer_name'}\n'
          '${rows.join('\n')}\n';
    }
    if (sql.contains('cpu_ms')) {
      return 'kind,key,value\ncpu_ms,4242,250.5\nfreq_ms,2002000,250.5\n';
    }
    throw StateError('FakeMedia: consulta desconhecida: $sql');
  }
}

/// Nomes dos eventos em ordem (atalho dos testes).
List<String> eventNames(List<TimelineEvent> es) => [for (final e in es) e.name];
