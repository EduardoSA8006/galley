// Dublê do `ffmpeg`/`trace_processor_shell` para os testes do orquestrador:
// sintetiza os quadros do vídeo, a trilha Winscope do MP4 e os CSVs do trace
// a partir da linha do tempo gravada pela própria execução
// (`raw/<run_id>.events.json`), como um aparelho bem-comportado mostraria.
//
// Relógios: o driver grava REALTIME; o vídeo (trilha Winscope) e o trace
// usam BOOTTIME = REALTIME − [realToBootNs] (≠ 0, para exercitar a
// conversão).

import 'dart:typed_data';

import 'package:galley_bench_readers/src/analysis/screenrecord_meta.dart';
import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/run/run_analysis.dart';
import 'package:galley_bench_readers/src/run/scenarios.dart';

const double _vsync = 16.67;
const int _ms = 1000000;

/// REALTIME − BOOTTIME do aparelho falso.
const int realToBootNs = 7000 * _ms;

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
}) => FrameSummary(
  tMs: t,
  changed: changed,
  changedOutsideBars: outsideBars,
  changedOutsideBand: outsideBand,
  ink: text ? _text : _blank,
  touchIn: const {},
);

/// [MediaSource] sintético.
final class FakeMedia implements MediaSource {
  /// Execuções cujo MP4 não tem a trilha Winscope.
  final Set<String> noWinscope = {};

  /// Execuções cujo trace não tem nenhum evento injetado.
  final Set<String> noInput = {};

  /// SQL de cada consulta, em ordem.
  final List<String> queries = [];

  /// Vídeos lidos, em ordem.
  final List<String> videos = [];

  static String _id(String path) =>
      path.split('/').last.replaceAll(RegExp(r'\.(mp4|pftrace)$'), '');

  static RunOutcome _outcome(String path) => RunOutcome.load(
    path.replaceAll(RegExp(r'\.(mp4|pftrace)$'), '.events.json'),
  );

  static int _boot(TimelineEvent e) => e.deviceNs - realToBootNs;

  /// Quadros do vídeo (tempo relativo ao `record`).
  static List<FrameSummary> _frames(RunOutcome o) {
    final ev = o.events;
    final origin = ev.firstWhere((e) => e.name == 'record').deviceNs;
    double? ms(String name) {
      for (final e in ev) {
        if (e.name == name) return (e.deviceNs - origin) / 1e6;
      }
      return null;
    }

    final text = o.host != baselineHostId;
    final gestures = o.gestureKind != null;
    final out = <FrameSummary>[_f(0, text: gestures)];
    final am = ms('amStart');
    if (am != null && !gestures) {
      out
        ..add(_f(am + 150))
        ..add(_f(am + 400, text: text));
    }
    final back = ms('back');
    if (back != null) out.add(_f(back + 100));
    // Abertura quente: o UP injetado vem a +150 ms; o texto, a +250.
    final warm = ms('warmPress');
    if (warm != null) out.add(_f(warm + 250, text: text));
    for (final e in ev) {
      if (!e.name.startsWith('gesture-')) continue;
      // DOWN injetado a +60 ms; o conteúdo desliza de +90 a +240.
      final s = (e.deviceNs - origin) / 1e6 + 40;
      for (var k = 0; k < 10; k++) {
        out.add(_f(s + 50 + k * _vsync, text: true, outsideBand: true));
      }
    }
    out.sort((a, b) => a.tMs.compareTo(b.tMs));
    return out;
  }

  @override
  Future<List<FrameSummary>> frames(
    String video,
    AnalysisGeometry g,
    Thresholds t, {
    required int inkLuminance,
  }) async {
    videos.add(video);
    return _frames(_outcome(video));
  }

  @override
  Future<ScreenrecordMeta> screenrecordMeta(String video) async {
    if (noWinscope.contains(_id(video))) {
      throw const FormatException('$noWinscopeReason: sem assinatura');
    }
    final o = _outcome(video);
    final origin = _boot(o.events.firstWhere((e) => e.name == 'record'));
    return ScreenrecordMeta(
      realToBootOffsetNs: realToBootNs,
      frameBootNs: [for (final f in _frames(o)) origin + (f.tMs * 1e6).round()],
    );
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
    if (sql.contains('clock_snapshot')) {
      const real = 1764800000000000000;
      return 'snapshot_id,clock_id,clock_name,clock_value,ts\n'
          '1,1,REALTIME,$real,${real - realToBootNs}\n';
    }
    if (sql.contains('interceptMotionBeforeQueueing')) {
      final rows = <String>[];
      if (!noInput.contains(_id(trace))) {
        for (final e in o.events) {
          final b = _boot(e);
          if (e.name == 'warmPress') {
            rows
              ..add('${b + 60 * _ms},motion')
              ..add('${b + 150 * _ms},motion');
          } else if (e.name.startsWith('gesture-')) {
            for (final d in [60, 110, 160, 210]) {
              rows.add('${b + d * _ms},motion');
            }
          } else if (e.name == 'back') {
            rows.add('${b + 60 * _ms},queue');
          }
        }
      }
      return 'ts,kind\n${rows.join('\n')}\n';
    }
    if (sql.contains("'gesture-")) {
      return 'ts,dur,name\n'
          '${[for (final g in gestures) '${_boot(g)},$_ms,${g.name}'].join('\n')}\n';
    }
    final ft = sql.contains('actual_frame_timeline_slice');
    if (ft || sql.contains('BufferTX')) {
      final starts = gestures.isEmpty
          ? [_boot(o.events.firstWhere((e) => e.name == 'amStart')) + 300 * _ms]
          : [for (final g in gestures) _boot(g) + 70 * _ms];
      final rows = <String>[];
      for (final s in starts) {
        var t = s;
        for (var k = 0; k < 12; k++) {
          // Uma lacuna de 2 vsyncs por gesto: 1 quadro perdido.
          t += ((k == 6 ? 2 : 1) * _vsync * _ms).round();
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
