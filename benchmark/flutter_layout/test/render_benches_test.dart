// ignore_for_file: implementation_imports

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/data/flutter_font_registry.dart';
import 'package:galley_flutter_layout/paging.dart' show kBenchSerif;
import 'package:galley_flutter_layout/render_benches.dart';

/// Host de teste: um quadro é um `pump` de 16 ms (mais uma folga real para
/// o worker responder); o custo do quadro é o tempo real do `pump`.
final class _TestHost implements RenderHost {
  _TestHost(this.tester);

  final WidgetTester tester;
  final List<FrameCost> _frames = [];
  bool _collecting = false;

  @override
  Future<void> mount(Widget app) => tester.pumpWidget(app);

  @override
  Future<void> frame() async {
    final watch = Stopwatch()..start();
    await tester.pump(const Duration(milliseconds: 16));
    watch.stop();
    if (_collecting) {
      _frames.add((
        build: watch.elapsedMicroseconds,
        raster: 0,
        vsync: 0,
        total: watch.elapsedMicroseconds,
      ));
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }

  @override
  Future<void> tick() => frame();

  @override
  void startFrames() {
    _frames.clear();
    _collecting = true;
  }

  @override
  Future<List<FrameCost>> stopFrames() async {
    _collecting = false;
    return List.of(_frames);
  }
}

const RenderParams _small = RenderParams(
  chapters: 6,
  wordsPerChapter: 1500,
  turns: 5,
  screens: 2,
  switches: 2,
  rssTurns: 5,
  dragFrames: 5,
  noteOpens: 1,
  receiveSizes: {'8k': 8 * 1024},
  receiveRepeats: 2,
  timeout: Duration(seconds: 60),
);

Map<String, num> _byName(List<RenderMetric> metrics) => {
  for (final m in metrics) m.name: m.value,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = await rootBundle.load(
      'assets/fonts/NotoSerif-Regular-subset.ttf',
    );
    expect(
      await const FlutterFontLoader().load(
        kBenchSerif,
        font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
      ),
      isTrue,
    );
  });

  Future<Map<String, num>> run(
    WidgetTester tester,
    String id,
    RenderParams params,
  ) async {
    final bench = renderBenches.singleWhere((b) => b.id == id);
    final metrics = await tester.runAsync(
      () => bench.run(_TestHost(tester), params),
    );
    return _byName(metrics!);
  }

  test('percentis e jank', () {
    expect(percentile(const [], 0.9), 0);
    expect(percentile(const [5, 1, 3, 2, 4], 0.5), 3);
    expect(percentile(const [5, 1, 3, 2, 4], 0.9), 5);
    final frames = [
      (build: kJankMicros, raster: 1, vsync: 0, total: 1 << 20),
      (build: 1, raster: kJankMicros + 1, vsync: 0, total: 1),
      (build: 5000, raster: 1, vsync: kJankMicros - 4999, total: 1),
    ];
    // O total não conta; vale o maior entre vsync + build e raster.
    expect(jankFrames(frames), 2);
    expect(maxFrame(frames), kJankMicros + 1);
    expect(maxVsync(frames), kJankMicros - 4999);
  });

  testWidgets('render/page-turn: viradas, percentis e estouros de fatia', (
    tester,
  ) async {
    final m = await run(tester, 'render/page-turn', _small);
    expect(m['render/page-turn/turns'], 5);
    expect(m['render/page-turn/frames'], greaterThanOrEqualTo(5));
    expect(
      m.keys,
      containsAll([
        'render/page-turn/jank-frames',
        'render/page-turn/build-p50',
        'render/page-turn/build-p90',
        'render/page-turn/build-p99',
        'render/page-turn/raster-p90',
        'render/page-turn/slice-overruns',
        'render/page-turn/max-slice',
      ]),
    );
  });

  testWidgets('render/chapter-receive: recepção e maior quadro', (
    tester,
  ) async {
    final m = await run(tester, 'render/chapter-receive', _small);
    expect(
      m.keys,
      containsAll([
        'render/chapter-receive/receive-8k',
        'render/chapter-receive/worker-8k',
        'render/chapter-receive/max-frame-8k',
        'render/chapter-receive/vsync-overhead-max-8k',
      ]),
    );
    expect(m['render/chapter-receive/worker-8k'], greaterThan(0));
  });

  testWidgets('render/theme-switch: maior quadro, jank e tempo até a cor', (
    tester,
  ) async {
    final m = await run(tester, 'render/theme-switch', _small);
    expect(m['render/theme-switch/mounted-pages'], equals(6));
    expect(m.keys, contains('render/theme-switch/max-frame'));
    expect(m.keys, contains('render/theme-switch/jank-frames'));
    expect(m['render/theme-switch/until-p50'], greaterThan(0));
  });

  testWidgets('render/selection-drag: consulta e quadro por arraste', (
    tester,
  ) async {
    final m = await run(tester, 'render/selection-drag', _small);
    expect(m['render/selection-drag/drag-frames'], 5);
    expect(
      m.keys,
      containsAll([
        'render/selection-drag/query-p50',
        'render/selection-drag/query-p90',
        'render/selection-drag/select-p50',
        'render/selection-drag/select-max',
        'render/selection-drag/jank-frames',
      ]),
    );
  });

  testWidgets('render/note-open: da chamada ao fragmento pintado', (
    tester,
  ) async {
    final m = await run(tester, 'render/note-open', _small);
    expect(
      m.keys,
      containsAll([
        'render/note-open/first',
        'render/note-open/p50',
        'render/note-open/max',
      ]),
    );
    expect(m['render/note-open/first'], greaterThan(0));
    expect(m['render/note-open/opens'], 2);
  });

  testWidgets('render/note-open-other-file: chamadas diferentes, notas '
      'num arquivo fora da janela', (tester) async {
    final m = await run(tester, 'render/note-open-other-file', _small);
    expect(
      m.keys,
      containsAll([
        'render/note-open-other-file/first',
        'render/note-open-other-file/p50',
        'render/note-open-other-file/max',
      ]),
    );
    expect(m['render/note-open-other-file/first'], greaterThan(0));
    expect(m['render/note-open-other-file/opens'], 2);
  });

  testWidgets('render/search-book: busca com o leitor em uso e depois do '
      'restyle', (tester) async {
    final m = await run(
      tester,
      'render/search-book',
      const RenderParams(
        searchChapters: 4,
        searchWordsPerChapter: 6000,
        timeout: Duration(seconds: 60),
      ),
    );
    for (final k in [
      'first-hit',
      'done',
      'first-hit-after-restyle',
      'max-target-wait',
      'target-during-search',
      'jank-frames',
    ]) {
      expect(m, contains('render/search-book/$k'), reason: k);
    }
    // O termo do livro sintético ocorre: nada de medir busca sem resultado.
    expect(m['render/search-book/found'], greaterThan(0));
    // Pedidos `target` de verdade enquanto a busca corre (não só depois).
    expect(m['render/search-book/target-during-first-search'], greaterThan(0));
    expect(
      m['render/search-book/found-after-restyle'],
      m['render/search-book/found'],
    );
    expect(
      m['render/search-book/first-hit']!,
      lessThanOrEqualTo(m['render/search-book/done']!),
    );
  });
}
