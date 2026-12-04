// Linha do tempo de eventos do driver alinhada ao vídeo (C2).
//
// Cada ação do driver no aparelho grava o instante do relógio do aparelho
// (`date +%s%N` antes da ação). O toque de sincronia no começo da gravação
// aparece num quadro conhecido e liga os dois relógios. A incerteza do
// alinhamento (±1 quadro mais a latência de injeção do `input`, igual para
// todos) só posiciona os limites dos segmentos; nunca entra numa medida, que
// é sempre de quadro a quadro.

import 'video_frames.dart';

/// Duração de um quadro a 60 Hz, em ms.
const double frameMs = 16.67;

/// Instante (relógio do aparelho, ns) gravado pelo driver antes de uma ação:
/// `sync`, `amStart`, `meminfo`, `back`, `warmPress`, `gesture-<i>`, `stop`.
final class TimelineEvent {
  const TimelineEvent(this.name, this.deviceNs);

  factory TimelineEvent.fromJson(Map<String, Object?> json) =>
      TimelineEvent(json['name']! as String, json['deviceNs']! as int);

  final String name;
  final int deviceNs;

  Map<String, Object?> toJson() => {'name': name, 'deviceNs': deviceNs};
}

/// Eventos com o deslocamento do relógio do aparelho para o tempo do vídeo.
final class VideoTimeline {
  const VideoTimeline(this.events, this.offsetMs);

  final List<TimelineEvent> events;

  /// `tempo do vídeo = deviceNs / 1e6 + offsetMs`.
  final double offsetMs;

  /// Tempo no vídeo (ms) do primeiro evento chamado [name].
  double toVideoMs(String name) {
    for (final e in events) {
      if (e.name == name) return e.deviceNs / 1e6 + offsetMs;
    }
    throw StateError('evento ausente na linha do tempo: $name');
  }
}

/// Alinha [events] ao vídeo pelo primeiro quadro com toque na caixa `sync`.
///
/// Sem esse quadro (ou sem o evento `sync`) → `StateError('sem-sincronia')`.
VideoTimeline alignTimeline(List<TimelineEvent> events, List<FrameSummary> fs) {
  final sync = events.where((e) => e.name == 'sync').firstOrNull;
  final frame = fs.where((f) => f.touchIn.contains('sync')).firstOrNull;
  if (sync == null || frame == null) throw StateError('sem-sincronia');
  return VideoTimeline(events, frame.tMs - sync.deviceNs / 1e6);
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

/// Segmento do evento [startEvent] (menos um quadro, pela incerteza do
/// alinhamento) até o evento [endEvent].
Segment segmentBetween(
  VideoTimeline tl,
  String startEvent,
  String endEvent, {
  double frame = frameMs,
}) => Segment(tl.toVideoMs(startEvent) - frame, tl.toVideoMs(endEvent));
