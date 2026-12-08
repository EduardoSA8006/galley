import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../build/build_host.dart';
import '../config/campaign_config.dart';
import '../data/campaign_info.dart';
import '../paths.dart';
import 'command_failure.dart';

/// `campaign init|freeze`: dono do `results/<c>/campaign.json`.
///
/// Os demais comandos só acrescentam a ele (`doctor` → sessões,
/// `analyze --reason` → `thresholdOverrides`, `pack` → `assets`) por
/// `CampaignInfo.load`/`save`.
final class CampaignCommand extends Command<int> {
  /// [root] é a pasta `readers/` (padrão: a achada por `readersRoot()`).
  CampaignCommand({Directory? root}) {
    addSubcommand(_InitCommand(root));
    addSubcommand(_FreezeCommand(root));
  }

  @override
  String get name => 'campaign';

  @override
  String get description =>
      'Cria (init) e congela (freeze) o campaign.json de uma campanha.';
}

/// Aparelho esperado da campanha (§9): o `doctor` confere contra isto.
const Map<String, Object?> expectedDevice = {
  'model': 'SM-A135M',
  'name': 'Galaxy A13',
  'android': '14',
  'widthPx': 1080,
  'heightPx': 2408,
  'refreshHz': 60,
  'root': false,
};

abstract base class _CampaignSub extends Command<int> {
  _CampaignSub(this._root) {
    argParser.addOption(
      'campaign',
      help: 'Nome da campanha (pasta em results/), ex.: 2026-12-xx-a13.',
      mandatory: true,
    );
  }

  final Directory? _root;

  String get readers => (_root ?? readersRoot()).path;
  String get campaignName => argResults!['campaign'] as String;
  String get campaignDir => p.join(readers, 'results', campaignName);
  String get infoPath => p.join(campaignDir, 'campaign.json');
  String get yamlPath => p.join(readers, 'campaign.yaml');

  CampaignConfig loadConfig() => CampaignConfig.load(yamlPath);

  /// Lê `toolchain.json` (escrito pela Task 12) se existir.
  Map<String, Object?>? readToolchain(String dir) {
    final f = File(p.join(dir, 'toolchain.json'));
    if (!f.existsSync()) return null;
    return (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
  }
}

final class _InitCommand extends _CampaignSub {
  _InitCommand(super.root);

  @override
  String get name => 'init';

  @override
  String get description =>
      'Cria results/<c>/campaign.json (recusa se já existe).';

  @override
  Future<int> run() async {
    if (File(infoPath).existsSync()) {
      throw CommandFailure('$infoPath já existe; init não sobrescreve.');
    }
    final cfg = loadConfig();
    final info = CampaignInfo(
      device: Map.of(expectedDevice),
      toolchain: readToolchain(p.join(readers, 'builds')) ?? {},
      seed: cfg.stats.seed,
      thresholds: cfg.thresholdsJson(),
      readerVersions: {for (final r in cfg.readers) r.id: r.version},
      targetPlatform: cfg.targetPlatform,
      targetAbi: cfg.targetAbi,
    );
    info.save(infoPath);
    stdout.writeln('Criado $infoPath');
    return 0;
  }
}

final class _FreezeCommand extends _CampaignSub {
  _FreezeCommand(super.root) {
    argParser
      ..addOption(
        'commit',
        help:
            'Commit que congela campaign.yaml e calibration.json '
            '(Task 18, Step 10); não é o commit medido do Galley.',
        mandatory: true,
      )
      ..addOption(
        'galley-commit',
        help: 'Commit medido do Galley (o da tag bench-competitors-<data>).',
      )
      ..addOption('galley-tag', help: 'Tag bench-competitors-<data>.')
      ..addOption(
        'builds',
        help: 'Pasta com os <host>.json do build (e o toolchain.json).',
        mandatory: true,
      );
  }

  @override
  String get name => 'freeze';

  @override
  String get description =>
      'Congela commit, campaign.yaml, calibration.json, limiares e APKs.';

  @override
  Future<int> run() async {
    final commit = argResults!['commit'] as String;
    final buildsPath = argResults!['builds'] as String;
    if (!File(infoPath).existsSync()) {
      throw CommandFailure('$infoPath não existe; rode `campaign init` antes.');
    }
    final calibration = File(p.join(readers, 'calibration.json'));
    if (!calibration.existsSync()) {
      throw CommandFailure(
        '${calibration.path} não existe; congele depois da calibração '
        '(Task 18).',
      );
    }
    final buildsDirectory = Directory(buildsPath);
    if (!buildsDirectory.existsSync()) {
      throw CommandFailure('$buildsPath não existe.');
    }

    final galleyCommit = argResults!['galley-commit'] as String?;
    final galleyTag = argResults!['galley-tag'] as String?;
    final cfg = loadConfig();
    final info = CampaignInfo.load(infoPath);
    final frozen = FrozenInputs(
      commit: commit,
      campaignYamlSha256: _sha(File(yamlPath)),
      calibrationSha256: _sha(calibration),
      thresholdsSha256: cfg.thresholdsSha256(),
    );
    if (info.frozen != null && info.frozen != frozen) {
      throw CommandFailure(
        'campaign.json já está congelado com outros valores '
        '(commit ${info.frozen!.commit}); recusado.',
      );
    }

    final toolchain = readToolchain(buildsPath);
    if (toolchain != null) {
      final stale = buildTargetMismatch(toolchain, cfg, 'toolchain.json');
      if (stale != null) throw CommandFailure(stale);
    }

    final apk = <String, String>{};
    final failures = <BuildFailure>[];
    final files =
        buildsDirectory
            .listSync()
            .whereType<File>()
            .where(
              (f) =>
                  f.path.endsWith('.json') &&
                  p.basename(f.path) != 'toolchain.json',
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final j = (jsonDecode(f.readAsStringSync()) as Map)
          .cast<String, Object?>();
      final host = (j['host'] as String?) ?? p.basenameWithoutExtension(f.path);
      final stale = buildTargetMismatch(j, cfg, p.basename(f.path));
      if (stale != null) throw CommandFailure(stale);
      if (j['ok'] == true) {
        final sha = j['apkSha256'] as String?;
        if (sha == null) {
          throw CommandFailure('${f.path}: ok sem apkSha256.');
        }
        apk[host] = sha;
      } else {
        final log = p.join(buildsPath, '$host.log');
        failures.add(
          BuildFailure(
            host: host,
            reason: (j['reason'] as String?) ?? 'sem motivo registrado',
            log: File(log).existsSync() ? '$host.log' : null,
          ),
        );
      }
    }

    final alreadyFrozen = info.frozen != null;
    if (alreadyFrozen && !_sameMap(info.apkSha256, apk)) {
      throw const CommandFailure(
        'campaign.json já está congelado com outros APKs (apkSha256); '
        'recusado.',
      );
    }
    if ((galleyCommit != null &&
            info.galleyCommit != null &&
            info.galleyCommit != galleyCommit) ||
        (galleyTag != null &&
            info.galleyTag != null &&
            info.galleyTag != galleyTag)) {
      throw const CommandFailure(
        'galleyCommit/galleyTag já gravados com outros valores; recusado.',
      );
    }

    info
      ..galleyCommit = galleyCommit ?? info.galleyCommit
      ..galleyTag = galleyTag ?? info.galleyTag
      ..frozen = frozen
      ..apkSha256.clear()
      ..apkSha256.addAll(apk)
      ..buildFailures.clear()
      ..buildFailures.addAll(failures);
    info
      ..targetPlatform = cfg.targetPlatform
      ..targetAbi = cfg.targetAbi;
    if (toolchain != null) info.toolchain = toolchain;
    info.save(infoPath);
    stdout.writeln(
      'Congelado: commit $commit, ${apk.length} APK(s), '
      '${failures.length} falha(s) de build.',
    );
    return 0;
  }

  bool _sameMap(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  String _sha(File f) => sha256.convert(f.readAsBytesSync()).toString();
}
