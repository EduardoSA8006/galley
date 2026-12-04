// Latência de virada e de rolagem medida no vídeo (spec §10.3).
//
// Os gestos vêm da linha do tempo (`gesture-<i>`, gravados pelo `gestures.sh`
// antes de cada `input swipe` e convertidos para o tempo do vídeo pelo limite
// inferior do deslocamento, `VideoTimeline.toVideoMs`). Como na abertura
// (Task 8), o alinhamento só posiciona as janelas; as medidas são de quadro a
// quadro, e o que não dá para medir sem viés nunca é encurtado em silêncio:
// fica marcado no gesto (assentamento censurado, resposta perdida) ou, quando
// compromete a sequência inteira, invalida a execução (`StateError`).
//
// O vídeo é esparso (o `screenrecord` só emite quadro quando a tela muda):
// intervalo sem quadro = tela parada.

import 'dart:math' as math;
import 'dart:typed_data';

import '../config/campaign_config.dart';
import 'timeline.dart';
import 'video_frames.dart';

/// Deslocamento máximo procurado por vsync entre dois quadros consecutivos da
/// rolagem (escala com os vsyncs de uma lacuna do vídeo).
const int maxScrollShiftPx = 200;

/// Folga do `up` observado além da duração do roteiro: um par com/sem
/// `gestureEnd` fora de `[down + roteiro / 2, down + roteiro + folga]` não é o
/// fim do dedo (ex.: a sombra de um page-flip passando pela caixa).
const double upSlackMs = 100;

/// Medidas de um gesto. Tempos absolutos ([eventMs], [downMs], [upMs],
/// [windowEndMs]) no tempo do vídeo; [responseMs] e [settleMs] são durações.
final class GestureTiming {
  const GestureTiming({
    required this.index,
    required this.eventMs,
    required this.downMs,
    required this.downFromTimeline,
    required this.responseMs,
    required this.responseSource,
    required this.responseLost,
    required this.responseContaminated,
    required this.upMs,
    required this.upFromScript,
    required this.settleMs,
    required this.settleCensored,
    required this.videoDropped,
    required this.windowEndMs,
    required this.windowEndFromNextDown,
    this.scrollPx,
  });

  /// Posição do gesto na sequência, a partir de 1 (o `i` de `gesture-<i>`).
  final int index;

  /// Evento `gesture-<i>` no tempo do vídeo (limite inferior).
  final double eventMs;

  /// Quadro do círculo na caixa `gestureStart` (`ACTION_DOWN`); com
  /// `touchOverText: false`, o próprio [eventMs] ([downFromTimeline]).
  final double downMs;
  final bool downFromTimeline;

  /// Do [downMs] ao primeiro quadro que muda a ROI fora da faixa do gesto;
  /// `null` quando [responseSource] é `perfetto` ou com [responseLost].
  final double? responseMs;

  /// `video` ou `perfetto` (o `turn-response` sai do `analyzeGesture` da
  /// Task 11 quando o círculo não se separa do texto).
  final String responseSource;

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

  /// Primeiro quadro sem o círculo na caixa `gestureEnd` depois de um com ele
  /// (`ACTION_UP`), dentro do intervalo plausível; senão `downMs + duração do
  /// roteiro` ([upFromScript]).
  final double upMs;
  final bool upFromScript;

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

  /// Fim da janela do gesto: o `down` observado do gesto seguinte
  /// ([windowEndFromNextDown]) ou o limite conservador
  /// (`próximo evento` ou `stop`, menos `alignmentMarginMs`).
  final double windowEndMs;
  final bool windowEndFromNextDown;

  /// Rolagem (gesto vertical): soma dos deslocamentos do conteúdo entre
  /// quadros consecutivos, positiva quando o conteúdo sobe; `null` na virada
  /// e com [responseLost].
  final int? scrollPx;

  Map<String, Object?> toJson() => {
    'index': index,
    'eventMs': eventMs,
    'downMs': downMs,
    'downFromTimeline': downFromTimeline,
    'responseMs': responseMs,
    'responseSource': responseSource,
    'responseLost': responseLost,
    'responseContaminated': responseContaminated,
    'upMs': upMs,
    'upFromScript': upFromScript,
    'settleMs': settleMs,
    'settleCensored': settleCensored,
    'videoDropped': videoDropped,
    'windowEndMs': windowEndMs,
    'windowEndFromNextDown': windowEndFromNextDown,
    'scrollPx': scrollPx,
  };
}

/// Mede cada gesto de [fs] (o vídeo inteiro, em ordem de tempo).
///
/// Janelas:
/// - busca do `down` do gesto *i*: `[evento − 1 quadro, próximo evento −
///   alignmentMarginMs)` (o último até `stopMs − alignmentMarginMs`). O efeito
///   de uma ação nunca aparece antes do seu evento (limite inferior do
///   deslocamento), então essa janela só contém o toque deste gesto. Ela
///   cobre a janela inteira, não só `evento + 100 ms`: o `input` leva
///   100–300 ms (spec §10.1) para injetar o toque.
/// - medida do gesto *i* (resposta, `up`, assentamento): do `down` até o
///   `down` **observado** do gesto seguinte (com [touchOverText]); sem ele (o
///   último gesto, ou sem [touchOverText]) até o limite conservador acima. O
///   limite conservador tira `s + latência` (≈ 100–600 ms) do intervalo entre
///   gestos, o que penalizaria as animações longas.
///
/// Por gesto:
/// - `down`: com [touchOverText], primeiro quadro da busca com
///   `'gestureStart'` em `touchIn`; o quadro anterior (no vídeo inteiro) não
///   pode já ter o círculo ali (o toque começou antes da janela) →
///   `StateError('toque-ambiguo: i')`; sem o círculo →
///   `StateError('toque-nao-visto: i')`. Sem [touchOverText], o círculo não
///   se separa do texto: `down = evento` (`downFromTimeline`),
///   `responseMs = null`, `responseSource = 'perfetto'`, e as caixas de toque
///   são ignoradas (também no `up`).
/// - resposta: primeiro quadro com `changedOutsideBand` depois do `down` que
///   **começa** uma mudança: se uma mudança fora da faixa já corria no `down`
///   (a anterior a menos de `animationGapMs`), os quadros dela, encadeados com
///   intervalos `< animationGapMs`, não são resposta. Nenhum quadro assim na
///   janela → `responseLost` (o gesto fica sem medidas, a execução segue).
/// - `responseContaminated`: algum quadro `changed` em
///   `[down − settleQuietMs, down)` (a ROI ainda mudava: o gesto anterior não
///   assentou), ou o gesto anterior `responseLost`.
/// - `up`: primeiro quadro sem `'gestureEnd'` depois de um com ele, aceito
///   só em `[down + roteiro / 2, down + roteiro + upSlackMs]`; senão
///   `down + scriptedDurationMs` (`upFromScript`).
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
/// Execução inválida (`StateError`): número de eventos diferente de
/// [expectedGestures] → `gestos: <n> de <expectedGestures>`; gestos com
/// `responseLost` acima de `t.maxLostGestureFraction` →
/// `respostas-perdidas: <k> de <n>`.
List<GestureTiming> measureGestures(
  List<FrameSummary> fs, {
  required List<double> gestureEventsMs,
  required int expectedGestures,
  required Thresholds t,
  required bool vertical,
  required double scriptedDurationMs,
  required bool touchOverText,
  required double stopMs,
}) {
  final n = gestureEventsMs.length;
  if (n != expectedGestures) {
    throw StateError('gestos: $n de $expectedGestures');
  }
  for (var i = 1; i < n; i++) {
    if (gestureEventsMs[i] <= gestureEventsMs[i - 1]) {
      throw ArgumentError('eventos de gesto fora de ordem: $gestureEventsMs');
    }
  }
  if (n > 0 && stopMs <= gestureEventsMs.last) {
    throw ArgumentError('stop ($stopMs) antes do último gesto');
  }

  // Índices dos quadros com tMs em [from, to).
  List<int> framesIn(double from, double to) {
    final first = fs.indexWhere((f) => f.tMs >= from);
    if (first < 0) return const [];
    return [for (var k = first; k < fs.length && fs[k].tMs < to; k++) k];
  }

  double conservativeEnd(int i) =>
      (i + 1 < n ? gestureEventsMs[i + 1] : stopMs) - alignmentMarginMs;

  // 1ª passada: os `down` (precisam todos existir antes das janelas).
  final downs = <double>[];
  for (var i = 0; i < n; i++) {
    final event = gestureEventsMs[i];
    if (!touchOverText) {
      downs.add(event);
      continue;
    }
    final search = framesIn(event - frameMs, conservativeEnd(i));
    final k = search.firstWhere(
      (k) => fs[k].touchIn.contains('gestureStart'),
      orElse: () => -1,
    );
    if (k < 0) throw StateError('toque-nao-visto: ${i + 1}');
    if (k > 0 && fs[k - 1].touchIn.contains('gestureStart')) {
      throw StateError('toque-ambiguo: ${i + 1}');
    }
    downs.add(fs[k].tMs);
  }

  final out = <GestureTiming>[];
  for (var i = 0; i < n; i++) {
    final down = downs[i];
    final fromNextDown = touchOverText && i + 1 < n;
    final winEnd = fromNextDown ? downs[i + 1] : conservativeEnd(i);
    final win = framesIn(down, winEnd);

    // ACTION_UP.
    double? seenUp;
    if (touchOverText) {
      var sawEnd = false;
      for (final k in win) {
        if (fs[k].tMs <= down) continue;
        final has = fs[k].touchIn.contains('gestureEnd');
        if (has) {
          sawEnd = true;
        } else if (sawEnd) {
          seenUp = fs[k].tMs;
          break;
        }
      }
      if (seenUp != null &&
          (seenUp < down + scriptedDurationMs / 2 ||
              seenUp > down + scriptedDurationMs + upSlackMs)) {
        seenUp = null;
      }
    }
    final up = seenUp ?? down + scriptedDurationMs;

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
      eventMs: gestureEventsMs[i],
      downMs: down,
      downFromTimeline: !touchOverText,
      responseMs: touchOverText ? responseMs : null,
      responseSource: touchOverText ? 'video' : 'perfetto',
      responseLost: lost,
      responseContaminated: contaminated,
      upMs: up,
      upFromScript: seenUp == null,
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
