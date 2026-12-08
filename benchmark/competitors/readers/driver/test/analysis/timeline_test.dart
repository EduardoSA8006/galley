import 'package:galley_bench_readers/src/analysis/screenrecord_meta.dart';
import 'package:galley_bench_readers/src/analysis/timeline.dart';
import 'package:test/test.dart';

void main() {
  // REALTIME − BOOTTIME como no A13 (~1,796 × 10¹⁸ ns) e o 1º quadro em
  // BOOTTIME 510.481,862882622 s (trilha Winscope do MP4).
  const offset = 1796190347620444371;
  const t0 = 510481862882622;
  const meta = ScreenrecordMeta(
    realToBootOffsetNs: offset,
    frameBootNs: [t0, t0 + 1279262000, t0 + 1295584000],
  );
  // `date +%s%N` (REALTIME) de cada ação.
  const events = [
    TimelineEvent('record', offset + t0 - 200000000),
    TimelineEvent('amStart', offset + t0 + 500000000),
    TimelineEvent('back', offset + t0 + 8250000000),
  ];

  test('REALTIME do driver → tempo do vídeo, exato', () {
    final tl = alignTimeline(events, meta);
    expect(tl.toBootNs('amStart'), t0 + 500000000);
    expect(tl.toVideoMs('amStart'), 500);
    expect(tl.toVideoMs('back'), 8250);
    // Antes do 1º quadro: negativo, sem corte.
    expect(tl.toVideoMs('record'), -200);
    expect(() => tl.toVideoMs('stop'), throwsStateError);
    // videoMs = REALTIME ms + offsetMs.
    expect(
      events[1].deviceNs / 1e6 + tl.offsetMs,
      closeTo(tl.toVideoMs('amStart'), 1e-3),
    );
  });

  test('instantes do trace (BOOTTIME) entram direto e têm precedência', () {
    final tl = alignTimeline(
      events,
      meta,
      bootEvents: {'warmPress-up': t0 + 1234567000, 'amStart': t0 + 600000000},
    );
    expect(tl.toVideoMs('warmPress-up'), closeTo(1234.567, 1e-9));
    expect(tl.toVideoMs('amStart'), 600);
  });

  test('segmentBetween: exato nas duas pontas', () {
    final seg = segmentBetween(alignTimeline(events, meta), 'amStart', 'back');
    expect(seg.startMs, 500);
    expect(seg.endMs, 8250);
    expect(seg.contains(500), isTrue);
    expect(seg.contains(8250), isFalse);
  });
}
