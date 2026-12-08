import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:galley_bench_readers/src/commands/campaign_command.dart';
import 'package:galley_bench_readers/src/commands/command_failure.dart';
import 'package:galley_bench_readers/src/config/campaign_config.dart';
import 'package:galley_bench_readers/src/data/campaign_info.dart';
import 'package:galley_bench_readers/src/paths.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Directory builds;
  late CommandRunner<int> runner;
  late CampaignConfig cfg;
  const campaign = 'c1';

  String infoPath() => p.join(root.path, 'results', campaign, 'campaign.json');

  void writeBuild(
    String host, {
    required bool ok,
    String? platform = 'android-arm',
    String? abi = 'armeabi-v7a',
  }) {
    File(p.join(builds.path, '$host.json')).writeAsStringSync(
      jsonEncode({
        'host': host,
        'targetPlatform': ?platform,
        'abi': ?abi,
        'ok': ok,
        'reason': ok ? null : 'dart-aot-64917',
        'apkSha256': ok ? 'sha-$host' : null,
      }),
    );
    if (!ok) File(p.join(builds.path, '$host.log')).writeAsStringSync('log');
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('campaign_command_test');
    builds = Directory(p.join(root.path, 'fixture-builds'))..createSync();
    File(campaignYamlPath()).copySync(p.join(root.path, 'campaign.yaml'));
    cfg = CampaignConfig.load(p.join(root.path, 'campaign.yaml'));
    runner = CommandRunner<int>('t', 't')
      ..addCommand(CampaignCommand(root: root));
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> init() async {
    await runner.run(['campaign', 'init', '--campaign', campaign]);
  }

  Future<void> freeze(String commit, {List<String> extra = const []}) async {
    await runner.run([
      'campaign',
      'freeze',
      '--campaign',
      campaign,
      '--commit',
      commit,
      '--builds',
      builds.path,
      ...extra,
    ]);
  }

  test('init cria o arquivo e recusa na segunda vez', () async {
    await init();
    final info = CampaignInfo.load(infoPath());
    expect(info.seed, cfg.stats.seed);
    expect(info.frozen, isNull);
    expect(info.device['model'], 'SM-A135M');
    expect(info.readerVersions['epub_view'], '3.3.0');
    await expectLater(init(), throwsA(isA<CommandFailure>()));
  });

  test('freeze preenche frozen, apkSha256 e buildFailures', () async {
    await init();
    writeBuild('galley', ok: true);
    writeBuild('baseline', ok: true);
    writeBuild('cosmos_epub', ok: false);
    File(p.join(builds.path, 'toolchain.json')).writeAsStringSync(
      jsonEncode({
        'flutter': '3.50.1',
        'targetPlatform': 'android-arm',
        'abi': 'armeabi-v7a',
      }),
    );
    final calibration = File(p.join(root.path, 'calibration.json'))
      ..writeAsStringSync('{"ok":true}');

    await freeze('abc123');

    final info = CampaignInfo.load(infoPath());
    expect(info.apkSha256, {
      'baseline': 'sha-baseline',
      'galley': 'sha-galley',
    });
    expect(info.buildFailures, hasLength(1));
    expect(info.buildFailures.single.host, 'cosmos_epub');
    expect(info.buildFailures.single.reason, 'dart-aot-64917');
    expect(info.buildFailures.single.log, 'cosmos_epub.log');
    // --commit é o commit dos limiares, não o medido do Galley.
    expect(info.galleyCommit, isNull);
    expect(info.galleyTag, isNull);
    expect(info.toolchain['flutter'], '3.50.1');
    expect(info.targetPlatform, 'android-arm');
    expect(info.targetAbi, 'armeabi-v7a');
    expect(
      jsonDecode(File(infoPath()).readAsStringSync()),
      containsPair('targetPlatform', 'android-arm'),
    );
    expect(info.frozen!.commit, 'abc123');
    expect(info.frozen!.thresholdsSha256, cfg.thresholdsSha256());
    expect(info.frozen!.campaignYamlSha256, hasLength(64));
    expect(info.frozen!.calibrationSha256, hasLength(64));
    expect(calibration.existsSync(), isTrue);

    // Mesmos valores: idempotente; as flags do Galley medido entram à parte.
    await freeze(
      'abc123',
      extra: [
        '--galley-commit',
        'meas1',
        '--galley-tag',
        'bench-competitors-x',
      ],
    );
    final tagged = CampaignInfo.load(infoPath());
    expect(tagged.galleyCommit, 'meas1');
    expect(tagged.galleyTag, 'bench-competitors-x');
    expect(tagged.frozen!.commit, 'abc123');
    await expectLater(
      freeze('abc123', extra: ['--galley-commit', 'outro']),
      throwsA(isA<CommandFailure>()),
    );
    // APK diferente depois de congelado: recusa.
    File(p.join(builds.path, 'galley.json')).writeAsStringSync(
      jsonEncode({
        'host': 'galley',
        'targetPlatform': 'android-arm',
        'abi': 'armeabi-v7a',
        'ok': true,
        'apkSha256': 'trocado',
      }),
    );
    await expectLater(freeze('abc123'), throwsA(isA<CommandFailure>()));
    writeBuild('galley', ok: true);
    // Outro commit: recusa.
    await expectLater(freeze('def456'), throwsA(isA<CommandFailure>()));
    expect(CampaignInfo.load(infoPath()).frozen!.commit, 'abc123');
  });

  group('freeze confere a plataforma dos builds', () {
    Future<void> expectRefused(String text) async {
      File(p.join(root.path, 'calibration.json')).writeAsStringSync('{}');
      await expectLater(
        freeze('abc123'),
        throwsA(
          isA<CommandFailure>().having(
            (e) => e.message,
            'message',
            contains(text),
          ),
        ),
      );
      expect(CampaignInfo.load(infoPath()).frozen, isNull);
    }

    test('build arm64 antigo', () async {
      await init();
      writeBuild(
        'galley',
        ok: true,
        platform: 'android-arm64',
        abi: 'arm64-v8a',
      );
      await expectRefused('galley.json');
    });

    test('campos ausentes', () async {
      await init();
      writeBuild('galley', ok: true, platform: null, abi: null);
      await expectRefused('ausente');
    });

    test('abi divergente com a plataforma certa', () async {
      await init();
      writeBuild('galley', ok: true, abi: 'arm64-v8a');
      await expectRefused('arm64-v8a');
    });

    test('toolchain.json antigo', () async {
      await init();
      writeBuild('galley', ok: true);
      File(p.join(builds.path, 'toolchain.json'))
          .writeAsStringSync(jsonEncode({'flutter': '3.50.1'}));
      await expectRefused('toolchain.json');
    });
  });

  test('freeze sem calibration.json recusa', () async {
    await init();
    writeBuild('galley', ok: true);
    await expectLater(freeze('abc123'), throwsA(isA<CommandFailure>()));
    expect(CampaignInfo.load(infoPath()).frozen, isNull);
  });
}
