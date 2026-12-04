// Linha do tempo de eventos do driver alinhada ao vídeo (C2).
//
// Cada ação do driver no aparelho grava o instante do relógio do aparelho
// (`date +%s%N` antes da ação). O toque de sincronia no começo da gravação
// aparece num quadro conhecido e liga os dois relógios.
//
// O `input` leva 100–300 ms (spec §10.1), variável de uma chamada para outra,
// para injetar o toque. Por isso o driver grava o relógio **antes** (`sync`) e
// **depois** (`syncAfter`) do toque de sincronia: a injeção caiu entre os dois,
// e o deslocamento relógio → vídeo fica num intervalo
// `[quadro − syncAfter, quadro − sync]`. Os segmentos usam o limite
// **inferior** nas duas pontas: o efeito de uma ação gravada em E nunca
// aparece antes de `E + offsetMin`, então o início do segmento sempre contém o
// quadro de início verdadeiro e o fim nunca contém o efeito da ação seguinte.
// O alinhamento só posiciona os limites; as medidas são de quadro a quadro.

import 'video_frames.dart';

/// Duração de um quadro a 60 Hz, em ms.
const double frameMs = 16.67;

/// Margem dos limites dos segmentos: o quadro de sincronia e o quadro do
/// efeito de cada ação são, cada um, quantizados em até 1 quadro.
const double alignmentMarginMs = 2 * frameMs;

/// Instante (relógio do aparelho, ns) gravado pelo driver antes de uma ação:
/// `sync`, `amStart`, `meminfo`, `back`, `warmPress`, `gesture-<i>`, `stop`;
/// e **depois** do toque de sincronia: `syncAfter` (obrigatório; o escritor
/// da linha do tempo é da Task 16/17).
final class TimelineEvent {
  const TimelineEvent(this.name, this.deviceNs);

  factory TimelineEvent.fromJson(Map<String, Object?> json) =>
      TimelineEvent(json['name']! as String, json['deviceNs']! as int);

  final String name;
  final int deviceNs;

  Map<String, Object?> toJson() => {'name': name, 'deviceNs': deviceNs};
}

/// Eventos com o intervalo do deslocamento relógio do aparelho → vídeo.
final class VideoTimeline {
  const VideoTimeline(this.events, this.offsetMinMs, this.offsetMaxMs);

  final List<TimelineEvent> events;

  /// `quadro de sincronia − syncAfter`: limite inferior do deslocamento.
  final double offsetMinMs;

  /// `quadro de sincronia − sync`: limite superior.
  final double offsetMaxMs;

  /// Largura do intervalo (≈ latência do `input` de sincronia).
  double get uncertaintyMs => offsetMaxMs - offsetMinMs;

  /// Instante mais cedo (ms do vídeo) em que o efeito do primeiro evento
  /// chamado [name] pode aparecer: `deviceNs / 1e6 + offsetMinMs`.
  double toVideoMs(String name) {
    for (final e in events) {
      if (e.name == name) return e.deviceNs / 1e6 + offsetMinMs;
    }
    throw StateError('evento ausente na linha do tempo: $name');
  }
}

/// Alinha [events] ao vídeo pelo quadro em que o círculo aparece na caixa
/// `sync` (borda de subida: o quadro anterior não tem toque ali).
///
/// - Sem esse quadro, sem `sync` ou sem `syncAfter` (ou `syncAfter < sync`)
///   → `StateError('sem-sincronia')`.
/// - Toque já no primeiro quadro do vídeo (o papel de parede casa com a
///   assinatura, ou a gravação começou tarde) → `StateError('sincronia-ambigua')`.
VideoTimeline alignTimeline(List<TimelineEvent> events, List<FrameSummary> fs) {
  final before = events.where((e) => e.name == 'sync').firstOrNull;
  final after = events.where((e) => e.name == 'syncAfter').firstOrNull;
  final idx = fs.indexWhere((f) => f.touchIn.contains('sync'));
  if (before == null ||
      after == null ||
      after.deviceNs < before.deviceNs ||
      idx < 0) {
    throw StateError('sem-sincronia');
  }
  if (idx == 0) throw StateError('sincronia-ambigua');
  final t = fs[idx].tMs;
  return VideoTimeline(
    events,
    t - after.deviceNs / 1e6,
    t - before.deviceNs / 1e6,
  );
}

/// Intervalo `[startMs, endMs)` do vídeo.
final class Segment {
  const Segment(this.startMs, this.endMs);

  final double startMs;
  final double endMs;

  bool contains(double tMs) => tMs >= startMs && tMs < endMs;

  @override
  String toString() => 'Segment($startMs, $endMs)';
}

/// Segmento conservador do evento [startEvent] ao evento [endEvent], com o
/// limite inferior do deslocamento nas duas pontas e [margin] a menos em cada
/// uma: o início nunca corta o quadro de início verdadeiro e o fim nunca
/// inclui o efeito de [endEvent].
Segment segmentBetween(
  VideoTimeline tl,
  String startEvent,
  String endEvent, {
  double margin = alignmentMarginMs,
}) =>
    Segment(tl.toVideoMs(startEvent) - margin, tl.toVideoMs(endEvent) - margin);
