import 'dart:io';

import 'package:galley_bench_readers/src/analysis/presentations.dart';
import 'package:test/test.dart';

import '../support/frames.dart' show thresholds;

const galleyLayer =
    'SurfaceView[online.eduardoalves.galleybench.galley/'
    'online.eduardoalves.galleybench.galley.MainActivity]'
    '#12(BLAST Consumer)12';
const windowLayer =
    'online.eduardoalves.galleybench.galley/'
    'online.eduardoalves.galleybench.galley.MainActivity#10';

const int ms = 1000000;
const int t0 = 1000 * ms; // entrada do gesto

String fixture(String name) =>
    File('test/fixtures/perfetto/$name').readAsStringSync();

/// Instantes (ns) a cada 16,67 ms por [spanMs] (`round(span / 16,67) + 1`
/// quadros: 300 ms → 19), começando [delayMs] depois da entrada.
List<int> every60Hz(double spanMs, {double delayMs = 20}) => [
  for (var i = 0; i <= (spanMs / 16.67).round(); i++)
    t0 + ((delayMs + i * 16.67) * ms).round(),
];

/// CSV no formato do `layers.sql` (o do `trace_processor_shell`).
String layersCsv(Map<String, List<int>> byLayer, {String jank = 'None'}) {
  final rows = [
    for (final e in byLayer.entries)
      for (final ts in e.value) (ts, e.key),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [
    '"present_ts","layer_name","present_type","jank_type"',
    for (final (ts, layer) in rows) '$ts,"$layer","On-time Present","$jank"',
  ].join('\n');
}

/// CSV no formato do `buffer_tx.sql`.
String bufferTxCsv(Map<String, List<int>> byLayer) {
  final rows = [
    for (final e in byLayer.entries)
      for (final ts in e.value) (ts, e.key),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [
    '"present_ts","layer_name"',
    for (final (ts, layer) in rows) '$ts,"$layer"',
  ].join('\n');
}

/// Fim da janela dos testes que não tratam dele: 1,2 s depois da entrada
/// (na campanha é o fim do settle medido no vídeo, Task 10).
const int testWindowEnd = t0 + 1200 * ms;

GestureJank analyze(
  List<int> galley, {
  List<int> other = const [],
  int windowEndNs = testWindowEnd,
  String jank = 'None',
}) => analyzeGesture(
  parsePresentations(
    layersCsv({galleyLayer: galley, windowLayer: other}, jank: jank),
    source: JankSource.frameTimeline,
  ),
  inputTsNs: t0,
  windowEndNs: windowEndNs,
  t: thresholds,
);

/// Sequência de 60 Hz com um intervalo de [gapMs] no meio.
List<int> withGap(double gapMs) {
  final a = every60Hz(100);
  final b = [
    for (var i = 0; i * 16.67 <= 100; i++)
      a.last + ((gapMs + i * 16.67) * ms).round(),
  ];
  return [...a, ...b];
}

GestureJank gesture({
  int dropped = 0,
  List<double> intervals = const [16.67],
  int presented = 19,
  int expected = 19,
  double animationMs = 300,
  double responseMs = 20,
  String layer = galleyLayer,
}) => GestureJank(
  dropped: dropped,
  intervalsMs: intervals,
  jankTypes: const {},
  contentLayer: layer,
  presented: presented,
  expected: expected,
  animationMs: animationMs,
  responseMs: responseMs,
);

void main() {
  group('parsePresentations', () {
    test('FrameTimeline: Dropped Frame fica de fora, NULL vira null', () {
      final ps = parsePresentations(
        fixture('layers.csv'),
        source: JankSource.frameTimeline,
      );
      expect(ps.map((p) => p.presentTsNs), [
        1016670000,
        1050010000,
        1060000000,
      ]);
      expect(ps.first.layer, galleyLayer);
      expect(ps[1].jankType, 'App Deadline Missed, Buffer Stuffing');
      expect(ps[2].jankType, isNull);
    });

    test('BufferTX: só instante e camada, sem jank_type', () {
      final ps = parsePresentations(
        fixture('buffer_tx.csv'),
        source: JankSource.bufferTx,
      );
      expect(ps.map((p) => p.presentTsNs), [1016670000, 1050010000]);
      expect(
        ps.every((p) => p.jankType == null && p.layer == galleyLayer),
        true,
      );
    });

    test('coluna ausente → FormatException', () {
      expect(
        () => parsePresentations(
          fixture('buffer_tx.csv'),
          source: JankSource.frameTimeline,
        ),
        throwsFormatException,
      );
    });

    test('JankSource diz o SQL de cada fonte', () {
      expect(JankSource.frameTimeline.sqlFile, 'layers.sql');
      expect(JankSource.bufferTx.sqlFile, 'buffer_tx.sql');
      expect(JankSource.parse('bufferTx'), JankSource.bufferTx);
    });
  });

  group('analyzeGesture', () {
    test('60 Hz por 300 ms: conteúdo = SurfaceView, nada perdido', () {
      final g = analyze(every60Hz(300), other: [t0 + 30 * ms, t0 + 200 * ms]);
      expect(g.contentLayer, galleyLayer);
      expect(g.dropped, 0);
      expect(g.presented, 19);
      expect(g.expected, 19);
      expect(g.animationMs, closeTo(300, 0.5));
      expect(g.intervalsMs, hasLength(18));
      expect(g.responseMs, closeTo(20, 0.001));
      expect(g.lost, isNull);
      // `None` não é motivo de jank.
      expect(g.jankTypes, isEmpty);
      expect(
        analyze(
          every60Hz(50),
          jank: 'App Deadline Missed, Buffer Stuffing',
        ).jankTypes,
        {'App Deadline Missed': 4, 'Buffer Stuffing': 4},
      );
    });

    test('intervalo de 50 ms → 2 perdidos', () {
      expect(analyze(withGap(50)).dropped, 2);
    });

    test('intervalo de 25 ms (1,5 × vsync) → 0; 26 ms → 1', () {
      expect(analyze(withGap(25)).dropped, 0);
      expect(analyze(withGap(26)).dropped, 1);
    });

    test('apresentação depois do fim da janela (settle) fica fora', () {
      final ps = every60Hz(300);
      final g = analyze([
        ...ps,
        ps.last + 250 * ms,
      ], windowEndNs: ps.last + 100 * ms);
      expect(g.presented, 19);
      expect(g.dropped, 0);
      expect(g.animationMs, closeTo(300, 0.5));
    });

    test('parada de 300 ms no meio da virada conta (I2)', () {
      // 100 ms a 60 Hz, 300 ms parado, mais 100 ms a 60 Hz.
      final ps = withGap(300);
      final g = analyze(ps, windowEndNs: ps.last + 50 * ms);
      // 7 quadros (0–100 ms) + 6 depois da parada.
      expect(g.presented, 13);
      expect(g.intervalsMs!.reduce((a, b) => a > b ? a : b), closeTo(300, 0.5));
      // round(300 / 16,67) − 1 = 17 quadros perdidos.
      expect(g.dropped, 17);
      // A janela vai do primeiro ao último quadro, parada incluída:
      // 100 + 300 + 83,4 ms → round(483,4 / 16,67) + 1 = 30.
      expect(g.animationMs, closeTo(483.4, 0.5));
      expect(g.expected, 30);
      final s = summarizeJank([g, analyze(every60Hz(300))], thresholds);
      expect(s.max, closeTo(300, 0.5));
      expect(s.p99, closeTo(300, 0.5));
    });

    test('apresentação antes da entrada ou depois da próxima não conta', () {
      final ps = every60Hz(300);
      final g = analyzeGesture(
        parsePresentations(
          layersCsv({
            galleyLayer: [t0 - 5 * ms, ...ps],
          }),
          source: JankSource.frameTimeline,
        ),
        inputTsNs: t0,
        nextInputTsNs: ps[10] + 1,
        windowEndNs: testWindowEnd,
        t: thresholds,
      );
      expect(g.presented, 11);
      expect(g.responseMs, closeTo(20, 0.001));
    });

    test('responseMs = primeira apresentação − entrada', () {
      final g = analyze(every60Hz(100, delayMs: 87.5));
      expect(g.responseMs, closeTo(87.5, 0.001));
    });

    test('BufferTX com os mesmos instantes dá o mesmo resultado', () {
      final layers = {
        galleyLayer: withGap(50),
        windowLayer: [t0 + 30 * ms],
      };
      final ft = analyzeGesture(
        parsePresentations(layersCsv(layers), source: JankSource.frameTimeline),
        inputTsNs: t0,
        windowEndNs: testWindowEnd,
        t: thresholds,
      );
      final tx = analyzeGesture(
        parsePresentations(bufferTxCsv(layers), source: JankSource.bufferTx),
        inputTsNs: t0,
        windowEndNs: testWindowEnd,
        t: thresholds,
      );
      expect(tx.dropped, ft.dropped);
      expect(tx.presented, ft.presented);
      expect(tx.contentLayer, ft.contentLayer);
      expect(tx.expected, ft.expected);
      expect(tx.jankTypes, isEmpty);
    });

    test('leitor sem animação: 2 apresentações 33 ms → não comparável', () {
      final gs = [
        for (var i = 0; i < 5; i++) analyze([t0 + 40 * ms, t0 + 73 * ms]),
      ];
      expect(gs.first.presented, 2);
      expect(gs.first.expected, 3);
      final s = summarizeJank(gs, thresholds);
      expect(s.expectedMedian, 3);
      expect(jankComparable(s, thresholds), false);
      expect(
        jankComparable(
          summarizeJank([analyze(every60Hz(300))], thresholds),
          thresholds,
        ),
        true,
      );
    });

    test('gesto sem apresentação ou sem entrada → perdido, sem lançar', () {
      final none = analyzeGesture(
        const [],
        inputTsNs: t0,
        windowEndNs: testWindowEnd,
        t: thresholds,
      );
      expect(none.lost, GestureLoss.noPresentation);
      expect(none.dropped, isNull);
      expect(none.presented, isNull);
      final noInput = analyzeGesture(
        parsePresentations(
          layersCsv({galleyLayer: every60Hz(300)}),
          source: JankSource.frameTimeline,
        ),
        inputTsNs: null,
        windowEndNs: testWindowEnd,
        t: thresholds,
      );
      expect(noInput.lost, GestureLoss.noInput);
      expect(noInput.toJson()['lost'], 'noInput');
    });
  });

  group('summarizeJank', () {
    test('dropped [0, 2, 0, 1] → mediana 0,5, soma 3, fração 0,5', () {
      final s = summarizeJank([
        gesture(dropped: 0, intervals: [16, 17]),
        gesture(dropped: 2, intervals: [50, 16], layer: windowLayer),
        gesture(dropped: 0, intervals: [17]),
        gesture(dropped: 1, intervals: [33]),
      ], thresholds);
      expect(s.droppedMedian, 0.5);
      expect(s.droppedSum, 3);
      expect(s.fractionWithDrop, 0.5);
      expect(s.p50, 17);
      expect(s.max, 50);
      expect(s.p99, 50);
      expect(s.presentedMedian, 19);
      expect(s.expectedMedian, 19);
      expect(s.animationMsMedian, 300);
      expect(s.responseMsMedian, 20);
      expect(s.contentLayers, {galleyLayer: 3, windowLayer: 1});
      expect(s.toJson()['droppedSum'], 3);
      expect(s.n, 4);
      expect(s.lost, 0);
      expect(s.valid, true);
    });

    test('1 de 30 gestos sem apresentação → execução válida (I1)', () {
      final gs = [
        for (var i = 0; i < 29; i++) gesture(dropped: i == 0 ? 2 : 0),
        const GestureJank.lost(GestureLoss.noPresentation),
      ];
      final s = summarizeJank(gs, thresholds);
      expect(s.n, 30);
      expect(s.lost, 1);
      expect(s.lostFraction, closeTo(1 / 30, 1e-9));
      expect(s.valid, true);
      // O perdido fica fora das medidas.
      expect(s.droppedSum, 2);
      expect(s.fractionWithDrop, closeTo(1 / 29, 1e-9));
      expect(s.contentLayers, {galleyLayer: 29});
    });

    test('perdidos acima de maxLostGestureFraction → execução inválida', () {
      final gs = [
        for (var i = 0; i < 26; i++) gesture(),
        for (var i = 0; i < 4; i++) const GestureJank.lost(GestureLoss.noInput),
      ];
      // 4 / 30 = 0,133 > 0,1.
      expect(summarizeJank(gs, thresholds).valid, false);
      // 27 medidos + 3 perdidos: 3 / 30 = 0,1, ainda válida.
      expect(
        summarizeJank([gesture(), ...gs.sublist(0, 29)], thresholds).valid,
        true,
      );
    });

    test('todos perdidos → medidas nulas, inválida, não comparável', () {
      final s = summarizeJank([
        const GestureJank.lost(GestureLoss.noInput),
      ], thresholds);
      expect(s.valid, false);
      expect(s.droppedMedian, isNull);
      expect(s.max, isNull);
      expect(jankComparable(s, thresholds), false);
    });

    test('lista vazia → ArgumentError', () {
      expect(() => summarizeJank(const [], thresholds), throwsArgumentError);
    });
  });

  test('crossCheckDiverges: medianas a mais de 1 quadro', () {
    expect(crossCheckDiverges([0, 0, 1], [2, 2, 3]), true);
    expect(crossCheckDiverges([0, 1, 1], [2, 2, 3]), false);
  });

  group('marcadores e entradas', () {
    test('parseMarkers e parseInputs', () {
      final ms = parseMarkers(fixture('markers.csv'));
      expect(ms.map((m) => m.name), ['gesture-1', 'gesture-0']);
      expect(ms.first.tsNs, 3000000000);
      expect(ms.first.durNs, 0);
      expect(gestureStartsFromMarkers(ms), [1500000000, 3000000000]);
      expect(parseInputs(fixture('input.csv')), [1520000000, 1530000000]);
    });

    test('marcadores de gesto faltando no meio → StateError', () {
      expect(
        () => gestureStartsFromMarkers(const [
          Marker(tsNs: 1, durNs: 0, name: 'gesture-0'),
          Marker(tsNs: 3, durNs: 0, name: 'gesture-2'),
        ]),
        throwsStateError,
      );
    });

    test('firstInputPerGesture: 3 gestos × 9 MOVE', () {
      const starts = [1000 * ms, 2500 * ms, 4000 * ms];
      final inputs = [
        for (final s in starts.reversed)
          for (var k = 0; k < 9; k++) s + (30 + k * 16) * ms,
      ];
      final gi = firstInputPerGesture(starts, inputs);
      expect(gi, hasLength(3));
      expect(gi[0].inputTsNs, 1030 * ms);
      expect(gi[0].nextInputTsNs, 2530 * ms);
      expect(gi[1].inputTsNs, 2530 * ms);
      expect(gi[1].nextInputTsNs, 4030 * ms);
      expect(gi[2].inputTsNs, 4030 * ms);
      expect(gi[2].nextInputTsNs, isNull);
    });

    test('gesto sem entrada → null, sem derrubar os outros (I1)', () {
      final gi = firstInputPerGesture(
        [1000 * ms, 2500 * ms, 4000 * ms],
        [1030 * ms, 4030 * ms],
      );
      expect(gi, hasLength(3));
      expect(gi[0].inputTsNs, 1030 * ms);
      // Próxima entrada existente: a do gesto 2.
      expect(gi[0].nextInputTsNs, 4030 * ms);
      expect(gi[1].inputTsNs, isNull);
      expect(gi[1].nextInputTsNs, 4030 * ms);
      expect(gi[2].inputTsNs, 4030 * ms);
      expect(gi[2].nextInputTsNs, isNull);
    });
  });

  group('fim da abertura', () {
    test('última apresentação antes de 1 s parada', () {
      final start = t0;
      final ps = parsePresentations(
        layersCsv({
          galleyLayer: [
            ...every60Hz(400, delayMs: 300),
            t0 + 1200 * ms, // 0,48 s depois: ainda abrindo
            t0 + 2500 * ms, // 1,3 s depois: fora
          ],
          windowLayer: [t0 + 100 * ms],
        }),
        source: JankSource.frameTimeline,
      );
      expect(openEndNs(ps, startNs: start), t0 + 1200 * ms);
    });

    test('página estável dentro de uma parada: a parada encerra, porque a '
        'apresentação seguinte vem depois dela (Task 18)', () {
      final ps = parsePresentations(
        layersCsv({
          galleyLayer: [
            ...every60Hz(400, delayMs: 300), // texto até ~0,7 s
            t0 + 2500 * ms, // 1,8 s depois: fora
          ],
        }),
        source: JankSource.frameTimeline,
      );
      // A página estável foi vista no meio da parada (1,2 s).
      expect(
        openEndNs(ps, startNs: t0, stableAtNs: t0 + 1200 * ms),
        lessThan(t0 + 800 * ms),
      );
    });

    test('trace que acaba antes de 1 s parado → sem-fim-quieto (Task 18)', () {
      final ps = parsePresentations(
        layersCsv({
          galleyLayer: [for (var k = 0; k < 40; k++) t0 + (300 + k * 150) * ms],
        }),
        source: JankSource.frameTimeline,
      );
      final last = t0 + (300 + 39 * 150) * ms;
      expect(
        () => openEndNs(ps, startNs: t0, traceEndNs: last + 600 * ms),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'sem-fim-quieto',
          ),
        ),
      );
      // Com 1 s parado dentro do trace, o fim é a última apresentação.
      expect(openEndNs(ps, startNs: t0, traceEndNs: last + 1500 * ms), last);
    });

    test('sem apresentação depois do início → StateError', () {
      expect(() => openEndNs(const [], startNs: t0), throwsStateError);
    });

    test('pausa longa antes do texto (leitor que lê o livro sem pintar): o '
        'fim não vem antes da página estável vista pelo driver (Task 18)', () {
      final ps = parsePresentations(
        layersCsv({
          galleyLayer: [
            ...every60Hz(100, delayMs: 300), // indicador de carregamento
            // 1,5 s sem quadro (o leitor lê o livro), depois o texto.
            ...every60Hz(100, delayMs: 2000),
            t0 + 2600 * ms, // 0,5 s depois: ainda assentando
            t0 + 4000 * ms, // 1,4 s depois: fora
          ],
        }),
        source: JankSource.frameTimeline,
      );
      // Sem a página estável, a regra de 1 s parava no carregamento.
      expect(openEndNs(ps, startNs: t0), lessThan(t0 + 500 * ms));
      expect(
        openEndNs(ps, startNs: t0, stableAtNs: t0 + 3000 * ms),
        t0 + 2600 * ms,
      );
    });
  });

  test('realtimeToTraceOffsetNs pelo clock_snapshot', () {
    expect(
      realtimeToTraceOffsetNs(fixture('clock.csv')),
      5000000000 - 1764800000000000000,
    );
  });

  // Recortes reais do A13 (Task 18, Step 6): a janela do gesto 5 de uma
  // execução D (E-perfetto no epub_view) de cada leitor, pelas duas fontes.
  group('A13 real', () {
    const pkg = 'online.eduardoalves.galleybench.';
    // Camada de conteúdo esperada: a SurfaceView do Flutter, ou a janela da
    // activity quando a WebView é platform view em composição híbrida.
    for (final (host, content) in [
      (
        'galley',
        'SurfaceView[$pkg'
            'galley/',
      ),
      (
        'cosmos_epub',
        'SurfaceView[$pkg'
            'cosmos_epub/',
      ),
      (
        'epub_view',
        'SurfaceView[$pkg'
            'epub_view/',
      ),
      (
        'flutter_epub_viewer',
        '$pkg'
            'flutter_epub_viewer/',
      ),
      (
        'flutter_readium',
        '$pkg'
            'flutter_readium/',
      ),
    ]) {
      test('$host: BufferTX acha a camada de conteúdo', () {
        final ps = parsePresentations(
          fixture('real-bufferTx-$host.csv'),
          source: JankSource.bufferTx,
        );
        expect(ps, isNotEmpty);
        final counts = <String, int>{};
        for (final x in ps) {
          counts[x.layer] = (counts[x.layer] ?? 0) + 1;
        }
        final top = counts.entries
            .reduce((a, b) => b.value > a.value ? b : a)
            .key;
        expect(top, startsWith(content));
      });
    }

    test('SurfaceView do Flutter não aparece no FrameTimeline', () {
      for (final host in ['galley', 'cosmos_epub', 'epub_view']) {
        expect(
          parsePresentations(
            fixture('real-frameTimeline-$host.csv'),
            source: JankSource.frameTimeline,
          ),
          isEmpty,
          reason: host,
        );
      }
    });

    test('janela da activity: FrameTimeline e BufferTX casam 1 a 1', () {
      for (final host in ['flutter_epub_viewer', 'flutter_readium']) {
        final window = '$pkg$host/$pkg$host.MainActivity\$';
        final ft = parsePresentations(
          fixture('real-frameTimeline-$host.csv'),
          source: JankSource.frameTimeline,
        ).where((x) => x.layer.startsWith('TX - $window')).toList();
        final tx = parsePresentations(
          fixture('real-bufferTx-$host.csv'),
          source: JankSource.bufferTx,
        ).where((x) => x.layer.startsWith(window)).toList();
        expect(ft.length, tx.length, reason: host);
        for (var i = 0; i < ft.length; i++) {
          final d = (ft[i].presentTsNs - tx[i].presentTsNs).abs() / ms;
          expect(d, lessThan(16.67), reason: '$host #$i');
        }
      }
    });
  });
}
