import 'package:galley_bench_readers/src/analysis/ink.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/device/stable_wait.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:test/test.dart';

import '../support/fake_clock.dart';
import '../support/fake_device.dart';

void main() {
  const roi = Rect(0, 70, 1080, 2296);

  test(
    '[a, b, b] → stable, polls 3, primeira sondagem em firstPollMs',
    () async {
      final clock = FakeClock();
      final d = FakeDevice(clock: clock)..roiHashes.addAll(['a', 'b', 'b']);
      final w = await waitStable(
        d,
        roi,
        firstPollMs: 2500,
        pollMs: 1000,
        timeoutMs: 60000,
        clock: clock,
      );
      expect(w.stable, isTrue);
      expect(w.polls, 3);
      expect(w.elapsedMs, 4500);
      expect(clock.delays.first, const Duration(milliseconds: 2500));
      expect(d.roiRequests, everyElement(roi));
    },
  );

  test('hashes sempre diferentes até timeoutMs → stable: false', () async {
    final clock = FakeClock();
    final d = FakeDevice(clock: clock);
    for (var i = 0; i < 100; i++) {
      d.roiHashes.add('h$i');
    }
    final w = await waitStable(
      d,
      roi,
      firstPollMs: 2000,
      pollMs: 1000,
      timeoutMs: 60000,
      clock: clock,
    );
    expect(w.stable, isFalse);
    expect(w.invalidReason, 'sem-pagina-estavel');
    expect(w.elapsedMs, lessThanOrEqualTo(60000));
    expect(w.polls, 59);
  });

  test('firstPollMs = max(mínimo, fator × mediana)', () {
    final t = CampaignConfig.load(campaignYamlPath()).thresholds;
    expect(firstPollMsFor(t), 2000);
    expect(firstPollMsFor(t, medianMs: 1000), 2000);
    expect(firstPollMsFor(t, medianMs: 3000), 4500);
  });

  test('StableWait ida e volta por JSON', () {
    const w = StableWait(stable: true, polls: 3, elapsedMs: 4500);
    final back = StableWait.fromJson(w.toJson());
    expect(back.toJson(), w.toJson());
  });
}
