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
        touch: touchSignature,
      );

  const events = [
    TimelineEvent('sync', 5000000000),
    TimelineEvent('amStart', 5800000000),
    TimelineEvent('back', 13000000000),
  ];

  test('sync no quadro de 200 ms alinha o relógio do aparelho', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(syncBox), homeScreen()],
      [0, 200, 400],
    );
    final tl = alignTimeline(events, fs);
    expect(tl.offsetMs, 200 - 5000);
    expect(tl.toVideoMs('sync'), 200);
    expect(tl.toVideoMs('amStart'), 1000);
    expect(tl.toVideoMs('back'), 8200);
    expect(() => tl.toVideoMs('stop'), throwsStateError);
  });

  test(
    'sem quadro com toque na caixa sync → StateError sem-sincronia',
    () async {
      final fs = await summarize(
        [homeScreen(), homeScreen()..touch(buttonBox)],
        [0, 200],
      );
      expect(
        () => alignTimeline(events, fs),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'sem-sincronia',
          ),
        ),
      );
    },
  );

  test('sem evento sync → StateError sem-sincronia', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(syncBox)],
      [0, 200],
    );
    expect(
      () => alignTimeline(events.skip(1).toList(), fs),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'sem-sincronia'),
      ),
    );
  });

  test('segmentBetween: início − 1 quadro até o evento final', () async {
    final fs = await summarize(
      [homeScreen(), homeScreen()..touch(syncBox)],
      [0, 200],
    );
    final seg = segmentBetween(alignTimeline(events, fs), 'amStart', 'back');
    expect(seg.startMs, closeTo(1000 - 16.67, 1e-9));
    expect(seg.endMs, 8200);
  });
}
