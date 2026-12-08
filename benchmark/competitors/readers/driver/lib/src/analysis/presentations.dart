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

/// Borda do contador `BufferTX - <camada>` que conta como apresentação.
enum BufferTxEdge {
  /// Descida: o SurfaceFlinger travou (latch) o buffer para a próxima
  /// composição.
  decrement(-1),

  /// Subida: o app entregou o buffer.
  increment(1);

  const BufferTxEdge(this.sign);

  /// Valor do `$txEdge` no `buffer_tx.sql`.
  final int sign;
}

/// Hipótese do BufferTX em uso (I3). A Task 18 confere contra o
/// FrameTimeline e o vídeo; se a subida casar melhor, troca só esta linha.
const BufferTxEdge bufferTxEdge = BufferTxEdge.decrement;

/// SQL pronto da [source] para o pacote [pkg]: `layers.sql` ou
/// `buffer_tx.sql` com a borda [edge] e a deduplicação de meio vsync.
String presentationSql(
  JankSource source, {
  required String pkg,
  required Thresholds t,
  BufferTxEdge edge = bufferTxEdge,
}) => renderSql(loadPerfettoSql(source.sqlFile), {
  'pkg': pkg,
  'txEdge': edge.sign,
  'txMinGapNs': (t.vsyncMs / 2 * 1e6).round(),
});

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

/// Por que um gesto ficou sem medida (I1). O gesto perdido fica fora das
/// medidas, mas conta na fração perdida da sequência: falha do leitor conta
/// contra ele.
enum GestureLoss {
  /// Nenhum `deliverInputEvent` do app na janela do gesto.
  noInput,

  /// Nenhuma apresentação de camada do pacote entre a entrada e o fim da
  /// janela.
  noPresentation,
}

/// Medidas de um gesto na camada de conteúdo, ou o gesto perdido ([lost]
/// ≠ `null`, medidas `null`).
final class GestureJank {
  const GestureJank({
    required int this.dropped,
    required List<double> this.intervalsMs,
    required Map<String, int> this.jankTypes,
    required String this.contentLayer,
    required int this.presented,
    required int this.expected,
    required double this.animationMs,
    required double this.responseMs,
  }) : lost = null;

  /// Gesto perdido: sem nenhuma medida.
  const GestureJank.lost(GestureLoss this.lost)
    : dropped = null,
      intervalsMs = null,
      jankTypes = null,
      contentLayer = null,
      presented = null,
      expected = null,
      animationMs = null,
      responseMs = null;

  /// Motivo da perda; `null` no gesto medido.
  final GestureLoss? lost;

  /// `Σ round(Δ / vsync) − 1` dos intervalos `Δ > dropFactor × vsync` dentro
  /// da janela, inclusive as paradas longas no meio da animação (I2).
  final int? dropped;

  /// Intervalos entre apresentações consecutivas da camada de conteúdo na
  /// janela.
  final List<double>? intervalsMs;

  /// Contagem por motivo do `jank_type` na janela (um `jank_type` com vários
  /// motivos conta em cada um; `null` e `None` ficam de fora).
  final Map<String, int>? jankTypes;

  /// Camada com mais apresentações na janela.
  final String? contentLayer;

  /// Apresentações da camada de conteúdo na janela (I5).
  final int? presented;

  /// `round(animationMs / vsync) + 1`: os quadros que uma animação a 60 Hz
  /// sem perda apresentaria do primeiro ao último quadro da janela,
  /// paradas incluídas (I5).
  final int? expected;

  /// Da primeira à última apresentação da camada de conteúdo na janela.
  final double? animationMs;

  /// Primeira apresentação da camada de conteúdo − entrada: o
  /// `turn-response` de reserva da Task 10.
  final double? responseMs;

  Map<String, Object?> toJson() => {
    'lost': lost?.name,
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
/// Janela do gesto (I2): de [inputTsNs] (o DOWN) até [windowEndNs], o fim
/// do `turn-settle` medido no vídeo pela Task 10, ou o fim da janela do
/// gesto se o settle foi censurado (a Task 17 converte para o relógio do
/// trace e passa o limite tardio da incerteza do alinhamento). A janela
/// **não** fecha numa lacuna de apresentações: parada longa no meio da
/// virada conta como quadros perdidos e entra em `max`/`p99`. Também nunca
/// passa de [nextInputTsNs].
///
/// - Apresentações em `(inputTsNs, fim]`; camada de conteúdo = a de mais
///   apresentações nesse trecho (empate: a que apresentou primeiro).
/// - [inputTsNs] `null` → [GestureLoss.noInput]; nenhuma apresentação no
///   trecho → [GestureLoss.noPresentation] (nada lança: o gesto perdido
///   conta na fração perdida do [summarizeJank]).
GestureJank analyzeGesture(
  List<Presentation> ps, {
  required int? inputTsNs,
  int? nextInputTsNs,
  required int windowEndNs,
  required Thresholds t,
}) {
  if (inputTsNs == null) return const GestureJank.lost(GestureLoss.noInput);
  final end = nextInputTsNs != null && nextInputTsNs - 1 < windowEndNs
      ? nextInputTsNs - 1
      : windowEndNs;
  final inside =
      ps
          .where((x) => x.presentTsNs > inputTsNs && x.presentTsNs <= end)
          .toList()
        ..sort((a, b) => a.presentTsNs.compareTo(b.presentTsNs));
  if (inside.isEmpty) {
    return const GestureJank.lost(GestureLoss.noPresentation);
  }
  final counts = <String, int>{};
  for (final x in inside) {
    counts[x.layer] = (counts[x.layer] ?? 0) + 1;
  }
  // `inside` está em ordem de tempo e o mapa guarda a ordem de inserção:
  // no empate fica a camada que apresentou primeiro.
  final layer = counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  final window = inside.where((x) => x.layer == layer).toList();

  final intervals = [
    for (var i = 1; i < window.length; i++)
      (window[i].presentTsNs - window[i - 1].presentTsNs) / 1e6,
  ];
  final jank = <String, int>{};
  for (final x in window) {
    final j = x.jankType;
    if (j == null) continue;
    for (final reason in j.split(', ')) {
      if (reason == 'None') continue;
      jank[reason] = (jank[reason] ?? 0) + 1;
    }
  }
  final animationMs =
      (window.last.presentTsNs - window.first.presentTsNs) / 1e6;
  return GestureJank(
    dropped: droppedFrames(intervals, t),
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

/// Medidas de uma sequência de gestos. As medidas vêm só dos gestos medidos
/// (`null` se todos se perderam); [lost] e [valid] contam todos.
final class SequenceJank {
  const SequenceJank({
    required this.n,
    required this.lost,
    required this.valid,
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

  /// Gestos da sequência (medidos + perdidos).
  final int n;

  /// Gestos perdidos ([GestureJank.lost]).
  final int lost;

  /// `lost / n ≤ maxLostGestureFraction`; acima disso a execução é
  /// inválida (I1).
  final bool valid;

  double get lostFraction => lost / n;

  final double? droppedMedian;
  final int droppedSum;
  final double? fractionWithDrop;

  /// Percentis (posto mais próximo) e máximo de todos os intervalos dos
  /// gestos medidos juntos; `null` se nenhum teve dois quadros.
  final double? p50;
  final double? p90;
  final double? p99;
  final double? max;
  final double? presentedMedian;
  final double? expectedMedian;
  final double? animationMsMedian;
  final double? responseMsMedian;

  /// Camada de conteúdo → nº de gestos em que ela foi a de conteúdo.
  final Map<String, int> contentLayers;

  Map<String, Object?> toJson() => {
    'n': n,
    'lost': lost,
    'valid': valid,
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

/// Resume [gs] (I1: os perdidos ficam fora das medidas e contam na fração
/// perdida, comparada com `t.maxLostGestureFraction`). Lista vazia →
/// [ArgumentError].
SequenceJank summarizeJank(List<GestureJank> gs, Thresholds t) {
  if (gs.isEmpty) throw ArgumentError.value(gs, 'gs', 'lista vazia');
  final ok = [
    for (final g in gs)
      if (g.lost == null) g,
  ];
  final lost = gs.length - ok.length;
  final intervals = [for (final g in ok) ...g.intervalsMs!];
  double? pct(double q) => intervals.isEmpty ? null : percentile(intervals, q);
  double? med(Iterable<num> xs) {
    final l = [for (final x in xs) x.toDouble()];
    return l.isEmpty ? null : median(l);
  }

  final layers = <String, int>{};
  for (final g in ok) {
    layers[g.contentLayer!] = (layers[g.contentLayer!] ?? 0) + 1;
  }
  return SequenceJank(
    n: gs.length,
    lost: lost,
    valid: lost / gs.length <= t.maxLostGestureFraction,
    droppedMedian: med([for (final g in ok) g.dropped!]),
    droppedSum: ok.fold(0, (s, g) => s + g.dropped!),
    fractionWithDrop: ok.isEmpty
        ? null
        : ok.where((g) => g.dropped! > 0).length / ok.length,
    p50: pct(0.5),
    p90: pct(0.9),
    p99: pct(0.99),
    max: pct(1),
    presentedMedian: med([for (final g in ok) g.presented!]),
    expectedMedian: med([for (final g in ok) g.expected!]),
    animationMsMedian: med([for (final g in ok) g.animationMs!]),
    responseMsMedian: med([for (final g in ok) g.responseMs!]),
    contentLayers: Map.unmodifiable(layers),
  );
}

/// A comparação de quadros perdidos só vale entre leitores com janela de
/// animação comparável (I5): quem troca a página sem animação apresenta 1–2
/// quadros por gesto e, por definição, não "perde" quadro. Sem gesto medido
/// → `false`.
bool jankComparable(SequenceJank s, Thresholds t) =>
    (s.expectedMedian ?? 0) >= t.minAnimationFrames;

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

/// Entrada de um gesto para o [analyzeGesture]: `inputTsNs` `null` = gesto
/// sem entrada ([GestureLoss.noInput]).
typedef GestureInput = ({int? inputTsNs, int? nextInputTsNs});

/// Por gesto *i* (início em [gestureStartNs]`[i]`), a primeira entrada em
/// `[início_i, início_{i+1})` (`null` se não houver: o gesto vira perdido, a
/// sequência não cai) e a próxima entrada existente a partir de
/// `início_{i+1}` (`null` no último ou se não houver mais nenhuma).
///
/// [gestureStartNs] vem dos marcadores `gesture-<i>` ou, com o
/// `trace_marker` negado, dos `TimelineEvent` convertidos pelo `clock.sql`.
List<GestureInput> firstInputPerGesture(
  List<int> gestureStartNs,
  List<int> inputTsNs,
) {
  final inputs = List<int>.of(inputTsNs)..sort();
  int? firstFrom(int start, int? end) =>
      inputs.where((x) => x >= start && (end == null || x < end)).firstOrNull;
  return [
    for (var i = 0; i < gestureStartNs.length; i++)
      (
        inputTsNs: firstFrom(
          gestureStartNs[i],
          i + 1 < gestureStartNs.length ? gestureStartNs[i + 1] : null,
        ),
        nextInputTsNs: i + 1 < gestureStartNs.length
            ? firstFrom(gestureStartNs[i + 1], null)
            : null,
      ),
  ];
}

/// Motivo de invalidação da B quando o trace acaba antes de 1 s parado.
const String noQuietEndReason = 'sem-fim-quieto';

/// Fim da abertura tirado do próprio trace (CPU do cenário B): a última
/// apresentação da camada de conteúdo (a de mais apresentações depois de
/// [startNs]) antes de [quietMs] sem apresentação dela.
///
/// [stableAtNs] (relógio do trace): um instante em que o driver já viu a
/// página final (a 1ª captura do par igual da espera estável). Uma pausa
/// antes dele não encerra a abertura: o leitor pode ler o livro mais de
/// [quietMs] sem pintar nada (epub_view e cosmos_epub no A13, Task 18) e o
/// texto só aparece depois.
///
/// [traceEndNs]: o fim dos dados do trace. O fim da abertura exige
/// [quietMs] parado **dentro** do trace: se a camada apresenta até menos de
/// [quietMs] do fim dos dados, o trace foi cortado antes de a abertura
/// acabar e a CPU dela não se mede → `StateError('sem-fim-quieto')` (Task
/// 18: no A13 o galley segue apresentando a cada ~150 ms depois do texto).
///
/// Nenhuma apresentação depois de [startNs] → [StateError].
int openEndNs(
  List<Presentation> ps, {
  required int startNs,
  int quietMs = 1000,
  int? stableAtNs,
  int? traceEndNs,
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
  var quiet = false;
  for (final x in content.skip(1)) {
    if (x.presentTsNs - last >= quietMs * 1000000 &&
        (stableAtNs == null || x.presentTsNs > stableAtNs)) {
      quiet = true;
      break;
    }
    last = x.presentTsNs;
  }
  if (!quiet && traceEndNs != null && traceEndNs - last < quietMs * 1000000) {
    throw StateError(noQuietEndReason);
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
