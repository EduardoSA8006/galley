// Latência de virada e de rolagem medida no vídeo (spec §10.3).
//
// O DOWN e o UP de cada gesto vêm do trace só-`input` (instante exato da
// injeção no InputDispatcher, `input_touches.dart`), convertidos para o tempo
// do vídeo pela trilha Winscope do MP4 (`VideoTimeline`, exato em µs). As
// medidas são de quadro a quadro, e o que não dá para medir sem viés nunca é
// encurtado em silêncio: fica marcado no gesto (assentamento censurado,
// resposta perdida, contaminação) ou, quando compromete a sequência inteira,
// invalida a execução (`StateError`).
//
// O vídeo é esparso (o `screenrecord` só emite quadro quando a tela muda):
// intervalo sem quadro = tela parada.

import 'dart:math' as math;
import 'dart:typed_data';

import '../config/campaign_config.dart';
import 'video_frames.dart';

/// Deslocamento máximo procurado por vsync entre dois quadros consecutivos da
/// rolagem (escala com os vsyncs de uma lacuna do vídeo).
const int maxScrollShiftPx = 200;

/// DOWN e UP de um gesto no tempo do vídeo (ms), vindos do trace.
typedef GestureTouchMs = ({double downMs, double upMs});

/// Medidas de um gesto. Tempos absolutos ([downMs], [upMs], [windowEndMs])
/// no tempo do vídeo; [responseMs] e [settleMs] são durações.
final class GestureTiming {
  const GestureTiming({
    required this.index,
    required this.downMs,
    required this.responseMs,
    required this.responseLost,
    required this.responseContaminated,
    required this.upMs,
    required this.settleMs,
    required this.settleCensored,
    required this.videoDropped,
    required this.windowEndMs,
    required this.windowEndFromNextDown,
    this.scrollPx,
    this.captureDuringSettle = false,
  });

  /// Posição do gesto na sequência, a partir de 1 (`gesture-<index − 1>`).
  final int index;

  /// Injeção do DOWN (trace), no tempo do vídeo: o início da resposta.
  final double downMs;

  /// Do [downMs] ao primeiro quadro que muda a ROI fora da faixa do gesto;
  /// `null` com [responseLost].
  final double? responseMs;

  /// Nenhuma mudança fora da faixa na janela do gesto (virada ou rolagem
  /// perdida, ou resposta depois do gesto seguinte). O gesto fica fora de
  /// todas as medidas; a execução só cai acima de `maxLostGestureFraction`.
  final bool responseLost;

  /// O gesto começou com a ROI ainda mudando: um quadro `changed` a menos de
  /// `settleQuietMs` antes do [downMs] (o gesto anterior não assentou), ou o
  /// gesto anterior ficou [responseLost] (a resposta atrasada dele cairia
  /// aqui). [responseMs] fica no relatório, mas sai das estatísticas de
  /// resposta. Não conta para `maxLostGestureFraction`.
  final bool responseContaminated;

  /// Injeção do UP (trace), no tempo do vídeo: o início do assentamento.
  final double upMs;

  /// Do [upMs] ao último quadro que muda a ROI antes de `settleQuietMs`
  /// parados (≥ 0). Com [settleCensored], a animação não parou dentro da
  /// janela e o valor é o tempo disponível (`windowEndMs − upMs`), um limite
  /// inferior. `null` com [responseLost].
  final double? settleMs;
  final bool settleCensored;

  /// Quadros perdidos no vídeo do quadro da resposta ao da última mudança
  /// encadeada dentro da janela (também quando censurado); `null` com
  /// [responseLost].
  final int? videoDropped;

  /// Fim da janela do gesto: o DOWN do gesto seguinte
  /// ([windowEndFromNextDown]) ou, no último, o `stop`.
  final double windowEndMs;
  final bool windowEndFromNextDown;

  /// Rolagem (gesto vertical): soma dos deslocamentos do conteúdo entre
  /// quadros consecutivos, positiva quando o conteúdo sobe; `null` na virada
  /// e com [responseLost].
  final int? scrollPx;

  /// Uma captura da espera estável (`screencap`, ~0,85 s e ~1 s de CPU) caiu
  /// entre o DOWN e o fim do assentamento + `settleQuietMs` (I3): o
  /// assentamento sai das estatísticas ([captureFlags]).
  final bool captureDuringSettle;

  /// Cópia com [captureDuringSettle].
  GestureTiming withCaptureFlag(bool v) => GestureTiming(
    index: index,
    downMs: downMs,
    responseMs: responseMs,
    responseLost: responseLost,
    responseContaminated: responseContaminated,
    upMs: upMs,
    settleMs: settleMs,
    settleCensored: settleCensored,
    videoDropped: videoDropped,
    windowEndMs: windowEndMs,
    windowEndFromNextDown: windowEndFromNextDown,
    scrollPx: scrollPx,
    captureDuringSettle: v,
  );

  Map<String, Object?> toJson() => {
    'index': index,
    'downMs': downMs,
    'responseMs': responseMs,
    'responseLost': responseLost,
    'responseContaminated': responseContaminated,
    'upMs': upMs,
    'settleMs': settleMs,
    'settleCensored': settleCensored,
    'videoDropped': videoDropped,
    'windowEndMs': windowEndMs,
    'windowEndFromNextDown': windowEndFromNextDown,
    'scrollPx': scrollPx,
    'captureDuringSettle': captureDuringSettle,
  };
}

/// Duração de uma captura da espera estável no A13 (Task 16: ~0,85 s).
const double captureMs = 900;

/// Fim da parte medida de um gesto: o fim do assentamento + `settleQuietMs`
/// (o intervalo parado que o fecha); censurado → o fim da janela.
double measuredEndMs(GestureTiming g, Thresholds t) => g.settleCensored
    ? g.windowEndMs
    : g.upMs + (g.settleMs ?? 0) + t.settleQuietMs;

/// Marca `captureDuringSettle` nos gestos (não perdidos) cuja parte medida
/// `[down, measuredEndMs)` cruza alguma captura `[início, fim)` (tempos do
/// vídeo, [captures]).
List<GestureTiming> captureFlags(
  List<GestureTiming> gs,
  List<(double, double)> captures,
  Thresholds t,
) => [
  for (final g in gs)
    g.responseLost
        ? g
        : g.withCaptureFlag(
            captures.any((c) => c.$1 < measuredEndMs(g, t) && c.$2 > g.downMs),
          ),
];

/// Intervalos das capturas: do instante gravado (antes do `screencap`) até
/// `captureMs` depois ou, antes disso, a ação seguinte do driver (que só
/// roda quando a captura voltou). [eventsMs] = (nome, tempo do vídeo) de
/// todos os eventos, em qualquer ordem.
List<(double, double)> captureIntervals(List<(String, double)> eventsMs) {
  final sorted = [...eventsMs]..sort((a, b) => a.$2.compareTo(b.$2));
  final out = <(double, double)>[];
  for (var i = 0; i < sorted.length; i++) {
    if (sorted[i].$1 != 'capture') continue;
    final c = sorted[i].$2;
    var end = c + captureMs;
    for (var j = i + 1; j < sorted.length; j++) {
      if (sorted[j].$1 == 'capture') continue;
      if (sorted[j].$2 < end) end = sorted[j].$2;
      break;
    }
    out.add((c, end));
  }
  return out;
}

/// Confere as lacunas entre segmentos do vídeo ([gapsMs], `[fim do
/// segmento, 1º quadro do seguinte)`, tempos do vídeo) contra os gestos
/// (C1): uma lacuna só pode cair depois da parte medida de um gesto medido
/// (não perdido, não censurado) e terminar `settleQuietMs` antes do DOWN
/// seguinte (a contaminação olha esse intervalo). Senão →
/// `StateError('video-cortado: …')`.
void checkSegmentGaps(
  List<GestureTiming> gs,
  List<(double, double)> gapsMs,
  Thresholds t,
) {
  for (final (a, b) in gapsMs) {
    final before = gs.where((g) => g.downMs <= a).lastOrNull;
    final after = gs.where((g) => g.downMs > a).firstOrNull;
    if (before != null) {
      if (before.responseLost || before.settleCensored) {
        throw StateError('video-cortado: gesto ${before.index}');
      }
      if (a < measuredEndMs(before, t)) {
        throw StateError('video-cortado: gesto ${before.index}');
      }
    }
    if (after != null && b > after.downMs - t.settleQuietMs) {
      throw StateError('video-cortado: gesto ${after.index}');
    }
  }
}

/// Mede cada gesto de [fs] (o vídeo inteiro, em ordem de tempo) a partir dos
/// toques do trace ([touches], em ordem, no tempo do vídeo).
///
/// Janela do gesto *i*: do DOWN dele ao DOWN do seguinte (o último, até
/// [stopMs]). O mapa vídeo ↔ aparelho é exato, então a janela não perde
/// nada por incerteza de alinhamento.
///
/// Por gesto:
/// - resposta: primeiro quadro com `changedOutsideBand` depois do DOWN que
///   **começa** uma mudança: se uma mudança fora da faixa já corria no DOWN
///   (a anterior a menos de `animationGapMs`), os quadros dela, encadeados
///   com intervalos `< animationGapMs`, não são resposta. Nenhum quadro assim
///   na janela → `responseLost` (o gesto fica sem medidas, a execução segue).
/// - `responseContaminated`: algum quadro `changed` em
///   `[down − settleQuietMs, down)` (a ROI ainda mudava: o gesto anterior não
///   assentou), ou o gesto anterior `responseLost`.
/// - assentamento: a partir do quadro da resposta, os quadros `changed`
///   encadeados até um intervalo de `settleQuietMs` parados contado a partir
///   de `max(última mudança, up)` (mudanças com o dedo ainda na tela sempre
///   encadeiam); `settleMs = max(última mudança, up) − up`. Se a janela acaba
///   antes desse intervalo, `settleCensored` e `settleMs = fim da janela −
///   up` (limite inferior; nunca encurtado em silêncio).
/// - `videoDropped`: entre o quadro da resposta e o da última mudança,
///   `Σ round(Δ / vsyncMs) − 1` para `Δ > dropFactor × vsyncMs`.
/// - `scrollPx` ([vertical]): soma, em cada par de quadros consecutivos do
///   quadro anterior à resposta ao da última mudança, do melhor deslocamento
///   do `rowProfile` em `±maxScrollShiftPx × max(1, round(Δ / vsyncMs))`.
///
/// Execução inválida (`StateError`): número de toques diferente de
/// [expectedGestures] → `gestos: <n> de <expectedGestures>`; gestos com
/// `responseLost` acima de `t.maxLostGestureFraction` →
/// `respostas-perdidas: <k> de <n>`.
List<GestureTiming> measureGestures(
  List<FrameSummary> fs, {
  required List<GestureTouchMs> touches,
  required int expectedGestures,
  required Thresholds t,
  required bool vertical,
  required double stopMs,
}) {
  final n = touches.length;
  if (n != expectedGestures) {
    throw StateError('gestos: $n de $expectedGestures');
  }
  for (var i = 0; i < n; i++) {
    if (touches[i].upMs < touches[i].downMs ||
        (i > 0 && touches[i].downMs <= touches[i - 1].downMs)) {
      throw ArgumentError('toques fora de ordem: $touches');
    }
  }
  if (n > 0 && stopMs <= touches.last.downMs) {
    throw ArgumentError('stop ($stopMs) antes do último gesto');
  }

  // Índices dos quadros com tMs em [from, to).
  List<int> framesIn(double from, double to) {
    final first = fs.indexWhere((f) => f.tMs >= from);
    if (first < 0) return const [];
    return [for (var k = first; k < fs.length && fs[k].tMs < to; k++) k];
  }

  final out = <GestureTiming>[];
  for (var i = 0; i < n; i++) {
    final down = touches[i].downMs;
    final up = touches[i].upMs;
    final fromNextDown = i + 1 < n;
    final winEnd = fromNextDown ? touches[i + 1].downMs : stopMs;
    final win = framesIn(down, winEnd);

    GestureTiming timing({
      double? responseMs,
      required bool lost,
      required bool contaminated,
      double? settleMs,
      bool censored = false,
      int? dropped,
      int? scroll,
    }) => GestureTiming(
      index: i + 1,
      downMs: down,
      responseMs: responseMs,
      responseLost: lost,
      responseContaminated: contaminated,
      upMs: up,
      settleMs: settleMs,
      settleCensored: censored,
      videoDropped: dropped,
      windowEndMs: winEnd,
      windowEndFromNextDown: fromNextDown,
      scrollPx: scroll,
    );

    // Quadros antes do down (no vídeo inteiro).
    final firstAtDown = fs.indexWhere((f) => f.tMs >= down);
    final before = firstAtDown < 0 ? fs.length : firstAtDown;
    var stillChanging = false;
    double? lastOutside;
    for (var k = before - 1; k >= 0; k--) {
      final f = fs[k];
      if (down - f.tMs >= t.settleQuietMs) break;
      if (f.changed) stillChanging = true;
      if (f.changedOutsideBand) {
        lastOutside = f.tMs;
        break;
      }
    }
    final contaminated =
        stillChanging || (out.isNotEmpty && out.last.responseLost);

    // Primeira mudança fora da faixa que começa depois do down: a cadeia já
    // em curso no down (intervalos < animationGapMs) não é resposta.
    var chainTail = lastOutside != null && down - lastOutside < t.animationGapMs
        ? lastOutside
        : null;
    var resp = -1;
    for (final k in win) {
      final f = fs[k];
      if (f.tMs <= down || !f.changedOutsideBand) continue;
      if (chainTail != null && f.tMs - chainTail < t.animationGapMs) {
        chainTail = f.tMs;
        continue;
      }
      resp = k;
      break;
    }
    if (resp < 0) {
      out.add(timing(lost: true, contaminated: contaminated));
      continue;
    }

    // Assentamento.
    var last = resp;
    for (final k in win) {
      if (k <= resp || !fs[k].changed) continue;
      if (fs[k].tMs - math.max(fs[last].tMs, up) >= t.settleQuietMs) break;
      last = k;
    }
    var settleEnd = math.max(fs[last].tMs, up);
    final censored = winEnd - settleEnd < t.settleQuietMs;
    if (censored) settleEnd = math.max(winEnd, up);

    // Quadros perdidos entre a resposta e a última mudança.
    var dropped = 0;
    for (var k = resp + 1; k <= last; k++) {
      final d = fs[k].tMs - fs[k - 1].tMs;
      if (d > t.dropFactor * t.vsyncMs) dropped += (d / t.vsyncMs).round() - 1;
    }

    int? scroll;
    if (vertical) {
      var sum = 0;
      for (var k = math.max(resp, 1); k <= last; k++) {
        final vsyncs = ((fs[k].tMs - fs[k - 1].tMs) / t.vsyncMs).round();
        sum += bestRowShift(
          rowProfile(fs[k - 1].ink),
          rowProfile(fs[k].ink),
          maxPx: maxScrollShiftPx * math.max(1, vsyncs),
        );
      }
      scroll = sum;
    }

    out.add(
      timing(
        responseMs: fs[resp].tMs - down,
        lost: false,
        contaminated: contaminated,
        settleMs: settleEnd - up,
        censored: censored,
        dropped: dropped,
        scroll: scroll,
      ),
    );
  }

  final lost = out.where((g) => g.responseLost).length;
  if (n > 0 && lost / n > t.maxLostGestureFraction) {
    throw StateError('respostas-perdidas: $lost de $n');
  }
  return out;
}

/// Deslocamento `s` (em `±maxPx`) que melhor leva o perfil [prev] ao [cur]:
/// `cur[y] ≈ prev[y + s]`, ou seja, `s > 0` quando o conteúdo sobe. Mede a
/// média de `|Δ|` nas linhas sobrepostas (pelo menos metade da altura);
/// empate → o menor `|s|` (um trecho sem tinta não inventa rolagem).
int bestRowShift(
  Uint16List prev,
  Uint16List cur, {
  int maxPx = maxScrollShiftPx,
}) {
  final h = math.min(prev.length, cur.length);
  final limit = math.min(maxPx, h - (h + 1) ~/ 2);
  var best = 0;
  var bestScore = double.infinity;
  for (var a = 0; a <= limit; a++) {
    for (final s in a == 0 ? const [0] : [a, -a]) {
      final y0 = math.max(0, -s);
      final y1 = math.min(h, h - s);
      var sum = 0;
      for (var y = y0; y < y1; y++) {
        final d = cur[y] - prev[y + s];
        sum += d < 0 ? -d : d;
      }
      final score = sum / (y1 - y0);
      if (score < bestScore) {
        bestScore = score;
        best = s;
      }
    }
  }
  return best;
}

/// A página final da sequência é a da referência (calibração): IoU ≥
/// `iouReference`. Falso = virada perdida ou dupla (execução inválida).
bool finalPageMatches(InkMask last, InkMask reference, Thresholds t) =>
    iou(last, reference) >= t.iouReference;
