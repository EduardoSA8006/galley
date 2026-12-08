import 'package:galley_bench_readers/src/analysis/gestures_video.dart';
import 'package:galley_bench_readers/src/stats/gestures.dart';
import 'package:test/test.dart';

import '../support/frames.dart' show thresholds;

/// Gesto medido: DOWN em [down], UP 150 ms depois, assentamento [settle].
GestureTiming g(
  int index,
  double down, {
  double settle = 100,
  bool lost = false,
  bool censored = false,
}) => GestureTiming(
  index: index,
  downMs: down,
  responseMs: lost ? null : 40,
  responseLost: lost,
  responseContaminated: false,
  upMs: down + 150,
  settleMs: lost ? null : settle,
  settleCensored: censored,
  videoDropped: lost ? null : 0,
  windowEndMs: down + 3000,
  windowEndFromNextDown: true,
);

Matcher cut(String m) =>
    throwsA(isA<StateError>().having((e) => e.message, 'message', contains(m)));

void main() {
  group('checkSegmentGaps (C1)', () {
    // Gestos a cada 3 s; parte medida do 1º: até 0 + 150 + 100 + 300 = 550.
    final gs = [g(1, 0), g(2, 3000), g(3, 6000)];

    test('lacuna entre o fim do assentamento e o DOWN seguinte → ok', () {
      checkSegmentGaps(gs, [(1000, 1800)], thresholds);
      checkSegmentGaps(gs, const [], thresholds);
    });

    test('lacuna dentro da parte medida de um gesto → video-cortado', () {
      // O assentamento + quietude do 1º vai até 550.
      expect(
        () => checkSegmentGaps(gs, [(500, 1800)], thresholds),
        cut('video-cortado: gesto 1'),
      );
      // A lacuna entra nos 300 ms antes do DOWN do 2º (contaminação).
      expect(
        () => checkSegmentGaps(gs, [(1000, 2800)], thresholds),
        cut('video-cortado: gesto 2'),
      );
    });

    test('lacuna depois de um gesto perdido ou censurado → video-cortado', () {
      final lost = [g(1, 0, lost: true), g(2, 3000)];
      expect(
        () => checkSegmentGaps(lost, [(1000, 1800)], thresholds),
        cut('video-cortado: gesto 1'),
      );
      final censored = [g(1, 0, censored: true), g(2, 3000)];
      expect(
        () => checkSegmentGaps(censored, [(1000, 1800)], thresholds),
        cut('video-cortado: gesto 1'),
      );
    });
  });

  group('capturas da espera estável (I3)', () {
    test('captureIntervals corta a captura na ação seguinte do driver', () {
      expect(
        captureIntervals([
          ('gesture-1', 5000),
          ('capture', 1000),
          ('capture', 2000),
          ('gesture-0', 0),
          ('capture', 4500),
        ]),
        [(1000, 1900), (2000, 2900), (4500, 5000)],
      );
    });

    test('captura no assentamento marca o gesto e o tira do assentamento', () {
      final gs = [for (var i = 0; i < 10; i++) g(i + 1, 3000.0 * i)];
      // Uma captura começa 400 ms depois do DOWN do 3º (antes do fim do
      // assentamento + quietude, em 550); as outras, 2 s depois.
      final caps = [
        (6400.0, 7300.0),
        for (var i = 0; i < 10; i++) (3000.0 * i + 2000, 3000.0 * i + 2900),
      ];
      final flagged = captureFlags(gs, caps, thresholds);
      expect(
        [
          for (final x in flagged)
            if (x.captureDuringSettle) x.index,
        ],
        [3],
      );
      final s = summarizeGestures(flagged, thresholds);
      expect(s.exclusions, {GestureExclusion.captureDuringSettle: 1});
      expect(s.settleUsed, 9);
      // A resposta (antes da captura) continua valendo.
      expect(s.responseUsed, 10);
    });

    test('gesto perdido não é marcado', () {
      final flagged = captureFlags(
        [g(1, 0, lost: true)],
        [(100, 200)],
        thresholds,
      );
      expect(flagged.single.captureDuringSettle, isFalse);
    });
  });
}
