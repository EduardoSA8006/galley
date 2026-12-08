import 'package:galley_bench_readers/src/analysis/screenrecord_meta.dart';
import 'package:galley_bench_readers/src/analysis/time_to_text.dart';
import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:test/test.dart';

import '../support/frames.dart';

/// Gravação esparsa: só os quadros em que a tela muda.
typedef Recording = List<(double, Screen)>;

Recording coldOpen({bool extras = false}) => [
  (0, homeScreen()),
  // Widget do launcher que muda antes do amStart (fora das barras).
  if (extras) (600, homeScreen()..fill(const Rect(6, 40, 10, 10), 60)),
  // Mudança só na barra de status, depois do amStart.
  if (extras)
    (
      1050,
      homeScreen()
        ..fill(const Rect(6, 40, 10, 10), 60)
        ..fill(statusBar, 0),
    ),
  (1100, windowScreen()),
  (1200, windowScreen()..fill(const Rect(23, 55, 8, 8), 0)), // spinner
  (1400, provisionalText()),
  (1600, finalText()),
];

/// Abertura quente: a casca depois do `back` e o texto depois do "Abrir".
Recording warmOpen() => [(9100, shellScreen()), (10400, finalText())];

Future<List<FrameSummary>> summarize(Recording r) => summarizeFrames(
  streamOf([for (final (t, s) in r) s.at(t)]),
  geometry,
  thresholds,
  inkLuminance: inkLum,
);

/// REALTIME − BOOTTIME do teste: o aparelho está 4,8 s "à frente".
const int _realToBoot = 4800000000;

/// Trilha Winscope dos quadros de [r] (BOOTTIME = tempo do vídeo; o 1º
/// quadro em 0).
ScreenrecordMeta metaOf(Recording r) => ScreenrecordMeta(
  realToBootOffsetNs: _realToBoot,
  frameBootNs: [for (final (t, _) in r) (t * 1e6).round()],
);

/// Evento do driver (REALTIME) no instante [videoMs] do vídeo.
TimelineEvent ev(String name, double videoMs) =>
    TimelineEvent(name, (videoMs * 1e6).round() + _realToBoot);

VideoTimeline timeline(
  Recording r,
  Map<String, double> events, {
  double? warmUpMs,
}) => alignTimeline(
  [for (final e in events.entries) ev(e.key, e.value)],
  metaOf(r),
  bootEvents: {if (warmUpMs != null) 'warmPress-up': (warmUpMs * 1e6).round()},
);

void main() {
  group('abertura fria esparsa', () {
    Future<OpenTiming> cold(
      Map<String, double> events,
      String end, {
      bool extras = false,
      InkMask? reference,
    }) async {
      final r = coldOpen(extras: extras);
      final fs = await summarize(r);
      return measureOpen(
        fs,
        kind: OpenKind.cold,
        segment: segmentBetween(timeline(r, events), 'amStart', end),
        t: thresholds,
        reference: reference,
      );
    }

    test('back em 9.000: início 1.100, tinta 100, texto estável 500', () async {
      final r = await cold({'amStart': 1000, 'back': 9000}, 'back');
      expect(r.valid, isTrue);
      expect(r.invalidReason, isNull);
      expect(r.startMs, 1100);
      expect(r.firstInkMs, 100);
      expect(r.textStableMs, 500);
      expect(r.finalMs, 1600);
    });

    test('back em 4.000 (2.400 ms parados) → sem-quadro-estavel', () async {
      final r = await cold({'amStart': 1000, 'back': 4000}, 'back');
      expect(r.valid, isFalse);
      expect(r.invalidReason, 'sem-quadro-estavel');
      expect(r.textStableMs, isNull);
    });

    test(
      'sem back, até o stop em 5.600: ausência de quadros é parada',
      () async {
        final r = await cold({'amStart': 1000, 'stop': 5600}, 'stop');
        expect(r.valid, isTrue);
        expect(r.startMs, 1100);
        expect(r.textStableMs, 500);
      },
    );

    test('mudança antes do amStart ou só nas barras não é o início', () async {
      final r = await cold(
        {'amStart': 1000, 'back': 9000},
        'back',
        extras: true,
      );
      expect(r.valid, isTrue);
      expect(r.startMs, 1100);
      expect(r.textStableMs, 500);
    });

    test(
      'janela 1 ms depois do amStart: o mapa exato não corta o início',
      () async {
        final r = await cold({'amStart': 1099, 'back': 9000}, 'back');
        expect(r.valid, isTrue);
        expect(r.startMs, 1100);
      },
    );

    test('reference com outro texto → pagina-errada', () async {
      final events = {'amStart': 1000.0, 'back': 9000.0};
      final outro = inkMask(
        provisionalText().at(0),
        roi,
        luminanceThreshold: inkLum,
      );
      final r = await cold(events, 'back', reference: outro);
      expect(r.valid, isFalse);
      expect(r.invalidReason, 'pagina-errada');
      final mesmo = inkMask(finalText().at(0), roi, luminanceThreshold: inkLum);
      expect((await cold(events, 'back', reference: mesmo)).valid, isTrue);
    });
  });

  test(
    'fria e quente no mesmo vídeo; a quente começa no UP do trace',
    () async {
      final rec = [...coldOpen(), ...warmOpen()];
      final fs = await summarize(rec);
      final tl = timeline(rec, {
        'amStart': 1000,
        'back': 9000,
        'warmPress': 9930,
        'stop': 16000,
      }, warmUpMs: 10000);
      final warm = measureOpen(
        fs,
        kind: OpenKind.warm,
        segment: segmentBetween(tl, 'warmPress-up', 'stop'),
        t: thresholds,
      );
      expect(warm.valid, isTrue);
      expect(warm.startMs, 10000);
      expect(warm.textStableMs, closeTo(400, 1e-9));
      expect(warm.finalMs, 10400);

      final coldR = measureOpen(
        fs,
        kind: OpenKind.cold,
        segment: segmentBetween(tl, 'amStart', 'back'),
        t: thresholds,
      );
      expect(coldR.valid, isTrue);
      expect(coldR.startMs, 1100);
      // O quadro de 9.100 (efeito do back) não entra no segmento frio.
      expect(coldR.finalMs, 1600);
    },
  );

  test('final sem tinta → sem-texto', () async {
    final rec = coldOpen().sublist(0, 2); // até a janela
    final fs = await summarize(rec);
    expect(fs.last.tMs, 1100);
    final r = measureOpen(
      fs,
      kind: OpenKind.cold,
      segment: segmentBetween(
        timeline(rec, {'amStart': 1000, 'back': 9000}),
        'amStart',
        'back',
      ),
      t: thresholds,
    );
    expect(r.valid, isFalse);
    expect(r.invalidReason, 'sem-texto');
    expect(r.textStableMs, isNull);
  });

  test('segmento sem quadro → sem-inicio', () async {
    final fs = await summarize(coldOpen());
    for (final kind in OpenKind.values) {
      final r = measureOpen(
        fs,
        kind: kind,
        segment: const Segment(2000, 9000),
        t: thresholds,
      );
      expect(r.valid, isFalse);
      expect(r.invalidReason, 'sem-inicio');
      expect(r.startMs, isNull);
    }
  });

  group('evaluateKnownDelay', () {
    const base = <double>[530, 531, 530, 547, 530, 530, 531, 530, 530, 530];

    test('espalhamento de 17 ms = 1 quadro → ok', () {
      final c = evaluateKnownDelay(base);
      expect(c.constantMs, 30);
      expect(c.spreadMs, 17);
      expect(c.spreadFrames, 1);
      expect(c.ok, isTrue);
    });

    test('546 → ok; 564 (34 ms, 2 quadros) → não ok', () {
      final a = [...base]..[3] = 546;
      expect(evaluateKnownDelay(a).ok, isTrue);
      final b = [...base]..[3] = 564;
      final c = evaluateKnownDelay(b);
      expect(c.spreadMs, 34);
      expect(c.spreadFrames, 2);
      expect(c.ok, isFalse);
    });
  });

  test('framesCsv: uma linha por quadro', () async {
    final fs = await summarize(coldOpen());
    final fin = fs.last.ink;
    final lines = framesCsv(fs, fin).trimRight().split('\n');
    expect(lines.first, 't_ms,changed,ink_fraction,iou_final,touch');
    expect(lines.length, fs.length + 1);
    expect(lines[2], startsWith('1100.000,1,0.'));
    expect(lines.last, startsWith('1600.000,1,'));
    expect(lines.last, contains(',1.0000,'));
  });
}
