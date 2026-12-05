import 'package:galley_bench_readers/src/analysis/gestures_video.dart';
import 'package:galley_bench_readers/src/stats/gestures.dart';
import 'package:test/test.dart';

import '../support/frames.dart' show thresholds;

/// Gesto medido no vídeo (só os campos que o resumo usa importam).
GestureTiming g(
  int index, {
  double? response = 100,
  double? settle = 200,
  bool lost = false,
  bool contaminated = false,
  bool censored = false,
  String source = 'video',
}) => GestureTiming(
  index: index,
  eventMs: index * 1500.0,
  downMs: index * 1500.0,
  downFromTimeline: false,
  responseMs: lost ? null : response,
  responseSource: source,
  responseLost: lost,
  responseContaminated: contaminated,
  upMs: index * 1500.0 + 150,
  upFromScript: false,
  settleMs: lost ? null : settle,
  settleCensored: censored,
  videoDropped: lost ? null : 0,
  windowEndMs: index * 1500.0 + 1500,
  windowEndFromNextDown: true,
);

/// 30 gestos limpos, resposta `100 + i` e assentamento `200 + i`.
List<GestureTiming> clean() => [
  for (var i = 1; i <= 30; i++) g(i, response: 100.0 + i, settle: 200.0 + i),
];

void main() {
  group('censoredMedian', () {
    test('sem censura → mediana exata', () {
      final m = censoredMedian([
        for (final v in <double>[1, 2, 3, 4]) (value: v, censored: false),
      ]);
      expect(m.value, 2.5);
      expect(m.lowerBound, isFalse);
      expect(m.censoredFraction, 0);
    });

    test('censura acima da mediana não muda a mediana', () {
      final m = censoredMedian([
        (value: 1, censored: false),
        (value: 2, censored: false),
        (value: 3, censored: false),
        (value: 9, censored: true),
        (value: 10, censored: true),
      ]);
      expect(m.value, 3);
      expect(m.lowerBound, isFalse);
      expect(m.censoredFraction, closeTo(0.4, 1e-12));
    });

    test('censura que alcança a mediana → limite inferior', () {
      final m = censoredMedian([
        (value: 1, censored: false),
        (value: 2, censored: true),
        (value: 3, censored: false),
      ]);
      expect(m.value, 2);
      expect(m.lowerBound, isTrue);
    });

    test('lista vazia → ArgumentError', () {
      expect(() => censoredMedian(const []), throwsArgumentError);
    });
  });

  group('summarizeGestures', () {
    test('30 gestos limpos → medianas de todos', () {
      final s = summarizeGestures(clean(), thresholds);
      expect(s.n, 30);
      expect(s.responseInvalidReason, isNull);
      expect(s.responseMedian, 115.5);
      expect(s.responseUsed, 30);
      expect(s.settleInvalidReason, isNull);
      expect(s.settleMedian!.value, 215.5);
      expect(s.settleMedian!.lowerBound, isFalse);
      expect(s.exclusions, isEmpty);
    });

    test('perdido sai de tudo; contaminado depois dele sai também do '
        'assentamento; contaminado por animação só da resposta', () {
      final gs = clean();
      gs[4] = g(5, lost: true);
      gs[5] = g(6, response: 999, settle: 999, contaminated: true);
      gs[10] = g(11, response: 999, settle: 211, contaminated: true);
      final s = summarizeGestures(gs, thresholds);
      expect(s.exclusions, {
        GestureExclusion.lost: 1,
        GestureExclusion.contaminatedAfterLost: 1,
        GestureExclusion.contaminatedStillChanging: 1,
      });
      expect(s.responseUsed, 27);
      expect(s.settleUsed, 28);
      // 3 de 30 = 10%: no limite, ainda válida.
      expect(s.responseInvalidReason, isNull);
      expect(s.settleInvalidReason, isNull);
    });

    test('contaminados + perdidos acima do limite → resposta inválida', () {
      final gs = clean();
      for (final i in [2, 7, 12, 17]) {
        gs[i] = g(i + 1, contaminated: true);
      }
      final s = summarizeGestures(gs, thresholds);
      expect(s.responseMedian, isNull);
      expect(
        s.responseInvalidReason,
        'respostas-limpas-insuficientes: 26 de 30',
      );
      // Contaminação por animação em curso não tira o assentamento.
      expect(s.settleInvalidReason, isNull);
      expect(s.settleUsed, 30);
    });

    test('assentamento censurado fica, como limite inferior quando alcança '
        'a mediana', () {
      final gs = [
        for (var i = 1; i <= 30; i++) g(i, settle: 1000, censored: i <= 16),
      ];
      final s = summarizeGestures(gs, thresholds);
      expect(s.settleUsed, 30);
      expect(s.settleCensored, 16);
      expect(s.settleMedian!.lowerBound, isTrue);
      expect(s.settleMedian!.censoredFraction, closeTo(16 / 30, 1e-12));
    });

    test('resposta medida no Perfetto → sem mediana de vídeo', () {
      final gs = [
        for (var i = 1; i <= 30; i++) g(i, response: null, source: 'perfetto'),
      ];
      final s = summarizeGestures(gs, thresholds);
      expect(s.responseMedian, isNull);
      expect(s.responseInvalidReason, 'resposta-no-perfetto');
      expect(s.settleMedian, isNotNull);
    });

    test('sem gestos → ArgumentError', () {
      expect(
        () => summarizeGestures(const [], thresholds),
        throwsArgumentError,
      );
    });
  });

  group('ExclusionLedger', () {
    test('conta gestos e execuções por leitor e motivo', () {
      final gs = clean();
      gs[4] = g(5, lost: true);
      gs[5] = g(6, contaminated: true);
      final bad = clean();
      for (final i in [2, 7, 12, 17]) {
        bad[i] = g(i + 1, contaminated: true);
      }
      final ledger = ExclusionLedger()
        ..addRun('galley', summarizeGestures(gs, thresholds))
        ..addRun('galley', summarizeGestures(bad, thresholds))
        ..addRun('x', summarizeGestures(clean(), thresholds))
        ..addInvalidRun('x', 'respostas-perdidas: 4 de 30');
      final j = ledger.toJson();
      expect(j['galley'], {
        'runsSeen': 2,
        'gesturesSeen': 60,
        'gestures': {
          'lost': 1,
          'contaminatedAfterLost': 1,
          'contaminatedStillChanging': 4,
        },
        'runs': {'response:respostas-limpas-insuficientes': 1},
      });
      expect(j['x'], {
        'runsSeen': 2,
        'gesturesSeen': 30,
        'gestures': <String, int>{},
        'runs': {'run:respostas-perdidas': 1},
      });
    });
  });
}
