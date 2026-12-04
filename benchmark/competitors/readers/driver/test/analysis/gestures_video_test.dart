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
/// dentro da faixa nesse instante relativo.
List<FrameSummary> turn(
  double e, {
  Set<int> skip = const {},
  bool noTouch = false,
  double? bandChangeAt,
}) => [
  frame(
    e + vsync,
    changed: true,
    touch: noTouch ? const {} : const {'gestureStart'},
  ),
  if (bandChangeAt != null) frame(e + bandChangeAt, changed: true),
  for (var k = 0; k < 10; k++)
    if (!skip.contains(k))
      frame(
        e + 50 + k * vsync,
        changed: true,
        outsideBand: true,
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

List<GestureTiming> measure(
  List<FrameSummary> fs, {
  List<double> events = events3,
  int expected = 3,
  bool vertical = false,
  bool touchOverText = true,
  double? stopMs,
}) => measureGestures(
  fs,
  gestureEventsMs: events,
  expectedGestures: expected,
  t: thresholds,
  vertical: vertical,
  scriptedDurationMs: 150,
  touchOverText: touchOverText,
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

/// ROI de 400 linhas mostrando o conteúdo a partir da linha [offset].
InkMask scrolled(int offset) => maskOf(400, (y) => pattern[y + offset]);

void main() {
  group('viradas', () {
    test('3 viradas: resposta ≈ 33, assentamento = fim − up, 0 perdidos', () {
      final r = measure(turns());
      expect(r, hasLength(3));
      for (var i = 0; i < 3; i++) {
        final g = r[i];
        final e = events3[i];
        expect(g.index, i + 1);
        expect(g.eventMs, e);
        expect(g.downMs, closeTo(e + vsync, 1e-9));
        expect(g.downFromTimeline, isFalse);
        expect(g.responseMs, closeTo(50 - vsync, 1e-9));
        expect(g.responseSource, 'video');
        expect(g.upMs, closeTo(e + 50 + 7 * vsync, 1e-9));
        expect(g.upFromScript, isFalse);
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
      expect(r[1].settleMs, closeTo(r[0].settleMs, 1e-9));
    });

    test('touchOverText: false sem toque → linha do tempo e Perfetto', () {
      final r = measure(turns(noTouch: {0, 1, 2}), touchOverText: false);
      expect(r, hasLength(3));
      for (var i = 0; i < 3; i++) {
        final g = r[i];
        expect(g.downMs, events3[i]);
        expect(g.downFromTimeline, isTrue);
        expect(g.responseMs, isNull);
        expect(g.responseSource, 'perfetto');
        expect(g.upMs, g.downMs + 150);
        expect(g.upFromScript, isTrue);
        expect(g.settleMs, closeTo(50 + 9 * vsync - 150, 1e-9));
        expect(g.videoDropped, 0);
      }
    });

    test('touchOverText: true e círculo ausente no 2º → toque-nao-visto', () {
      expect(
        () => measure(turns(noTouch: {1})),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('toque-nao-visto: 2'),
          ),
        ),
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

    test('círculo depois de +100 ms (latência do input) ainda é o down', () {
      // A linha do tempo usa o limite inferior do deslocamento e o `input`
      // leva 100–300 ms: o círculo pode aparecer bem depois do evento.
      final fs = [
        frame(-1000, changed: true, outsideBand: true),
        for (final e in events3) ...turn(e + 250),
      ];
      final r = measure(fs);
      for (var i = 0; i < 3; i++) {
        expect(r[i].downMs, closeTo(events3[i] + 250 + vsync, 1e-9));
        expect(r[i].responseMs, closeTo(50 - vsync, 1e-9));
      }
    });

    test('círculo já presente antes da janela → toque-ambiguo', () {
      final fs = turns();
      // O círculo de início já aparece antes do 3º evento.
      fs.insert(
        fs.indexWhere((f) => f.tMs >= 3000 - 100),
        frame(2950, changed: true, touch: const {'gestureStart'}),
      );
      expect(
        () => measure(fs),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('toque-ambiguo: 3'),
          ),
        ),
      );
    });

    test('nenhuma mudança fora da faixa depois do down → sem-resposta', () {
      final fs = [
        frame(-1000, changed: true, outsideBand: true),
        ...turn(0),
        frame(1500 + vsync, changed: true, touch: const {'gestureStart'}),
        ...turn(3000),
      ];
      expect(
        () => measure(fs),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('sem-resposta: 2'),
          ),
        ),
      );
    });

    test('stop antes de settleQuietMs parados → sem-assentamento', () {
      expect(
        () => measure(turns(), stopMs: 3000 + 50 + 9 * vsync + 100),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('sem-assentamento: 3'),
          ),
        ),
      );
      // Com tempo de sobra até o stop, mede normalmente.
      expect(measure(turns(), stopMs: 4500), hasLength(3));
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
      final r = measure(fs, vertical: true, touchOverText: false);
      expect(r.map((g) => g.scrollPx), [200, 200, 200]);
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
