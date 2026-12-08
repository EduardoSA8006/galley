// Tempo até o texto visível na abertura (spec §10.2), a conferência do
// atraso conhecido (I8) e o `frames/<run_id>.csv` (§13).

import '../config/campaign_config.dart';
import 'video_frames.dart';
import 'timeline.dart';

/// Abertura fria (processo novo) ou quente (processo vivo, toque em "Abrir").
enum OpenKind { cold, warm }

/// Resultado de uma abertura. Tempos de [firstInkMs] e [textStableMs] em ms
/// relativos ao quadro de início; [startMs] e [finalMs] no tempo do vídeo.
final class OpenTiming {
  const OpenTiming({
    required this.startMs,
    required this.firstInkMs,
    required this.textStableMs,
    required this.valid,
    required this.invalidReason,
    this.finalMs,
    this.finalMask,
  });

  /// Quadro de início; `null` se o segmento não tem início (`sem-inicio`).
  final double? startMs;
  final double? firstInkMs;
  final double? textStableMs;
  final bool valid;

  /// `sem-inicio`, `sem-quadro-estavel`, `sem-texto` ou
  /// `pagina-errada`.
  final String? invalidReason;

  /// Quadro final estável (o último do segmento), quando houver.
  final double? finalMs;
  final InkMask? finalMask;

  Map<String, Object?> toJson() => {
    'startMs': startMs,
    'firstInkMs': firstInkMs,
    'textStableMs': textStableMs,
    'finalMs': finalMs,
    'valid': valid,
    'invalidReason': invalidReason,
  };
}

/// Mede uma abertura olhando só os quadros com `tMs` em
/// `[segment.startMs, segment.endMs)`.
///
/// - Início: `cold` → primeiro quadro com `changedOutsideBars` (a janela
///   inicial do app; o tempo do sistema até ela fica de fora, igual para
///   todos); `warm` → o próprio `segment.startMs`, que é a injeção do UP do
///   toque em "Abrir" tirada do trace (o evento que dispara a ação), exata.
/// - Quadro final estável: o último do segmento, válido só se
///   `segment.endMs − última mudança na ROI ≥ stableHoldMs`. Sem quadros nesse
///   intervalo = sem mudança (o vídeo é esparso).
/// - Final sem tinta (`inkFraction ≤ t.inkFraction`: tela branca, erro claro)
///   → `sem-texto`; senão uma tela vazia "casaria" com o próprio final.
/// - `text-stable`: primeiro quadro a partir do início com IoU ≥ `iouStable`
///   com o final; `first-ink`: primeiro com `inkFraction` > `t.inkFraction`.
///   Na quente, a casca do leitor já tem tinta, então o `first-ink` quente
///   não é informativo (só o `text-stable`).
/// - [reference] dada e IoU(final, reference) < `iouReference` →
///   `pagina-errada`.
OpenTiming measureOpen(
  List<FrameSummary> fs, {
  required OpenKind kind,
  required Segment segment,
  required Thresholds t,
  InkMask? reference,
}) {
  OpenTiming invalid(String reason, {double? startMs, double? firstInkMs}) =>
      OpenTiming(
        startMs: startMs,
        firstInkMs: firstInkMs,
        textStableMs: null,
        valid: false,
        invalidReason: reason,
      );

  final inSeg = [
    for (final f in fs)
      if (segment.contains(f.tMs)) f,
  ];
  if (inSeg.isEmpty) return invalid('sem-inicio');
  final double startMs;
  final List<FrameSummary> after;
  switch (kind) {
    case OpenKind.cold:
      final startIdx = inSeg.indexWhere((f) => f.changedOutsideBars);
      if (startIdx < 0) return invalid('sem-inicio');
      startMs = inSeg[startIdx].tMs;
      after = inSeg.sublist(startIdx);
    case OpenKind.warm:
      startMs = segment.startMs;
      after = inSeg;
  }

  double? firstInk;
  for (final f in after) {
    if (inkFraction(f.ink) > t.inkFraction) {
      firstInk = f.tMs - startMs;
      break;
    }
  }

  final last = inSeg.last;
  final lastChange = inSeg
      .lastWhere((f) => f.changed, orElse: () => after.first)
      .tMs;
  if (segment.endMs - lastChange < t.stableHoldMs) {
    return invalid(
      'sem-quadro-estavel',
      startMs: startMs,
      firstInkMs: firstInk,
    );
  }
  if (inkFraction(last.ink) <= t.inkFraction) {
    return invalid('sem-texto', startMs: startMs, firstInkMs: firstInk);
  }

  // Sempre existe: o próprio quadro final tem IoU 1 com ele mesmo.
  final stable = after.firstWhere((f) => iou(f.ink, last.ink) >= t.iouStable);
  final wrongPage =
      reference != null && iou(last.ink, reference) < t.iouReference;
  return OpenTiming(
    startMs: startMs,
    firstInkMs: firstInk,
    textStableMs: stable.tMs - startMs,
    valid: !wrongPage,
    invalidReason: wrongPage ? 'pagina-errada' : null,
    finalMs: last.tMs,
    finalMask: last.ink,
  );
}

/// Conferência do medidor com o atraso conhecido de 500 ms (I8).
final class KnownDelayCheck {
  const KnownDelayCheck({
    required this.constantMs,
    required this.spreadMs,
    required this.spreadFrames,
    required this.ok,
  });

  /// Mediana − atraso esperado.
  final double constantMs;

  /// Máximo − mínimo.
  final double spreadMs;

  /// `round(spreadMs / frameMs)`: a regra é em quadros, porque um quadro mede
  /// 16,6–16,8 ms conforme o arredondamento dos `pts`.
  final int spreadFrames;

  /// `spreadFrames ≤ 1`.
  final bool ok;

  Map<String, Object?> toJson() => {
    'constantMs': constantMs,
    'spreadMs': spreadMs,
    'spreadFrames': spreadFrames,
    'ok': ok,
  };
}

/// Avalia as medidas do modo de atraso conhecido do `baseline`.
KnownDelayCheck evaluateKnownDelay(
  List<double> measuredMs, {
  double expectedMs = 500,
  double frameMs = 16.67,
}) {
  if (measuredMs.isEmpty) throw ArgumentError('sem medidas');
  final s = [...measuredMs]..sort();
  final n = s.length;
  final median = n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
  final spread = s.last - s.first;
  final frames = (spread / frameMs).round();
  return KnownDelayCheck(
    constantMs: median - expectedMs,
    spreadMs: spread,
    spreadFrames: frames,
    ok: frames <= 1,
  );
}

/// `frames/<run_id>.csv`: `t_ms,changed,ink_fraction,iou_final,touch`, uma
/// linha por quadro; `touch` = caixas com toque separadas por `|`.
String framesCsv(List<FrameSummary> fs, InkMask finalMask) {
  final b = StringBuffer('t_ms,changed,ink_fraction,iou_final,touch\n');
  for (final f in fs) {
    final touch = f.touchIn.toList()..sort();
    b
      ..write(f.tMs.toStringAsFixed(3))
      ..write(',')
      ..write(f.changed ? 1 : 0)
      ..write(',')
      ..write(inkFraction(f.ink).toStringAsFixed(6))
      ..write(',')
      ..write(iou(f.ink, finalMask).toStringAsFixed(4))
      ..write(',')
      ..write(touch.join('|'))
      ..write('\n');
  }
  return b.toString();
}
