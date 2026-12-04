import 'package:galley_bench_readers/src/analysis/time_to_text.dart';
import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:test/test.dart';

import '../support/frames.dart';

/// Gravação esparsa: só os quadros em que a tela muda.
typedef Recording = List<(double, Screen)>;

Recording coldOpen({bool extras = false}) => [
  (0, homeScreen()),
  (200, homeScreen()..touch(syncBox)),
  (300, homeScreen()..touch(syncBox)),
  (400, homeScreen()), // o círculo some (fim do toque de 80 ms)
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

Recording warmOpen() => [
  (9100, shellScreen()),
  (10017, shellScreen()..touch(buttonBox)),
  (10100, shellScreen()..touch(buttonBox)),
  (10400, finalText()),
];

Future<List<FrameSummary>> summarize(Recording r) => summarizeFrames(
  streamOf([for (final (t, s) in r) s.at(t)]),
  geometry,
  thresholds,
  inkLuminance: inkLum,
  touch: touchSignature,
);

/// Relógio do aparelho = vídeo + 4,8 s (verdade do teste).
int _device(double videoMs) => ((videoMs + 4800) * 1e6).round();

/// Eventos no relógio do aparelho. [commandMs] = instante verdadeiro (no
/// tempo do vídeo) em que o driver gravou cada ação, antes do `input`. O
/// círculo de sincronia aparece no quadro de 200 ms, [syncLatencyMs] depois
/// do `sync`; o `syncAfter` é gravado 10 ms depois da injeção.
List<TimelineEvent> events(
  Map<String, double> commandMs, {
  double syncLatencyMs = 100,
}) => [
  TimelineEvent('sync', _device(200 - syncLatencyMs)),
  TimelineEvent('syncAfter', _device(210)),
  for (final e in commandMs.entries) TimelineEvent(e.key, _device(e.value)),
];

void main() {
  group('abertura fria esparsa', () {
    Future<OpenTiming> cold(
      Map<String, double> ev,
      String end, {
      bool extras = false,
      InkMask? reference,
    }) async {
      final fs = await summarize(coldOpen(extras: extras));
      final tl = alignTimeline(events(ev), fs);
      return measureOpen(
        fs,
        kind: OpenKind.cold,
        segment: segmentBetween(tl, 'amStart', end),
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

    test('reference com outro texto → pagina-errada', () async {
      final ev = {'amStart': 1000.0, 'back': 9000.0};
      final outro = inkMask(
        provisionalText().at(0),
        roi,
        luminanceThreshold: inkLum,
      );
      final r = await cold(ev, 'back', reference: outro);
      expect(r.valid, isFalse);
      expect(r.invalidReason, 'pagina-errada');
      final mesmo = inkMask(finalText().at(0), roi, luminanceThreshold: inkLum);
      expect((await cold(ev, 'back', reference: mesmo)).valid, isTrue);
    });
  });

  test('dois segmentos no mesmo vídeo: fria e quente', () async {
    final fs = await summarize([...coldOpen(), ...warmOpen()]);
    final tl = alignTimeline(
      events({'amStart': 1000, 'back': 9000, 'warmPress': 9980, 'stop': 16000}),
      fs,
    );
    final warm = measureOpen(
      fs,
      kind: OpenKind.warm,
      segment: segmentBetween(tl, 'warmPress', 'stop'),
      t: thresholds,
    );
    expect(warm.valid, isTrue);
    expect(warm.startMs, 10017);
    expect(warm.textStableMs, closeTo(383, 1e-9));
    expect(warm.finalMs, 10400);

    final coldR = measureOpen(
      fs,
      kind: OpenKind.cold,
      segment: segmentBetween(tl, 'amStart', 'back'),
      t: thresholds,
    );
    expect(coldR.valid, isTrue);
    expect(coldR.startMs, 1100);
    expect(coldR.textStableMs, 500);
    expect(coldR.finalMs, 1600);
  });

  group('latência variável do input de sincronia (C1)', () {
    for (final latency in [100.0, 300.0]) {
      test(
        'sync com $latency ms: início perto do limite não é cortado',
        () async {
          final fs = await summarize([...coldOpen(), ...warmOpen()]);
          // A janela aparece 20 ms depois do amStart, o círculo do "Abrir"
          // 17 ms depois do warmPress e o primeiro quadro do back 20 ms depois
          // dele: todos bem mais rápidos que a latência da sincronia.
          final tl = alignTimeline(
            events({
              'amStart': 1080,
              'back': 9080,
              'warmPress': 10000,
              'stop': 16000,
            }, syncLatencyMs: latency),
            fs,
          );
          expect(tl.uncertaintyMs, closeTo(latency + 10, 1e-6));
          final coldR = measureOpen(
            fs,
            kind: OpenKind.cold,
            segment: segmentBetween(tl, 'amStart', 'back'),
            t: thresholds,
          );
          expect(coldR.valid, isTrue);
          expect(coldR.startMs, 1100);
          expect(coldR.textStableMs, 500);
          // O quadro de 9.100 (efeito do back) não entra no segmento frio.
          expect(coldR.finalMs, 1600);
          final warm = measureOpen(
            fs,
            kind: OpenKind.warm,
            segment: segmentBetween(tl, 'warmPress', 'stop'),
            t: thresholds,
          );
          expect(warm.valid, isTrue);
          expect(warm.startMs, 10017);
          expect(warm.textStableMs, closeTo(383, 1e-9));
        },
      );
    }

    test('fria com o fim do toque de sincronia no segmento → '
        'inicio-ambiguo', () async {
      final fs = await summarize(coldOpen());
      final tl = alignTimeline(events({'amStart': 350, 'back': 9000}), fs);
      final r = measureOpen(
        fs,
        kind: OpenKind.cold,
        segment: segmentBetween(tl, 'amStart', 'back'),
        t: thresholds,
      );
      expect(r.valid, isFalse);
      expect(r.invalidReason, 'inicio-ambiguo');
    });

    test('fria com o launcher casando a assinatura numa caixa que não é a '
        'sync → não é inicio-ambiguo', () async {
      // Ícone cinza-médio do launcher bem na caixa `button` (calibrada na
      // tela do leitor): o launcher "tem toque" em `button` até a janela.
      Screen launcher() => homeScreen()..fill(buttonBox, 160);
      final fs = await summarize([
        (0, launcher()),
        (200, launcher()..touch(syncBox)),
        (300, launcher()..touch(syncBox)),
        (400, launcher()),
        (1100, windowScreen()),
        (1600, finalText()),
      ]);
      expect(fs[3].touchIn, {'button'});
      final tl = alignTimeline(events({'amStart': 1000, 'back': 9000}), fs);
      final r = measureOpen(
        fs,
        kind: OpenKind.cold,
        segment: segmentBetween(tl, 'amStart', 'back'),
        t: thresholds,
      );
      expect(r.invalidReason, isNull);
      expect(r.valid, isTrue);
      expect(r.startMs, 1100);
      expect(r.textStableMs, 500);
    });

    test(
      'quente com o círculo já no quadro anterior → inicio-ambiguo',
      () async {
        final fs = await summarize([...coldOpen(), ...warmOpen()]);
        final r = measureOpen(
          fs,
          kind: OpenKind.warm,
          segment: const Segment(10050, 16000),
          t: thresholds,
        );
        expect(r.valid, isFalse);
        expect(r.invalidReason, 'inicio-ambiguo');
        expect(r.startMs, 10100);
      },
    );
  });

  test('final sem tinta → sem-texto', () async {
    final fs = await summarize(coldOpen().sublist(0, 5)); // até a janela
    expect(fs.last.tMs, 1100);
    final tl = alignTimeline(events({'amStart': 1000, 'back': 9000}), fs);
    final r = measureOpen(
      fs,
      kind: OpenKind.cold,
      segment: segmentBetween(tl, 'amStart', 'back'),
      t: thresholds,
    );
    expect(r.valid, isFalse);
    expect(r.invalidReason, 'sem-texto');
    expect(r.textStableMs, isNull);
  });

  test('segmento sem quadro de início → sem-inicio', () async {
    final fs = await summarize(coldOpen());
    final r = measureOpen(
      fs,
      kind: OpenKind.warm,
      segment: const Segment(1000, 9000),
      t: thresholds,
    );
    expect(r.valid, isFalse);
    expect(r.invalidReason, 'sem-inicio');
    expect(r.startMs, isNull);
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
    expect(lines[2], startsWith('200.000,1,0.'));
    expect(lines[2], endsWith(',sync'));
    expect(lines.last, startsWith('1600.000,1,'));
    expect(lines.last, contains(',1.0000,'));
  });
}
