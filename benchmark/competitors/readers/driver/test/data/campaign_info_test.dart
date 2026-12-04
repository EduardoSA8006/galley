import 'dart:convert';
import 'dart:io';

import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:test/test.dart';

CampaignInfo sample() => CampaignInfo(
  device: {'model': 'SM-A135M'},
  toolchain: {'flutter': '3.50.1'},
  seed: 20261204,
  thresholds: {
    'thresholds': {'iouStable': 0.9},
  },
  readerVersions: {'galley': 'workspace'},
  galleyCommit: 'abc123',
  galleyTag: 'bench-competitors-2026-12-xx',
  bookSha256: {'small': 'aa'},
  apkSha256: {'galley': 'bb'},
  conditionDifferences: ['cosmos_epub: page-flip 3D'],
  buildFailures: [
    const BuildFailure(
      host: 'cosmos_epub',
      reason: 'x',
      log: 'cosmos_epub.log',
    ),
  ],
  frozen: const FrozenInputs(
    commit: 'abc123',
    campaignYamlSha256: 'c1',
    calibrationSha256: 'c2',
    thresholdsSha256: 'c3',
  ),
  thresholdOverrides: [
    ThresholdOverride(
      reason: 'ajuste',
      timestamp: DateTime.utc(2026, 12, 6),
      thresholdsSha256: 'c4',
    ),
  ],
  assets: {'video.tar.zst': 'dd'},
);

void main() {
  test('restBaseline ignora sessão wifi anterior à primeira usb', () {
    final info = sample()
      ..addSession(
        SessionInfo(
          n: 1,
          kind: 'wifi',
          startedAt: DateTime.utc(2026, 12, 4, 9),
          rest: const RestBaseline(cpuC: 40, battC: 35),
        ),
      )
      ..addSession(
        SessionInfo(
          n: 2,
          kind: 'usb',
          startedAt: DateTime.utc(2026, 12, 4, 10),
        ),
      )
      ..addSession(
        SessionInfo(
          n: 3,
          kind: 'usb',
          startedAt: DateTime.utc(2026, 12, 4, 11),
          rest: const RestBaseline(cpuC: 31, battC: 27),
        ),
      )
      ..addSession(
        SessionInfo(
          n: 4,
          kind: 'usb',
          startedAt: DateTime.utc(2026, 12, 5, 11),
          rest: const RestBaseline(cpuC: 33, battC: 28),
        ),
      );
    expect(info.restBaseline!.cpuC, 31);
    expect(info.restBaseline!.battC, 27);
  });

  test('sem sessão usb com repouso: restBaseline nulo', () {
    expect(sample().restBaseline, isNull);
  });

  test('ida e volta por JSON preserva tudo', () {
    final info = sample()
      ..addSession(
        SessionInfo(
          n: 1,
          kind: 'usb',
          startedAt: DateTime.utc(2026, 12, 4, 10),
          endedAt: DateTime.utc(2026, 12, 4, 12),
          rest: const RestBaseline(cpuC: 31.5, battC: 27),
          conditions: {'airplane': 'on'},
        ),
      );
    final json = jsonEncode(info.toJson());
    final back = CampaignInfo.fromJson(
      (jsonDecode(json) as Map).cast<String, Object?>(),
    );
    expect(jsonEncode(back.toJson()), json);
    expect(back.frozen, info.frozen);
    expect(back.sessions.single.rest!.cpuC, 31.5);
    expect(back.sessions.single.conditions, {'airplane': 'on'});
    expect(back.buildFailures.single.log, 'cosmos_epub.log');
    expect(back.thresholdOverrides.single.reason, 'ajuste');
    expect(back.apkSha256, {'galley': 'bb'});
    expect(back.assets, {'video.tar.zst': 'dd'});
    expect(back.seed, 20261204);
  });

  test('save e load pelo arquivo', () {
    final tmp = Directory.systemTemp.createTempSync('campaign_info_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final path = '${tmp.path}/sub/campaign.json';
    sample().save(path);
    expect(CampaignInfo.load(path).galleyCommit, 'abc123');
  });
}
