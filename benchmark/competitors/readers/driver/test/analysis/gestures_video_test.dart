import 'dart:typed_data';

import 'package:galley_bench_readers/src/analysis/gestures_video.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:test/test.dart';

import '../support/frames.dart' show thresholds;

const double vsync = 16.67;

/// Máscara de tinta de um quadro 8 × [h] em que a linha `y` tem
/// `rows(y)` pixels de tinta (a partir da esquerda).
InkMask maskOf(int h, int Function(int y) rows) {
  const w = 8;
  final px = Uint8List(w * h)..fillRange(0, w * h, 255);
  for (var y = 0; y < h; y++) {
    final n = rows(y);
    for (var x = 0; x < n; x++) {
      px[y * w + x] = 0;
    }
  }
  return inkMask(
    GrayFrame(tMs: 0, width: w, height: h, pixels: px),
    Rect(0, 0, w, h),
    luminanceThreshold: 128,
  );
}

final InkMask blank = maskOf(8, (_) => 0);

FrameSummary frame(
  double tMs, {
  bool changed = false,
  bool outsideBand = false,
  Set<String> touch = const {},
  InkMask? ink,
}) => FrameSummary(
  tMs: tMs,
  changed: changed,
  changedOutsideBars: changed,
  changedOutsideBand: outsideBand,
  ink: ink ?? blank,
  touchIn: touch,
);

/// Uma virada esparsa a partir do evento [e]: círculo em `gestureStart` a
/// +16,67 ms, conteúdo deslizando 10 quadros (um por vsync) a partir de
/// +50 ms, círculo em `gestureEnd` nos quadros de +133 e +150 ms e some no de
/// +166,67 ms (o `up`). [skip] tira quadros do deslize (índices 0–9);
/// [noTouch] não desenha círculo nenhum; [bandChangeAt] põe uma mudança só
/// dentro da faixa nesse instante relativo; [slideFrames] estica o deslize
/// (animação longa); [lost] tira toda mudança fora da faixa (virada perdida).
List<FrameSummary> turn(
  double e, {
  Set<int> skip = const {},
  bool noTouch = false,
  double? bandChangeAt,
  int slideFrames = 10,
  bool lost = false,
}) => [
  frame(
    e + vsync,
    changed: true,
    touch: noTouch ? const {} : const {'gestureStart'},
  ),
  if (bandChangeAt != null) frame(e + bandChangeAt, changed: true),
  for (var k = 0; k < slideFrames; k++)
    if (!skip.contains(k))
      frame(
        e + 50 + k * vsync,
        changed: true,
        outsideBand: !lost,
        touch: !noTouch && (k == 5 || k == 6) ? const {'gestureEnd'} : const {},
      ),
];

const events3 = [0.0, 1500.0, 3000.0];

List<FrameSummary> turns({
  Map<int, Set<int>> skip = const {},
  Set<int> noTouch = const {},
}) => [
  frame(-1000, changed: true, outsideBand: true),
  for (var i = 0; i < 3; i++)
    ...turn(
      events3[i],
      skip: skip[i] ?? const {},
      noTouch: noTouch.contains(i),
    ),
];

/// Toques "do trace" de um gesto começado em [e]: DOWN a +16,67 ms e UP a
/// +166,67 ms (os instantes que o `turn()` desenha).
GestureTouchMs touchAt(double e) =>
    (downMs: e + vsync, upMs: e + 50 + 7 * vsync);

List<GestureTiming> measure(
  List<FrameSummary> fs, {
  List<double> events = events3,
  List<GestureTouchMs>? touches,
  int expected = 3,
  bool vertical = false,
  double stopMs = 4500,
}) => measureGestures(
  fs,
  touches: touches ?? [for (final e in events) touchAt(e)],
  expectedGestures: expected,
  t: thresholds,
  vertical: vertical,
  stopMs: stopMs,
);

/// Perfil pseudoaleatório (0–8 pixels de tinta por linha), sem período curto.
final List<int> pattern = () {
  var s = 12345;
  return [
    for (var i = 0; i < 1400; i++)
      (s = (s * 1103515245 + 12345) & 0x7fffffff) % 9,
  ];
}();

/// ROI de [h] linhas mostrando o conteúdo a partir da linha [offset].
InkMask scrolled(int offset, {int h = 400}) =>
    maskOf(h, (y) => pattern[y + offset]);

/// [n] viradas a cada 1,5 s; [lost] = índices (0-based) de viradas perdidas.
List<FrameSummary> manyTurns(int n, {Set<int> lost = const {}}) => [
  frame(-1000, changed: true, outsideBand: true),
  for (var i = 0; i < n; i++) ...turn(1500.0 * i, lost: lost.contains(i)),
];

List<GestureTiming> measureMany(int n, {Set<int> lost = const {}}) => measure(
  manyTurns(n, lost: lost),
  events: [for (var i = 0; i < n; i++) 1500.0 * i],
  expected: n,
  stopMs: 1500.0 * n,
);

void main() {
  group('viradas', () {
    test('3 viradas: resposta ≈ 33, assentamento = fim − up, 0 perdidos', () {
      final r = measure(turns());
      expect(r, hasLength(3));
      for (var i = 0; i < 3; i++) {
        final g = r[i];
        final e = events3[i];
        expect(g.index, i + 1);
        expect(g.downMs, closeTo(e + vsync, 1e-9));
        expect(g.responseMs, closeTo(50 - vsync, 1e-9));
        expect(g.upMs, closeTo(e + 50 + 7 * vsync, 1e-9));
        final endOfSlide = e + 50 + 9 * vsync;
        expect(g.settleMs, closeTo(endOfSlide - g.upMs, 1e-9));
        expect(g.videoDropped, 0);
        expect(g.scrollPx, isNull);
      }
    });

    test('buraco de 50 ms no meio da animação → 2 perdidos naquele gesto', () {
      final r = measure(
        turns(
          skip: {
            1: {4, 5},
          },
        ),
      );
      expect(r.map((g) => g.videoDropped), [0, 2, 0]);
      // O buraco não encurta o assentamento.
      expect(r[1].settleMs, closeTo(r[0].settleMs!, 1e-9));
    });

    test('DOWN e UP vêm do trace: o down mais tarde encurta a resposta', () {
      // Mesmo vídeo; o DOWN injetado 20 ms mais tarde e o UP 10 ms antes.
      final r = measure(
        turns(),
        touches: [
          for (final e in events3)
            (downMs: e + vsync + 20, upMs: e + 50 + 7 * vsync - 10),
        ],
      );
      for (final g in r) {
        expect(g.responseMs, closeTo(50 - vsync - 20, 1e-9));
        expect(g.settleMs, closeTo(2 * vsync + 10, 1e-9));
      }
    });

    test('toques fora de ordem → ArgumentError', () {
      expect(
        () => measure(
          turns(),
          touches: [touchAt(0), touchAt(3000), touchAt(1500)],
        ),
        throwsArgumentError,
      );
    });

    test('mudança só na faixa a +20 e fora dela a +50 → conta a de +50', () {
      final fs = [
        frame(-1000, changed: true, outsideBand: true),
        for (final e in events3) ...turn(e, bandChangeAt: 20),
      ];
      final r = measure(fs);
      for (final g in r) {
        expect(g.responseMs, closeTo(50 - vsync, 1e-9));
      }
    });

    test('2 eventos com expectedGestures 3 → gestos: 2 de 3', () {
      expect(
        () => measure(turns(), events: const [0, 1500]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('gestos: 2 de 3'),
          ),
        ),
      );
    });

    test('1 virada perdida em 30 → execução válida, só o gesto marcado', () {
      final r = measureMany(30, lost: {6});
      expect(r, hasLength(30));
      final g = r[6];
      expect(g.responseLost, isTrue);
      expect(g.responseMs, isNull);
      expect(g.settleMs, isNull);
      expect(g.videoDropped, isNull);
      expect(g.scrollPx, isNull);
      for (final o in r.where((o) => o.index != 7)) {
        expect(o.responseLost, isFalse);
        expect(o.responseMs, closeTo(50 - vsync, 1e-9));
      }
      // O seguinte ao perdido fica contaminado; os outros, não.
      expect(
        [
          for (final o in r)
            if (o.responseContaminated) o.index,
        ],
        [8],
      );
    });

    test(
      'perdidas no limite (3 de 30) → válida; acima (4 de 30) → inválida',
      () {
        expect(measureMany(30, lost: {1, 10, 20}), hasLength(30));
        expect(
          () => measureMany(30, lost: {1, 10, 20, 29}),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('respostas-perdidas: 4 de 30'),
            ),
          ),
        );
      },
    );

    test('virada de 1,2 s: assentamento censurado, resposta mantida', () {
      // O deslize vai de +50 a ≈ +1.250 ms; o próximo down observado é
      // +1.516,67: menos de 300 ms parados antes dele.
      final fs = [
        frame(-1000, changed: true, outsideBand: true),
        for (final e in events3) ...turn(e, slideFrames: 73),
      ];
      final r = measure(fs, stopMs: 6000);
      expect(r, hasLength(3));
      // A ROI parou só 266 ms antes do down seguinte (< settleQuietMs): o 2º
      // e o 3º ficam marcados, mas a resposta deles é a própria (+50 ms).
      expect(r.map((g) => g.responseContaminated), [false, true, true]);
      for (final g in r) {
        expect(g.responseMs, closeTo(50 - vsync, 1e-9));
      }
      for (var i = 0; i < 2; i++) {
        final g = r[i];
        expect(g.responseLost, isFalse);
        expect(g.windowEndFromNextDown, isTrue);
        expect(g.windowEndMs, closeTo(events3[i + 1] + vsync, 1e-9));
        expect(g.settleCensored, isTrue);
        expect(g.settleMs, closeTo(g.windowEndMs - g.upMs, 1e-9));
        expect(g.videoDropped, 0);
      }
      // O último tem até o stop: assenta normalmente.
      final last = r[2];
      expect(last.windowEndFromNextDown, isFalse);
      expect(last.windowEndMs, 6000);
      expect(last.settleCensored, isFalse);
      expect(last.settleMs, closeTo(3000 + 50 + 72 * vsync - last.upMs, 1e-9));
    });

    test(
      'animação ainda rodando no down seguinte → contaminado, sem ~17 ms',
      () {
        // O deslize do 1º vai de +50 a +1.700 ms, atravessando o down do 2º
        // (1.516,67). A resposta própria do 2º começa em 1.950, depois de uma
        // pausa ≥ animationGapMs.
        final fs = <FrameSummary>[
          frame(-1000, changed: true, outsideBand: true),
          ...turn(0, slideFrames: 100),
          frame(1500 + vsync, changed: true, touch: const {'gestureStart'}),
          for (var k = 0; k < 10; k++)
            frame(1950 + k * vsync, changed: true, outsideBand: true),
          ...turn(3000),
        ]..sort((a, b) => a.tMs.compareTo(b.tMs));
        final r = measure(fs);
        expect(r.map((g) => g.responseContaminated), [false, true, false]);
        expect(r[0].settleCensored, isTrue);
        final g = r[1];
        expect(g.responseLost, isFalse);
        expect(g.responseMs, closeTo(1950 - (1500 + vsync), 1e-9));
        expect(g.responseMs, greaterThan(400));
      },
    );

    test(
      'animação que emenda na resposta seguinte → perdida e contaminada',
      () {
        // O deslize do 7º atravessa o down do 8º sem pausa: não há quadro que
        // comece uma mudança depois do down do 8º.
        final fs = manyTurns(30);
        final e = 1500.0 * 6;
        fs
          ..addAll([
            for (var k = 10; k < 120; k++)
              frame(e + 50 + k * vsync, changed: true, outsideBand: true),
          ])
          ..sort((a, b) => a.tMs.compareTo(b.tMs));
        // Tira as duplicatas de tempo (o 8º desenha os próprios quadros).
        final dedup = <FrameSummary>[];
        for (final f in fs) {
          if (dedup.isNotEmpty && (f.tMs - dedup.last.tMs).abs() < 1) {
            // Mantém o círculo do 8º, se houver.
            if (f.touchIn.isNotEmpty) dedup[dedup.length - 1] = f;
            continue;
          }
          dedup.add(f);
        }
        final r = measure(
          dedup,
          events: [for (var i = 0; i < 30; i++) 1500.0 * i],
          expected: 30,
          stopMs: 45000,
        );
        final g = r[7];
        expect(g.responseContaminated, isTrue);
        expect(g.responseLost, isTrue);
        expect(g.responseMs, isNull);
      },
    );

    test('resposta atrasada do perdido não vira a resposta do seguinte', () {
      // O 6º não responde na janela; a resposta atrasada dele aparece a +30 ms
      // do evento do 7º, depois do down do 7º.
      final e7 = 1500.0 * 6;
      final fs = manyTurns(30, lost: {5})
        ..add(frame(e7 + 30, changed: true, outsideBand: true))
        ..sort((a, b) => a.tMs.compareTo(b.tMs));
      final r = measure(
        fs,
        events: [for (var i = 0; i < 30; i++) 1500.0 * i],
        expected: 30,
        stopMs: 45000,
      );
      expect(r[5].responseLost, isTrue);
      final g = r[6];
      expect(g.responseContaminated, isTrue);
      // O valor fica para o relatório, mas sai das estatísticas.
      final stats = [
        for (final o in r)
          if (!o.responseLost && !o.responseContaminated) o.index,
      ];
      expect(stats, isNot(contains(7)));
      expect(stats, hasLength(28));
    });

    test('stop antes de settleQuietMs parados → último censurado', () {
      final r = measure(turns(), stopMs: 3000 + 50 + 9 * vsync + 100);
      expect(r[2].settleCensored, isTrue);
      expect(r[2].settleMs, closeTo(r[2].windowEndMs - r[2].upMs, 1e-9));
      expect(r[0].settleCensored, isFalse);
      expect(r[1].settleCensored, isFalse);
    });

    test('mudança depois de um intervalo curto estende o assentamento', () {
      final fs = turns();
      // Um quadro tardio no 1º gesto, 250 ms depois do fim do deslize.
      final late = 50 + 9 * vsync + 250;
      fs.insert(
        fs.indexWhere((f) => f.tMs >= 1500 - 100),
        frame(late, changed: true, outsideBand: true),
      );
      final r = measure(fs);
      expect(r[0].settleMs, closeTo(late - r[0].upMs, 1e-9));
    });
  });

  group('rolagem', () {
    test('perfil deslocado 40 px por quadro em 5 quadros → 200 px', () {
      final fs = [
        frame(-1000, changed: true, outsideBand: true, ink: scrolled(0)),
      ];
      for (var i = 0; i < 3; i++) {
        final e = events3[i];
        for (var k = 0; k < 5; k++) {
          fs.add(
            frame(
              e + 50 + k * vsync,
              changed: true,
              outsideBand: true,
              ink: scrolled(200 * i + 40 * (k + 1)),
            ),
          );
        }
      }
      final r = measure(fs, vertical: true);
      expect(r.map((g) => g.scrollPx), [200, 200, 200]);
    });

    test('lacuna de 3 vsyncs com 300 px: o limite escala com a lacuna', () {
      final fs = [
        frame(
          -1000,
          changed: true,
          outsideBand: true,
          ink: scrolled(0, h: 800),
        ),
        frame(50, changed: true, outsideBand: true, ink: scrolled(40, h: 800)),
        frame(
          50 + 3 * vsync,
          changed: true,
          outsideBand: true,
          ink: scrolled(340, h: 800),
        ),
      ];
      final r = measure(
        fs,
        events: const [0],
        expected: 1,
        vertical: true,
        stopMs: 2000,
      );
      expect(r.single.scrollPx, 340);
      expect(r.single.videoDropped, 2);
    });
  });

  group('finalPageMatches', () {
    test('mesma página casa; outra página não', () {
      final a = scrolled(0);
      expect(finalPageMatches(a, scrolled(0), thresholds), isTrue);
      expect(finalPageMatches(a, scrolled(300), thresholds), isFalse);
    });
  });
}
