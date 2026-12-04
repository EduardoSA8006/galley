import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:galley_bench_readers/src/analysis/video_frames.dart';
import 'package:test/test.dart';

import '../support/frames.dart';

void main() {
  Future<List<FrameSummary>> summarize(List<Screen> screens, List<double> ts) =>
      summarizeFrames(
        streamOf([for (var i = 0; i < ts.length; i++) screens[i].at(ts[i])]),
        geometry,
        thresholds,
        inkLuminance: inkLum,
        touch: touchSignature,
      );

  // O círculo de sincronia aparece no quadro de 200 ms. O driver gravou o
  // relógio antes (4,9 s, 100 ms de latência do input) e depois (5,01 s).
  const events = [
    TimelineEvent('sync', 4900000000),
    TimelineEvent('syncAfter', 5010000000),
    TimelineEvent('amStart', 5800000000),
    TimelineEvent('back', 13000000000),
  ];

  Matcher stateError(String m) =>
      throwsA(isA<StateError>().having((e) => e.message, 'message', m));

  test('o quadro de sincronia dá o intervalo do deslocamento', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(syncBox), homeScreen()],
      [0, 200, 400],
    );
    final tl = alignTimeline(events, fs);
    expect(tl.offsetMinMs, 200 - 5010);
    expect(tl.offsetMaxMs, 200 - 4900);
    expect(tl.uncertaintyMs, 110);
    // Instante mais cedo em que o efeito de cada ação pode aparecer.
    expect(tl.toVideoMs('syncAfter'), 200);
    expect(tl.toVideoMs('amStart'), 990);
    expect(tl.toVideoMs('back'), 8190);
    expect(() => tl.toVideoMs('stop'), throwsStateError);
  });

  test('sem quadro com toque na caixa sync → sem-sincronia', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(buttonBox)],
      [0, 200],
    );
    expect(() => alignTimeline(events, fs), stateError('sem-sincronia'));
  });

  test('sem evento sync ou syncAfter → sem-sincronia', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(syncBox)],
      [0, 200],
    );
    expect(
      () => alignTimeline(events.where((e) => e.name != 'sync').toList(), fs),
      stateError('sem-sincronia'),
    );
    expect(
      () => alignTimeline(
        events.where((e) => e.name != 'syncAfter').toList(),
        fs,
      ),
      stateError('sem-sincronia'),
    );
  });

  test('toque já no primeiro quadro → sincronia-ambigua', () async {
    final fs = await summarize(
      [homeScreen()..touch(syncBox), homeScreen()],
      [0, 200],
    );
    expect(() => alignTimeline(events, fs), stateError('sincronia-ambigua'));
  });

  test('segmentBetween: limite inferior e margem nas duas pontas', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(syncBox)],
      [0, 200],
    );
    final seg = segmentBetween(alignTimeline(events, fs), 'amStart', 'back');
    expect(seg.startMs, closeTo(990 - alignmentMarginMs, 1e-9));
    expect(seg.endMs, closeTo(8190 - alignmentMarginMs, 1e-9));
  });
}
