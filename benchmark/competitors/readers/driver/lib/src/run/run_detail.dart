// Detalhe de uma execução (`runs/<run_id>.json`, spec §13): produzido pelo
// orquestrador (Task 17) e lido pelo relatório (Task 15).
//
// A serialização dos tipos aninhados mora aqui (F13), sem mexer nas tasks que
// os definem. `double` não finito nunca é gravado: `toJson` lança.

import '../analysis/gestures_video.dart';
import '../analysis/meminfo.dart';
import '../analysis/presentations.dart';
import '../analysis/timeline.dart';
import '../config/campaign_config.dart';
import '../device/device.dart';
import '../device/stable_wait.dart';

/// Detalhe de uma execução.
final class RunDetail {
  const RunDetail({
    required this.runId,
    required this.scenario,
    required this.reader,
    required this.book,
    required this.events,
    this.offsetMs,
    this.offsetMaxMs,
    required this.stableWaits,
    this.gestures,
    this.jank,
    required this.responseSource,
    this.jankSource,
    this.contentLayer,
    this.pssByPid,
    required this.pidsStart,
    required this.pidsEnd,
    this.scrollPx,
    required this.thermalStart,
    required this.thermalEnd,
    required this.pmCleared,
    this.cpuOpenEndOffsetMs,
    this.invalidReason,
    this.extra = const {},
  });

  factory RunDetail.fromJson(Map<String, Object?> j) {
    List<Map<String, Object?>>? maps(String k) => j[k] == null
        ? null
        : [for (final e in j[k]! as List) (e as Map).cast<String, Object?>()];
    Map<String, Object?> map(String k) =>
        (j[k]! as Map).cast<String, Object?>();
    return RunDetail(
      runId: j['runId']! as String,
      scenario: Scenario.parse(j['scenario']! as String),
      reader: j['reader']! as String,
      book: j['book']! as String,
      events: [for (final e in maps('events')!) timelineEventFromJson(e)],
      offsetMs: (j['offsetMs'] as num?)?.toDouble(),
      offsetMaxMs: (j['offsetMaxMs'] as num?)?.toDouble(),
      stableWaits: [
        for (final e in maps('stableWaits')!) stableWaitFromJson(e),
      ],
      gestures: maps('gestures')?.map(gestureTimingFromJson).toList(),
      jank: maps('jank')?.map(gestureJankFromJson).toList(),
      responseSource: j['responseSource']! as String,
      jankSource: j['jankSource'] == null
          ? null
          : JankSource.parse(j['jankSource']! as String),
      contentLayer: j['contentLayer'] as String?,
      pssByPid: j['pssByPid'] == null
          ? null
          : {
              for (final e in map('pssByPid').entries)
                int.parse(e.key): memInfoFromJson(
                  (e.value! as Map).cast<String, Object?>(),
                ),
            },
      pidsStart: [for (final p in j['pidsStart']! as List) p as int],
      pidsEnd: [for (final p in j['pidsEnd']! as List) p as int],
      scrollPx: (j['scrollPx'] as num?)?.toDouble(),
      thermalStart: thermalReadingFromJson(map('thermalStart')),
      thermalEnd: thermalReadingFromJson(map('thermalEnd')),
      pmCleared: j['pmCleared']! as bool,
      cpuOpenEndOffsetMs: (j['cpuOpenEndOffsetMs'] as num?)?.toDouble(),
      invalidReason: j['invalidReason'] as String?,
      extra: ((j['extra'] ?? const {}) as Map).cast<String, Object?>(),
    );
  }

  final String runId;
  final Scenario scenario;
  final String reader;
  final String book;

  /// Linha do tempo do driver (relógio do aparelho).
  final List<TimelineEvent> events;

  /// Deslocamento relógio → vídeo (limite inferior, `offsetMinMs`).
  final double? offsetMs;

  /// Limite superior do deslocamento (`offsetMaxMs`).
  final double? offsetMaxMs;

  /// Cada espera de página estável, em ordem (`polls` e duração).
  final List<StableWait> stableWaits;

  /// Medidas por gesto no vídeo (C, E-video).
  final List<GestureTiming>? gestures;

  /// Medidas por gesto no Perfetto (D, E-perfetto).
  final List<GestureJank>? jank;

  /// `video` ou `perfetto` (a resposta ao gesto).
  final String responseSource;
  final JankSource? jankSource;

  /// Camada de conteúdo mais frequente na sequência.
  final String? contentLayer;

  /// `dumpsys meminfo` por processo do app (A: depois de abrir; D/E: depois
  /// dos gestos).
  final Map<int, MemInfo>? pssByPid;

  /// Pids do app no começo e no fim da execução (iguais numa válida).
  final List<int> pidsStart;
  final List<int> pidsEnd;

  /// Mediana da distância rolada por swipe (px na escala do vídeo).
  final double? scrollPx;
  final ThermalReading thermalStart;
  final ThermalReading thermalEnd;

  /// `pm clear` antes da execução (leitores com `persistsPosition`, I2).
  final bool pmCleared;

  /// Cenário B: fim da abertura no trace − `text-stable` mediano da célula A
  /// (M5).
  final double? cpuOpenEndOffsetMs;

  /// Motivo da invalidade; `null` = válida.
  final String? invalidReason;

  /// Demais dados da execução (resumos, conferências, notas).
  final Map<String, Object?> extra;

  Map<String, Object?> toJson() => requireFiniteJson({
    'runId': runId,
    'scenario': scenario.cliName,
    'reader': reader,
    'book': book,
    'events': [for (final e in events) timelineEventToJson(e)],
    'offsetMs': offsetMs,
    'offsetMaxMs': offsetMaxMs,
    'stableWaits': [for (final s in stableWaits) stableWaitToJson(s)],
    'gestures': gestures?.map(gestureTimingToJson).toList(),
    'jank': jank?.map(gestureJankToJson).toList(),
    'responseSource': responseSource,
    'jankSource': jankSource?.name,
    'contentLayer': contentLayer,
    'pssByPid': pssByPid == null
        ? null
        : {
            for (final e in pssByPid!.entries)
              '${e.key}': memInfoToJson(e.value),
          },
    'pidsStart': pidsStart,
    'pidsEnd': pidsEnd,
    'scrollPx': scrollPx,
    'thermalStart': thermalReadingToJson(thermalStart),
    'thermalEnd': thermalReadingToJson(thermalEnd),
    'pmCleared': pmCleared,
    'cpuOpenEndOffsetMs': cpuOpenEndOffsetMs,
    'invalidReason': invalidReason,
    'extra': extra,
  });
}

/// Confere, recursivamente, que [json] não tem `double` não finito
/// ([ArgumentError] com o caminho) e o devolve.
T requireFiniteJson<T extends Object?>(T json) {
  void walk(Object? v, String path) {
    if (v is double && !v.isFinite) {
      throw ArgumentError.value(v, path, 'double não finito');
    }
    if (v is Map) {
      for (final e in v.entries) {
        walk(e.value, '$path.${e.key}');
      }
    } else if (v is List) {
      for (var i = 0; i < v.length; i++) {
        walk(v[i], '$path[$i]');
      }
    }
  }

  walk(json, r'$');
  return json;
}

Map<String, Object?> timelineEventToJson(TimelineEvent e) => e.toJson();
TimelineEvent timelineEventFromJson(Map<String, Object?> j) =>
    TimelineEvent.fromJson(j);

Map<String, Object?> stableWaitToJson(StableWait s) => s.toJson();
StableWait stableWaitFromJson(Map<String, Object?> j) => StableWait.fromJson(j);

Map<String, Object?> thermalReadingToJson(ThermalReading t) => t.toJson();
ThermalReading thermalReadingFromJson(Map<String, Object?> j) =>
    ThermalReading.fromJson(j);

Map<String, Object?> gestureTimingToJson(GestureTiming g) => g.toJson();

GestureTiming gestureTimingFromJson(Map<String, Object?> j) => GestureTiming(
  index: j['index']! as int,
  eventMs: _dbl(j['eventMs'])!,
  downMs: _dbl(j['downMs'])!,
  downFromTimeline: j['downFromTimeline']! as bool,
  responseMs: _dbl(j['responseMs']),
  responseSource: j['responseSource']! as String,
  responseLost: j['responseLost']! as bool,
  responseContaminated: j['responseContaminated']! as bool,
  upMs: _dbl(j['upMs'])!,
  upFromScript: j['upFromScript']! as bool,
  settleMs: _dbl(j['settleMs']),
  settleCensored: j['settleCensored']! as bool,
  videoDropped: j['videoDropped'] as int?,
  windowEndMs: _dbl(j['windowEndMs'])!,
  windowEndFromNextDown: j['windowEndFromNextDown']! as bool,
  scrollPx: j['scrollPx'] as int?,
);

Map<String, Object?> gestureJankToJson(GestureJank g) => g.toJson();

GestureJank gestureJankFromJson(Map<String, Object?> j) {
  final lost = j['lost'] as String?;
  if (lost != null) return GestureJank.lost(GestureLoss.values.byName(lost));
  return GestureJank(
    dropped: j['dropped']! as int,
    intervalsMs: [for (final x in j['intervalsMs']! as List) _dbl(x)!],
    jankTypes: (j['jankTypes']! as Map).cast<String, int>(),
    contentLayer: j['contentLayer']! as String,
    presented: j['presented']! as int,
    expected: j['expected']! as int,
    animationMs: _dbl(j['animationMs'])!,
    responseMs: _dbl(j['responseMs'])!,
  );
}

Map<String, Object?> memInfoToJson(MemInfo m) => {
  'totalPssKb': m.totalPssKb,
  'totalSwapPssKb': m.totalSwapPssKb,
  'graphicsKb': m.graphicsKb,
  'glMtrackKb': m.glMtrackKb,
  'nativeHeapKb': m.nativeHeapKb,
};

MemInfo memInfoFromJson(Map<String, Object?> j) => MemInfo(
  totalPssKb: j['totalPssKb']! as int,
  totalSwapPssKb: j['totalSwapPssKb']! as int,
  graphicsKb: j['graphicsKb']! as int,
  glMtrackKb: j['glMtrackKb']! as int,
  nativeHeapKb: j['nativeHeapKb']! as int,
);

double? _dbl(Object? v) => (v as num?)?.toDouble();
