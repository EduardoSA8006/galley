// Espera de página estável (C2): decide quando o driver segue. A medida e o
// critério de estabilidade continuam sendo os do vídeo (Task 8).

import 'dart:math' as math;

import '../analysis/ink.dart' show Rect;
import '../config/campaign_config.dart' show Thresholds;
import 'device.dart';

/// Resultado de [waitStable] (`polls` vai para o `RunDetail`).
final class StableWait {
  const StableWait({
    required this.stable,
    required this.polls,
    required this.elapsedMs,
    this.captureNs = const [],
  });

  factory StableWait.fromJson(Map<String, Object?> j) => StableWait(
    stable: j['stable']! as bool,
    polls: j['polls']! as int,
    elapsedMs: j['elapsedMs']! as int,
    captureNs: [for (final x in (j['captureNs'] ?? const []) as List) x as int],
  );

  final bool stable;
  final int polls;
  final int elapsedMs;

  /// Instante (REALTIME do aparelho, antes do `screencap`) de cada captura,
  /// em ordem (carry 3: vão para a linha do tempo).
  final List<int> captureNs;

  /// Motivo de invalidar a execução quando não estabilizou.
  String? get invalidReason => stable ? null : 'sem-pagina-estavel';

  Map<String, Object?> toJson() => {
    'stable': stable,
    'polls': polls,
    'elapsedMs': elapsedMs,
    'captureNs': captureNs,
  };
}

/// `max(stableMinFirstPollMs, stableFirstPollFactor × mediana)` do
/// text-stable da calibração para o leitor e o livro ([medianMs] nulo = sem
/// calibração, só o mínimo).
int firstPollMsFor(Thresholds t, {double? medianMs}) => math.max(
  t.stableMinFirstPollMs,
  medianMs == null ? 0 : (t.stableFirstPollFactor * medianMs).ceil(),
);

/// Espera [firstPollMs], depois lê [Device.roiHash] a cada [pollMs]; estável
/// quando duas leituras consecutivas (com [pollMs] de intervalo) dão o mesmo
/// hash. Sem estabilizar até [timeoutMs] desde o começo → `stable: false`
/// (execução inválida `'sem-pagina-estavel'`).
///
/// O intervalo entre leituras (1 s na campanha) é maior que qualquer latência
/// plausível de resposta a um gesto: "parada por um intervalo" não é só a
/// pausa antes de uma resposta atrasada. Antes de cada gesto, o orquestrador
/// chama esta espera para não herdar a animação do gesto anterior.
Future<StableWait> waitStable(
  Device d,
  Rect roiPx, {
  required int firstPollMs,
  required int pollMs,
  required int timeoutMs,
  required Clock clock,
}) async {
  final t0 = clock.nowMs();
  final captures = <int>[];
  Future<String> capture() async {
    final c = await d.roiHash(roiPx);
    captures.add(c.deviceNs);
    return c.hash;
  }

  await clock.delay(Duration(milliseconds: firstPollMs));
  var prev = await capture();
  var polls = 1;
  while (clock.nowMs() - t0 + pollMs <= timeoutMs) {
    await clock.delay(Duration(milliseconds: pollMs));
    final h = await capture();
    polls++;
    if (h == prev) {
      return StableWait(
        stable: true,
        polls: polls,
        elapsedMs: clock.nowMs() - t0,
        captureNs: captures,
      );
    }
    prev = h;
  }
  return StableWait(
    stable: false,
    polls: polls,
    elapsedMs: clock.nowMs() - t0,
    captureNs: captures,
  );
}
