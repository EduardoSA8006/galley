// Linha do tempo de eventos do driver mapeada ao vídeo (C2, sonda do toque).
//
// Cada ação do driver no aparelho grava o REALTIME (`date +%s%N`) antes da
// ação. O MP4 do `screenrecord` traz o BOOTTIME de cada quadro e o offset
// REALTIME − BOOTTIME (trilha Winscope, `screenrecord_meta.dart`), então o
// mapa evento → vídeo é exato (µs), sem toque de sincronia nem intervalo de
// incerteza. Os instantes que vêm do trace (toques injetados, já em BOOTTIME)
// entram direto. MONOTONIC (`eventTimeNano`, `uptimeMillis`) nunca entra aqui
// sem conversão: no A13, BOOTTIME − MONOTONIC ≈ 205 s.
//
// O efeito de uma ação gravada em E só aparece num quadro composto depois de
// E, então o segmento `[E_início, E_fim)` contém o quadro de início verdadeiro
// e não contém o efeito da ação seguinte. O que sobra é a quantização do
// vídeo esparso (o quadro existe no instante da composição).

import 'screenrecord_meta.dart';

/// Duração de um quadro a 60 Hz, em ms.
const double frameMs = 16.67;

/// Instante (REALTIME, ns, `date +%s%N`) gravado pelo driver antes de uma
/// ação: `record`, `amStart`, `meminfo`, `back`, `warmPress`, `gesture-<i>`,
/// `stop`.
final class TimelineEvent {
  const TimelineEvent(this.name, this.deviceNs);

  factory TimelineEvent.fromJson(Map<String, Object?> json) =>
      TimelineEvent(json['name']! as String, json['deviceNs']! as int);

  final String name;
  final int deviceNs;

  Map<String, Object?> toJson() => {'name': name, 'deviceNs': deviceNs};
}

/// Eventos do driver e do trace no relógio do vídeo.
final class VideoTimeline {
  const VideoTimeline(this.events, this.meta, {this.bootEvents = const {}});

  /// Eventos do driver (REALTIME).
  final List<TimelineEvent> events;

  /// Trilha Winscope do MP4.
  final ScreenrecordMeta meta;

  /// Instantes já em BOOTTIME (do trace), por nome; têm precedência sobre
  /// [events] (ex.: `warmPress-up`, `gesture-3-down`).
  final Map<String, int> bootEvents;

  /// BOOTTIME (ns) do evento [name].
  int toBootNs(String name) {
    final b = bootEvents[name];
    if (b != null) return b;
    for (final e in events) {
      if (e.name == name) return meta.realtimeToBoot(e.deviceNs);
    }
    throw StateError('evento ausente na linha do tempo: $name');
  }

  /// Instante (ms do vídeo) do evento [name]: exato.
  double toVideoMs(String name) => meta.bootToVideoMs(toBootNs(name));

  /// `videoMs − REALTIME ms` (constante do mapa, para o `RunDetail`).
  double get offsetMs => -(meta.realToBootOffsetNs + meta.startBootNs) / 1e6;
}

/// Liga [events] ao vídeo pela trilha [meta] (com os instantes do trace em
/// [bootEvents]).
VideoTimeline alignTimeline(
  List<TimelineEvent> events,
  ScreenrecordMeta meta, {
  Map<String, int> bootEvents = const {},
}) => VideoTimeline(events, meta, bootEvents: bootEvents);

/// Intervalo `[startMs, endMs)` do vídeo.
final class Segment {
  const Segment(this.startMs, this.endMs);

  final double startMs;
  final double endMs;

  bool contains(double tMs) => tMs >= startMs && tMs < endMs;

  @override
  String toString() => 'Segment($startMs, $endMs)';
}

/// Segmento do evento [startEvent] ao evento [endEvent], exato.
Segment segmentBetween(VideoTimeline tl, String startEvent, String endEvent) =>
    Segment(tl.toVideoMs(startEvent), tl.toVideoMs(endEvent));
