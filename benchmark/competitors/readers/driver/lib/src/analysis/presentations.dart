// ignore_for_file: implementation_imports

// Quadros perdidos pelo SurfaceFlinger (spec §10.4, I5, I6, F17).
//
// O que todas as arquiteturas (Flutter na SurfaceView, WebView na janela da
// activity, platform views) têm em comum é o SurfaceFlinger: cada quadro que
// chega à tela é um buffer apresentado numa camada. A métrica usa só os
// instantes de apresentação por camada, não o jank que cada pacote informa.
//
// - Fonte principal: FrameTimeline (`layers.sql`); a apresentação de uma
//   fatia é `ts + dur` (o `ts` é o início do trabalho) e quadro descartado não
//   chegou à tela.
// - Plano B: contador `BufferTX - <camada>` do SurfaceFlinger
//   (`buffer_tx.sql`), para quando a `SurfaceView` do Flutter não aparece (ou
//   aparece mal) no FrameTimeline. A fonte é escolhida por leitor na Task 18.

import 'package:galley_benchmark/src/modes/stats.dart';

import '../config/campaign_config.dart';
import 'trace_processor.dart';

/// De onde vêm os instantes de apresentação (gravado em `calibration.json`
/// como `jankSource`).
enum JankSource {
  frameTimeline('layers.sql'),
  bufferTx('buffer_tx.sql');

  const JankSource(this.sqlFile);

  /// Consulta de `perfetto/` que produz as apresentações desta fonte.
  final String sqlFile;

  static JankSource parse(String name) => JankSource.values.firstWhere(
    (s) => s.name == name,
    orElse: () => throw FormatException('jankSource desconhecido: "$name"'),
  );
}

/// Um buffer apresentado numa camada.
final class Presentation {
  const Presentation({
    required this.presentTsNs,
    required this.layer,
    this.jankType,
  });

  /// Instante de apresentação, no relógio do trace (ns).
  final int presentTsNs;
  final String layer;

  /// `jank_type` do FrameTimeline (ex.: `None`, `App Deadline Missed,
  /// Buffer Stuffing`); `null` sem FrameTimeline ou sem valor.
  final String? jankType;
}

/// Apresentações do CSV do `layers.sql` ([JankSource.frameTimeline]: colunas
/// `present_ts, layer_name, present_type, jank_type`) ou do `buffer_tx.sql`
/// ([JankSource.bufferTx]: `present_ts, layer_name`), em ordem de tempo.
///
/// `Dropped Frame` fica de fora também aqui (o SQL já filtra). Coluna
/// ausente → [FormatException].
List<Presentation> parsePresentations(
  String csv, {
  required JankSource source,
}) {
  final cols = switch (source) {
    JankSource.frameTimeline => [
      'present_ts',
      'layer_name',
      'present_type',
      'jank_type',
    ],
    JankSource.bufferTx => ['present_ts', 'layer_name'],
  };
  requireHeader(csv, cols);
  final out = <Presentation>[
    for (final r in parseQueryCsv(csv))
      if (source == JankSource.bufferTx || r['present_type'] != 'Dropped Frame')
        Presentation(
          presentTsNs: requireInt(r, 'present_ts'),
          layer: requireColumn(r, 'layer_name'),
          jankType: source == JankSource.frameTimeline ? r['jank_type'] : null,
        ),
  ];
  out.sort((a, b) => a.presentTsNs.compareTo(b.presentTsNs));
  return out;
}

/// Medidas de um gesto na camada de conteúdo.
final class GestureJank {
  const GestureJank({
    required this.dropped,
    required this.intervalsMs,
    required this.jankTypes,
    required this.contentLayer,
    required this.presented,
    required this.expected,
    required this.animationMs,
    required this.responseMs,
  });

  /// `Σ round(Δ / vsync) − 1` dos intervalos `Δ > dropFactor × vsync`.
  final int dropped;

  /// Intervalos entre apresentações consecutivas na janela de animação.
  final List<double> intervalsMs;

  /// Contagem por motivo do `jank_type` na janela (um `jank_type` com vários
  /// motivos conta em cada um; `null` fica de fora).
  final Map<String, int> jankTypes;

  /// Camada com mais apresentações entre a entrada e a próxima entrada.
  final String contentLayer;

  /// Apresentações na janela de animação (I5).
  final int presented;

  /// `round(duração da janela / vsync) + 1`: os quadros que uma animação a
  /// 60 Hz sem perda apresentaria na mesma janela (I5).
  final int expected;

  /// Duração da janela de animação (da primeira à última apresentação).
  final double animationMs;

  /// Primeira apresentação da camada de conteúdo − entrada: o
  /// `turn-response` de reserva da Task 10.
  final double responseMs;

  Map<String, Object?> toJson() => {
    'dropped': dropped,
    'intervalsMs': intervalsMs,
    'jankTypes': jankTypes,
    'contentLayer': contentLayer,
    'presented': presented,
    'expected': expected,
    'animationMs': animationMs,
    'responseMs': responseMs,
  };
}

/// Mede um gesto cuja (primeira) entrada foi em [inputTsNs].
///
/// - Considera as apresentações em `(inputTsNs, nextInputTsNs)` (sem fim se
///   [nextInputTsNs] é `null`).
/// - Camada de conteúdo = a de mais apresentações nesse trecho (empate: a
///   que apresentou primeiro).
/// - Janela de animação = da primeira apresentação dela até a última antes
///   de um intervalo ≥ `animationGapMs`.
///
/// Nenhuma apresentação no trecho → `StateError('sem-apresentacao: …')`.
GestureJank analyzeGesture(
  List<Presentation> ps, {
  required int inputTsNs,
  int? nextInputTsNs,
  required Thresholds t,
}) {
  bool inRange(Presentation x) =>
      x.presentTsNs > inputTsNs &&
      (nextInputTsNs == null || x.presentTsNs < nextInputTsNs);
  final inside = ps.where(inRange).toList()
    ..sort((a, b) => a.presentTsNs.compareTo(b.presentTsNs));
  if (inside.isEmpty) {
    throw StateError('sem-apresentacao: entrada em $inputTsNs ns');
  }
  final counts = <String, int>{};
  for (final x in inside) {
    counts[x.layer] = (counts[x.layer] ?? 0) + 1;
  }
  // `inside` está em ordem de tempo e o mapa guarda a ordem de inserção:
  // no empate fica a camada que apresentou primeiro.
  final layer = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  final content = inside.where((x) => x.layer == layer).toList();

  final gapNs = t.animationGapMs * 1e6;
  final window = <Presentation>[content.first];
  for (final x in content.skip(1)) {
    if (x.presentTsNs - window.last.presentTsNs >= gapNs) break;
    window.add(x);
  }

  final intervals = [
    for (var i = 1; i < window.length; i++)
      (window[i].presentTsNs - window[i - 1].presentTsNs) / 1e6,
  ];
  final dropped = droppedFrames(intervals, t);
  final jank = <String, int>{};
  for (final x in window) {
    final j = x.jankType;
    if (j == null) continue;
    for (final reason in j.split(', ')) {
      jank[reason] = (jank[reason] ?? 0) + 1;
    }
  }
  final animationMs =
      (window.last.presentTsNs - window.first.presentTsNs) / 1e6;
  return GestureJank(
    dropped: dropped,
    intervalsMs: List.unmodifiable(intervals),
    jankTypes: Map.unmodifiable(jank),
    contentLayer: layer,
    presented: window.length,
    expected: (animationMs / t.vsyncMs).round() + 1,
    animationMs: animationMs,
    responseMs: (window.first.presentTsNs - inputTsNs) / 1e6,
  );
}

/// Quadros perdidos de uma lista de intervalos (ms): cada `Δ > dropFactor ×
/// vsync` conta `round(Δ / vsync) − 1`.
int droppedFrames(List<double> intervalsMs, Thresholds t) {
  var n = 0;
  for (final d in intervalsMs) {
    if (d > t.dropFactor * t.vsyncMs) n += (d / t.vsyncMs).round() - 1;
  }
  return n;
}

/// Medidas de uma sequência de gestos.
final class SequenceJank {
  const SequenceJank({
    required this.droppedMedian,
    required this.droppedSum,
    required this.fractionWithDrop,
    required this.p50,
    required this.p90,
    required this.p99,
    required this.max,
    required this.presentedMedian,
    required this.expectedMedian,
    required this.animationMsMedian,
    required this.responseMsMedian,
    required this.contentLayers,
  });

  final double droppedMedian;
  final int droppedSum;
  final double fractionWithDrop;

  /// Percentis (posto mais próximo) e máximo de todos os intervalos dos
  /// gestos juntos; `null` se nenhum gesto teve dois quadros.
  final double? p50;
  final double? p90;
  final double? p99;
  final double? max;
  final double presentedMedian;
  final double expectedMedian;
  final double animationMsMedian;
  final double responseMsMedian;

  /// Camada de conteúdo → nº de gestos em que ela foi a de conteúdo.
  final Map<String, int> contentLayers;

  Map<String, Object?> toJson() => {
    'droppedMedian': droppedMedian,
    'droppedSum': droppedSum,
    'fractionWithDrop': fractionWithDrop,
    'p50': p50,
    'p90': p90,
    'p99': p99,
    'max': max,
    'presentedMedian': presentedMedian,
    'expectedMedian': expectedMedian,
    'animationMsMedian': animationMsMedian,
    'responseMsMedian': responseMsMedian,
    'contentLayers': contentLayers,
  };
}

/// Resume [gs]; lista vazia → [ArgumentError].
SequenceJank summarizeJank(List<GestureJank> gs) {
  if (gs.isEmpty) throw ArgumentError.value(gs, 'gs', 'lista vazia');
  final intervals = [for (final g in gs) ...g.intervalsMs];
  double? pct(double q) => intervals.isEmpty ? null : percentile(intervals, q);
  final layers = <String, int>{};
  for (final g in gs) {
    layers[g.contentLayer] = (layers[g.contentLayer] ?? 0) + 1;
  }
  return SequenceJank(
    droppedMedian: median([for (final g in gs) g.dropped.toDouble()]),
    droppedSum: gs.fold(0, (s, g) => s + g.dropped),
    fractionWithDrop: gs.where((g) => g.dropped > 0).length / gs.length,
    p50: pct(0.5),
    p90: pct(0.9),
    p99: pct(0.99),
    max: pct(1),
    presentedMedian: median([for (final g in gs) g.presented.toDouble()]),
    expectedMedian: median([for (final g in gs) g.expected.toDouble()]),
    animationMsMedian: median([for (final g in gs) g.animationMs]),
    responseMsMedian: median([for (final g in gs) g.responseMs]),
    contentLayers: Map.unmodifiable(layers),
  );
}

/// A comparação de quadros perdidos só vale entre leitores com janela de
/// animação comparável (I5): quem troca a página sem animação apresenta 1–2
/// quadros por gesto e, por definição, não "perde" quadro.
bool jankComparable(SequenceJank s, Thresholds t) =>
    s.expectedMedian >= t.minAnimationFrames;

/// Conferência vídeo × Perfetto (§10.4): quadros perdidos por gesto pelos
/// dois instrumentos divergem se as medianas diferem em mais de 1 quadro.
bool crossCheckDiverges(List<int> video, List<int> perfetto) =>
    (median([for (final v in video) v.toDouble()]) -
            median([for (final v in perfetto) v.toDouble()]))
        .abs() >
    1;

/// Marcador do `markers.sql` (fatia `gesture-<i>` do `trace_marker`).
final class Marker {
  const Marker({required this.tsNs, required this.durNs, required this.name});

  final int tsNs;
  final int durNs;
  final String name;
}

/// Linhas do `markers.sql` (`ts, dur, name`), na ordem do CSV.
List<Marker> parseMarkers(String csv) {
  requireHeader(csv, const ['ts', 'dur', 'name']);
  return [
    for (final r in parseQueryCsv(csv))
      Marker(
        tsNs: requireInt(r, 'ts'),
        durNs: requireInt(r, 'dur'),
        name: requireColumn(r, 'name'),
      ),
  ];
}

/// Inícios dos gestos pelos marcadores `gesture-<i>`, em ordem de `i`.
/// Índice repetido ou faltando (0..n−1) → [StateError].
List<int> gestureStartsFromMarkers(List<Marker> markers) {
  final byIndex = <int, int>{};
  for (final m in markers) {
    if (!m.name.startsWith('gesture-')) continue;
    final i = int.tryParse(m.name.substring('gesture-'.length));
    if (i == null) continue;
    if (byIndex.containsKey(i)) {
      throw StateError('marcador repetido: ${m.name}');
    }
    byIndex[i] = m.tsNs;
  }
  for (var i = 0; i < byIndex.length; i++) {
    if (!byIndex.containsKey(i)) {
      throw StateError('marcador ausente: gesture-$i');
    }
  }
  return [for (var i = 0; i < byIndex.length; i++) byIndex[i]!];
}

/// Instantes (ns) do `input.sql`: um `deliverInputEvent` por evento de
/// entrada (DOWN, vários MOVE, UP), em ordem de tempo.
List<int> parseInputs(String csv) {
  requireHeader(csv, const ['ts']);
  return [for (final r in parseQueryCsv(csv)) requireInt(r, 'ts')]..sort();
}

/// Entrada de um gesto para o [analyzeGesture].
typedef GestureInput = ({int inputTsNs, int? nextInputTsNs});

/// Por gesto *i* (início em [gestureStartNs]`[i]`), a primeira entrada em
/// `[início_i, início_{i+1})` e a primeira do gesto seguinte (`null` no
/// último). Gesto sem entrada na janela → `StateError('sem-entrada: <i>')`.
///
/// [gestureStartNs] vem dos marcadores `gesture-<i>` ou, com o
/// `trace_marker` negado, dos `TimelineEvent` convertidos pelo `clock.sql`.
List<GestureInput> firstInputPerGesture(
  List<int> gestureStartNs,
  List<int> inputTsNs,
) {
  final inputs = List<int>.of(inputTsNs)..sort();
  final first = <int>[];
  for (var i = 0; i < gestureStartNs.length; i++) {
    final start = gestureStartNs[i];
    final end = i + 1 < gestureStartNs.length ? gestureStartNs[i + 1] : null;
    final hit = inputs
        .where((x) => x >= start && (end == null || x < end))
        .firstOrNull;
    if (hit == null) throw StateError('sem-entrada: $i');
    first.add(hit);
  }
  return [
    for (var i = 0; i < first.length; i++)
      (
        inputTsNs: first[i],
        nextInputTsNs: i + 1 < first.length ? first[i + 1] : null,
      ),
  ];
}

/// Fim da abertura tirado do próprio trace (CPU do cenário B): a última
/// apresentação da camada de conteúdo (a de mais apresentações depois de
/// [startNs]) antes de [quietMs] sem apresentação dela.
///
/// Nenhuma apresentação depois de [startNs] → [StateError].
int openEndNs(
  List<Presentation> ps, {
  required int startNs,
  int quietMs = 1000,
}) {
  final after = ps.where((x) => x.presentTsNs >= startNs).toList()
    ..sort((a, b) => a.presentTsNs.compareTo(b.presentTsNs));
  if (after.isEmpty) {
    throw StateError('sem-apresentacao: abertura em $startNs ns');
  }
  final counts = <String, int>{};
  for (final x in after) {
    counts[x.layer] = (counts[x.layer] ?? 0) + 1;
  }
  final layer = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  final content = after.where((x) => x.layer == layer);
  var last = content.first.presentTsNs;
  for (final x in content.skip(1)) {
    if (x.presentTsNs - last >= quietMs * 1000000) break;
    last = x.presentTsNs;
  }
  return last;
}

/// Deslocamento `trace − REALTIME` (ns) do primeiro instantâneo do
/// `clock.sql` que tem o REALTIME (`clock_id` 1): o relógio do driver
/// (`date +%s%N`) somado a ele cai no relógio do trace. Plano B quando o
/// `trace_marker` é negado.
int realtimeToTraceOffsetNs(String csv) {
  requireHeader(csv, const ['snapshot_id', 'clock_id', 'clock_value', 'ts']);
  for (final r in parseQueryCsv(csv)) {
    if (requireInt(r, 'clock_id') == 1) {
      return requireInt(r, 'ts') - requireInt(r, 'clock_value');
    }
  }
  throw StateError('clock_snapshot sem REALTIME');
}
