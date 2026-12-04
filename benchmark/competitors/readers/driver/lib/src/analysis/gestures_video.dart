// Latência de virada e de rolagem medida no vídeo (spec §10.3).
//
// Os gestos vêm da linha do tempo (`gesture-<i>`, gravados pelo `gestures.sh`
// antes de cada `input swipe` e convertidos para o tempo do vídeo pelo limite
// inferior do deslocamento, `VideoTimeline.toVideoMs`). Como na abertura
// (Task 8), o alinhamento só posiciona as janelas; as medidas são de quadro a
// quadro, e o que não dá para medir sem viés invalida a execução
// (`StateError`), nunca é encurtado em silêncio.
//
// O vídeo é esparso (o `screenrecord` só emite quadro quando a tela muda):
// intervalo sem quadro = tela parada.

import 'dart:math' as math;
import 'dart:typed_data';

import '../config/campaign_config.dart';
import 'timeline.dart';
import 'video_frames.dart';

/// Deslocamento máximo procurado entre dois quadros consecutivos da rolagem.
const int maxScrollShiftPx = 200;

/// Medidas de um gesto. Tempos absolutos ([eventMs], [downMs], [upMs]) no
/// tempo do vídeo; [responseMs] e [settleMs] são durações.
final class GestureTiming {
  const GestureTiming({
    required this.index,
    required this.eventMs,
    required this.downMs,
    required this.downFromTimeline,
    required this.responseMs,
    required this.responseSource,
    required this.upMs,
    required this.upFromScript,
    required this.settleMs,
    required this.videoDropped,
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
  /// `null` quando [responseSource] é `perfetto`.
  final double? responseMs;

  /// `video` ou `perfetto` (o `turn-response` sai do `analyzeGesture` da
  /// Task 11 quando o círculo não se separa do texto).
  final String responseSource;

  /// Primeiro quadro sem o círculo na caixa `gestureEnd` depois de um com ele
  /// (`ACTION_UP`); sem esse par, `downMs + duração do script`
  /// ([upFromScript]).
  final double upMs;
  final bool upFromScript;

  /// Do [upMs] ao último quadro que muda a ROI antes de `settleQuietMs`
  /// parados (≥ 0).
  final double settleMs;

  /// Quadros perdidos no vídeo entre a resposta e o assentamento.
  final int videoDropped;

  /// Rolagem (gesto vertical): soma dos deslocamentos do conteúdo entre
  /// quadros consecutivos, positiva quando o conteúdo sobe; `null` na virada.
  final int? scrollPx;

  Map<String, Object?> toJson() => {
    'index': index,
    'eventMs': eventMs,
    'downMs': downMs,
    'downFromTimeline': downFromTimeline,
    'responseMs': responseMs,
    'responseSource': responseSource,
    'upMs': upMs,
    'upFromScript': upFromScript,
    'settleMs': settleMs,
    'videoDropped': videoDropped,
    'scrollPx': scrollPx,
  };
}

/// Mede cada gesto de [fs] (o vídeo inteiro, em ordem de tempo).
///
/// A janela do gesto *i* vai de `evento − 1 quadro` a
/// `próximo evento − alignmentMarginMs` (o último vai até
/// `stopMs − alignmentMarginMs`, ou ao fim do vídeo sem [stopMs]): o efeito
/// de uma ação nunca aparece antes do seu evento, que usa o limite inferior
/// do deslocamento.
///
/// - `down`: com [touchOverText], primeiro quadro da janela com
///   `'gestureStart'` em `touchIn`. A busca cobre a janela inteira, não só
///   `evento + 100 ms`: o evento é o limite inferior do alinhamento e o
///   `input` leva 100–300 ms (spec §10.1) para injetar o toque. O quadro
///   anterior (no vídeo inteiro) não pode já ter o círculo ali — o toque
///   começou antes da janela → `StateError('toque-ambiguo: i')`. Sem o
///   círculo → `StateError('toque-nao-visto: i')`. Sem [touchOverText], o
///   círculo não se separa do texto: `down = evento`
///   (`downFromTimeline`), `responseMs = null` e `responseSource =
///   'perfetto'`, e as caixas de toque são ignoradas (também no `up`).
/// - resposta: primeiro quadro com `changedOutsideBand` depois do `down`;
///   sem nenhum na janela (virada perdida) → `StateError('sem-resposta: i')`.
/// - `up`: primeiro quadro sem `'gestureEnd'` depois de um com ele; sem esse
///   par, `down + scriptedDurationMs` (`upFromScript`).
/// - assentamento: a partir do quadro da resposta, os quadros `changed`
///   encadeados até um intervalo de `settleQuietMs` parados contado a partir
///   de `max(última mudança, up)` (mudanças com o dedo ainda na tela sempre
///   encadeiam); `settleMs = max(última mudança, up) − up`. Se a janela acaba
///   antes desse intervalo → `StateError('sem-assentamento: i')`.
/// - `videoDropped`: entre o quadro da resposta e o da última mudança,
///   `Σ round(Δ / vsyncMs) − 1` para `Δ > dropFactor × vsyncMs`.
/// - `scrollPx` ([vertical]): soma, em cada par de quadros consecutivos
///   do quadro da resposta ao da última mudança (o primeiro par começa no
///   quadro anterior à resposta), do melhor deslocamento do `rowProfile` em
///   `±maxScrollShiftPx`.
///
/// `gestureEventsMs.length != expectedGestures` →
/// `StateError('gestos: <n> de <expectedGestures>')`.
List<GestureTiming> measureGestures(
  List<FrameSummary> fs, {
  required List<double> gestureEventsMs,
  required int expectedGestures,
  required Thresholds t,
  required bool vertical,
  required double scriptedDurationMs,
  required bool touchOverText,
  double? stopMs,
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

  final out = <GestureTiming>[];
  for (var i = 0; i < n; i++) {
    final id = i + 1;
    final event = gestureEventsMs[i];
    final next = i + 1 < n ? gestureEventsMs[i + 1] : stopMs;
    final winStart = event - frameMs;
    final winEnd = next == null ? double.infinity : next - alignmentMarginMs;
    final first = fs.indexWhere((f) => f.tMs >= winStart);
    final win = first < 0
        ? const <int>[]
        : [for (var k = first; k < fs.length && fs[k].tMs < winEnd; k++) k];

    // ACTION_DOWN.
    final double down;
    if (touchOverText) {
      final k = win.firstWhere(
        (k) => fs[k].touchIn.contains('gestureStart'),
        orElse: () => -1,
      );
      if (k < 0) throw StateError('toque-nao-visto: $id');
      if (k > 0 && fs[k - 1].touchIn.contains('gestureStart')) {
        throw StateError('toque-ambiguo: $id');
      }
      down = fs[k].tMs;
    } else {
      down = event;
    }

    // Primeira mudança fora da faixa do gesto.
    final resp = win.firstWhere(
      (k) => fs[k].tMs > down && fs[k].changedOutsideBand,
      orElse: () => -1,
    );
    if (resp < 0) throw StateError('sem-resposta: $id');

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
    }
    final up = seenUp ?? down + scriptedDurationMs;

    // Assentamento.
    var last = resp;
    for (final k in win) {
      if (k <= resp || !fs[k].changed) continue;
      if (fs[k].tMs - math.max(fs[last].tMs, up) >= t.settleQuietMs) break;
      last = k;
    }
    final settleEnd = math.max(fs[last].tMs, up);
    if (winEnd - settleEnd < t.settleQuietMs) {
      throw StateError('sem-assentamento: $id');
    }

    // Quadros perdidos entre a resposta e a última mudança.
    var dropped = 0;
    for (var k = resp + 1; k <= last; k++) {
      final d = fs[k].tMs - fs[k - 1].tMs;
      if (d > t.dropFactor * t.vsyncMs) dropped += (d / t.vsyncMs).round() - 1;
    }

    int? scroll;
    if (vertical) {
      var sum = 0;
      var prev = resp > 0 ? rowProfile(fs[resp - 1].ink) : null;
      for (var k = resp; k <= last; k++) {
        final cur = rowProfile(fs[k].ink);
        if (prev != null) sum += bestRowShift(prev, cur);
        prev = cur;
      }
      scroll = sum;
    }

    out.add(
      GestureTiming(
        index: id,
        eventMs: event,
        downMs: down,
        downFromTimeline: !touchOverText,
        responseMs: touchOverText ? fs[resp].tMs - down : null,
        responseSource: touchOverText ? 'video' : 'perfetto',
        upMs: up,
        upFromScript: seenUp == null,
        settleMs: settleEnd - up,
        videoDropped: dropped,
        scrollPx: scroll,
      ),
    );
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
