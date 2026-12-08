// ignore_for_file: implementation_imports

// Análise de uma execução: dos brutos (linha do tempo e dados lidos no
// aparelho em `raw/<run_id>.events.json`, vídeo, trace) às medidas do
// `runs.csv` e ao `RunDetail`. O `run` chama logo depois de capturar; o
// `analyze` chama de novo sobre os mesmos brutos (Task 17, F18c/F18d).

import 'dart:io';
import 'dart:math' as math;

import 'package:galley_benchmark/src/modes/stats.dart' show median;
import 'package:path/path.dart' as p;

import '../analysis/app_processes.dart';
import '../analysis/cpu.dart';
import '../analysis/gestures_video.dart';
import '../analysis/input_touches.dart';
import '../analysis/meminfo.dart';
import '../analysis/presentations.dart';
import '../analysis/screenrecord_meta.dart';
import '../analysis/time_to_text.dart';
import '../analysis/timeline.dart';
import '../analysis/trace_processor.dart' as tp;
import '../analysis/video_frames.dart';
import '../build/build_host.dart' show runProcess, startProcess;
import '../config/campaign_config.dart';
import '../data/run_record.dart';
import '../device/device.dart' show ThermalReading;
import '../stats/gestures.dart';
import 'calibration_file.dart';
import 'run_detail.dart';
import 'scenarios.dart';

/// De onde a análise tira quadros e consultas (o `ffmpeg` e o
/// `trace_processor_shell` de verdade, ou um dublê nos testes).
abstract interface class MediaSource {
  /// Quadros resumidos do vídeo [video] (Task 8).
  Future<List<FrameSummary>> frames(
    String video,
    AnalysisGeometry g,
    Thresholds t, {
    required int inkLuminance,
  });

  /// Trilha Winscope do MP4 [video] (BOOTTIME de cada quadro); sem ela →
  /// [FormatException] (`sem-trilha-winscope`).
  Future<ScreenrecordMeta> screenrecordMeta(String video);

  /// Máscara de tinta do quadro de referência [image] (calibração).
  Future<InkMask?> referenceMask(
    String image,
    AnalysisGeometry g, {
    required int inkLuminance,
  });

  /// CSV de [sql] sobre o trace [trace].
  Future<String> query(String trace, String sql);
}

/// [MediaSource] de verdade: `ffprobe`/`ffmpeg` e o `trace_processor_shell`
/// fixado (baixado na primeira consulta).
final class ToolMedia implements MediaSource {
  ToolMedia({
    required Future<File> Function() traceProcessor,
    this._run = runProcess,
    this._start = startProcess,
  }) : _tp = traceProcessor;

  final Future<File> Function() _tp;
  final ProcessRunner _run;
  final ProcessStarter _start;
  File? _tpFile;

  @override
  Future<List<FrameSummary>> frames(
    String video,
    AnalysisGeometry g,
    Thresholds t, {
    required int inkLuminance,
  }) => summarizeFrames(
    extractFrames(video, run: _run, start: _start),
    g,
    t,
    inkLuminance: inkLuminance,
  );

  @override
  Future<ScreenrecordMeta> screenrecordMeta(String video) async =>
      readScreenrecordMeta(video);

  @override
  Future<InkMask?> referenceMask(
    String image,
    AnalysisGeometry g, {
    required int inkLuminance,
  }) async {
    await for (final f in extractFrames(image, run: _run, start: _start)) {
      return inkMask(
        f,
        g.roi,
        luminanceThreshold: inkLuminance,
        exclude: g.bars,
      );
    }
    return null;
  }

  @override
  Future<String> query(String trace, String sql) async =>
      tp.query(_tpFile ??= await _tp(), File(trace), sql, run: _run);
}

/// Uma medida de uma execução válida.
typedef Measure = ({String metric, double value, String unit});

/// Resultado da análise de uma execução.
final class RunAnalysis {
  const RunAnalysis({
    required this.measures,
    required this.invalidReason,
    required this.detail,
    this.framesCsv,
  });

  final List<Measure> measures;

  /// Motivo curto (o que vai para `invalid_reason`); `null` = válida.
  final String? invalidReason;
  final RunDetail detail;

  /// `frames/<run_id>.csv` das execuções com vídeo.
  final String? framesCsv;

  bool get valid => invalidReason == null;

  /// Linhas do `runs.csv`: uma por medida, ou a linha de inválida.
  List<RunRecord> records(RunOutcome o) {
    final m = o.meta;
    if (m == null) throw StateError('${o.runId}: sem meta');
    RunRecord row(String metric, double? value, String unit) => RunRecord(
      session: m.session,
      round: m.round,
      orderPos: m.orderPos,
      reader: o.host,
      readerVersion: m.readerVersion,
      book: o.book,
      scenario: o.scenario,
      metric: metric,
      value: value,
      unit: unit,
      runId: o.runId,
      valid: invalidReason == null,
      invalidReason: invalidReason,
      cpuTempStart: o.thermalStart?.cpuC,
      cpuTempEnd: o.thermalEnd?.cpuC,
      battTempStart: o.thermalStart?.battC,
      battLevel: m.battLevel,
      charging: m.charging,
      timestamp: m.timestamp,
    );
    if (invalidReason != null) return [row('run', null, '')];
    return [for (final x in measures) row(x.metric, x.value, x.unit)];
  }
}

/// Motivo curto de uma mensagem (`toque-nao-visto: 3` → `toque-nao-visto`).
String reasonKey(String message) {
  final s = message.startsWith('Bad state: ')
      ? message.substring('Bad state: '.length)
      : message;
  return s.split(':').first.trim();
}

/// Tudo o que a análise precisa além da execução.
final class AnalysisInputs {
  const AnalysisInputs({
    required this.cfg,
    required this.cal,
    required this.media,
    required this.campaignDir,
    this.priorRuns = const [],
  });

  final CampaignConfig cfg;
  final CalibrationFile cal;
  final MediaSource media;

  /// `results/<c>` (os brutos ficam em `raw/`, as referências em `screens/`).
  final String campaignDir;

  /// Linhas já medidas (o `text-stable` mediano da célula A para o B, M5).
  final List<RunRecord> priorRuns;

  String raw(String name) => p.join(campaignDir, 'raw', name);
}

/// Analisa [o] (os brutos de uma execução).
Future<RunAnalysis> analyzeOutcome(RunOutcome o, AnalysisInputs a) async {
  final ctx = _Analysis(o, a);
  try {
    await ctx.run();
  } on StateError catch (e) {
    ctx.invalidate(e.message);
  } on FormatException catch (e) {
    ctx.invalidate('formato: ${e.message}');
  } on ArgumentError catch (e) {
    ctx.invalidate('argumento: ${e.message}');
  } on IOException catch (e) {
    // Bruto ausente/ilegível, `ffmpeg`/`trace_processor` que não roda: a
    // execução fica inválida com o motivo, sem derrubar o `run`/`analyze`.
    ctx.invalidate('erro-analise: $e');
  }
  return ctx.result();
}

final class _Analysis {
  _Analysis(this.o, this.a);

  final RunOutcome o;
  final AnalysisInputs a;
  final List<Measure> measures = [];
  final Map<String, Object?> extra = {};
  String? invalid;
  String? invalidFull;
  double? offsetMs;
  List<GestureTiming>? gestures;
  List<GestureJank>? jank;
  JankSource? jankSource;
  String? contentLayer;
  Map<int, MemInfo>? pss;
  double? scrollPx;
  double? cpuOpenEndOffsetMs;
  String? framesCsvText;
  String responseSource = 'video';

  Thresholds get t => a.cfg.thresholds;
  bool get baseline => o.host == baselineHostId;
  String get pkg => '$hostPackagePrefix.${o.host}';

  void add(String metric, num? value, String unit) {
    if (value == null) return;
    final v = value.toDouble();
    if (!v.isFinite) {
      throw ArgumentError.value(v, metric, 'medida não finita');
    }
    measures.add((metric: metric, value: v, unit: unit));
  }

  void invalidate(String message) {
    if (invalid != null) return;
    invalidFull = message;
    invalid = reasonKey(message);
  }

  Future<void> run() async {
    if (o.invalidReason != null) {
      invalidate(o.invalidReason!);
      return;
    }
    switch (o.scenario) {
      case Scenario.a:
        await _openVideo();
      case Scenario.b:
        await _openCpu();
      case Scenario.c || Scenario.eVideo:
        await _gesturesVideo();
      case Scenario.d || Scenario.ePerfetto:
        await _gesturesPerfetto();
      case Scenario.f:
        _apk();
    }
  }

  // --- memória -------------------------------------------------------------

  /// PSS do app (soma dos processos de `appPids`); `TOTAL PSS` sem somar o
  /// swap (`meminfo.dart`).
  int? _memory() {
    final err = o.appPidsError;
    if (err != null) {
      invalidate(baseline ? 'memoria: $err' : 'sem-renderer: $err');
      return null;
    }
    final pids = o.appPids;
    if (pids == null) {
      invalidate('sem-memoria');
      return null;
    }
    final expects =
        !baseline &&
        a.cfg.readers.firstWhere((r) => r.id == o.host).webviewRenderer;
    final why = memoryInvalidReason(
      expectsRenderer: expects,
      pids: AppPids(own: pids.own.toSet(), isolated: pids.isolated.toSet()),
    );
    if (why != null) {
      invalidate(why);
      return null;
    }
    final byPid = <int, MemInfo>{};
    for (final e in o.meminfo.entries) {
      if (!e.value.contains('** MEMINFO in pid')) {
        // Processo sumiu entre o `ps` e o `dumpsys`: não soma (o `sumApp`
        // acusa `pid-mudou`).
        continue;
      }
      try {
        byPid[e.key] = parseMeminfo(e.value);
      } on FormatException catch (x) {
        invalidate('meminfo-ilegivel: ${x.message}');
        return null;
      }
    }
    pss = byPid;
    final mem = sumApp(byPid, expectedPids: {...pids.own, ...pids.isolated});
    extra['totalSwapPssKb'] = mem.totalSwapPssKb;
    return mem.totalPssKb;
  }

  // --- A: abertura fria e quente (vídeo) -----------------------------------

  Future<void> _openVideo() async {
    final pssKb = _memory();
    if (pssKb == null && !baseline) return;
    add('pss-after-open', pssKb, 'kB');
    if (baseline && invalid != null) return;

    final g = a.cal.geometryFor(o.host, o.book);
    final video = await _video(g);
    final fs = video.fs;
    try {
      final inj = await _injections();
      // Abertura quente: começa na injeção do UP do toque em "Abrir" (o
      // evento que dispara a ação no botão do Flutter).
      final base = video.tl;
      // O `screenrecord` emite o 1º quadro 430–620 ms depois de começar
      // (A13); se ele vier depois do `am start`, o começo da abertura fria
      // não está no vídeo (Task 18).
      if (base.toVideoMs('amStart') <= 0) throw StateError('video-tardio');
      final warmTouch = touchIn(
        inj,
        startBootNs: base.toBootNs('warmPress'),
        endBootNs: base.toBootNs('stop'),
      );
      if (warmTouch == null) throw StateError('toque-nao-visto: warmPress');
      final tl = alignTimeline(
        o.events,
        base.meta,
        bootEvents: {'warmPress-up': warmTouch.upNs},
      );
      offsetMs = tl.offsetMs;
      extra['warmTouch'] = {
        'downMs': tl.meta.bootToVideoMs(warmTouch.downNs),
        'upMs': tl.meta.bootToVideoMs(warmTouch.upNs),
      };
      final ref = await _reference('p1', g);
      final cold = measureOpen(
        fs,
        kind: OpenKind.cold,
        segment: segmentBetween(tl, 'amStart', 'back'),
        t: t,
        reference: ref,
      );
      final warm = measureOpen(
        fs,
        kind: OpenKind.warm,
        segment: segmentBetween(tl, 'warmPress-up', 'stop'),
        t: t,
        reference: ref,
      );
      extra['cold'] = cold.toJson();
      extra['warm'] = warm.toJson();
      final last = cold.finalMask ?? fs.lastOrNull?.ink;
      if (last != null) framesCsvText = framesCsv(fs, last);
      if (baseline) {
        // Fora das comparações: os tempos ficam como referência quando
        // existem (a tela `blank` não tem texto).
        if (cold.valid) add('open-cold-text-stable', cold.textStableMs, 'ms');
        if (warm.valid) add('open-warm-text-stable', warm.textStableMs, 'ms');
        add('am-start-total', o.amStartTotalMs, 'ms');
        return;
      }
      if (!cold.valid) throw StateError(cold.invalidReason!);
      if (!warm.valid) throw StateError(warm.invalidReason!);
      add('open-cold-text-stable', cold.textStableMs, 'ms');
      add('open-cold-first-ink', cold.firstInkMs, 'ms');
      add('open-warm-text-stable', warm.textStableMs, 'ms');
      add('open-warm-first-ink', warm.firstInkMs, 'ms');
      add('am-start-total', o.amStartTotalMs, 'ms');
    } on StateError catch (e) {
      // O baseline vale pela memória; o resto é referência.
      if (!baseline) rethrow;
      extra['openInvalid'] = e.message;
      add('am-start-total', o.amStartTotalMs, 'ms');
    }
  }

  Future<InkMask?> _reference(String page, AnalysisGeometry g) async {
    final rel = a.cal.referenceFrame(o.host, o.book, page);
    if (rel == null) return null;
    return a.media.referenceMask(
      p.join(a.campaignDir, rel),
      g,
      inkLuminance: a.cal.inkLuminance(o.host, o.book),
    );
  }

  /// O vídeo da execução: os segmentos costurados pelo BOOTTIME da trilha
  /// Winscope (C1), o mapa exato vídeo ↔ aparelho e as lacunas entre
  /// segmentos (tempo do vídeo). Cada segmento confere a trilha contra os
  /// próprios quadros; sem trilha → `sem-trilha-winscope`. O 1º quadro de
  /// cada segmento não é mudança: ele só abre (ou reabre) o vídeo, sem
  /// quadro anterior com que comparar; no 1º segmento, a medida começa
  /// depois dele (`video-tardio` na abertura, Task 18).
  Future<
    ({List<FrameSummary> fs, VideoTimeline tl, List<(double, double)> gaps})
  >
  _video(AnalysisGeometry g) async {
    if (o.videos.isEmpty) throw StateError('sem-video');
    final fs = <FrameSummary>[];
    final boots = <int>[];
    final gapsBoot = <(int, int)>[];
    ScreenrecordMeta? first;
    for (var k = 0; k < o.videos.length; k++) {
      final path = a.raw(o.videos[k]);
      final seg = await a.media.frames(
        path,
        g,
        t,
        inkLuminance: a.cal.inkLuminance(o.host, o.book),
      );
      final ScreenrecordMeta meta;
      try {
        meta = await a.media.screenrecordMeta(path);
      } on FormatException catch (e) {
        throw StateError(e.message);
      }
      meta.checkAgainst([for (final f in seg) f.tMs]);
      final f0 = first ??= meta;
      if (k > 0) {
        final prevStop = o.events.firstWhere((e) => e.name == 'stop-${k - 1}');
        gapsBoot.add((f0.realtimeToBoot(prevStop.deviceNs), meta.startBootNs));
      }
      for (var i = 0; i < seg.length; i++) {
        final x = seg[i];
        final reopen = i == 0;
        fs.add(
          FrameSummary(
            tMs: f0.bootToVideoMs(meta.frameBootNs[i]),
            changed: !reopen && x.changed,
            changedOutsideBars: !reopen && x.changedOutsideBars,
            changedOutsideBand: !reopen && x.changedOutsideBand,
            ink: x.ink,
            touchIn: x.touchIn,
          ),
        );
      }
      boots.addAll(meta.frameBootNs);
    }
    final stitched = ScreenrecordMeta(
      realToBootOffsetNs: first!.realToBootOffsetNs,
      frameBootNs: boots,
    );
    final tl = alignTimeline(o.events, stitched);
    extra['videoSegments'] = o.videos.length;
    return (
      fs: fs,
      tl: tl,
      gaps: [
        for (final (x, y) in gapsBoot)
          (stitched.bootToVideoMs(x), stitched.bootToVideoMs(y)),
      ],
    );
  }

  /// Eventos injetados do trace (BOOTTIME). Nenhum movimento →
  /// `sem-toque-no-trace` (atrace `input` não funcionou).
  Future<List<Injection>> _injections() async {
    if (o.trace == null) throw StateError('$noInputReason: sem trace');
    final inj = parseInjections(
      await _query(tp.loadPerfettoSql('input_inject.sql')),
    );
    if (!inj.any((i) => i.kind == 'motion')) throw StateError(noInputReason);
    return inj;
  }

  // --- B: CPU da abertura (Perfetto) ---------------------------------------

  Future<int> _offsetNs() async =>
      realtimeToTraceOffsetNs(await _query(tp.loadPerfettoSql('clock.sql')));

  Future<String> _query(String sql, [Map<String, Object> params = const {}]) =>
      a.media.query(a.raw(o.trace!), tp.renderSql(sql, params));

  Future<double> _cpuMs(int startNs, int endNs) async {
    final csv = await _query(tp.loadPerfettoSql('cpu.sql'), {
      'pkg': pkg,
      'pids': o.appPids?.isolated ?? const <int>[],
      'startNs': startNs,
      'endNs': endNs,
    });
    final byPid = parseCpuMs(csv);
    extra['cpuMsByPid'] = {for (final e in byPid.entries) '${e.key}': e.value};
    return byPid.values.fold<double>(0, (s, x) => s + x);
  }

  Future<void> _openCpu() async {
    jankSource = JankSource.bufferTx;
    final offset = await _offsetNs();
    final amStart = o.events.firstWhere((e) => e.name == 'amStart').deviceNs;
    final startNs = amStart + offset;
    final ps = parsePresentations(
      await a.media.query(
        a.raw(o.trace!),
        presentationSql(JankSource.bufferTx, pkg: pkg, t: t),
      ),
      source: JankSource.bufferTx,
    );
    // A página já estava estável na 1ª captura do par igual da espera da
    // abertura (REALTIME → relógio do trace pelo mesmo deslocamento).
    final open = o.stableWaits.where((w) => w.label == 'open-cold').firstOrNull;
    final caps = open?.wait.captureNs ?? const <int>[];
    final stableAtNs = open != null && open.wait.stable && caps.length >= 2
        ? caps[caps.length - 2] + offset
        : null;
    final traceEnd = await a.media.query(
      a.raw(o.trace!),
      tp.loadPerfettoSql('trace_end.sql'),
    );
    final endLines = traceEnd.trim().split('\n');
    final traceEndNs = endLines.length < 2
        ? null
        : int.tryParse(endLines[1].replaceAll('"', '').trim());
    final endNs = openEndNs(
      ps,
      startNs: startNs,
      stableAtNs: stableAtNs,
      traceEndNs: traceEndNs,
    );
    final openMs = (endNs - startNs) / 1e6;
    extra['openEndMs'] = openMs;
    add('open-cpu-ms', await _cpuMs(startNs, endNs), 'ms');
    final a0 = [
      for (final r in a.priorRuns)
        if (r.valid &&
            r.scenario == Scenario.a &&
            r.reader == o.host &&
            r.book == o.book &&
            r.metric == 'open-cold-text-stable')
          r.value!,
    ];
    if (a0.isNotEmpty) cpuOpenEndOffsetMs = openMs - median(a0);
    final stat = o.procStat['end'];
    if (stat != null) {
      // CLK_TCK = 100 no Android: 1 tick = 10 ms.
      extra['procStatCpuMs'] = parseProcStat(stat).totalTicks * 10;
    }
  }

  // --- C / E-video: gestos no vídeo ----------------------------------------

  bool get vertical => o.gestureKind == 'scroll';

  List<TimelineEvent> get _gestureEvents {
    final gs = [
      for (final e in o.events)
        if (RegExp(r'^gesture-\d+$').hasMatch(e.name)) e,
    ];
    gs.sort(
      (x, y) =>
          int.parse(x.name.substring(8))
              .compareTo(int.parse(y.name.substring(8))),
    );
    return gs;
  }

  Future<void> _gesturesVideo() async {
    final g = a.cal.geometryFor(o.host, o.book);
    final video = await _video(g);
    final fs = video.fs;
    if (fs.isNotEmpty) framesCsvText = framesCsv(fs, fs.last.ink);
    final tl = video.tl;
    offsetMs = tl.offsetMs;
    final inj = await _injections();
    // Viradas e rolagens começam no DOWN injetado; o UP abre o assentamento
    // (`input_touches.dart`).
    final evs = _gestureEvents;
    final touches = <GestureTouchMs>[];
    for (var i = 0; i < evs.length; i++) {
      final from = tl.toBootNs(evs[i].name);
      final to = i + 1 < evs.length
          ? tl.toBootNs(evs[i + 1].name)
          : tl.toBootNs('stop');
      final touch = touchIn(inj, startBootNs: from, endBootNs: to);
      if (touch == null) throw StateError('toque-nao-visto: ${i + 1}');
      touches.add((
        downMs: tl.meta.bootToVideoMs(touch.downNs),
        upMs: tl.meta.bootToVideoMs(touch.upNs),
      ));
    }
    final gs = measureGestures(
      fs,
      touches: touches,
      expectedGestures: a.cfg.gesturesPerSequence,
      t: t,
      vertical: vertical,
      stopMs: tl.toVideoMs('stop'),
    );
    // Capturas da espera estável dentro da parte medida (I3) e lacunas
    // entre segmentos do vídeo (C1).
    final flagged = captureFlags(
      gs,
      captureIntervals([
        for (final e in o.events)
          (e.name, tl.meta.bootToVideoMs(tl.meta.realtimeToBoot(e.deviceNs))),
      ]),
      t,
    );
    gestures = flagged;
    extra['captureDuringSettle'] = [
      for (final x in flagged)
        if (x.captureDuringSettle) x.index,
    ];
    checkSegmentGaps(flagged, video.gaps, t);
    final s = summarizeGestures(flagged, t);
    extra['gestureSummary'] = s.toJson();
    // Validade da execução pela fração (carry 4): perdidos e contaminados
    // contam contra o mínimo de respostas limpas.
    final resp = s.responseInvalidReason;
    if (resp != null) throw StateError(resp);
    final settleWhy = s.settleInvalidReason;
    if (settleWhy != null) throw StateError(settleWhy);

    final ref = await _reference('p31', g);
    if (ref != null &&
        fs.isNotEmpty &&
        !finalPageMatches(fs.last.ink, ref, t)) {
      throw StateError('pagina-errada');
    }

    final kind = vertical ? 'scroll' : 'turn';
    add('$kind-response', s.responseMedian, 'ms');
    final settle = s.settleMedian!;
    add('$kind-settle', settle.value, 'ms');
    extra['settleLowerBound'] = settle.lowerBound;
    extra['settleCensoredFraction'] = settle.censoredFraction;
    final dropped = [
      for (final x in gs)
        if (!x.responseLost && x.videoDropped != null)
          x.videoDropped!.toDouble(),
    ];
    if (dropped.isNotEmpty) {
      add('video-dropped-per-gesture', median(dropped), 'frames');
    }
    if (vertical) {
      final px = [
        for (final x in gs)
          if (!x.responseLost && x.scrollPx != null) x.scrollPx!.toDouble(),
      ];
      if (px.isNotEmpty) {
        scrollPx = median(px);
        add('scroll-px', scrollPx, 'px');
      }
    }
  }

  // --- D / E-perfetto: gestos no Perfetto ----------------------------------

  Future<void> _gesturesPerfetto() async {
    responseSource = 'perfetto';
    final source = a.cal.jankSource(o.host);
    jankSource = source;
    final events = _gestureEvents;
    final n = a.cfg.gesturesPerSequence;
    if (events.length != n) {
      throw StateError('gestos: ${events.length} de $n');
    }

    // Início de cada gesto no relógio do trace: marcadores do `trace_marker`
    // ou, negados, a linha do tempo convertida pelo `clock_snapshot`.
    List<int>? starts;
    if (!o.traceMarkerDenied) {
      final markers = parseMarkers(
        await _query(tp.loadPerfettoSql('markers.sql')),
      );
      if (markers.isNotEmpty) starts = gestureStartsFromMarkers(markers);
    }
    extra['gestureStartsFrom'] = starts == null ? 'clock' : 'markers';
    if (starts == null) {
      final off = await _offsetNs();
      starts = [for (final e in events) e.deviceNs + off];
    }
    if (starts.length != n) {
      throw StateError('marcadores: ${starts.length} de $n');
    }

    // Entrada de cada gesto = a injeção do DOWN no InputDispatcher (o mesmo
    // instante dos cenários de vídeo, antes do app e igual para todos), na
    // janela do marcador `gesture-<i>` até o gesto seguinte.
    final inj = await _injections();
    final downs = <int?>[
      for (var i = 0; i < n; i++)
        touchIn(
          inj,
          startBootNs: starts[i],
          endBootNs: i + 1 < n ? starts[i + 1] : starts[i] + 10 * 1000000000,
        )?.downNs,
    ];
    final per = [
      for (var i = 0; i < n; i++)
        (
          inputTsNs: downs[i],
          nextInputTsNs: i + 1 < n
              ? downs.skip(i + 1).nonNulls.firstOrNull
              : null,
        ),
    ];
    final ps = parsePresentations(
      await a.media.query(
        a.raw(o.trace!),
        presentationSql(source, pkg: pkg, t: t),
      ),
      source: source,
    );

    // Fim da janela (I1): o DOWN do gesto seguinte (sem ele, o início do
    // gesto seguinte); o último, o `stop`. Cada gesto vem depois da página
    // estável, então a janela cobre o assentamento inteiro, inclusive o
    // estendido por jank ou momentum; o fechamento da animação fica com a
    // regra de 200 ms sem apresentação.
    final off = await _offsetNs();
    final stopNs = o.events.firstWhere((e) => e.name == 'stop').deviceNs + off;
    final js = <GestureJank>[];
    final ends = <int>[];
    for (var i = 0; i < n; i++) {
      final g = per[i];
      final end = i + 1 < n ? (downs[i + 1] ?? starts[i + 1]) : stopNs;
      ends.add(end);
      js.add(
        analyzeGesture(
          ps,
          inputTsNs: g.inputTsNs,
          nextInputTsNs: g.nextInputTsNs,
          windowEndNs: end,
          t: t,
        ),
      );
    }
    jank = js;
    // Janela de cada gesto (ms desde a entrada ou o início do gesto).
    extra['windowMs'] = [
      for (var i = 0; i < n; i++)
        (ends[i] - (per[i].inputTsNs ?? starts[i])) / 1e6,
    ];
    final seq = summarizeJank(js, t);
    extra['sequence'] = seq.toJson();
    // Capturas da espera estável durante a animação medida (I3): só
    // anotadas (o trace é o mesmo para todos; a janela vai até o gesto
    // seguinte).
    final caps = [
      for (final e in o.events)
        if (e.name == 'capture') e.deviceNs + off,
    ];
    extra['captureDuringAnimation'] = [
      for (var i = 0; i < n; i++)
        if (js[i].lost == null &&
            caps.any(
              (c) =>
                  c <
                      per[i].inputTsNs! +
                          (js[i].responseMs! + js[i].animationMs!) * 1e6 &&
                  c + captureMs * 1e6 > per[i].inputTsNs!,
            ))
          i + 1,
    ];
    if (seq.contentLayers.isNotEmpty) {
      contentLayer = seq.contentLayers.entries
          .reduce((x, y) => y.value > x.value ? y : x)
          .key;
    }
    if (!seq.valid) throw StateError('gestos-perdidos: ${seq.lost} de $n');

    final measured = [
      for (final j in js)
        if (j.lost == null) j,
    ];
    add('dropped-per-gesture', seq.droppedMedian, 'frames');
    add('dropped-sum', seq.droppedSum, 'frames');
    add('fraction-with-drop', seq.fractionWithDrop, 'fraction');
    final expectedSum = measured.fold<int>(0, (s, j) => s + j.expected!);
    if (expectedSum > 0) {
      add('dropped-rate', 100 * seq.droppedSum / expectedSum, 'pp');
    }
    add('frame-interval-p50', seq.p50, 'ms');
    add('frame-interval-p90', seq.p90, 'ms');
    add('frame-interval-p99', seq.p99, 'ms');
    add('frame-interval-max', seq.max, 'ms');
    add('presented', seq.presentedMedian, 'frames');
    add('expected', seq.expectedMedian, 'frames');
    add('animation-ms', seq.animationMsMedian, 'ms');
    add(
      vertical ? 'scroll-response' : 'turn-response',
      seq.responseMsMedian,
      'ms',
    );
    final jankTypes = <String, int>{};
    for (final j in measured) {
      for (final e in j.jankTypes!.entries) {
        jankTypes[e.key] = (jankTypes[e.key] ?? 0) + e.value;
      }
    }
    for (final e in jankTypes.entries) {
      add('jank-type-${_slug(e.key)}', e.value, 'count');
    }

    final cpu = await _cpuMs(starts.first, ends.reduce(math.max));
    add('cpu-ms-sequence', cpu, 'ms');
    add('cpu-ms-per-gesture', cpu / n, 'ms');
    final start = o.procStat['start'];
    final end = o.procStat['end'];
    if (start != null && end != null) {
      extra['procStatCpuMs'] =
          (parseProcStat(end).totalTicks - parseProcStat(start).totalTicks) *
          10;
    }

    final pssKb = _memory();
    if (pssKb == null) return;
    add('pss-after-turns', pssKb, 'kB');
  }

  // --- F: APK ----------------------------------------------------------------

  void _apk() {
    final apk = (o.extra['apk'] as Map?)?.cast<String, Object?>();
    if (apk == null) throw StateError('sem-apk');
    for (final e in apk.entries) {
      add(e.key, e.value as num?, 'bytes');
    }
  }

  RunAnalysis result() {
    final thermal = o.thermalStart;
    final detail = RunDetail(
      runId: o.runId,
      scenario: o.scenario,
      reader: o.host,
      book: o.book,
      events: o.events,
      offsetMs: offsetMs,
      stableWaits: [for (final w in o.stableWaits) w.wait],
      gestures: gestures,
      jank: jank,
      responseSource: responseSource,
      jankSource: jankSource,
      contentLayer: contentLayer,
      pssByPid: pss,
      pidsStart: o.pidsStart,
      pidsEnd: o.pidsEnd,
      scrollPx: scrollPx,
      thermalStart: thermal ?? o.thermalEnd ?? _noThermal,
      thermalEnd: o.thermalEnd ?? thermal ?? _noThermal,
      pmCleared: o.pmCleared,
      cpuOpenEndOffsetMs: cpuOpenEndOffsetMs,
      invalidReason: invalidFull,
      extra: {
        ...extra,
        'amStartTotalMs': ?o.amStartTotalMs,
        'traceMarkerDenied': o.traceMarkerDenied,
        if (!baseline)
          'readerNotes': a.cfg.readers
              .where((r) => r.id == o.host)
              .expand((r) => r.notes)
              .toList(),
        'stableWaitLog': [for (final w in o.stableWaits) w.toJson()],
        if (o.appPids != null)
          'appPids': {'own': o.appPids!.own, 'isolated': o.appPids!.isolated},
        ...o.extra,
      },
    );
    return RunAnalysis(
      measures: invalid == null ? measures : const [],
      invalidReason: invalid,
      detail: detail,
      framesCsv: framesCsvText,
    );
  }
}

const _noThermal = ThermalReading(
  cpuC: 0,
  battC: 0,
  thermalStatus: -1,
  scalingMaxFreqKhz: 0,
  cpuinfoMaxFreqKhz: 0,
);

String _slug(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-|-$'), '');
